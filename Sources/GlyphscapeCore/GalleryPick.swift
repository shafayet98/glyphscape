import Foundation

package enum GalleryPick: String, CaseIterable, Sendable {
    case ocean = "Ocean"
    case palmSunset = "Palm Sunset"
    case roseForest = "Rose Forest"
    case auroraCabin = "Aurora Cabin"
    case candle = "Glowing Candle"
    case moonlitOcean = "Moonlit Ocean"

    static func matching(_ prompt: String, offline: Bool) -> GalleryPick? {
        let name = prompt.lowercased()
        if let pick = allCases.first(where: { $0.rawValue.lowercased() == name }) { return pick }
        if name == "surf" || name == "beach" { return .ocean }
        if name == "candle" { return .candle }
        guard offline else { return nil }
        let words = Set(name.split { !$0.isLetter })
        if words.contains("palm") || words.contains("palms") { return .palmSunset }
        if words.contains("aurora") || words.contains("cabin") { return .auroraCabin }
        if !words.isDisjoint(with: ["forest", "rose", "roses"]) { return .roseForest }
        if words.contains("candle") || words.contains("flame") { return .candle }
        if words.contains("moonlit") || words.contains("moon") { return .moonlitOcean }
        if !words.isDisjoint(with: ["ocean", "sea", "beach", "surf"]) { return .ocean }
        return nil
    }

    package func scene(style: WallpaperStyle = .original) throws -> Scene {
        var scene: Scene
        switch self {
        case .ocean: scene = Samples.ocean
        case .candle: scene = Samples.candle
        case .moonlitOcean: scene = Samples.moonlitOcean
        case .roseForest: scene = try artwork("RoseForest", prompt: "rose forest")
        case .palmSunset: scene = try artwork("PalmSunset", prompt: "sunset beach with palm trees")
        case .auroraCabin: scene = try artwork("AuroraCabin", prompt: "snowy cabin under the aurora")
        }
        scene.palette = style.palette
        scene.pick = self
        return scene
    }

    private func artwork(_ resource: String, prompt: String) throws -> Scene {
        let resources = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = resources.url(forResource: resource, withExtension: "png") else {
            throw ArtworkError.unavailable
        }
        return try Scene(artwork: Artwork(data: Data(contentsOf: url), prompt: prompt))
    }
}
