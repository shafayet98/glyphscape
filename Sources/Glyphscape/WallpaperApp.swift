import AppKit
import UniformTypeIdentifiers
import GlyphscapeCore

@MainActor
final class WallpaperApp: NSObject, NSApplicationDelegate {
    private let playback = Playback()
    private let prompts: PromptController
    private let mode: String
    private let allowSessionKey: Bool
    private var photoEditor: OpenAIImageGenerator?
    private lazy var desktop = DesktopHost { [playback] frame in
        WallpaperView(frame: frame, playback: playback)
    }
    private let gallery = Gallery()
    private var active = GalleryEntry(prompt: GalleryPick.ocean.rawValue, style: .original, scene: Samples.ocean)
    private lazy var promptBar = PromptBar(
        gallery: gallery,
        onSubmit: { [weak self] text, style in self?.submit(text, style: style) },
        onChoose: { [weak self] entry in self?.choose(entry) },
        onSave: { [weak self] in self?.save() }
    )
    private let popover = NSPopover()
    private var loadingPhoto: Task<Void, Never>?
    private var statusItem: NSStatusItem?

    init(generator: any SceneGenerating, mode: String, allowSessionKey: Bool) {
        self.allowSessionKey = allowSessionKey
        self.mode = mode
        photoEditor = (generator as? HybridSceneGenerator)?.photoEditor
        prompts = PromptController(generator: generator)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        desktop.updateScreens()
        promptBar.setStatus("\(mode) · Ocean")
        installStatusItem()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        desktop.updateScreens()
    }

