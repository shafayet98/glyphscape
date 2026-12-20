import Foundation
import Testing
@testable import GlyphscapeCore

@Test func builtInScenesAnimateLocally() {
    for scene in [Samples.ocean, Samples.moonlitOcean, Samples.candle] {
        let first = Renderer.frame(scene: scene, columns: 120, rows: 55, elapsed: 0)
        let second = Renderer.frame(scene: scene, columns: 120, rows: 55, elapsed: 1.25)
        #expect(first != second)
        let drawn = first.cells.filter { $0.glyph != 32 }
        #expect(drawn.count > 100)
        #expect(drawn.allSatisfy { (33...126).contains($0.glyph) })
        #expect(Set(drawn.map(\.color)).count > 1)
    }
    #expect(Samples.ocean.background != Samples.candle.background)
}

@Test func generatedShorelineHasContinuousMotionAndStableSand() throws {
    let scene = try Scene(json: sceneJSON(overrides: [
        "kind": "surf", "y": 0.5, "height": 1, "glyphs": ".:~-+xoO08%@"
    ]))
    func render(_ seconds: Double) -> [Cell] {
        Renderer.frame(scene: scene, columns: 240, rows: 90, elapsed: seconds).cells
    }
    let start = render(0)
    let next = render(1.0 / 60)
    let later = render(2)
    let adjacentChanges = zip(start, next).filter { $0 != $1 }.count
    let longerChanges = zip(start, later).filter { $0 != $1 }.count
    #expect(adjacentChanges > 0)
    #expect(adjacentChanges < longerChanges / 2)
    #expect(start.contains { $0.color.red > 220 && $0.color.blue > 220 })
    #expect(zip(start, later).contains { $0 == $1 && $0.color.red > 140 && $0.color.blue < 100 })
}

@Test func rendererClampsFrameSize() {
    let frame = Renderer.frame(scene: Samples.ocean, columns: .max, rows: .min, elapsed: .infinity)
    #expect(frame.columns == Renderer.maxColumns)
    #expect(frame.rows == 1)
    #expect(frame.cells.count == frame.columns * frame.rows)
}

@Test func sceneValidationRejectsUnsupportedOrOutOfBoundsData() throws {
    let cases: [[String: Any]] = [
        ["kind": "shell"],
        ["glyphs": "\u{001B}[31m"],
        ["glyphs": "🌊"],
        ["glyphs": String(repeating: "*", count: 13)],
        ["width": 0],
        ["x": 1.01],
        ["speed": 9],
        ["speed": 0],
        ["color": "red"]
    ]
    for overrides in cases {
        #expect(throws: SceneError.invalidScene) {
            try Scene(json: sceneJSON(overrides: overrides))
        }
    }
    #expect(throws: SceneError.invalidScene) {
        try Scene(json: sceneJSON(layerCount: 9))
    }
    #expect(throws: SceneError.invalidScene) {
        try Scene(json: Data(repeating: 0, count: 16_385))
    }
}

@Test func responsesRequestUsesStrictSceneSchema() throws {
    let generator = OpenAISceneGenerator(apiKey: "test")
    let request = try generator.request(for: "glowing candle")
    #expect(request.httpMethod == "POST")
    #expect(request.url?.host == "api.openai.com")
    let bodyData = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
    #expect(body["input"] as? String == "glowing candle")
    #expect(body["store"] as? Bool == false)
    let text = try #require(body["text"] as? [String: Any])
    let format = try #require(text["format"] as? [String: Any])
    #expect(format["strict"] as? Bool == true)
    #expect(format["type"] as? String == "json_schema")
}

@Test func responsesDecodeValidSceneAndRejectBadResults() throws {
    let text = String(decoding: try sceneJSON(), as: UTF8.self)
    let data = try responseJSON(status: "completed", content: ["type": "output_text", "text": text])
    let scene = try OpenAISceneGenerator.decodeResponse(data)
    #expect(scene.layers.count == 1)
    #expect(scene.layers.first?.kind == .waves)

    #expect(throws: (any Error).self) {
        try OpenAISceneGenerator.decodeResponse(responseJSON(status: "incomplete", content: ["type": "output_text", "text": text]))
    }
    #expect(throws: (any Error).self) {
        try OpenAISceneGenerator.decodeResponse(responseJSON(status: "completed", content: ["type": "refusal", "refusal": "Declined"]))
    }
}

@Test @MainActor func promptOnlyAppliesLatestChangedSubmission() async throws {
    let generator = ControlledGenerator()
    let controller = PromptController(generator: generator)
    var applied: [RGB] = []
    func record(_ update: PromptController.Update) {
        if case .ready(let scene) = update { applied.append(scene.background) }
    }

    #expect(controller.submit("  ", onUpdate: record) == nil)
    #expect(controller.submit(String(repeating: "x", count: 513), onUpdate: record) == nil)
    let ocean = try #require(controller.submit("  moonlit   ocean  ", onUpdate: record))
    await generator.waitFor("moonlit ocean")
    #expect(controller.submit("moonlit ocean", onUpdate: record) == nil)
    let candle = try #require(controller.submit("glowing candle", onUpdate: record))
    await generator.waitFor("glowing candle")
    await generator.finish("glowing candle", with: Samples.candle)
    await candle.value
    await generator.finish("moonlit ocean", with: Samples.ocean)
    await ocean.value
    #expect(applied == [Samples.candle.background])
}

