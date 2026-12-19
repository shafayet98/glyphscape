import Foundation

/// The prompt selects effects. Local color and contrast determine where they act.
struct ArtworkMotion: Sendable {
    let foliage: Bool
    let flowers: Bool
    let water: Bool
    let fire: Bool
    let rain: Bool
    let snow: Bool

    init(prompt: String) {
        let words = Set(prompt.lowercased().split { !$0.isLetter })
        func mentions(_ terms: Set<Substring>) -> Bool { !words.isDisjoint(with: terms) }

        flowers = mentions(["rose", "roses", "flower", "flowers", "floral", "petals", "blossom", "blossoms", "sakura"])
        foliage = flowers || mentions(["forest", "garden", "tree", "trees", "leaves", "jungle", "meadow", "woods", "grass"])
        water = mentions(["water", "ocean", "sea", "lake", "river", "pond", "coast", "beach", "waves", "lagoon"])
        fire = mentions(["fire", "flame", "flames", "campfire", "candle", "candles", "bonfire", "lava", "embers"])
        rain = mentions(["rain", "rainy", "rainfall", "raining", "downpour"])
        snow = mentions(["snow", "snowy", "snowfall", "snowing", "blizzard"])
    }

    // Channels hold estimated foreground depth, foliage, petals/fire, and water.
    func mask(color: SIMD4<Float>, y: Float, edge: Float) -> SIMD4<Float> {
        let red = color.x
        let green = color.y
        let blue = color.z
        let saturation = max(red, green, blue) - min(red, green, blue)
        let depth = min(1, y * y * 0.58 + saturation * 0.66 + min(0.18, edge * 0.3))
        let leaf = foliage ? min(1, max(0, (green - red * 0.78 - blue * 0.32) * 5)) : 0
        let warm = min(1, max(0, (red - green * (flowers ? 1.45 : 0.88) - blue * 0.24) * 2.4))
        let flower = flowers || fire ? warm : 0
        let ripple = water ? min(1, max(0, (y - 0.38) * 5)) * min(1, 0.32 + max(0, blue - red) * 3) : 0
        return SIMD4(depth, leaf, flower, ripple)
    }

    func addParticles(to cells: inout [Cell], columns: Int, rows: Int, time: Double) {
        let area = Double(columns * rows)
        let count = Int(area * (rain || snow ? 0.004 : 0.0018))
        let petals = Array("-,;~+*oO".utf8)
        for index in 0..<count {
            let seed = Texture.grain(index, salt: 982)
            let startX = Texture.grain(index, salt: 177)
            let startY = Texture.grain(index, salt: 58)
            let phase = seed * 32
            let drift = sin(phase + time * (0.37 + seed * 0.51))
            let pulse = 0.5 + 0.5 * sin(time * (0.74 + 1.6 * seed) + phase)
            let x: Double
            let y: Double
            let color: RGB
            let glyph: UInt8
            var wing: UInt8?
            if rain {
                y = startY + time * (0.44 + seed * 0.47)
                x = startX - 0.09 * y
                color = RGB(163, 207, 241)
                glyph = UInt8(ascii: "|")
            } else if snow {
                x = startX + drift * 0.04
                y = startY + time * (0.04 + seed * 0.09)
                color = RGB(214, 236, 255)
                glyph = seed > 0.8 ? UInt8(ascii: "*") : UInt8(ascii: ".")
            } else if flowers && index.isMultiple(of: 4) {
                // Falling petals turn in the breeze and briefly show their thin edges.
                y = startY + time * (0.043 + seed * 0.045)
                x = startX + 0.11 * y + 0.045 * drift
                let turn = 0.5 + 0.5 * sin(phase + time * 3.3)
                color = RGB(255, 58, 108).blended(toward: RGB(255, 167, 183), by: turn)
                glyph = petals[Int(turn * Double(petals.count - 1))]
                if seed > 0.32 && turn > 0.35 { wing = drift > 0 ? UInt8(ascii: ")") : UInt8(ascii: "~") }
            } else {
                if pulse < 0.16 { continue }
                x = startX + drift * 0.025
                y = startY - time * (0.008 + seed * 0.027) * (fire ? 3 : 1) + 0.012 * sin(phase + time)
                color = foliage ? RGB(255, 237, 139) : RGB(207, 228, 255)
                glyph = pulse > 0.91 ? UInt8(ascii: "*") : UInt8(ascii: ".")
            }
            let row = min(rows - 1, Int((y - floor(y)) * Double(rows)))
            let column = min(columns - 1, Int((x - floor(x)) * Double(columns)))
            let offset = row * columns + column
            let brightness = 0.37 + 0.63 * pulse
            let tint = cells[offset].color.blended(toward: fire ? RGB(255, 147, 55) : color, by: brightness)
            cells[offset] = Cell(glyph: glyph, color: tint)
            if let wing, column + 1 < columns {
                cells[offset + 1] = Cell(glyph: wing, color: tint)
            }
        }
    }
}
