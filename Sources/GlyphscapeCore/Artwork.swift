import CoreGraphics
import Foundation
import ImageIO

enum ArtworkError: LocalizedError {
    case unavailable

    var errorDescription: String? { "Couldn’t read the wallpaper artwork" }
}

/// A bounded, immutable raster. ImageIO and the source bytes leave the render path here.
struct Artwork: Sendable {
    let width: Int
    let height: Int
    let motion: ArtworkMotion
    let photoMap: PhotoMotionMap?
    private let pixels: [SIMD4<Float>]
    private let masks: [SIMD4<Float>]

    init(data: Data, prompt: String, plan: PhotoMotion? = nil) throws {
        let image = try Self.thumbnail(data)
        let width = image.width
        let height = image.height
        self.width = width
        self.height = height
        photoMap = try plan.map { try PhotoMotionMap(plan: $0, width: width, height: height) }
        self.motion = ArtworkMotion(prompt: prompt)

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw ArtworkError.unavailable
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var samples = [SIMD4<Float>]()
        samples.reserveCapacity(width * height)
        var histogram = Array(repeating: 0, count: 256)
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            let red = Float(bytes[offset])
            let green = Float(bytes[offset + 1])
            let blue = Float(bytes[offset + 2])
            // Pure reds and blues need more glyph coverage than luminance alone gives them.
            let peak = max(red, green, blue)
            let value = 0.24 * red + 0.40 * green + 0.11 * blue + 0.25 * peak
            histogram[Int(value)] += 1
            samples.append(SIMD4(red, green, blue, value) / 255)
        }

        // Set exposure from a high percentile so a single glint cannot darken the scene.
        var highlights = 0
        var white: Float = 1
        for level in histogram.indices.reversed() {
            highlights += histogram[level]
            if highlights > samples.count / 50 {
                white = max(0.42, Float(level) / 255)
                break
            }
        }

        var detail = samples
        var masks = Array(repeating: SIMD4<Float>.zero, count: samples.count)
        for row in 0..<height {
            let above = max(0, row - 3) * width
            let below = min(height - 1, row + 3) * width
            let y = Float(row) / Float(height)
            for column in 0..<width {
                let index = row * width + column
                let pixel = samples[index]
                let left = samples[row * width + max(0, column - 2)]
                let right = samples[row * width + min(width - 1, column + 2)]
                let nearby = (left + right + samples[above + column] + samples[below + column]) * 0.25
                let contrast = pixel.w - nearby.w
                let edge = abs(right.w - left.w) + abs(samples[above + column].w - samples[below + column].w)
                var sharpened = pixel + (pixel - nearby) * 0.42
                sharpened.w = (pixel.w + contrast * 0.48 + min(0.1, edge * 0.16)) / white
                detail[index] = sharpened
                masks[index] = motion.mask(color: nearby, y: y, edge: edge)
            }
        }
        self.pixels = detail
        // Carry nearby edges with their subject. A hard color cutoff would split
        // individual petals and leave a stationary outline behind when they sway.
        self.masks = Self.soften(masks, width: width, height: height)
    }

    private static func soften(_ masks: [SIMD4<Float>], width: Int, height: Int) -> [SIMD4<Float>] {
        func blur(_ input: [SIMD4<Float>], lines: Int, length: Int, stride: Int, spacing: Int) -> [SIMD4<Float>] {
            let radius = 5
            var output = input
            for line in 0..<lines {
                let start = line * spacing
                var sum = SIMD4<Float>.zero
                for step in -radius..<(length + radius) {
                    let incoming = min(length - 1, max(0, step))
                    sum += input[start + incoming * stride]
                    if step >= radius {
                        let index = step - radius
                        output[start + index * stride] = sum / Float(2 * radius + 1)
                        sum -= input[start + max(0, index - radius) * stride]
                    }
                }
            }
            return output
        }
        let horizontal = blur(masks, lines: height, length: width, stride: 1, spacing: width)
        return blur(horizontal, lines: width, length: height, stride: width, spacing: 1)
    }

    static func thumbnail(_ data: Data) throws -> CGImage {
        guard data.count <= 6 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == "public.jpeg" || type == "public.png",
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (32...4096).contains(width), (32...4096).contains(height),
              width * height <= 8_294_400 else { throw ArtworkError.unavailable }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width >= 2, image.height >= 2 else { throw ArtworkError.unavailable }
        return image
    }

    func mask(x: Float, y: Float) -> SIMD4<Float> {
        masks[Int(y) * width + Int(x)]
    }

    /// Interpolate sub-cell motion before choosing the discrete glyph and ink color.
    func sample(x: Float, y: Float) -> SIMD4<Float> {
        let x = min(Float(width - 1), max(0, x))
        let y = min(Float(height - 1), max(0, y))
        let column = min(width - 2, Int(x))
        let row = min(height - 2, Int(y))
        let u = x - Float(column)
        let v = y - Float(row)
        let top = row * width + column
        let bottom = top + width
        let a = pixels[top] + (pixels[top + 1] - pixels[top]) * u
        let b = pixels[bottom] + (pixels[bottom + 1] - pixels[bottom]) * u
        return a + (b - a) * v
    }
}
