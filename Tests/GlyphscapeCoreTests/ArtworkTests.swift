import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import GlyphscapeCore

@Test func customPromptsUseOneLandscapeImage() throws {
    let generator = OpenAIImageGenerator(apiKey: "test", model: "image-model")
    let prompt = "a forest full of rose flowers"
    let request = try generator.request(for: prompt)
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/images/generations")
    #expect(request.httpMethod == "POST")
    let data = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["model"] as? String == "image-model")
    #expect((body["prompt"] as? String)?.contains(prompt) == true)
    #expect(body["n"] as? Int == 1)
    #expect(body["output_format"] as? String == "jpeg")
    #expect(body["size"] as? String == "1536x960")
}

@Test func artDirectionReachesBothCustomGenerators() throws {
    let images = OpenAIImageGenerator(apiKey: "test", model: "image-model")
    let shapes = OpenAISceneGenerator(apiKey: "test")
    for style in WallpaperStyle.allCases where style != .original {
        let prompt = "a beach with palm trees"
        let imageData = try #require(images.request(for: prompt, style: style).httpBody)
        let image = try #require(JSONSerialization.jsonObject(with: imageData) as? [String: Any])
        #expect((image["prompt"] as? String)?.contains(style.direction) == true)
        let shapeData = try #require(shapes.request(for: prompt, style: style).httpBody)
        let shape = try #require(JSONSerialization.jsonObject(with: shapeData) as? [String: Any])
        #expect((shape["instructions"] as? String)?.contains(style.direction) == true)
        #expect(shape["input"] as? String == prompt)
    }
}

@Test(arguments: WallpaperStyle.allCases)
func galleryRestoresSelectedImageAndMotionAfterRelaunch(style: WallpaperStyle) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let gallery = Gallery(folder: folder)
    let prompt = "a snowy landscape"
    let scene = try OpenAIImageGenerator.decodeResponse(imageResponse(jpeg()), prompt: prompt)
    let entry = GalleryEntry(prompt: prompt, style: style, scene: scene)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    try await gallery.save(entry)
    try await gallery.save(entry)
    try Data("broken".utf8).write(to: folder.appending(path: UUID().uuidString + ".plist"))
    let page = try await Gallery(folder: folder).saved(page: 0)
    #expect(page.entries.count == 1)
    let restored = try #require(page.entries.first)
    #expect(restored.id == entry.id)
    #expect(restored.prompt == prompt)
    #expect(restored.style == style)
    for time in [0.0, 2.5] {
        let original = Renderer.frame(scene: scene, columns: 80, rows: 32, elapsed: time)
        #expect(Renderer.frame(scene: restored.scene, columns: 80, rows: 32, elapsed: time) == original)
    }
}

@Test func featuredGalleryPlaysLocallyWithDistinctPalettes() async throws {
    let gallery = Gallery()
    let page = try await gallery.featured(style: .original)
    #expect(page.entries.map(\.prompt) == GalleryPick.allCases.map(\.rawValue))
    let spy = PromptSpy()
    let hybrid = HybridSceneGenerator(custom: spy)
    for entry in page.entries {
        let scene = try await hybrid.generate(entry.prompt)
        let start = Renderer.frame(scene: scene, columns: 88, rows: 22, elapsed: 0)
        let later = Renderer.frame(scene: entry.scene, columns: 88, rows: 22, elapsed: 1)
        #expect(start != later)
        #expect(scene.pick == entry.scene.pick)
    }
    #expect(await spy.prompts.isEmpty)
    let palettes = try WallpaperStyle.allCases.map { style in
        let scene = try GalleryPick.ocean.scene(style: style)
        return Renderer.frame(scene: scene, columns: 88, rows: 22, elapsed: 1).cells.map(\.color)
    }
    #expect(Set(palettes).count == WallpaperStyle.allCases.count)
}