@Test @MainActor func offlineUnknownPromptLeavesSceneUntouched() async throws {
    let controller = PromptController(generator: OfflineSceneGenerator())
    var scene = Samples.ocean
    var reportedError = false
    let request = try #require(controller.submit("mountain") { update in
        if case .ready(let newScene) = update { scene = newScene }
        if case .message = update { reportedError = true }
    })
    await request.value
    #expect(reportedError)
    #expect(scene.background == Samples.ocean.background)
}

@Test @MainActor func changingStyleResubmitsAndGalleryChoiceCancelsPendingWork() async throws {
    let generator = ControlledGenerator()
    let controller = PromptController(generator: generator)
    var applied: [RGB] = []
    func record(_ update: PromptController.Update) {
        if case .ready(let scene) = update { applied.append(scene.background) }
    }

    let first = try #require(controller.submit("dusk", style: .signature, onUpdate: record))
    await generator.waitFor("dusk")
    await generator.finish("dusk", with: Samples.candle)
    await first.value
    #expect(controller.submit(" dusk ", style: .signature, onUpdate: record) == nil)
    let changed = try #require(controller.submit("dusk", style: .pixel, onUpdate: record))
    await generator.waitFor("dusk")
    controller.select(GalleryEntry(prompt: "Ocean", style: .pixel, scene: Samples.ocean))
    #expect(controller.submit("Ocean", style: .pixel, onUpdate: record) == nil)
    await generator.finish("dusk", with: Samples.moonlitOcean)
    await changed.value
    #expect(applied == [Samples.candle.background])
}

@Test func savedProceduralScenesArePagedAndRestoredLocally() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let gallery = Gallery(folder: folder)
    let scene = try Scene(json: sceneJSON())
    for index in 0..<7 {
        try await gallery.save(GalleryEntry(prompt: "Lake \(index)", style: .chiaroscuro, scene: scene))
    }
    let first = try await gallery.saved(page: 0)
    let last = try await gallery.saved(page: 1)
    #expect(first.hasNext)
    #expect(!last.hasNext)
    let entries = first.entries + last.entries
    #expect(Set(entries.map(\.id)).count == 7)
    #expect(entries.allSatisfy { $0.scene.layers.first?.kind == .waves && $0.style == .chiaroscuro })
}

private func sceneJSON(overrides: [String: Any] = [:], layerCount: Int = 1) throws -> Data {
    let layer: [String: Any] = [
        "kind": "waves", "x": 0.5, "y": 0.6, "width": 1, "height": 0.9,
        "color": "#20BBCC", "glyphs": ".=+", "speed": 1, "density": 0.5
    ]
    return try JSONSerialization.data(withJSONObject: [
        "version": 1, "background": "#081020",
        "layers": Array(repeating: layer.merging(overrides) { _, replacement in replacement }, count: layerCount)
    ])
}

private func responseJSON(status: String, content: [String: String]) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "status": status, "output": [["type": "message", "content": [content]]]
    ])
}

private actor ControlledGenerator: SceneGenerating {
    private var pending: [String: CheckedContinuation<Scene, Never>] = [:]
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]

    func generate(_ prompt: String, style: WallpaperStyle) async throws -> Scene {
        await withCheckedContinuation { continuation in
            pending[prompt] = continuation
            waiting.removeValue(forKey: prompt)?.resume()
        }
    }

    func waitFor(_ prompt: String) async {
        guard pending[prompt] == nil else { return }
        await withCheckedContinuation { waiting[prompt] = $0 }
    }

    func finish(_ prompt: String, with scene: Scene) {
        pending.removeValue(forKey: prompt)?.resume(returning: scene)
    }
}

@Test func externalArtworkGridFitsPhysicalPixels() {
    let hd = ArtworkGrid(size: CGSize(width: 1920, height: 1080), scale: 1)
    #expect(hd.columns == 384 && hd.rows == 120)
    #expect(hd.advance == 5 && hd.lineHeight == 9)
    for (width, height) in [(1366, 768), (1920, 1070), (2560, 1440), (3440, 1440), (3840, 2160), (1080, 1920)] {
        let grid = ArtworkGrid(size: CGSize(width: width, height: height), scale: 1)
        #expect((1...Renderer.maxArtColumns).contains(grid.columns))
        #expect((1...Renderer.maxArtRows).contains(grid.rows))
        #expect(grid.advance >= 5 && grid.lineHeight >= 9)
        #expect(abs(grid.advance * CGFloat(grid.columns) - CGFloat(width)) < 0.01)
        #expect(abs(grid.lineHeight * CGFloat(grid.rows) - CGFloat(height)) < 0.01)
        if width >= 1920 { #expect(grid.columns >= 384) }
    }
}
