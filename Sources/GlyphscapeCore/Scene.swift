import Foundation

struct SceneSpec: Codable {
    var version = 1
    let background: String
    let layers: [Layer]

    struct Layer: Codable {
        let kind: Kind
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let color: String
        let glyphs: String
        let speed: Double
        let density: Double
    }

    enum Kind: String, Codable, CaseIterable {
        case glow, disc, bar, flame, waves, particles, ridge, surf
    }

    static let maxLayers = 8
    static let maxGlyphs = 12
    static let position = 0.0...1.0
    static let size = 0.02...1.5
    static let speed = -2.0...2.0
    static let density = 0.05...1.0

    static var schema: [String: Any] {
        func object(_ properties: [String: Any]) -> [String: Any] {
            ["type": "object", "properties": properties, "required": properties.keys.sorted(), "additionalProperties": false]
        }
        func number(_ range: ClosedRange<Double>) -> [String: Any] {
            ["type": "number", "minimum": range.lowerBound, "maximum": range.upperBound]
        }
        let color = ["type": "string", "pattern": "^#[0-9A-Fa-f]{6}$"]
        let layer = object([
            "kind": ["type": "string", "enum": Kind.allCases.map(\.rawValue)] as [String: Any],
            "x": number(position), "y": number(position),
            "width": number(size), "height": number(size),
            "speed": number(speed), "density": number(density),
            "color": color,
            "glyphs": ["type": "string", "pattern": "^[!-~]{1,\(maxGlyphs)}$"]
        ])
        return object([
            "version": ["type": "integer", "enum": [1]] as [String: Any],
            "background": color,
            "layers": ["type": "array", "items": layer, "minItems": 1, "maxItems": maxLayers]
        ])
    }
}

package struct RGB: Equatable, Hashable, Sendable {
    package let red: UInt8
    package let green: UInt8
    package let blue: UInt8

    init(_ hex: String) throws {
        let bytes = hex.utf8
        guard bytes.count == 7, bytes.first == 35,
              bytes.dropFirst().allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(hex.dropFirst(), radix: 16) else {
            throw SceneError.invalidScene
        }
        self.init(UInt8(value >> 16), UInt8((value >> 8) & 255), UInt8(value & 255))
    }

    init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    func blended(toward other: RGB, by amount: Double) -> RGB {
        func channel(_ start: UInt8, _ end: UInt8) -> UInt8 {
            UInt8((Double(start) * (1 - amount) + Double(end) * amount).rounded())
        }
        return RGB(channel(red, other.red), channel(green, other.green), channel(blue, other.blue))
    }
}

enum SceneError: LocalizedError {
    case invalidScene

    var errorDescription: String? { "The model returned an invalid scene" }
}

package struct Scene: Sendable {
    package let background: RGB
    let layers: [Layer]
    let artwork: Artwork?
    var palette: [RGB] = []
    package internal(set) var pick: GalleryPick?
    private(set) var source: Source?

    enum Source: Codable, Sendable {
        case image(Data)
        case procedural(Data)
        case photo(Data, animated: Bool)
    }

    package var isImported: Bool {
        if case .photo = source { return true }
        return false
    }

    package var isStill: Bool {
        if case .photo(_, animated: false) = source { return true }
        return false
    }

    private(set) var loop: FrameLoop?
    package private(set) var playingLoop = false
    package var hasLoop: Bool { loop != nil }

    func withLoop(_ frames: FrameLoop) -> Scene {
        var copy = self
        copy.loop = frames
        return copy.playLoop()
    }

    package func playLoop() -> Scene {
        guard loop != nil else { return self }
        var copy = withMotion(true)
        copy.playingLoop = true
        return copy
    }

    private(set) var photoMotion: PhotoMotion?
    package var motionSummary: String? { photoMotion?.summary }
    package var hasPhotoMotion: Bool { photoMotion != nil }

    init(photo: Data, animated: Bool, style: WallpaperStyle, plan: PhotoMotion? = nil) throws {
        try self.init(artwork: Artwork(data: photo, prompt: "", plan: plan))
        photoMotion = plan
        source = .photo(photo, animated: animated)
        palette = style.palette
    }

    package func withMotion(_ animated: Bool) -> Scene {
        guard case .photo(let data, _) = source else { return self }
        var copy = self
        copy.playingLoop = false
        copy.source = .photo(data, animated: animated)
        return copy
    }
    package var usesArtwork: Bool { artwork != nil }

    init(artwork: Artwork) {
        self.artwork = artwork
        self.background = RGB(2, 4, 9)
        self.layers = []
    }

    init(image: Data, prompt: String) throws {
        try self.init(artwork: Artwork(data: image, prompt: prompt))
        source = .image(image)
    }

    init(_ spec: SceneSpec) throws {
        guard spec.version == 1, (1...SceneSpec.maxLayers).contains(spec.layers.count),
              spec.layers.contains(where: { abs($0.speed) >= 0.05 }) else {
            throw SceneError.invalidScene
        }
        let background = try RGB(spec.background)
        self.background = background
        self.artwork = nil
        self.layers = try spec.layers.map { try Layer($0, background: background) }
    }

    init(json: Data) throws {
        guard json.count <= 16_384, let spec = try? JSONDecoder().decode(SceneSpec.self, from: json) else {
            throw SceneError.invalidScene
        }
        try self.init(spec)
        source = .procedural(json)
    }

    struct Layer: Sendable {
        let kind: SceneSpec.Kind
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let speed: Double
        let density: Double
        let ramp: [Cell]
        let color: RGB

        init(_ spec: SceneSpec.Layer, background: RGB) throws {
            let glyphs = Array(spec.glyphs.utf8)
            guard SceneSpec.position.contains(spec.x), SceneSpec.position.contains(spec.y),
                  SceneSpec.size.contains(spec.width), SceneSpec.size.contains(spec.height),
                  SceneSpec.speed.contains(spec.speed), SceneSpec.density.contains(spec.density),
                  (1...SceneSpec.maxGlyphs).contains(glyphs.count),
                  glyphs.allSatisfy({ (33...126).contains($0) }) else {
                throw SceneError.invalidScene
            }
            let color = try RGB(spec.color)
            self.color = color
            kind = spec.kind
            x = spec.x
            y = spec.y
            width = spec.width
            height = spec.height
            speed = spec.speed
            density = spec.density
            ramp = (0..<48).map { step in
                let amount = Double(step) / 47
                let glyph = glyphs[min(glyphs.count - 1, Int(amount * Double(glyphs.count)))]
                return Cell(glyph: glyph, color: background.blended(toward: color, by: 0.08 + 0.92 * amount))
            }
        }
    }
}