@Test func imageResponseDecodesToUprightAnimatedASCII() throws {
    let data = try imageResponse(jpeg())
    let scene = try OpenAIImageGenerator.decodeResponse(data, prompt: "a snowy landscape")
    let frame = Renderer.frame(scene: scene, columns: 100, rows: 40, elapsed: 0)
    let next = Renderer.frame(scene: scene, columns: 100, rows: 40, elapsed: 1)
    #expect(frame != next)
    #expect(frame.cells.allSatisfy { (32...126).contains($0.glyph) })
    #expect(frame.cells.prefix(1000).filter { $0.color.red > $0.color.blue }.count > 900)
    #expect(frame.cells.suffix(1000).filter { $0.color.blue > $0.color.red }.count > 900)
}

@Test func rejectsMalformedOrOversizedImages() throws {
    for data in [Data(), Data("{}".utf8), try imageResponse(Data("malformed".utf8)),
                 try imageResponse(jpeg(width: 4097)), Data(repeating: 0, count: 8 * 1024 * 1024 + 1)] {
        #expect(throws: ArtworkError.unavailable) {
            try OpenAIImageGenerator.decodeResponse(data, prompt: "forest")
        }
    }
}

@Test func offlineForestHasDistinctColorsAndCoherentMotion() async throws {
    let scene = try await OfflineSceneGenerator().generate("a forest full of rose flowers")
    func render(_ time: Double) -> [Cell] {
        Renderer.frame(scene: scene, columns: 240, rows: 90, elapsed: time).cells
    }
    let start = render(0)
    let adjacent = render(1.0 / 60)
    let later = render(1.8)
    let changed = zip(start, later).filter { $0 != $1 }.count
    let consecutive = zip(start, adjacent).filter { $0 != $1 }.count
    #expect(start == render(0))
    #expect(changed > start.count / 10)
    #expect(consecutive > 0 && consecutive < changed / 3)
    #expect(start.contains { $0.glyph != 32 && $0.color.red > 220 && $0.color.green < 80 })
    #expect(start.contains { $0.glyph != 32 && $0.color.green > 170 && $0.color.red < 100 })
    let bounded = Renderer.frame(scene: scene, columns: .max, rows: .max, elapsed: .nan)
    #expect(bounded.cells.count == Renderer.maxArtColumns * Renderer.maxArtRows)
}

@Test func exactPresetsStayLocalAndCustomDescriptionsReachGenerator() async throws {
    let spy = PromptSpy()
    let generator = HybridSceneGenerator(custom: spy)
    let sample = try await generator.generate("Rose Forest")
    #expect(sample.usesArtwork)
    for name in ["ocean", "glowing candle", "moonlit ocean"] {
        let scene = try await generator.generate(name)
        #expect(!scene.usesArtwork)
    }
    let prompt = "a glowing candle in a forest full of rose flowers"
    _ = try await generator.generate(prompt)
    #expect(await spy.prompts == [prompt])
}

private actor PromptSpy: SceneGenerating {
    private(set) var prompts = [String]()

    func generate(_ prompt: String, style: WallpaperStyle) async throws -> Scene {
        prompts.append(prompt)
        return Samples.ocean
    }
}

private func imageResponse(_ data: Data) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["data": [["b64_json": data.base64EncodedString()]]])
}

private func jpeg(width: Int = 128) throws -> Data {
    let context = try #require(CGContext(data: nil, width: width, height: 80, bitsPerComponent: 8,
                                        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: 40))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 40, width: width, height: 40))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let writer = try #require(CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(writer, image, nil)
    try #require(CGImageDestinationFinalize(writer))
    return output as Data
}

@Test @MainActor func characterLimitCountsGraphemes() async throws {
    let spy = PromptSpy()
    let prompts = PromptController(generator: spy)
    let text = String(repeating: "👩🏽‍🎨", count: 500)
    let task = try #require(prompts.submit(text) { _ in })
    await task.value
    #expect(prompts.submit(text + "a") { _ in } == nil)
    #expect(await spy.prompts == [text])
}

