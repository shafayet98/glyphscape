import AppKit
import CoreGraphics
import GlyphscapeCore

@main
@MainActor
struct Glyphscape {
    private static let usage = """
        ./run.command                   Use local presets and generate artwork for custom prompts
        ./run.command --offline         Use built-in scenes only
        ./run.command --procedural      Use the JSON scene generator for custom prompts
        ./run.command --build-app       Build Glyphscape.app without opening it
        ./run.command --foreground      Keep the process attached to Terminal for debugging
        ./run.command --probe           Check native desktop window placement
        ./run.command --preview forest  Print a frame (forest, ocean, moonlit or candle)
        """

    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            return
        }
        if arguments.count == 2, arguments[0] == "--preview" {
            switch arguments[1] {
            case "forest":
                do { printPreview(try Samples.roseForest()) }
                catch { fail(error.localizedDescription) }
            case "ocean": printPreview(Samples.ocean)
            case "moonlit": printPreview(Samples.moonlitOcean)
            case "candle": printPreview(Samples.candle)
            default: fail("Choose forest, ocean, moonlit or candle for --preview.")
            }
            return
        }
        guard arguments.isEmpty || arguments == ["--offline"] || arguments == ["--probe"] || arguments == ["--procedural"] else {
            fail(usage)
        }

        guard CGMainDisplayID() != kCGNullDirectDisplay else {
            fail("Glyphscape cannot see a display. Run it from a terminal in a logged-in macOS desktop session.")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate: any NSApplicationDelegate
        if arguments == ["--probe"] {
            delegate = DesktopProbe()
        } else {
            let environment = ProcessInfo.processInfo.environment
            let key = environment["OPENAI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let generator: any SceneGenerating
            let mode: String
            if arguments == ["--offline"] || key.isEmpty {
                generator = OfflineSceneGenerator()
                mode = arguments.isEmpty ? "Local presets" : "Offline"
            } else if arguments == ["--procedural"] {
                let model = environment["OPENAI_MODEL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let procedural = OpenAISceneGenerator(apiKey: key, model: model.isEmpty ? OpenAISceneGenerator.defaultModel : model)
                generator = HybridSceneGenerator(custom: procedural)
                mode = "Procedural"
            } else {
                let model = environment["OPENAI_IMAGE_MODEL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                generator = HybridSceneGenerator(apiKey: key, model: model.isEmpty ? nil : model)
                mode = "Image API"
            }
            print("Glyphscape · \(mode) · Try rose forest, ocean or glowing candle.")
            delegate = WallpaperApp(generator: generator, mode: mode, allowSessionKey: arguments.isEmpty && key.isEmpty)
        }
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private static func printPreview(_ scene: Scene) {
        let columns = 96
        let frame = Renderer.frame(scene: scene, columns: columns, rows: 36, elapsed: 1.5)
        for row in 0..<frame.rows {
            let offset = row * frame.columns
            let glyphs = frame.cells[offset..<(offset + frame.columns)].map(\.glyph)
            print(String(decoding: glyphs, as: UTF8.self))
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}
