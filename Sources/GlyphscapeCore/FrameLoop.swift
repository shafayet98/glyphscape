import CoreGraphics
import Foundation
import ImageIO

/// A single exposure and a single decoded raster for all 16 poses.
struct FrameLoop: Sendable {
    static let width = 2048
    static let height = 1152
    static let duration = 5.0
    let sheet: Data
    private let pixels: Data

    private static func context() throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ArtworkError.unavailable }
        return context
    }

    /// Give the model an exact layout to edit instead of relying on text for grid geometry.
    static func template(photo: Data) throws -> Data {
        let image = try Artwork.thumbnail(photo)
        let context = try context()
        let w = CGFloat(width / 4), h = CGFloat(height / 4)
        let scale = max(w / CGFloat(image.width), h / CGFloat(image.height))
        let dw = CGFloat(image.width) * scale, dh = CGFloat(image.height) * scale
        context.interpolationQuality = .high
        for index in 0..<16 {
            let x = CGFloat(index % 4) * w, y = CGFloat(index / 4) * h
            context.saveGState()
            context.clip(to: CGRect(x: x, y: y, width: w, height: h))
            context.draw(image, in: CGRect(x: x + (w - dw) / 2, y: y + (h - dh) / 2, width: dw, height: dh))
            context.restoreGState()
        }
        let data = NSMutableData()
        guard let grid = context.makeImage(),
              let writer = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
        else { throw ArtworkError.unavailable }
        CGImageDestinationAddImage(writer, grid, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw ArtworkError.unavailable }
        return data as Data
    }

    init(sheet: Data) throws {
        guard sheet.count <= 6 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(sheet as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              info[kCGImagePropertyPixelWidth] as? Int == Self.width,
              info[kCGImagePropertyPixelHeight] as? Int == Self.height,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw LoopError.layout }
        let context = try Self.context()
        context.draw(image, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
        guard let bytes = context.data else { throw ArtworkError.unavailable }
        // Compare corresponding interior samples. Ignore small JPEG differences
        // and tile edges so a copied template does not pass as animation.
        let rgb = bytes.assumingMemoryBound(to: UInt8.self)
        var changed = 0
        for index in 1..<16 {
            let offset = ((index / 4) * 288 * Self.width + (index % 4) * 512) * 4
            for y in stride(from: 12, to: 276, by: 8) {
                for x in stride(from: 12, to: 500, by: 8) {
                    let p = (y * Self.width + x) * 4
                    for channel in 0..<3 where abs(Int(rgb[p + channel]) - Int(rgb[offset + p + channel])) > 24 {
                        changed += 1
                        break
                    }
                }
            }
        }
        guard changed >= 60 else { throw LoopError.staticSheet }
        self.sheet = sheet
        pixels = Data(bytes: bytes, count: Self.width * Self.height * 4)
    }

    func frame(columns: Int, rows: Int, time: Double, aspect: Double) -> ASCIIFrame {
        let phase = (time / Self.duration - floor(time / Self.duration)) * 16
        let index = Int(phase) % 16
        let mix = Float(phase - floor(phase))
        let w = Self.width / 4, h = Self.height / 4
        // Keep a small inset so faint tile seams never enter the display.
        let spanX = min(Double(w - 12), Double(h - 8) * aspect)
        let spanY = spanX / aspect
        func origin(_ i: Int) -> Int { (i / 4) * h * Self.width + (i % 4) * w }
        let a = origin(index), b = origin((index + 1) % 16)
        return pixels.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: SIMD4<UInt8>.self)
            var cells = [Cell]()
            cells.reserveCapacity(columns * rows)
            for row in 0..<rows {
                let y = Int(Double(h / 2) + ((Double(row) + 0.5) / Double(rows) - 0.5) * spanY)
                for col in 0..<columns {
                    let x = Int(Double(w / 2) + ((Double(col) + 0.5) / Double(columns) - 0.5) * spanX)
                    let offset = y * Self.width + x
                    let start = SIMD4<Float>(bytes[a + offset])
                    let end = SIMD4<Float>(bytes[b + offset])
                    var pixel = (start + (end - start) * mix) / 255
                    let peak = max(pixel.x, pixel.y, pixel.z)
                    pixel.w = 0.24 * pixel.x + 0.40 * pixel.y + 0.11 * pixel.z + 0.25 * peak
                    cells.append(Artwork.ink(pixel: pixel, light: 1))
                }
            }
            return ASCIIFrame(columns: columns, rows: rows, cells: cells)
        }
    }
}

enum LoopError: LocalizedError {
    case layout, staticSheet
    var errorDescription: String? {
        switch self {
        case .layout: "Expected a 2048 × 1152 JPEG frame sheet"
        case .staticSheet: "Frames look identical. Try a more specific movement."
        }
    }
}
