import Foundation
import ImageIO

extension Gallery {
    /// Decode away from the main actor. Retain only an oriented, bounded PNG
    /// so saved wallpapers do not depend on the original file or its metadata.
    package func importPhoto(at url: URL, style: WallpaperStyle) throws -> GalleryEntry {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, info.isRegularFile == true, let size = info.fileSize,
              size <= 64 * 1024 * 1024,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              ["public.jpeg", "public.png", "public.heic"].contains(type),
              CGImageSourceGetCount(source) == 1,
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              (32...16384).contains(width), (32...16384).contains(height),
              width * height <= 64_000_000 else { throw ArtworkError.unavailable }
        try Task.checkCancellation()
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720
        ]
        let data = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let writer = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { throw ArtworkError.unavailable }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw ArtworkError.unavailable }
        try Task.checkCancellation()
        let scene = try Scene(photo: data as Data, animated: false, style: style)
        let title = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return GalleryEntry(prompt: title.isEmpty ? "Photo" : title, style: style, scene: scene)
    }
}
