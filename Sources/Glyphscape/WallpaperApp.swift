import AppKit
import UniformTypeIdentifiers
import GlyphscapeCore

@MainActor
final class WallpaperApp: NSObject, NSApplicationDelegate {
    private let playback = Playback()
    private let prompts: PromptController
    private let mode: String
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

    init(generator: any SceneGenerating, mode: String) {
        self.mode = mode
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
        panel.message = "Convert a photo to ASCII on this Mac. Switch between Still and Motion after import."
        let result = panel.runModal()
        showPrompt()
        guard result == .OK, let url = panel.url else { return }
        loadingPhoto?.cancel()
        promptBar.setStatus("Reading image…")
        loadingPhoto = Task {
            do {
                let entry = try await gallery.importPhoto(at: url, style: style)
                try Task.checkCancellation()
                promptBar.clearPrompt()
                prompts.select(entry)
                apply(entry, canSave: true)
                promptBar.setStatus("Local image · Still")
            } catch {
                if !Task.isCancelled { promptBar.setStatus("Choose a valid JPEG, PNG or HEIC up to 64 MB and 64 MP.") }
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

    private func submit(_ text: String, style: WallpaperStyle) {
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
