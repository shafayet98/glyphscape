import Foundation

package struct Cell: Equatable, Sendable {
    package let glyph: UInt8
    package let color: RGB
}

package struct ASCIIFrame: Equatable {
    package let columns: Int
    package let rows: Int
    package let cells: [Cell]
}

package enum Renderer {
    package static let maxColumns = 300
    package static let maxRows = 144
    package static let maxArtColumns = 400
    package static let maxArtRows = 180

    package static func frame(scene: Scene, columns: Int, rows: Int, elapsed: TimeInterval, displayAspect: Double? = nil) -> ASCIIFrame {
        let columns = min(max(columns, 1), scene.usesArtwork ? maxArtColumns : maxColumns)
        let rows = min(max(rows, 1), scene.usesArtwork ? maxArtRows : maxRows)
        let time = elapsed.isFinite ? elapsed.truncatingRemainder(dividingBy: 86_400) : 0
        var frame: ASCIIFrame
        if let artwork = scene.artwork {
            let aspect = displayAspect ?? Double(columns) / (Double(rows) * 1.67)
            let crop = min(8, max(0.125, aspect))
            if scene.playingLoop, let loop = scene.loop {
                frame = loop.frame(columns: columns, rows: rows, time: time, aspect: crop)
            } else {
                frame = artwork.frame(columns: columns, rows: rows, time: scene.isStill ? nil : time, aspect: crop)
            }
        } else {
            frame = proceduralFrame(scene: scene, columns: columns, rows: rows, time: time)
        }
        guard !scene.palette.isEmpty else { return frame }
        let cells = frame.cells.map { cell in
            let rgb = cell.color
            let peak = Int(max(rgb.red, rgb.green, rgb.blue))
            let level = (peak * 3 + Int(rgb.green)) / 4
            return Cell(glyph: cell.glyph, color: scene.palette[level])
        }
        return ASCIIFrame(columns: columns, rows: rows, cells: cells)
    }

    private static func proceduralFrame(scene: Scene, columns: Int, rows: Int, time: Double) -> ASCIIFrame {
        var cells = Array(repeating: Cell(glyph: 32, color: scene.background), count: columns * rows)

        for (index, layer) in scene.layers.enumerated() {
            let phase = time * layer.speed
            if layer.kind == .surf {
                let surf = Shoreline(layer: layer, background: scene.background, time: phase)
                surf.draw(columns: columns, rows: rows, into: &cells)
                continue
            }
            if layer.kind == .particles {
                drawParticles(layer, seed: index, phase: phase, columns: columns, rows: rows, into: &cells)
                continue
            }

            let left = max(0, Int(floor((layer.x - layer.width / 2) * Double(columns))))
            let right = min(columns, Int(ceil((layer.x + layer.width / 2) * Double(columns))))
            let top = max(0, Int(floor((layer.y - layer.height / 2) * Double(rows))))
            let bottom = min(rows, Int(ceil((layer.y + layer.height / 2) * Double(rows))))
            let flicker = 0.5 * sin(phase * 3.7) + 0.3 * sin(phase * 6.3) + 0.2 * sin(phase * 11)

            for row in top..<bottom {
                let y = ((Double(row) + 0.5) / Double(rows) - layer.y) * 2 / layer.height
                for column in left..<right {
                    let x = ((Double(column) + 0.5) / Double(columns) - layer.x) * 2 / layer.width
                    guard abs(x) <= 1, abs(y) <= 1 else { continue }
                    let grain = Texture.grain(row * columns + column, salt: index)
                    let intensity = sample(layer.kind, x: x, y: y, phase: phase, flicker: flicker, density: layer.density, grain: grain)
                    if intensity >= 0.055 {
                        cells[row * columns + column] = ink(layer, intensity: intensity)
                    }
                }
            }
        }
        return ASCIIFrame(columns: columns, rows: rows, cells: cells)
    }

    private static func sample(
        _ kind: SceneSpec.Kind, x: Double, y: Double, phase: Double, flicker: Double, density: Double, grain: Double
    ) -> Double {
        switch kind {
        case .glow:
            let radius = x * x + y * y
            let haze = Texture.noise(4 * x, 4 * y + phase * 0.4)
            let falloff = max(0, 1 - radius) / (1 + 4 * radius)
            let light = falloff * (0.73 + 0.24 * haze + 0.08 * flicker)
            return grain < density ? light * (0.65 + 0.35 * grain) : 0
        case .disc:
            let radius = x * x + y * y
            guard radius < 1 else { return 0 }
            let detail = Texture.noise(x * 4, y * 4) + 0.5 * grain
            return 0.92 - 0.23 * radius - 0.14 * y + 0.03 * flicker - 0.22 * density * detail
        case .bar:
            let cap = y + 0.86 - 0.08 * x * x
            guard cap > 0, y < 1 - 0.07 * x * x else { return 0 }
            let rim = Texture.smooth(1 - abs(cap - 0.13 * (1 - x * x)) * 13)
            let side = max(0, 1 - abs(x + 0.23))
            let light = (0.37 + 0.41 * side) * (1 - cap * 0.41)
            let streak = Texture.noise(x * 8, y * 1.6)
            return light + 0.34 * rim + density * (0.12 * streak + 0.08 * grain) + 0.04 * flicker
        case .flame:
            let height = (y + 1) / 2
            let progress = height - (1 - height) * (0.08 - flicker * 0.08)
            guard progress > 0, progress < 1 else { return 0 }
            let eddy = Texture.noise(x * 1.7, 2.6 * y + phase * 2.2) - 0.5
            let width = 4 * progress * (1 - progress) * (0.30 + 0.84 * progress + 0.16 * eddy)
            let sway = sin(phase * 2.7 + 5 * progress)
            let bend = (1 - progress) * (0.34 * flicker + 0.22 * sway + 0.16 * eddy)
            let radius = abs(x - bend) / width
            guard radius < 1 else { return 0 }
            return 0.32 + 0.50 * (1 - radius * radius) + 0.19 * progress + density * (0.26 * eddy + 0.12 * (grain - 0.5))
        case .waves:
            let ripple = sin(x * 5 + phase * 0.9) + 0.42 * sin(x * 12 - phase * 0.5)
            let depth = (y + 1) / 2
            guard depth > 0.035 + 0.022 * ripple else { return 0 }
            let current = Texture.noise(6 * x + phase * 0.28, depth * 14 - phase * 0.6)
            let chop = Texture.noise(25 * x, 68 * depth - phase * 2.2)
            let bands = sin((34 + 48 * density) * sqrt(depth) - phase * 2.2 + ripple + current * 5)
            let crest = max(0, bands)
            return 0.08 + 0.23 * current + 0.16 * chop + 0.18 * grain * depth + crest * crest * (0.2 + 0.46 * chop)
        case .ridge:
            let profile = 0.27 * sin(x * (6 + density * 6) + phase * 0.1)
                + 0.17 * cos(x * 19 - 0.5) + 0.07 * sin(x * 31 + 1)
            let altitude = profile - 0.28 + Texture.noise(41 * x, 0) * 0.18 + grain * 0.04
            guard y > altitude else { return 0 }
            let slope = Texture.noise(35 * x + 3 * y, y * 2)
            return 0.12 + (1 - y) * 0.15 + slope * 0.21 + grain * 0.10 + 0.26 * Texture.smooth(1 - (y - altitude) * 4)
        case .particles, .surf:
            return 0
        }
    }

    private static func drawParticles(
        _ layer: Scene.Layer, seed: Int, phase: Double, columns: Int, rows: Int, into cells: inout [Cell]
    ) {
        let count = max(1, Int(400 * layer.density * min(1, sqrt(layer.width * layer.height))))
        for index in 0..<count {
            let horizontal = Texture.grain(index, salt: seed + 11)
            let vertical = Texture.grain(index, salt: seed + 23)
            let movement = Texture.grain(index, salt: seed + 31)
            let x = layer.x + (horizontal - 0.5 + 0.075 * sin(phase + movement * 15)) * layer.width
            let drift = vertical - phase * (0.022 + movement * 0.045)
            let height = drift - floor(drift)
            let y = layer.y + (height - 0.5) * layer.height
            guard (0..<1).contains(x), (0..<1).contains(y) else { continue }
            let row = min(rows - 1, Int(y * Double(rows)))
            let column = min(columns - 1, Int(x * Double(columns)))
            let pulse = sin(phase * 1.4 + movement * 20)
            cells[row * columns + column] = ink(layer, intensity: 0.47 + 0.53 * pulse * pulse)
        }
    }

    private static func ink(_ layer: Scene.Layer, intensity: Double) -> Cell {
        layer.ramp[Int(min(intensity, 1) * Double(layer.ramp.count - 1))]
    }
}

enum Texture {
    static func grain(_ index: Int, salt: Int) -> Double {
        var value = UInt32(truncatingIfNeeded: index &+ salt &* 65_537)
        value ^= value >> 16
        value &*= 0x7feb352d
        value ^= value >> 15
        value &*= 0x846ca68b
        value ^= value >> 16
        return Double(value) / 4_294_967_296
    }

    // Interpolate the same four lattice values as the surface moves between cells.
    static func noise(_ x: Double, _ y: Double) -> Double {
        let left = Int(floor(x))
        let top = Int(floor(y))
        let u = smooth(x - Double(left))
        let v = smooth(y - Double(top))
        let a = grain(left, salt: top)
        let b = grain(left + 1, salt: top)
        let c = grain(left, salt: top + 1)
        let d = grain(left + 1, salt: top + 1)
        return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v
    }

    static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}
