import AppKit
import CoreText
import GlyphscapeCore

@MainActor
final class Playback {
    private(set) var scene = Samples.ocean
    let views = NSHashTable<WallpaperView>.weakObjects()
    private var startedAt = ProcessInfo.processInfo.systemUptime

    var elapsed: TimeInterval { ProcessInfo.processInfo.systemUptime - startedAt }

    func replace(with scene: Scene) {
        self.scene = scene
        startedAt = ProcessInfo.processInfo.systemUptime
        for view in views.allObjects { view.updatePlayback() }
    }
}

@MainActor
final class WallpaperView: NSView {
    private let playback: Playback
    private let typeView = GlyphView()
    private var refresh: CADisplayLink?

    init(frame: NSRect, playback: Playback, preview: Bool = false) {
        self.playback = playback
        super.init(frame: frame)
        typeView.preview = preview
        wantsLayer = true
        typeView.wantsLayer = true
        typeView.frame = bounds
        typeView.autoresizingMask = [.width, .height]
        addSubview(typeView)
    }

    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { playback.views.remove(self) } else { playback.views.add(self) }
        updatePlayback()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if playback.scene.isStill && window != nil { redraw() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if window != nil { updatePlayback() }
    }

    fileprivate func updatePlayback() {
        refresh?.invalidate()
        refresh = nil
        guard window != nil else { return }
        redraw()
        guard !playback.scene.isStill else { return }
        let link = displayLink(target: self, selector: #selector(redraw))
        link.preferredFrameRateRange = typeView.preview
            ? CAFrameRateRange(minimum: 8, maximum: 12, preferred: 12)
            : CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        refresh = link
    }

    @objc private func redraw() {
        typeView.prepare(scene: playback.scene, elapsed: playback.elapsed)
        needsDisplay = true
    }

    override func updateLayer() {
        guard let frame = typeView.grid else { return }
        layer?.backgroundColor = playback.scene.background.cgColor
        layer?.contents = glowMap(frame, background: playback.scene.background)
    }

    // Average neighboring glyphs into a low-resolution light map. Interpolating
    // it behind the type softens the highlights while keeping letter edges sharp.
    private func glowMap(_ frame: ASCIIFrame, background: RGB) -> CGImage? {
        let width = (frame.columns + 3) / 4
        let height = (frame.rows + 1) / 2
        var light = Array(repeating: SIMD4<UInt16>.zero, count: width * height)
        for row in 0..<frame.rows {
            for column in 0..<frame.columns {
                let cell = frame.cells[row * frame.columns + column]
                if cell.glyph == 32 { continue }
                let rgb = cell.color
                let color = SIMD4<UInt16>(UInt16(rgb.red), UInt16(rgb.green), UInt16(rgb.blue), 0)
                light[row / 2 * width + column / 4] &+= color
            }
        }
        let base = SIMD4<UInt16>(UInt16(background.red), UInt16(background.green), UInt16(background.blue), 255)
        // At thumbnail size, more of the light needs to come from behind the glyphs.
        let falloff: UInt16 = typeView.preview ? 384 : 1024
        let pixels = light.map { value in
            let average = value / 8
            let glow = (average &* average) / falloff
            return SIMD4<UInt8>(clamping: base &+ glow)
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

@MainActor
private final class GlyphView: NSView {
    var preview = false
    private var layout: Layout?
    private(set) var grid: ASCIIFrame?

    func prepare(scene: Scene, elapsed: TimeInterval) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? 2
        if layout?.size != bounds.size || layout?.scale != scale || layout?.artwork != scene.usesArtwork {
            layout = Layout(size: bounds.size, scale: scale, artwork: scene.usesArtwork, preview: preview)
        }
        guard let layout else { return }
        grid = Renderer.frame(scene: scene, columns: layout.columns, rows: layout.rows, elapsed: elapsed,
                              displayAspect: bounds.width / bounds.height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let layout, let frame = grid else { return }
        context.clear(dirtyRect)
        var batches: [RGB: GlyphBatch] = [:]
        for (index, cell) in frame.cells.enumerated() where cell.glyph != 32 {
            let column = index % frame.columns
            let row = index / frame.columns
            let position = CGPoint(x: layout.positionsX[column], y: layout.positionsY[row])
            batches[cell.color, default: GlyphBatch()].append(layout.glyphs[Int(cell.glyph) - 32], at: position)
        }

        for (color, batch) in batches {
            context.setFillColor(color.cgColor)
            CTFontDrawGlyphs(layout.font, batch.glyphs, batch.positions, batch.glyphs.count, context)
        }
    }

    private struct GlyphBatch {
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []

        mutating func append(_ glyph: CGGlyph, at position: CGPoint) {
            glyphs.append(glyph)
            positions.append(position)
        }
    }

    private struct Layout {
        let size: NSSize
        let scale: CGFloat
        let artwork: Bool
        let font: CTFont
        let glyphs: [CGGlyph]
        let positionsX: [CGFloat]
        let positionsY: [CGFloat]
        var columns: Int { positionsX.count }
        var rows: Int { positionsY.count }

        init(size: NSSize, scale: CGFloat, artwork: Bool, preview: Bool) {
            self.size = size
            self.scale = scale
            self.artwork = artwork
            let dense = artwork && scale >= 2
            let pixelGrid = artwork && !preview && !dense ? ArtworkGrid(size: size, scale: scale) : nil
            let maxColumns = dense ? Renderer.maxArtColumns : Renderer.maxColumns
            let maxRows = dense ? Renderer.maxArtRows : Renderer.maxRows
            let minimumSize: CGFloat = preview ? (dense ? 2.25 : 3) : (dense ? 7 : 9)
            let fontSize = pixelGrid?.fontSize ?? max(minimumSize, size.width / (CGFloat(maxColumns) * 0.60),
                                                     size.height / CGFloat(maxRows))
            let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
            self.font = font
            let characters = (32...126).map(UInt16.init)
            var glyphs = Array(repeating: CGGlyph(0), count: characters.count)
            CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
            self.glyphs = glyphs
            var character = glyphs[Int(UInt8(ascii: "M")) - 32]
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &character, &advance, 1)
            let step = pixelGrid?.advance ?? max(1, advance.width)
            let line = pixelGrid?.lineHeight ?? (preview && dense ? ceil(fontSize * 2.1) / 2 : ceil(fontSize * 1.05))
            let columns = pixelGrid?.columns ?? min(maxColumns, max(1, Int(size.width / step)))
            let rows = pixelGrid?.rows ?? min(maxRows, max(1, Int(size.height / line)))
            let left = floor((size.width - CGFloat(columns) * step) / 2)
            let top = (size.height + CGFloat(rows) * line) / 2
            let baseline = top - (line + CTFontGetAscent(font) - CTFontGetDescent(font)) / 2
            func aligned(_ point: CGFloat) -> CGFloat {
                pixelGrid == nil ? point : (point * scale).rounded() / scale
            }
            positionsX = (0..<columns).map { aligned(left + CGFloat($0) * step) }
            positionsY = (0..<rows).map { aligned(baseline - CGFloat($0) * line) }
        }
    }
}

private extension RGB {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}
