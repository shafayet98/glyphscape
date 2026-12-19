import Foundation

struct OpenAIImageGenerator: SceneGenerating {
    static let defaultModel = "gpt-image-2.6-flare"
    private static let responseLimit = 8 * 1024 * 1024
    let apiKey: String
    let model: String

    func generate(_ prompt: String, style: WallpaperStyle = .original) async throws -> Scene {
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

    private struct Response: Decodable {
        struct Image: Decodable {
            let b64_json: Data
        }
        let data: [Image]
    }

    static func decodeResponse(_ data: Data, prompt: String) throws -> Scene {
        guard data.count <= responseLimit,
              let response = try? JSONDecoder().decode(Response.self, from: data),
              response.data.count == 1, let image = response.data.first else {
            throw ArtworkError.unavailable
        }
        return try Scene(image: image.b64_json, prompt: prompt)
    }
}
