import Foundation

package struct OpenAIImageGenerator: SceneGenerating {
    static let defaultModel = "gpt-image-2.6-flare"
    private static let responseLimit = 8 * 1024 * 1024
    let apiKey: String
    let model: String

    package func generate(_ prompt: String, style: WallpaperStyle = .original) async throws -> Scene {
        let data = try await OpenAIRequest.send(request(for: prompt, style: style), limit: Self.responseLimit)
        return try Self.decodeResponse(data, prompt: prompt)
    }

    func request(for prompt: String, style: WallpaperStyle = .original) throws -> URLRequest {
        let endpoint = URL(string: "https://api.openai.com/v1/images/generations")!
        let description = """
        Create a wide, full-bleed 16:10 wallpaper illustration. Subject: \(prompt)
        Compose for legibility at thumbnail size. Give the subject a bold, recognizable silhouette,
        with a few large foreground details inside the central crop and depth into the distance.
        Use luminous highlights, rich color separation, atmospheric perspective and deep shadows.
        Keep important shapes distinct. Accentuate the requested style and palette.
        Produce the original artwork only. Exclude text, borders, logos, glyphs, grids and UI.
        """
        let body: [String: Any] = [
            "model": model,
            "prompt": description + style.instructions,
            "n": 1,
            "size": "1536x960",
            "quality": "medium",
            "output_format": "jpeg",
            "output_compression": 92
        ]
        return try OpenAIRequest.post(to: endpoint, key: apiKey, body: body, timeout: 180)
    }

    package func generateLoop(_ entry: GalleryEntry, focus: String) async throws -> Scene {
        let request = try loopRequest(entry, focus: focus)
        try Task.checkCancellation()
        let result = try await OpenAIRequest.send(request, limit: Self.responseLimit)
        try Task.checkCancellation()
        return try entry.scene.withLoop(FrameLoop(sheet: Self.imageData(result)))
    }

    func loopRequest(_ entry: GalleryEntry, focus: String) throws -> URLRequest {
        guard case .photo(let photo, _) = entry.scene.source,
              focus.count <= PromptController.maxCharacters else { throw SceneError.invalidScene }
        let grid = try FrameLoop.template(photo: photo)
        let body: [String: Any] = [
            "model": model, "images": [["image_url": try Self.imageURL(grid)]],
            "prompt": """
            Edit this 4 by 4 contact sheet into 16 consecutive keyframes of a single five-second
            cyclic animation. Keep the EXACT existing layout of four equal columns and four equal
            rows. Each frame is 512 by 288, full bleed. Read left to right, then top to bottom.
            Determine the principal moving subject and animate its natural action with clearly
            different, progressive poses, matching the original style, identity, mood and lighting.
            Preserve a locked camera, fixed horizon and consistent background. Frame one is the
            source pose. Each subsequent tile advances by 1/16 of a cycle. The final tile is one
            step BEFORE the initial pose so the next step returns to frame one. Keep the subject
            in view throughout. No captions, labels, borders, gutters, ASCII or panel lines.
            Motion preference: \(focus.isEmpty ? "Infer from the scene." : focus)
            """,
            "size": "2048x1152", "quality": "medium", "n": 1,
            "output_format": "jpeg", "output_compression": 94
        ]
        return try OpenAIRequest.post(to: URL(string: "https://api.openai.com/v1/images/edits")!,
                                      key: apiKey, body: body, timeout: 240)
    }

    package func edit(_ entry: GalleryEntry, prompt: String, style: WallpaperStyle) async throws -> GalleryEntry {
        let request = try editRequest(entry, prompt: prompt)
        let data = try await OpenAIRequest.send(request, limit: Self.responseLimit)
        return try Self.editedPhoto(data, prompt: prompt, style: style)
    }

    static func imageURL(_ image: Data) throws -> String {
        let format: String
        if image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { format = "png" }
        else if image.starts(with: [255, 216, 255]) { format = "jpeg" }
        else { throw ArtworkError.unavailable }
        return "data:image/\(format);base64," + image.base64EncodedString()
    }

    func editRequest(_ entry: GalleryEntry, prompt: String) throws -> URLRequest {
        guard case .photo(let image, _) = entry.scene.source,
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              prompt.count <= PromptController.maxCharacters else { throw SceneError.invalidScene }
        let endpoint = URL(string: "https://api.openai.com/v1/images/edits")!
        let body: [String: Any] = [
            "model": model,
            "images": [["image_url": try Self.imageURL(image)]],
            "prompt": """
            Edit the supplied photo. Preserve the composition and all details unrelated to the change.
            Return the edited picture without ASCII effects. Requested change: \(prompt)
            """,
            "size": "auto", "quality": "medium", "n": 1, "output_format": "jpeg"
        ]
        return try OpenAIRequest.post(to: endpoint, key: apiKey, body: body, timeout: 180)
    }

    static func editedPhoto(_ data: Data, prompt: String, style: WallpaperStyle) throws -> GalleryEntry {
        let scene = try Scene(photo: imageData(data), animated: false, style: style)
        return GalleryEntry(prompt: prompt, style: style, scene: scene)
    }

    private struct Response: Decodable {
        struct Image: Decodable {
            let b64_json: Data
        }
        let data: [Image]
    }

    static func decodeResponse(_ data: Data, prompt: String) throws -> Scene {
        try Scene(image: imageData(data), prompt: prompt)
    }

    private static func imageData(_ data: Data) throws -> Data {
        guard data.count <= responseLimit,
              let response = try? JSONDecoder().decode(Response.self, from: data),
              response.data.count == 1, let image = response.data.first else {
            throw ArtworkError.unavailable
        }
        return image.b64_json
    }
}
