import AppKit
import ServiceManagement
import GlyphscapeCore

@MainActor
final class PromptBar: NSViewController, NSTextFieldDelegate {
    private let login = NSButton(checkboxWithTitle: "Start at Login", target: nil, action: nil)
    private let counter = NSTextField(labelWithString: "")
    private let motion = NSSegmentedControl(labels: ["Still", "Motion", "Loop"], trackingMode: .selectOne,
                                             target: nil, action: nil)
    var onImport: ((WallpaperStyle) -> Void)?
    private let retryMotion = NSButton()
    var onRetryMotion: (() -> Void)?
    var onLoop: (() -> Void)?
    var onMotion: ((Bool) -> Void)?
    var onResize: ((NSSize) -> Void)?
    var onDismiss: (() -> Void)?
    private let editPhoto = NSButton(checkboxWithTitle: "Edit Photo", target: nil, action: nil)
    var editingPhoto: Bool { !editPhoto.isHidden && editPhoto.state == .on }
    private let field = NSTextField()
    private let status = NSTextField(labelWithString: "")
    private let stylePicker = NSPopUpButton()
    private let galleryButton = NSButton()
    private let saveButton = NSButton()
    private let gallery: Gallery
    private lazy var previews = GalleryView(gallery: gallery) { [weak self] entry in
        guard let self else { return }
        closeGallery()
        let text = entry.scene.isImported ? "" : String(entry.prompt.prefix(PromptController.maxCharacters))
        field.currentEditor()?.string = text
        field.stringValue = text
        updateCount()
        stylePicker.selectItem(withTitle: entry.style.rawValue)
        stylePicker.toolTip = entry.style.direction
        onChoose(entry)
    }
    private let barHeight: CGFloat = 158
    private let onSubmit: (String, WallpaperStyle) -> Void
    private let onChoose: (GalleryEntry) -> Void
    private let onSave: () -> Void
    private var style: WallpaperStyle {
        WallpaperStyle(rawValue: stylePicker.titleOfSelectedItem ?? "") ?? .original
    }

    init(gallery: Gallery, onSubmit: @escaping (String, WallpaperStyle) -> Void,
         onChoose: @escaping (GalleryEntry) -> Void, onSave: @escaping () -> Void) {
        self.gallery = gallery
        self.onSubmit = onSubmit
        self.onChoose = onChoose
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let surface = NSView(frame: NSRect(x: 0, y: 0, width: 530, height: barHeight))
        surface.appearance = NSAppearance(named: .darkAqua)
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 13
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.09, blue: 0.13, alpha: 0.98).cgColor
        surface.layer?.borderColor = NSColor(white: 1, alpha: 0.17).cgColor
        surface.layer?.borderWidth = 1
        view = surface
        field.delegate = self
        counter.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        counter.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateCount()

        field.placeholderString = "Describe a scene…"
        field.setAccessibilityLabel("Wallpaper prompt")
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.focusRingType = .none
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.target = self
        field.action = #selector(submit)

