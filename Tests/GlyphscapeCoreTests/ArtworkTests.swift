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

private func motionResponse(_ plan: PhotoMotion) throws -> Data {
    let json = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
    let message: [String: Any] = ["type": "message", "content": [["type": "output_text", "text": json]]]
    return try JSONSerialization.data(withJSONObject: ["status": "completed", "output": [message]])
}

@Test func photoAnalysisIsScopedAndReplaysOffline() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let data = try jpeg()
    let still = try Scene(photo: data, animated: false, style: .original)
    let entry = GalleryEntry(prompt: "private-name", style: .original, scene: still)
    let generator = OpenAIImageGenerator(apiKey: "test", model: "image-only")
    let request = try generator.motionRequest(entry)
    #expect(request.url?.path == "/v1/responses")
    let body = try #require(request.httpBody)
    let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(object["store"] as? Bool == false)
    #expect(!String(decoding: body, as: UTF8.self).contains(entry.prompt))
    let input = try #require(object["input"] as? [[String: Any]])
    let content = try #require(input.first?["content"] as? [[String: String]])
    #expect(content.first?["image_url"] == "data:image/jpeg;base64," + data.base64EncodedString())

    let points: [PhotoMotion.Point] = [.init(x: 0, y: 500), .init(x: 1000, y: 500),
                                       .init(x: 1000, y: 1000), .init(x: 0, y: 1000)]
    let surf = PhotoMotion.Region(effect: .surf, points: points, degrees: 90, speed: 52, strength: 85)
    let result = try OpenAIImageGenerator.animatedPhoto(entry, response: motionResponse(.init(regions: [surf])))
    #expect(result.hasPhotoMotion && !result.isStill)
    func frame(_ scene: Scene, _ t: Double) -> ASCIIFrame {
        Renderer.frame(scene: scene, columns: 96, rows: 40, elapsed: t, displayAspect: 1.2)
    }
    let start = frame(result, 0)
    let later = frame(result, 2)
    #expect(start != later)
    #expect(start.cells.prefix(1920) == later.cells.prefix(1920))
    #expect(start.cells.prefix(1920) == frame(still, 0).cells.prefix(1920))
    let paused = result.withMotion(false)
    #expect(frame(paused, 1) == frame(still, 0))
    try await Gallery(folder: folder).save(GalleryEntry(prompt: entry.prompt, style: .original, scene: paused))
    let page = try await Gallery(folder: folder).saved(page: 0)
    let restored = try #require(page.entries.first?.scene)
    #expect(restored.isStill && restored.hasPhotoMotion)
    #expect(frame(restored.withMotion(true), 2) == later)

    let invalid = PhotoMotion.Region(effect: .water, points: points, degrees: 90, speed: -1, strength: 50)
    for regions in [[], [invalid], Array(repeating: surf, count: 13)] {
        let response = try motionResponse(PhotoMotion(regions: regions))
        #expect(throws: (any Error).self) { try OpenAIImageGenerator.animatedPhoto(entry, response: response) }
    }
}

@Test(arguments: PhotoMotion.Effect.allCases)
func eachPhotoEffectAnimatesInsideItsOutline(effect: PhotoMotion.Effect) throws {
    let points: [PhotoMotion.Point] = [.init(x: 0, y: 0), .init(x: 500, y: 0),
                                      .init(x: 500, y: 1000), .init(x: 0, y: 1000)]
    let zone = PhotoMotion.Region(effect: effect, points: points, degrees: 90, speed: 50, strength: 90)
    let scene = try Scene(photo: jpeg(), animated: true, style: .original, plan: .init(regions: [zone]))
    func render(_ time: Double) -> [Cell] {
        Renderer.frame(scene: scene, columns: 128, rows: 80, elapsed: time, displayAspect: 1.6).cells
    }
    let first = render(0)
    let later = render(1.8)
    let changes = first.indices.filter { first[$0] != later[$0] }
    #expect(!changes.isEmpty)
    #expect(changes.allSatisfy { $0 % 128 < 64 })
}

@Test func flightMovesSeveralGlyphRowsAtDesktopScale() throws {
    let outline: [PhotoMotion.Point] = [.init(x: 0, y: 250), .init(x: 1000, y: 250),
                                         .init(x: 1000, y: 750), .init(x: 0, y: 750)]
    let flight = PhotoMotion.Region(effect: .undulate, points: outline, degrees: 180, speed: 50, strength: 50)
    let scene = try Scene(photo: jpeg(), animated: true, style: .original, plan: .init(regions: [flight]))
    #expect(scene.motionSummary == "Undulate")
    // Track the red/blue boundary at the leading end and at the trailing end.
    let frames = (0...10).map { step in
        Renderer.frame(scene: scene, columns: 300, rows: 96, elapsed: Double(step) / 2, displayAspect: 1.6)
    }
    func track(_ column: Int) -> [Int] {
        frames.map { frame in
            (0..<96).first { row in
                let color = frame.cells[row * 300 + column].color
                return color.blue > color.red
            } ?? 96
        }
    }
    let head = track(250)
    let tail = track(35)
    #expect((head.max() ?? 0) - (head.min() ?? 0) >= 2)
    #expect(zip(head, tail).contains { abs($0 - $1) >= 2 })
    let generator = OpenAIImageGenerator(apiKey: "test", model: "image-only")
    let entry = GalleryEntry(prompt: "private-name", style: .original, scene: scene)
    let request = try generator.motionRequest(entry, focus: "Prioritize flight")
    let body = try #require(request.httpBody)
    let text = String(decoding: body, as: UTF8.self)
    #expect(text.contains("Prioritize flight"))
    #expect(!text.contains(entry.prompt))
}

