import Foundation

struct Shoreline {
    private let layer: Scene.Layer
    private let time: Double
    private let water: [Cell]
    private let beach: [Cell]

    init(layer: Scene.Layer, background: RGB, time: Double) {
        self.layer = layer
        self.time = time
        let deep = RGB(9, 31, 58).blended(toward: layer.color, by: 0.14)
        let spray = RGB(241, 255, 255)
        water = layer.ramp.enumerated().map { index, cell in
            let light = Double(index) / Double(layer.ramp.count - 1)
            let tint = background.blended(toward: deep, by: Texture.smooth(light / 0.28))
                .blended(toward: layer.color, by: Texture.smooth((light - 0.21) / 0.35))
                .blended(toward: spray, by: Texture.smooth((light - 0.48) / 0.38))
            return Cell(glyph: cell.glyph, color: tint)
        }
        let sand = Array("..,:;+*o%".utf8)
        beach = (0..<48).map { index in
            let light = Double(index) / 47
            let tint = background.blended(toward: RGB(216, 143, 81), by: Texture.smooth(light * 1.55))
                .blended(toward: RGB(255, 228, 161), by: Texture.smooth((light - 0.50) * 2))
            return Cell(glyph: sand[Int(light * 8)], color: tint)
        }
    }

    func draw(columns: Int, rows: Int, into cells: inout [Cell]) {
        // Measure distances in screen heights, accounting for the taller ASCII cells.
        let aspect = Double(columns) * layer.width / (Double(rows) * layer.height * 1.67)
        for row in 0..<rows {
            let y = ((Double(row) + 0.5) / Double(rows) - layer.y) / layer.height
            guard abs(y) <= 0.5 else { continue }
            for column in 0..<columns {
                let x = ((Double(column) + 0.5) / Double(columns) - layer.x) / layer.width
                guard abs(x) <= 0.5 else { continue }
                let index = row * columns + column
                let along = 0.8 * x * aspect - 0.6 * y
                let across = 0.6 * x * aspect + 0.8 * y
                let grain = Texture.grain(index, salt: 73)
                let light = sample(along: along, across: across, grain: grain)
                let palette = light < 0 ? beach : water
                let step = Int(min(1, abs(light)) * Double(palette.count - 1))
                if step > 1 { cells[index] = palette[step] }
            }
        }
    }

    // Positive values select water and foam, negative values select the sand palette.
    private func sample(along s: Double, across d: Double, grain: Double) -> Double {
        let cycle = 0.76 * time - 1.7 * s
        let tide = sin(cycle)
        let surge = 0.11 * tide + 0.045 * sin(1.9 * cycle + 5 * s)
        let bend = 0.046 * sin(7 * s + 0.46 * time) + 0.025 * sin(16 * s - 0.67 * time)
        let shore = d - bend
        let depth = surge + 0.07 - shore

        if depth < -0.125 {
            return -sand(shore: d, along: s, grain: grain)
        }
        let surface = ripples(along: s, across: d, depth: depth, grain: grain)
        if depth > 0.28 {
            return surface
        }

        // Carry patches of broken foam with the advancing lip. Smaller eddies drift
        // through that field, opening holes as the run-up spreads and drains away.
        let swirl = Texture.noise(12 * s + 0.28 * time, 19 * depth - time * 0.58) - 0.5
        let u = s + swirl * 0.031
        let v = depth + swirl * 0.028
        let lace = Texture.noise(u * 31 - time * 0.48, v * 37 + time * 0.42)
        let fine = Texture.noise(u * 64 + time * 0.48, v * 81 - time * 0.63)
        let edge = v + (lace - 0.5) * 0.046 + (fine - 0.5) * 0.021
        let incoming = 0.5 + 0.5 * cos(cycle)
        if edge < -0.008 {
            // Isolated bubbles wash a little past the lip and linger during retreat.
            let reach = 0.065 + 0.035 * (1 - incoming)
            let wet = Texture.smooth(1 + edge / reach)
            let bubble = Texture.noise(41 * s, d * 53 - time * 0.52)
            let trace = wet * (grain * 0.62 + 0.65 * bubble)
            if trace > 0.52 { return 0.32 + (trace - 0.52) * 0.95 }
            return -sand(shore: d, along: s, grain: grain) * (1 - wet * 0.6)
        }
        let width = 0.081 + 0.075 * incoming + 0.065 * layer.density
        let breaker = Texture.smooth(1 - max(0, edge) / width)
        let rim = Texture.smooth(1 - abs(edge - 0.009) / 0.027)
        let bubbles = 0.55 * lace + 0.30 * fine + 0.15 * grain
        let foam = (0.36 + 0.24 * incoming) * breaker + 0.12 * rim + (bubbles - 0.49) * 1.95 + swirl * 0.51
        let froth = max(surface, 0.15 + foam) * Texture.smooth((edge + 0.016) / 0.021)
        return surface + (froth - surface) * Texture.smooth((0.28 - depth) / 0.14)
    }

    private func sand(shore: Double, along s: Double, grain: Double) -> Double {
        let fleck = Texture.noise(s * 16, shore * 20)
        let fade = Texture.smooth((0.73 - shore) * 1.9)
        let glint = max(0, (grain - 0.971) * 34)
        let shimmer = 0.65 + 0.35 * sin(time * 1.8 + s * 41 + shore * 21)
        return fade * (0.11 + grain * 0.26 + 0.15 * fleck + glint * shimmer)
    }

    private func ripples(along s: Double, across d: Double, depth: Double, grain: Double) -> Double {
        let undulation = Texture.noise(s * 6, -d * 6 + time * 0.40)
        let bands = -d + undulation * 0.056
        let chop = Texture.noise(s * 13 + time * 0.27, bands * 51 + time * 2.1)
        let crest = max(0, sin(66 * bands + time * 3.2 + 4 * chop + grain * 0.82))
        let sparkle = max(0, chop + 0.18 * grain - 0.65)
        let fade = Texture.smooth((0.88 - depth) * 1.4)
        return fade * (0.045 + 0.15 * chop + crest * crest * (0.10 + 0.96 * sparkle) + 0.35 * sparkle)
    }
}