        let apply = NSButton(title: "Apply", target: self, action: #selector(submit))
        apply.bezelStyle = .rounded
        apply.bezelColor = .systemTeal
        let styleLabel = NSTextField(labelWithString: "Style")
        styleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        styleLabel.textColor = .secondaryLabelColor
        stylePicker.controlSize = .small
        stylePicker.addItems(withTitles: WallpaperStyle.allCases.map(\.rawValue))
        stylePicker.toolTip = style.direction
        stylePicker.setAccessibilityLabel("Wallpaper style")
        stylePicker.target = self
        stylePicker.action = #selector(changeStyle)
        for style in WallpaperStyle.allCases {
            stylePicker.item(withTitle: style.rawValue)?.toolTip = style.direction
        }

        galleryButton.title = "Gallery"
        galleryButton.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        galleryButton.setButtonType(.toggle)
        galleryButton.action = #selector(toggleGallery)
        saveButton.title = "Save"
        saveButton.image = NSImage(systemSymbolName: "bookmark", accessibilityDescription: nil)
        saveButton.toolTip = "Save this live wallpaper to your local gallery"
        saveButton.action = #selector(save)
        saveButton.isHidden = true
        for button in [galleryButton, saveButton] {
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            button.controlSize = .small
            button.bezelStyle = .rounded
            button.target = self
        }
        editPhoto.isHidden = true
        editPhoto.controlSize = .small
        editPhoto.target = self
        editPhoto.action = #selector(changeTarget)
        editPhoto.toolTip = "Uncheck to describe a new scene"
        let tools = NSStackView(views: [styleLabel, stylePicker, galleryButton, saveButton, editPhoto])
        tools.orientation = .horizontal
        tools.alignment = .centerY
        tools.spacing = 8

        let photo = NSButton(title: "Import Image…", target: self, action: #selector(importPhoto))
        photo.controlSize = .small
        photo.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        photo.imagePosition = .imageLeading
        motion.controlSize = .small
        motion.isHidden = true
        motion.target = self
        motion.action = #selector(changeMotion)
        motion.setAccessibilityLabel("Imported image playback")
        retryMotion.title = "Reanalyze…"
        retryMotion.controlSize = .small
        retryMotion.isHidden = true
        retryMotion.target = self
        retryMotion.action = #selector(reanalyze)
        let imports = NSStackView(views: [photo, motion, retryMotion])
        imports.spacing = 8
        imports.orientation = .horizontal
        imports.alignment = .centerY
        login.controlSize = .small
        login.target = self
        login.action = #selector(toggleLogin)
        login.isEnabled = Bundle.main.bundleURL.pathExtension == "app"
        login.toolTip = login.isEnabled ? "Open Glyphscape when you sign in to this Mac" : "Open Glyphscape.app to enable this option"
        let quit = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quit.controlSize = .small
        quit.toolTip = "Quit Glyphscape"
        quit.keyEquivalent = "q"
        status.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        status.textColor = NSColor(srgbRed: 0.59, green: 0.68, blue: 0.76, alpha: 1)
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byWordWrapping
        status.alignment = .right
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setAccessibilityLabel("Scene status")
        let divider = NSBox()
        divider.boxType = .separator

        for control in [field, counter, apply, status, tools, divider, imports, login, quit] {
            control.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(control)
        }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16),
            field.centerYAnchor.constraint(equalTo: surface.bottomAnchor, constant: -135),
            field.trailingAnchor.constraint(equalTo: counter.leadingAnchor, constant: -8),
            counter.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            counter.trailingAnchor.constraint(equalTo: apply.leadingAnchor, constant: -8),
            apply.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            apply.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -10),
            divider.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: status.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -114),
            tools.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            tools.centerYAnchor.constraint(equalTo: surface.bottomAnchor, constant: -93),
            login.leadingAnchor.constraint(equalTo: tools.leadingAnchor),
            login.centerYAnchor.constraint(equalTo: surface.bottomAnchor, constant: -19),
            quit.centerYAnchor.constraint(equalTo: login.centerYAnchor),
            quit.trailingAnchor.constraint(equalTo: apply.trailingAnchor),
            imports.leadingAnchor.constraint(equalTo: tools.leadingAnchor),
            imports.centerYAnchor.constraint(equalTo: surface.bottomAnchor, constant: -55),
            stylePicker.widthAnchor.constraint(equalToConstant: 158),
            status.leadingAnchor.constraint(equalTo: imports.trailingAnchor, constant: 8),
            status.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
            status.centerYAnchor.constraint(equalTo: imports.centerYAnchor)
        ])
        surface.addSubview(previews)
        previews.isHidden = true
        resizePopover()
    }

    private func resizePopover() {
        let extra: CGFloat = previews.isHidden ? 0 : 292
        preferredContentSize = NSSize(width: 530, height: barHeight + extra)
        onResize?(preferredContentSize)
        previews.frame = NSRect(x: 16, y: barHeight, width: 498, height: max(0, extra - 8))
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refreshLogin()
        view.window?.makeFirstResponder(field)
    }

    private func refreshLogin() {
        guard login.isEnabled else { return }
        let status = SMAppService.mainApp.status
        login.state = status == .enabled ? .on : .off
        login.title = status == .requiresApproval ? "Approve Start at Login…" : "Start at Login"
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else if service.status != .requiresApproval {
                try service.register()
            }
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            setStatus("Login setting failed. Check System Settings → Login Items.")
        }
        refreshLogin()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        closeGallery()
    }

    func controlTextDidChange(_ notification: Notification) {
        if let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(),
           editor.string.count > PromptController.maxCharacters {
            editor.string = String(editor.string.prefix(PromptController.maxCharacters))
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        }
        updateCount()
    }

    private func updateCount() {
        let count = (field.currentEditor()?.string ?? field.stringValue).count
        counter.stringValue = "\(count)/\(PromptController.maxCharacters)"
        counter.textColor = count >= PromptController.maxCharacters ? .systemOrange : .secondaryLabelColor
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        cancelOperation(control)
        return true
    }

    @objc private func importPhoto() {
        closeGallery()
        onImport?(style)
    }

    @objc private func reanalyze() {
        closeGallery()
        onRetryMotion?()
    }

    @objc private func changeMotion() {
        if motion.selectedSegment == 2 { onLoop?() }
        else { onMotion?(motion.selectedSegment == 1) }
    }

    var promptText: String { field.currentEditor()?.string ?? field.stringValue }

    func clearPrompt() {
        field.currentEditor()?.string = ""
        field.stringValue = ""
        updateCount()
    }

    func setStatus(_ text: String) {
        status.stringValue = text
        status.toolTip = text
    }

    @objc private func changeTarget() {
        field.placeholderString = editingPhoto ? "Describe a change to this photo…" : "Describe a scene…"
        field.setAccessibilityLabel(editingPhoto ? "Photo edit prompt" : "Wallpaper prompt")
    }

    func reflectPlayback(_ scene: Scene) {
        motion.setEnabled(onRetryMotion != nil || scene.hasLoop, forSegment: 2)
        motion.selectedSegment = scene.playingLoop ? 2 : (scene.isStill ? 0 : 1)
    }

    func markActive(_ entry: GalleryEntry, canSave: Bool) {
        if previews.active.id != entry.id {
            editPhoto.isHidden = !entry.scene.isImported
            editPhoto.state = entry.scene.isImported ? .on : .off
            changeTarget()
        }
        retryMotion.title = entry.scene.playingLoop ? "Remake…" : "Reanalyze…"
        retryMotion.isHidden = (!entry.scene.hasPhotoMotion && !entry.scene.playingLoop) || onRetryMotion == nil
        motion.isHidden = !entry.scene.isImported
        reflectPlayback(entry.scene)
        previews.active = (entry.id, entry.style)
        saveButton.isHidden = !canSave
        saveButton.isEnabled = canSave
    }

    func didSave() {
        saveButton.isHidden = true
        previews.didSave()
    }

    @objc private func save() {
        saveButton.isEnabled = false
        onSave()
    }

    @objc private func changeStyle() {
        stylePicker.toolTip = style.direction
        if !previews.isHidden { previews.changeStyle(style) }
    }

    @objc private func toggleGallery() {
        guard previews.isHidden else { return closeGallery() }
        galleryButton.state = .on
        previews.isHidden = false
        resizePopover()
        previews.show(style: style)
    }

    private func closeGallery() {
        guard !previews.isHidden else { return }
        galleryButton.state = .off
        previews.dismiss()
        previews.isHidden = true
        resizePopover()
    }

    override func cancelOperation(_ sender: Any?) {
        if previews.isHidden { onDismiss?() } else { closeGallery() }
    }

    @objc private func submit() {
        closeGallery()
        onSubmit(promptText, style)
    }
}
