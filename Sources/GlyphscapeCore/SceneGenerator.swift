import Foundation

package protocol SceneGenerating: Sendable {
    func generate(_ prompt: String, style: WallpaperStyle) async throws -> Scene
}

package struct OfflineSceneGenerator: SceneGenerating {
    package init() {}

    package func generate(_ prompt: String, style: WallpaperStyle = .original) async throws -> Scene {
        guard let pick = GalleryPick.matching(prompt, offline: true) else {
            throw GenerationError.offlinePrompt
        }
        return try pick.scene(style: style)
    }
}

package struct HybridSceneGenerator: SceneGenerating {
    private let custom: any SceneGenerating
    package var photoEditor: OpenAIImageGenerator? { custom as? OpenAIImageGenerator }

    package init(apiKey: String, model: String? = nil) {
        custom = OpenAIImageGenerator(apiKey: apiKey, model: model ?? OpenAIImageGenerator.defaultModel)
    }

    package init(custom: any SceneGenerating) {
        self.custom = custom
    }

    package func generate(_ prompt: String, style: WallpaperStyle = .original) async throws -> Scene {
        // Only exact preset names bypass generation. Preserve all of a custom description.
        if let pick = GalleryPick.matching(prompt, offline: false) {
            return try pick.scene(style: style)
        }
        return try await custom.generate(prompt, style: style)
    }
}

package struct OpenAISceneGenerator: SceneGenerating {
    package static let defaultModel = "gpt-6.1-terra"
    private static let responseLimit = 128 * 1024

    private let apiKey: String
    private let model: String

    package init(apiKey: String, model: String = defaultModel) {
        self.apiKey = apiKey
        self.model = model
    }

    package func generate(_ prompt: String, style: WallpaperStyle = .original) async throws -> Scene {
        let data = try await OpenAIRequest.send(request(for: prompt, style: style), limit: Self.responseLimit)
        return try Self.decodeResponse(data)
    }

    func request(for prompt: String, style: WallpaperStyle = .original) throws -> URLRequest {
        let endpoint = URL(string: "https://api.openai.com/v1/responses")!
        var body: [String: Any] = [
            "model": model,
            "input": prompt,
            "instructions": Self.instructions + style.instructions,
            "store": false,
            "max_output_tokens": 3000,
            "text": ["format": [
                "type": "json_schema",
                "name": "glyphscape_scene",
                "strict": true,
                "schema": SceneSpec.schema
            ]]
        ]
        if model == Self.defaultModel {
            body["reasoning"] = ["effort": "none"]
        }
        return try OpenAIRequest.post(to: endpoint, key: apiKey, body: body, timeout: 40)
    }

    static func decodeResponse(_ data: Data) throws -> Scene {
        try Scene(json: outputText(data))
    }

    static func outputText(_ data: Data) throws -> Data {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw GenerationError.unavailable
        }
        guard response.status == "completed" else { throw GenerationError.incomplete }
        let content = response.output.filter { $0.type == "message" }.flatMap { $0.content ?? [] }
        if content.contains(where: { $0.type == "refusal" }) {
            throw GenerationError.refused
        }
        let text = content.filter { $0.type == "output_text" }.compactMap(\.text).joined()
        return Data(text.utf8)
    }

    private struct Response: Decodable {
        let status: String
        let output: [Output]

        struct Output: Decodable {
            let type: String
            let content: [Content]?

            struct Content: Decodable {
                let type: String
                let text: String?
            }
        }
    }

    private static let instructions = """
    Design a colored ASCII desktop wallpaper from the user's description. Return one version 1 scene.
    Layer order is back to front. Coordinates are normalized, with (0,0) at the top left and (1,1) at
    the bottom right. x/y are layer centers and width/height are full extents relative to the canvas.
    Use a near-black tinted background and let a few main forms carry the composition. Keep motion gentle and
    some space around the edges so Finder icons and the prompt stay legible. Choose distinct colors.
    Use 8 to 12 printable ASCII characters per ramp, ordered from faint to dense, e.g. ".:~-+xoO08%@".
    Use vivid colors for highlights, muted midtones for distant forms, and diffuse halos behind light sources.
    Speed is motion rate; zero gives a static layer. Density controls texture or particle count.
    glow: sparse radial halo; disc: solid ellipse, good for sun or moon; bar: shaded vertical block;
    flame: tapered shape with flicker; waves: layered ripples that fill their rectangle from a
    moving horizon down; particles: dots moving up with positive speed or down with negative speed;
    ridge: irregular filled silhouette beneath a ridgeline. Give at least one layer a speed with
    magnitude 0.05 or greater so the scene animates.
    For ocean, surf, or beach prompts default to one full-bleed surf layer. This is a complete aerial
    shoreline with textured water, breaking white foam and glittering sand. Center at (0.5,0.5),
    width and height 1, speed near 1, density 0.75, water color #28C6C3 or adapt to the request.
    For a seascape with a horizon instead use waves, a moon and a few stars. For a candle, compose a low, warm
    glow behind a narrow upright wax bar and two stacked flame layers. Invent new compositions for
    other subjects using these primitives. Output only the scene described by the schema.
    """
}

enum OpenAIRequest {
    static func post(to url: URL, key: String, body: [String: Any], timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func send(_ request: URLRequest, limit: Int) async throws -> Data {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse else { throw GenerationError.unavailable }
        guard response.statusCode == 200 else { throw GenerationError.http(response.statusCode) }
        guard response.expectedContentLength <= limit else { throw GenerationError.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw GenerationError.unavailable }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
}

private enum GenerationError: LocalizedError {
    case offlinePrompt, unavailable, incomplete, refused, http(Int)

    var errorDescription: String? {
        switch self {
        case .offlinePrompt: "Offline · try rose forest, ocean or glowing candle"
        case .unavailable: "OpenAI response unavailable"
        case .incomplete: "Model response was incomplete"
        case .refused: "Model declined this prompt"
        case .http(401), .http(403): "Check your OpenAI key and project access"
        case .http(429): "OpenAI rate or usage limit reached"
        case .http(let code): "OpenAI request failed (HTTP \(code))"
        }
    }
}
