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
    private var analyzingMotion = false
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
        promptBar.onLoop = { [weak self] in self?.setMotion(true, loop: true) }
        if photoEditor != nil || allowSessionKey {
            promptBar.onRetryMotion = { [weak self] in
                guard let self else { return }
                setMotion(true, retry: true, loop: active.scene.playingLoop)
            }
        }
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

    private func cancelPhotoWork() {
        loadingPhoto?.cancel()
        analyzingMotion = false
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
        cancelPhotoWork()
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

    private func setMotion(_ animated: Bool, retry: Bool = false, loop: Bool = false) {
        guard active.scene.isImported else { return }
        if animated && analyzingMotion {
            promptBar.reflectPlayback(active.scene)
            return
        }
        cancelPhotoWork()
        prompts.select(active)
        let source = active
        if loop && source.scene.hasLoop && !retry {
            applyMotion(source.scene.playLoop())
            return
        }
        guard animated, loop || retry || !source.scene.hasPhotoMotion, photoEditor != nil || allowSessionKey else {
            applyMotion(source.scene.withMotion(animated))
            return
        }

        promptBar.reflectPlayback(source.scene)
        let alert = NSAlert()
        alert.messageText = "Animate this picture with OpenAI?"
        alert.informativeText = """
        Send this picture and optional motion instructions for one billable analysis. Playback runs locally. Save to reuse the result after quitting.

        Ambient Motion keeps the picture on your Mac and adds drifting light and particles.
        """
        if loop {
            alert.messageText = retry ? "Remake this loop with OpenAI?" : "Generate a loop with OpenAI?"
            alert.informativeText = """
            Send a wide crop of this photo repeated in a 4 × 4 grid and your optional instructions for one billable image edit. OpenAI draws 16 poses. Glyphscape blends them into a five-second ASCII loop locally.

            Poses and alignment can vary. Save to keep the result offline. A new loop replaces only the active copy.
            """
        } else if retry {
            alert.informativeText = "Current effects — " + (source.scene.motionSummary ?? "") +
                "\n\nSend this picture and optional instructions for a new billable analysis? This replaces the active motion on success. Saved copies stay unchanged."
        }
        let focus = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        focus.placeholderString = "Optional · Make the flying subject glide"
        focus.setAccessibilityLabel("Motion instructions")
        guard let editor = confirmImageRequest(alert, source: source, focus: focus, loop: loop) else { return }
        let instruction = focus.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard instruction.count <= PromptController.maxCharacters else {
            promptBar.setStatus("Use up to \(PromptController.maxCharacters) characters")
            return
        }
        analyzingMotion = true
        promptBar.setStatus(loop ? "Drawing 16 frames…" : "Analyzing motion…")
        loadingPhoto = Task {
            do {
                let scene: Scene
                if loop {
                    scene = try await editor.generateLoop(source, focus: instruction)
                } else {
                    scene = try await editor.animate(source, focus: instruction)
                }
                guard !Task.isCancelled, active.id == source.id else { return }
                analyzingMotion = false
                applyMotion(scene)
            } catch {
                guard !Task.isCancelled else { return }
                if allowSessionKey { self.photoEditor = nil }
                analyzingMotion = false
                promptBar.setStatus((loop ? "Loop · " : "Motion · ") + error.localizedDescription)
            }
        }
    }

    private func applyMotion(_ scene: Scene) {
        let entry = GalleryEntry(prompt: active.prompt, style: active.style, scene: scene)
        prompts.select(entry)
        apply(entry, canSave: true)
        promptBar.setStatus(scene.playingLoop ? "5s loop · 16 frames" : (scene.isStill ? "Still" : (scene.motionSummary ?? "Ambient motion")))
    }

    private func confirmImageRequest(_ alert: NSAlert, source: GalleryEntry, focus: NSTextField? = nil, loop: Bool = false, newImage: Bool = false) -> OpenAIImageGenerator? {
        let analysis = focus != nil
        let ambient = analysis && !loop && !source.scene.hasPhotoMotion
        let action = newImage ? "Generate Image" : (loop ? "Generate Loop" : (analysis ? "Analyze with OpenAI" : "Edit with OpenAI"))
        let key = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        if photoEditor == nil {
            alert.informativeText += "\n\nEnter your OpenAI API key for this session. Applying custom scene prompts will also use this key for billable image generation until you quit."
            key.placeholderString = "OpenAI API key"
            key.setAccessibilityLabel("OpenAI API key")
        }
        if let focus {
            let stack = NSStackView(views: photoEditor == nil ? [focus, key] : [focus])
            stack.orientation = .vertical
            stack.alignment = .leading
            focus.widthAnchor.constraint(equalToConstant: 340).isActive = true
            if photoEditor == nil { key.widthAnchor.constraint(equalToConstant: 340).isActive = true }
            stack.frame = NSRect(x: 0, y: 0, width: 340, height: photoEditor == nil ? 56 : 24)
            alert.accessoryView = stack
            alert.window.initialFirstResponder = focus
        } else if photoEditor == nil {
            alert.accessoryView = key
            alert.window.initialFirstResponder = key
        }
        alert.addButton(withTitle: action).keyEquivalent = ""
        if ambient { alert.addButton(withTitle: "Use Ambient Motion") }
        alert.addButton(withTitle: "Cancel")
        popover.performClose(nil)
        let result = alert.runModal()
        showPrompt()
        guard active.id == source.id else { return nil }
        if ambient && result == .alertSecondButtonReturn { applyMotion(source.scene.withMotion(true)) }
        guard result == .alertFirstButtonReturn else { return nil }
        if photoEditor == nil {
            let value = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.contains(where: \.isWhitespace) else {
                promptBar.setStatus("Enter an OpenAI API key")
                return nil
            }
            let model = ProcessInfo.processInfo.environment["OPENAI_IMAGE_MODEL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            photoEditor = HybridSceneGenerator(apiKey: value, model: model.isEmpty ? nil : model).photoEditor
        }
        return photoEditor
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
        Send the current photo and your prompt for one billable still image edit. The new image opens in Still mode. Choose Motion to analyze it separately.

        “\(prompt)”
        """
        guard let photoEditor = confirmImageRequest(alert, source: source) else { return }
        cancelPhotoWork()
        prompts.select(source)
        promptBar.setStatus("Editing photo with OpenAI…")
        loadingPhoto = Task {
            do {
                let edited = try await photoEditor.edit(source, prompt: prompt, style: style)
                try Task.checkCancellation()
                let entry = GalleryEntry(prompt: prompt, style: style,
                                         scene: edited.scene)
                if promptBar.promptText == text { promptBar.clearPrompt() }
                prompts.select(entry)
                apply(entry, canSave: true)
                promptBar.setStatus("Edited image · Still")
            } catch {
                guard !Task.isCancelled else { return }
                if allowSessionKey { self.photoEditor = nil }
                promptBar.setStatus("Edit failed · " + error.localizedDescription)
            }
        }
    }

    private func sessionGenerator(for prompt: String) -> (any SceneGenerating)? {
        if let photoEditor { return photoEditor }
        let alert = NSAlert()
        alert.messageText = "Generate a new image with OpenAI?"
        alert.informativeText = """
        Send this prompt and the selected style for one billable image. The current wallpaper stays on your Mac.

        “\(prompt)”
        """
        return confirmImageRequest(alert, source: active, newImage: true)
    }

    private func submit(_ text: String, style: WallpaperStyle) {
        if active.scene.isImported && promptBar.editingPhoto {
            editActivePhoto(text, style: style)
            return
        }
        cancelPhotoWork()
        var session: ((String) -> (any SceneGenerating)?)?
        if allowSessionKey { session = { self.sessionGenerator(for: $0) } }
        let displayMode = allowSessionKey ? "Image API" : mode
        var started = false
        prompts.submit(text, style: style, sessionGenerator: session) { [weak self] update in
            guard let self else { return }
            switch update {
            case .rendering:
                started = true
                promptBar.setStatus("\(displayMode) · Creating…")
            case .ready(let scene):
                let entry = GalleryEntry(prompt: text, style: style, scene: scene)
                apply(entry, canSave: scene.pick == nil)
                promptBar.setStatus(scene.pick?.rawValue ?? "\(displayMode) · Applied")
            case .message(let text):
                if started && allowSessionKey { photoEditor = nil }
                promptBar.setStatus(text)
            }
        }
    }

    private func choose(_ entry: GalleryEntry) {
        cancelPhotoWork()
        prompts.select(entry)
        apply(entry, canSave: false)
        promptBar.setStatus(entry.scene.playingLoop ? "5s loop · 16 frames" : (entry.scene.motionSummary ?? entry.scene.pick?.rawValue ?? "Saved scene"))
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
