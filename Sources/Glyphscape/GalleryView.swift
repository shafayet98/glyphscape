import AppKit
import GlyphscapeCore

@MainActor
final class GalleryView: NSView {
    private let gallery: Gallery
    private let onChoose: (GalleryEntry) -> Void
    private let sections = NSSegmentedControl(labels: ["Featured", "Saved"], trackingMode: .selectOne,
                                              target: nil, action: nil)
    private let previous = NSButton()
    private let next = NSButton()
    private let message = NSTextField(labelWithString: "")
    private var tiles: [GalleryTile] = []
    private var load: Task<Void, Never>?
    private var page = 0
    private var style: WallpaperStyle = .original
    var active: (id: String, style: WallpaperStyle) = (GalleryPick.ocean.rawValue, .original) {
        didSet { updateSelection() }
    }

    init(gallery: Gallery, onChoose: @escaping (GalleryEntry) -> Void) {
        self.gallery = gallery
        self.onChoose = onChoose
        super.init(frame: .zero)
        sections.selectedSegment = 0
        sections.controlSize = .small
        sections.target = self
        sections.action = #selector(changeSection)
        addSubview(sections)
        for button in [previous, next] {
            let back = button === previous
            button.image = NSImage(systemSymbolName: back ? "chevron.left" : "chevron.right",
                                   accessibilityDescription: back ? "Previous page" : "Next page")
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.target = self
            button.action = #selector(changePage)
            addSubview(button)
        }
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.maximumNumberOfLines = 2
        addSubview(message)
    }

    required init?(coder: NSCoder) { nil }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        sections.frame = NSRect(x: 0, y: bounds.height - 27, width: 148, height: 24)
        previous.frame = NSRect(x: bounds.width - 58, y: bounds.height - 27, width: 27, height: 24)
        next.frame = NSRect(x: bounds.width - 27, y: bounds.height - 27, width: 27, height: 24)
        message.frame = NSRect(x: 0, y: bounds.midY - 36, width: bounds.width, height: 38)
        for (index, tile) in tiles.enumerated() {
            tile.frame = tileFrame(at: index)
        }
    }

    private func tileFrame(at index: Int) -> NSRect {
        let width = max(0, floor((bounds.width - 20) / 3))
        let height = max(0, floor((bounds.height - 44) / 2))
        let x = CGFloat(index % 3) * (width + 10)
        let y = CGFloat(1 - index / 3) * (height + 8)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    func show(style: WallpaperStyle) {
        self.style = style
        reload()
    }

    func changeStyle(_ style: WallpaperStyle) {
        self.style = style
        if sections.selectedSegment == 0 { reload() }
    }

    func didSave() {
        page = 0
        if !isHidden && sections.selectedSegment == 1 { reload() }
    }

    func dismiss() {
        load?.cancel()
        load = nil
        // Detaching the previews invalidates their display links immediately.
        for tile in tiles { tile.removeFromSuperview() }
        tiles.removeAll()
    }

    @objc private func changeSection() {
        page = 0
        reload()
    }

    @objc private func changePage(_ button: NSButton) {
        page = max(0, page + (button === previous ? -1 : 1))
        reload()
    }

    private func reload() {
        dismiss()
        let featured = sections.selectedSegment == 0
        previous.isHidden = featured
        next.isHidden = featured
        previous.isEnabled = page > 0
        next.isEnabled = false
        message.stringValue = "Loading previews…"
        load = Task { [weak self, gallery, style, page] in
            do {
                let result: Gallery.Page
                if featured {
                    result = try await gallery.featured(style: style)
                } else {
                    result = try await gallery.saved(page: page)
                }
                guard !Task.isCancelled, let self else { return }
                next.isEnabled = result.hasNext
                message.stringValue = result.entries.isEmpty ? "Use Save after generating a scene to keep it here." : ""
                for entry in result.entries {
                    let tile = GalleryTile(entry: entry)
                    tile.frame = tileFrame(at: tiles.count)
                    tile.target = self
                    tile.action = #selector(choose)
                    addSubview(tile)
                    tiles.append(tile)
                }
                updateSelection()
            } catch {
                guard !Task.isCancelled else { return }
                self?.message.stringValue = "Couldn’t open the gallery."
            }
        }
    }

    private func updateSelection() {
        for tile in tiles {
            tile.selected = tile.entry.id == active.id && tile.entry.style == active.style
        }
    }

    @objc private func choose(_ tile: GalleryTile) {
        onChoose(tile.entry)
    }
}

@MainActor
private final class GalleryTile: NSButton {
    let entry: GalleryEntry
    private let preview: WallpaperView
    private let caption = NSTextField(labelWithString: "")
    var selected = false {
        didSet {
            preview.layer?.borderColor = selected ? NSColor.systemTeal.cgColor : NSColor.white.withAlphaComponent(0.14).cgColor
            preview.layer?.borderWidth = selected ? 2 : 1
            let prefix = entry.scene.isImported ? (entry.scene.playingLoop ? "Loop · " : (entry.scene.isStill ? "Still · " : "Motion · "))
                : (entry.scene.pick == nil ? entry.style.rawValue + " · " : "")
            caption.stringValue = (selected ? "✓  " : "") + prefix + entry.prompt
            caption.textColor = selected ? .systemTeal : .labelColor
        }
    }

    init(entry: GalleryEntry) {
        self.entry = entry
        let playback = Playback()
        playback.replace(with: entry.scene)
        preview = WallpaperView(frame: .zero, playback: playback, preview: true)
        super.init(frame: .zero)
        isBordered = false
        title = ""
        toolTip = "\(entry.prompt) · \(entry.style.rawValue)"
        setAccessibilityLabel("Apply \(entry.prompt), \(entry.style.rawValue)")
        preview.layer?.cornerRadius = 8
        preview.layer?.masksToBounds = true
        caption.font = .systemFont(ofSize: 11, weight: .medium)
        caption.lineBreakMode = .byTruncatingTail
        addSubview(preview)
        addSubview(caption)
    }

    required init?(coder: NSCoder) { nil }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        preview.frame = NSRect(x: 0, y: 21, width: bounds.width, height: max(0, bounds.height - 21))
        caption.frame = NSRect(x: 2, y: 2, width: max(0, bounds.width - 4), height: 15)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
}
