import Foundation

extension Artwork {
    private static let glyphs = Array("  ..,:;!+ix*oOX0%8#@".utf8)

    func frame(columns: Int, rows: Int, time: Double?, aspect: Double) -> ASCIIFrame {
        // Center-crop in display points, independent of the font's rectangular cells.
        let spanX = Float(min(Double(width), Double(height) * aspect))
        let spanY = Float(min(Double(height), Double(width) / aspect))
        let originX = (Float(width) - spanX) / 2
        let originY = (Float(height) - spanY) / 2
        let t = Float(time ?? 0)
        var cells = [Cell]()
        cells.reserveCapacity(columns * rows)
        for row in 0..<rows {
            let y = (Float(row) + 0.5) / Float(rows)
            let sourceY = originY + y * spanY
            let ripple = sin(83 * y - 2.1 * t) + 0.48 * sin(157 * y - 2.8 * t)
            for column in 0..<columns {
                let x = (Float(column) + 0.5) / Float(columns)
                let sourceX = originX + x * spanX
                if time == nil {
                    cells.append(Self.ink(pixel: sample(x: sourceX, y: sourceY), light: 1))
                    continue
                }
                if let photoMap {
                    let pixel = photoMap.pixel(in: self, x: sourceX, y: sourceY, time: t)
                    cells.append(Self.ink(pixel: pixel, light: 1))
                    continue
                }
                let region = mask(x: sourceX, y: sourceY)
                let breeze = sin(1.2 * t - 6 * x + 3 * y) + 0.37 * sin(1.73 * t - 11 * x - 4 * y)
                let flutter = sin(2.4 * t - 16 * x + 28 * y)
                let leaf = region.y * (0.6 + region.x)
                var dx = leaf * (2.1 * breeze + 0.72 * flutter)
                var dy = leaf * 0.84 * flutter
                if motion.flowers {
                    let bloom = region.z * (0.56 + region.x)
                    dx += bloom * breeze * 3.5
                    dy += bloom * 1.25 * sin(1.4 * t - 6 * x)
                }
                if motion.water {
                    dx += region.w * ripple * 2.4
                    dy += region.w * sin(19 * x + 48 * y - 1.6 * t) * 1.3
                }
                if motion.fire {
                    dx += region.z * sin(8 * t + 23 * y) * 1.5
                    dy += region.z * sin(5 * t + 34 * x + 16 * y) * 2.5
                }

                let pixel = sample(x: sourceX + dx, y: sourceY + dy)
                let light = lighting(x: x, y: y, time: t, region: region, breeze: breeze)
                cells.append(Self.ink(pixel: pixel, light: light))
            }
        }
        if let time, photoMap == nil { motion.addParticles(to: &cells, columns: columns, rows: rows, time: time) }
        return ASCIIFrame(columns: columns, rows: rows, cells: cells)
    }

    private func lighting(x: Float, y: Float, time: Float, region: SIMD4<Float>, breeze: Float) -> Float {
        let drift = sin(7 * x + 4 * y - time * 0.62)
        let mist = (1 - region.x) * (0.49 + 0.51 * sin(17 * y + drift * 2 + time * 0.4))
        var light = 0.96 + drift * 0.054 + mist * 0.12
        if motion.foliage {
            let shaft = max(0, sin(31 * x + 18 * y + breeze * 0.71))
            light += shaft * shaft * (1 - region.x) * 0.19 + region.y * breeze * 0.055
        }
        if motion.fire {
            light += region.z * (0.13 * sin(time * 7 + 16 * x) + 0.08 * sin(11 * time + 35 * y))
        }
        return light
    }

    static func ink(pixel: SIMD4<Float>, light: Float) -> Cell {
        let signal = max(0, pixel.w * light)
        let density = min(1, signal * 0.87 + min(signal, 0.5) * 0.30 + 0.045)
        let glyph = glyphs[Int(density * Float(glyphs.count - 1))]
        // Preserve hue in the midtones. Quantization bounds the number of Core Text batches.
        let gain = light * (1.02 + 0.50 * max(0, 1 - signal))
        let highlight = max(0, pixel.x - max(pixel.y, pixel.z) - 0.59) * 0.55
        func channel(_ value: Float) -> UInt8 {
            UInt8(min(15, max(0, (value * gain * 15).rounded()))) * 17
        }
        return Cell(glyph: glyph, color: RGB(channel(pixel.x), channel(pixel.y + highlight), channel(pixel.z + highlight)))
    }
}