@Test func loopRequestUsesOneGridAndNoPhotoName() throws {
    let photo = try Scene(photo: jpeg(), animated: false, style: .original)
    let entry = GalleryEntry(prompt: "private-name", style: .original, scene: photo)
    let editor = OpenAIImageGenerator(apiKey: "test", model: "test-model")
    let request = try editor.loopRequest(entry, focus: "Move the clouds")
    #expect(request.url?.path == "/v1/images/edits")
    let data = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["n"] as? Int == 1)
    #expect(body["size"] as? String == "2048x1152")
    #expect((body["prompt"] as? String)?.contains("Move the clouds") == true)
    #expect(!String(decoding: data, as: UTF8.self).contains(entry.prompt))
    let images = try #require(body["images"] as? [[String: String]])
    #expect(images.count == 1)
    let url = try #require(images.first?["image_url"])
    let sheet = try #require(Data(base64Encoded: String(url.dropFirst("data:image/jpeg;base64,".count))))
    let source = try #require(CGImageSourceCreateWithData(sheet as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == 2048 && image.height == 1152)
    #expect(throws: LoopError.staticSheet) { try FrameLoop(sheet: sheet) }
    #expect(throws: LoopError.layout) { try FrameLoop(sheet: jpeg()) }
}

@Test func loopOrdersBlendsWrapsAndReopensOffline() async throws {
    let context = try #require(CGContext(data: nil, width: 2048, height: 1152, bitsPerComponent: 8,
                                        bytesPerRow: 8192, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    for i in 0..<16 {
        context.setFillColor(red: CGFloat(i) / 15, green: 0, blue: 1 - CGFloat(i) / 15, alpha: 1)
        context.fill(CGRect(x: i % 4 * 512, y: (3 - i / 4) * 288, width: 512, height: 288))
    }
    let output = NSMutableData()
    let writer = try #require(CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(writer, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(writer))
    let still = try Scene(photo: jpeg(), animated: false, style: .original)
    let scene = try still.withLoop(FrameLoop(sheet: output as Data))
    func frame(_ scene: Scene, _ t: Double) -> ASCIIFrame {
        Renderer.frame(scene: scene, columns: 72, rows: 30, elapsed: t)
    }
    let colors = (0..<16).map { frame(scene, Double($0) * 5 / 16).cells[0].color }
    #expect(colors.first?.blue == 255)
    #expect(colors.last?.red == 255)
    #expect(colors[3].red < colors[4].red)
    #expect(colors[7].red < colors[8].red)
    let blend = frame(scene, 15.5 * 5 / 16).cells[0].color
    #expect(blend.blue > 90 && blend.red > 90)
    #expect(frame(scene, 0) == frame(scene, 5))
    #expect(frame(scene, 1) == frame(scene, 6))
    #expect(frame(scene.withMotion(false), 1) == frame(still, 0))
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let gallery = Gallery(folder: folder)
    for current in [scene, scene.withMotion(false), scene.withMotion(true)] {
        try await gallery.save(GalleryEntry(prompt: "test", style: .original, scene: current))
    }
    let saved = try await Gallery(folder: folder).saved(page: 0).entries
    #expect(saved.count == 3)
    #expect(saved.filter { $0.scene.isStill }.count == 1)
    #expect(saved.filter { $0.scene.playingLoop }.count == 1)
    for entry in saved {
        #expect(frame(entry.scene.playLoop(), 1) == frame(scene, 1))
    }
}

@Test @MainActor func normalLaunchRoutesCustomPromptsThroughSessionAfterImport() async throws {
    let controller = PromptController(generator: OfflineSceneGenerator())
    let photo = try Scene(photo: jpeg(), animated: false, style: .original)
    controller.select(GalleryEntry(prompt: "private-photo", style: .original, scene: photo))
    let spy = PromptSpy()
    let lamp = "a book table lamp glowing"
    var requests = [String]()
    func session(_ prompt: String) -> (any SceneGenerating)? {
        requests.append(prompt)
        return spy
    }
    #expect(controller.submit(lamp, sessionGenerator: { _ in nil }) { _ in } == nil)
    let task = try #require(controller.submit(lamp, sessionGenerator: session) { _ in })
    await task.value
    #expect(controller.submit(lamp, sessionGenerator: session) { _ in } == nil)
    let local = try #require(controller.submit("Ocean", sessionGenerator: session) { _ in })
    await local.value
    let custom = try #require(controller.submit("a moon over the ocean", sessionGenerator: session) { _ in })
    await custom.value
    #expect(requests == [lamp, "a moon over the ocean"])
    #expect(await spy.prompts == requests)
}

@Test @MainActor func failedPromptCanBeRetriedWithoutChangingText() async throws {
    let controller = PromptController(generator: OfflineSceneGenerator())
    let lamp = "a book table lamp glowing"
    let failed = try #require(controller.submit(lamp) { _ in })
    await failed.value
    let spy = PromptSpy()
    let retry = try #require(controller.submit(lamp, sessionGenerator: { _ in spy }) { _ in })
    await retry.value
    #expect(await spy.prompts == [lamp])
}
