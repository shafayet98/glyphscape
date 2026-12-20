import Foundation

package struct GalleryEntry: Sendable {
    package let prompt: String
    package let style: WallpaperStyle
    package let scene: Scene
    package let id: String

    package init(prompt: String, style: WallpaperStyle, scene: Scene, id: UUID = UUID()) {
        self.prompt = prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.style = style
        self.scene = scene
        self.id = scene.pick?.rawValue ?? id.uuidString
    }
}

/// Only an explicit Save writes the validated source and its motion prompt.
/// Each file stands alone so reading a page never decodes the entire collection.
package actor Gallery {
    package struct Page: Sendable {
        package let entries: [GalleryEntry]
        package let hasNext: Bool
    }

    private struct Record: Codable {
        let prompt: String
        let style: WallpaperStyle
        let source: Scene.Source
        let motion: PhotoMotion?
        let sheet: Data?
        let playingLoop: Bool?
    }

    private let folder: URL
    private let pageSize = 6

    package init(folder: URL = URL.applicationSupportDirectory.appending(path: "Glyphscape/Gallery")) {
        self.folder = folder
    }

    package func save(_ entry: GalleryEntry) throws {
        guard let source = entry.scene.source, let id = UUID(uuidString: entry.id) else {
            throw SceneError.invalidScene
        }
        let record = Record(prompt: entry.prompt, style: entry.style, source: source,
                            motion: entry.scene.photoMotion, sheet: entry.scene.loop?.sheet,
                            playingLoop: entry.scene.playingLoop)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(record)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: id.uuidString + ".plist"), options: .atomic)
    }

    package func featured(style: WallpaperStyle) throws -> Page {
        let entries = try GalleryPick.allCases.map { pick in
            try Task.checkCancellation()
            return try GalleryEntry(prompt: pick.rawValue, style: style, scene: pick.scene(style: style))
        }
        return Page(entries: entries, hasNext: false)
    }

    package func saved(page: Int) throws -> Page {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path) else { return Page(entries: [], hasNext: false) }
        let urls = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [
            .contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey
        ])
        let files = urls.compactMap { url -> (URL, UUID, Date)? in
            guard url.pathExtension == "plist", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let info = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink == false,
                  let size = info.fileSize, size <= 13 * 1024 * 1024 else { return nil }
            return (url, id, info.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 == $1.2 ? $0.0.path < $1.0.path : $0.2 > $1.2 }
        let start = min(max(0, page), files.count) * pageSize
        var entries = [GalleryEntry]()
        for (url, id, _) in files.dropFirst(start).prefix(pageSize) {
            try Task.checkCancellation()
            guard let entry = try? restore(url, id: id) else { continue }
            entries.append(entry)
        }
        return Page(entries: entries, hasNext: files.count > start + pageSize)
    }

    private func restore(_ url: URL, id: UUID) throws -> GalleryEntry {
        let record = try PropertyListDecoder().decode(Record.self, from: Data(contentsOf: url))
        // Older versions accepted up to 512 ASCII characters.
        guard !record.prompt.isEmpty,
              record.prompt.count <= PromptController.maxCharacters || record.prompt.utf8.count <= 512 else {
            throw SceneError.invalidScene
        }
        let scene: Scene
        switch record.source {
        case .photo(let data, let animated):
            let photo = try Scene(photo: data, animated: animated, style: record.style, plan: record.motion)
            if let sheet = record.sheet {
                let cached = try photo.withLoop(FrameLoop(sheet: sheet))
                scene = record.playingLoop == true ? cached : cached.withMotion(animated)
            } else {
                scene = photo
            }
        case .image(let data): scene = try Scene(image: data, prompt: record.prompt)
        case .procedural(let data): scene = try Scene(json: data)
        }
        return GalleryEntry(prompt: record.prompt, style: record.style, scene: scene, id: id)
    }
}