@Test func photoModesAreLocalAndSurviveRelaunch() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "Photo.jpg")
    let gallery = Gallery(folder: folder)
    try Data("invalid".utf8).write(to: url)
    await #expect(throws: ArtworkError.unavailable) {
        try await gallery.importPhoto(at: url, style: .original)
    }
    try jpeg(width: 1600).write(to: url)
    let entry = try await gallery.importPhoto(at: url, style: .ghibli)
    try FileManager.default.removeItem(at: url)
    #expect(entry.scene.isImported && entry.scene.isStill)
    func frame(_ scene: Scene, _ time: Double) -> ASCIIFrame {
        Renderer.frame(scene: scene, columns: 96, rows: 40, elapsed: time)
    }
    #expect(frame(entry.scene, 0) == frame(entry.scene, 5))
    let moving = entry.scene.withMotion(true)
    #expect(frame(moving, 0) != frame(moving, 5))
    #expect(frame(moving.withMotion(false), 1) == frame(entry.scene, 0))
    try await gallery.save(entry)
    try await gallery.save(GalleryEntry(prompt: entry.prompt, style: entry.style, scene: moving))
    let page = try await Gallery(folder: folder).saved(page: 0)
    #expect(page.entries.count == 2)
    #expect(page.entries.filter { $0.scene.isStill }.count == 1)
    for item in page.entries {
        #expect(item.scene.isImported)
        #expect(frame(item.scene, 2) == frame(item.scene.isStill ? entry.scene : moving, 2))
    }
}

@Test func photoEditUsesImportedPixelsAndRendersTheReturnedPhoto() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".jpg")
    defer { try? FileManager.default.removeItem(at: url) }
    try jpeg(width: 1600).write(to: url)
    let original = try await Gallery().importPhoto(at: url, style: .ghibli)
    guard case .photo(let png, _) = original.scene.source else {
        Issue.record("Expected imported photo")
        return
    }
    let editor = try #require(HybridSceneGenerator(apiKey: "test", model: "custom").photoEditor)
    let prompt = "Ocean"
    let request = try editor.editRequest(original, prompt: prompt)
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/images/edits")
    let data = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["model"] as? String == "custom")
    #expect(body["images"] as? [[String: String]] == [["image_url": "data:image/png;base64," + png.base64EncodedString()]])
    #expect((body["prompt"] as? String)?.contains(prompt) == true)
    #expect(!String(decoding: data, as: UTF8.self).contains(url.lastPathComponent))
    for invalid in ["  ", String(repeating: "x", count: 501)] {
        #expect(throws: SceneError.invalidScene) { try editor.editRequest(original, prompt: invalid) }
    }
    let result = try jpeg()
    let edited = try OpenAIImageGenerator.editedPhoto(imageResponse(result), prompt: prompt, style: original.style)
    #expect(edited.scene.isStill && edited.scene.isImported)
    #expect(edited.style == original.style)
    #expect(edited.prompt == prompt)
    let next = try editor.editRequest(edited, prompt: "Make the dragon fly forward")
    let nextData = try #require(next.httpBody)
    let nextBody = try #require(JSONSerialization.jsonObject(with: nextData) as? [String: Any])
    #expect(nextBody["images"] as? [[String: String]] == [["image_url": "data:image/jpeg;base64," + result.base64EncodedString()]])
    #expect((nextBody["prompt"] as? String)?.contains("Make the dragon fly forward") == true)
    let expected = try Scene(photo: result, animated: false, style: .ghibli)
    func frame(_ scene: Scene) -> ASCIIFrame {
        Renderer.frame(scene: scene, columns: 96, rows: 40, elapsed: 0)
    }
    #expect(frame(edited.scene) == frame(expected))
    #expect(frame(edited.scene) != frame(original.scene))
}