    private func installStatusItem() {
        // The accessory app has no storyboard to provide the field editor shortcuts.
        let main = NSMenu()
        let edit = NSMenu(title: "Edit")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "Glyphscape")
        item.button?.toolTip = "Glyphscape"
        popover.contentViewController = promptBar
        popover.contentSize = promptBar.view.frame.size
        promptBar.onResize = { [weak self] size in self?.popover.contentSize = size }
        popover.behavior = .transient
        popover.animates = false
        promptBar.onDismiss = { [weak self] in self?.popover.performClose(nil) }
        promptBar.onImport = { [weak self] style in self?.openPhoto(style: style) }
        promptBar.onMotion = { [weak self] animated in self?.setMotion(animated) }
        item.button?.target = self
        item.button?.action = #selector(togglePrompt)
        statusItem = item
    }

    @objc private func togglePrompt() {
        if popover.isShown { popover.performClose(nil) } else { showPrompt() }
    }

    private func showPrompt() {
        guard let button = statusItem?.button, !popover.isShown else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func openPhoto(style: WallpaperStyle) {
        popover.performClose(nil)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .heic]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"
        panel.message = photoEditor == nil
            ? (allowSessionKey ? "Import locally, then use Edit Photo to make changes with an OpenAI API key." : "Local ASCII conversion. Relaunch without mode flags for AI edits.")
            : "Next, choose local ASCII conversion or describe an edit."
        let result = panel.runModal()
        showPrompt()
        guard result == .OK, let url = panel.url else { return }
        loadingPhoto?.cancel()
        prompts.select(active)
        promptBar.setStatus("Reading image…")
        loadingPhoto = Task {
            let original: GalleryEntry
            do {
                original = try await gallery.importPhoto(at: url, style: style)
            } catch {
                if !Task.isCancelled { promptBar.setStatus("Choose a valid JPEG, PNG or HEIC up to 64 MB and 64 MP.") }
                return
            }
            guard !Task.isCancelled else { return }
            var entry = original
            if let photoEditor {
                popover.performClose(nil)
                let choice = photoChoice(for: url)
                showPrompt()
                switch choice {
                case .cancel:
                    promptBar.setStatus("Import cancelled")
                    return
                case .local:
                    break
                case .edit(let prompt):
                    promptBar.setStatus("Editing photo with OpenAI…")
                    do {
                        entry = try await photoEditor.edit(original, prompt: prompt, style: style)
                    } catch {
                        guard !Task.isCancelled else { return }
                        if allowSessionKey { self.photoEditor = nil }
                        promptBar.setStatus("Edit failed · " + error.localizedDescription)
                        return
                    }
                }
            }
            guard !Task.isCancelled else { return }
            promptBar.clearPrompt()
            prompts.select(entry)
            apply(entry, canSave: true)
            promptBar.setStatus(entry.id == original.id ? "Local image · Still" : "Edited image · Still")
        }
    }

    private enum PhotoChoice {
        case local, edit(String), cancel
    }

    private func photoChoice(for url: URL) -> PhotoChoice {
        let alert = NSAlert()
        alert.messageText = "Edit before converting to ASCII?"
        alert.informativeText = """
        Edit with OpenAI sends a resized copy of \(url.lastPathComponent) and your prompt for one billable request. Use Original keeps the photo on this Mac and ignores the prompt.
        """
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "Make the sky pink and add a crescent moon"
        field.setAccessibilityLabel("Photo edit prompt")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Use Original").keyEquivalent = ""
        alert.addButton(withTitle: "Edit with OpenAI")
        alert.addButton(withTitle: "Cancel")
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn: return .local
            case .alertSecondButtonReturn:
                let prompt = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !prompt.isEmpty && prompt.count <= PromptController.maxCharacters { return .edit(prompt) }
                alert.messageText = "Describe an edit in 1–\(PromptController.maxCharacters) characters"
            default: return .cancel
            }
        }
    }

    private func setMotion(_ animated: Bool) {
        guard active.scene.isImported else { return }
        loadingPhoto?.cancel()
        let entry = GalleryEntry(prompt: active.prompt, style: active.style,
                                 scene: active.scene.withMotion(animated))
        prompts.select(entry)
        apply(entry, canSave: true)
        promptBar.setStatus(animated ? "Local image · Motion" : "Local image · Still")
    }

    private func editActivePhoto(_ text: String, style: WallpaperStyle) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, prompt.count <= PromptController.maxCharacters else {
            promptBar.setStatus("Describe a change in 1–\(PromptController.maxCharacters) characters")
            return
        }
        guard photoEditor != nil || allowSessionKey else {
            promptBar.setStatus("For edits, relaunch without --offline or --procedural")
            return
        }
        let source = active
        let alert = NSAlert()
        alert.messageText = "Edit this photo with OpenAI?"
        alert.informativeText = """
        Send the current photo and your prompt for one billable still image edit. Motion adds ambient effects only.

        “\(prompt)”
        """
        let key = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        if photoEditor == nil {
            alert.informativeText += "\n\nEnter your OpenAI API key for photo edits until you quit."
            key.placeholderString = "OpenAI API key"
            key.setAccessibilityLabel("OpenAI API key")
            alert.accessoryView = key
            alert.window.initialFirstResponder = key
        }
        alert.addButton(withTitle: "Edit with OpenAI")
        alert.addButton(withTitle: "Cancel")
        popover.performClose(nil)
        let result = alert.runModal()
        showPrompt()
        guard result == .alertFirstButtonReturn, active.id == source.id else { return }
        if photoEditor == nil {
            let value = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.contains(where: \.isWhitespace) else {
                promptBar.setStatus("Enter an OpenAI API key to edit")
                return
            }
            let model = ProcessInfo.processInfo.environment["OPENAI_IMAGE_MODEL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            photoEditor = HybridSceneGenerator(apiKey: value, model: model.isEmpty ? nil : model).photoEditor
        }
        guard let photoEditor else { return }
        loadingPhoto?.cancel()
        prompts.select(source)
        promptBar.setStatus("Editing photo with OpenAI…")
        loadingPhoto = Task {
            do {
                let edited = try await photoEditor.edit(source, prompt: prompt, style: style)
                try Task.checkCancellation()
                let entry = GalleryEntry(prompt: prompt, style: style,
                                         scene: edited.scene.withMotion(!source.scene.isStill))
                if promptBar.promptText == text { promptBar.clearPrompt() }
                prompts.select(entry)
                apply(entry, canSave: true)
                promptBar.setStatus(entry.scene.isStill ? "Edited image · Still" : "Edited image · Motion")
            } catch {
                guard !Task.isCancelled else { return }
                if allowSessionKey { self.photoEditor = nil }
                promptBar.setStatus("Edit failed · " + error.localizedDescription)
            }
        }
    }

    private func submit(_ text: String, style: WallpaperStyle) {
        if active.scene.isImported && promptBar.editingPhoto {
            editActivePhoto(text, style: style)
            return
        }
        loadingPhoto?.cancel()
        prompts.submit(text, style: style) { [weak self] update in
            guard let self else { return }
            switch update {
            case .rendering:
                promptBar.setStatus("\(mode) · Creating…")
            case .ready(let scene):
                let entry = GalleryEntry(prompt: text, style: style, scene: scene)
                apply(entry, canSave: scene.pick == nil)
                promptBar.setStatus(scene.pick?.rawValue ?? "\(mode) · Applied")
            case .message(let text):
                promptBar.setStatus(text)
            }
        }
    }

    private func choose(_ entry: GalleryEntry) {
        loadingPhoto?.cancel()
        prompts.select(entry)
        apply(entry, canSave: false)
        promptBar.setStatus(entry.scene.pick?.rawValue ?? "Saved scene")
    }

    private func apply(_ entry: GalleryEntry, canSave: Bool) {
        active = entry
        playback.replace(with: entry.scene)
        promptBar.markActive(entry, canSave: canSave)
    }

    private func save() {
        let entry = active
        Task {
            do {
                try await gallery.save(entry)
                guard active.id == entry.id else { return }
                promptBar.didSave()
                promptBar.setStatus("Saved to gallery")
            } catch {
                guard active.id == entry.id else { return }
                promptBar.markActive(entry, canSave: true)
                promptBar.setStatus("Couldn’t save")
            }
        }
    }

}
