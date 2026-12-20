import Foundation

@MainActor
package final class PromptController {
    package enum Update {
        case rendering
        case ready(Scene)
        case message(String)
    }

    nonisolated package static let maxCharacters = 500
    private let generator: any SceneGenerating
    private var lastPrompt: String?
    private var lastStyle: WallpaperStyle = .original
    private var generation: Task<Void, Never>?

    package init(generator: any SceneGenerating) {
        self.generator = generator
    }

    package func select(_ entry: GalleryEntry) {
        generation?.cancel()
        generation = nil
        lastPrompt = entry.scene.isImported ? nil : entry.prompt
        lastStyle = entry.style
    }

    @discardableResult
    package func submit(_ input: String, style: WallpaperStyle = .original,
                        sessionGenerator: ((String) -> (any SceneGenerating)?)? = nil,
                        onUpdate: @escaping (Update) -> Void) -> Task<Void, Never>? {
        let prompt = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !prompt.isEmpty else {
            onUpdate(.message("Describe a scene first"))
            return nil
        }
        guard input.count <= Self.maxCharacters else {
            onUpdate(.message("Use \(Self.maxCharacters) characters or fewer"))
            return nil
        }
        guard prompt != lastPrompt || style != lastStyle else { return nil }
        let selected: any SceneGenerating
        if let sessionGenerator, GalleryPick.matching(prompt, offline: false) == nil {
            guard let custom = sessionGenerator(prompt) else { return nil }
            selected = custom
        } else {
            selected = generator
        }
        lastPrompt = prompt
        lastStyle = style
        generation?.cancel()
        onUpdate(.rendering)
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let scene = try await selected.generate(prompt, style: style)
                try Task.checkCancellation()
                onUpdate(.ready(scene))
            } catch {
                guard !Task.isCancelled else { return }
                self?.lastPrompt = nil
                let message = (error as? LocalizedError)?.errorDescription ?? "Scene request failed. Check the connection."
                onUpdate(.message(message))
            }
        }
        generation = task
        return task
    }
}
