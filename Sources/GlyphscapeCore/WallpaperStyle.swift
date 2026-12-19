package enum WallpaperStyle: String, CaseIterable, Codable, Sendable {
    case original = "Original"
    case signature = "Signature"
    case bioluminescent = "Bioluminescent"
    case darkFantasy = "Dark Fantasy"
    case synthwave = "Synthwave"
    case surrealism = "Surrealism"
    case woodblock = "Ukiyo-e"
    case ghibli = "Ghibli"
    case lowPoly = "Low Poly"
    case chiaroscuro = "Chiaroscuro"
    case ethereal = "Ethereal Fantasy"
    case pixel = "Retro Pixel Art"
    case cosmic = "Cosmic Minimalism"

    var instructions: String {
        self == .original ? "" : "\nArt direction — \(rawValue). \(direction)"
    }

    package var direction: String {
        switch self {
        case .original: "Keep the original palette or describe a style in your prompt."
        case .signature: "Sculpt deep ink shadows with luminous turquoise edges, warm pinpoints of gold and airy layers of mist."
        case .bioluminescent: "Let organic contours emit their own light in electric blue and sea green against near-black."
        case .darkFantasy: "Use monumental silhouettes, moody gothic forms, violet haze and sparse ember-red highlights."
        case .synthwave: "Use a retro-futurist composition, neon violet shadows, hot magenta and bands of sunset orange."
        case .surrealism: "Use dreamlike scale, unexpected juxtapositions, impossible perspective and turquoise and peach accents."
        case .woodblock: "Use Japanese woodblock contours, flowing curves and flat planes of indigo, vermilion and warm paper."
        case .ghibli: "Create an original hand-painted animation background with soft gouache textures, airy blue shadows, lush greens and warm, dappled light. Give everyday details a quiet sense of wonder."
        case .lowPoly: "Build crisp angular silhouettes from flat triangular facets of jade, sky blue and lemon."
        case .chiaroscuro: "Use a single dramatic amber light, pools of darkness and sculptural ivory highlights."
        case .ethereal: "Use soft lilac light, opalescent blue mist, silhouettes receding in depth and pearly highlights."
        case .pixel: "Use deliberate chunky pixel clusters, stepped contours and a restricted arcade palette with bright accents."
        case .cosmic: "Use expansive midnight negative space, a few precise points of light and a radiant blue-white focal point."
        }
    }

    // Local scenes already have a composition. Grade their existing ink by brightness.
    var palette: [RGB] {
        let stops: [RGB]
        switch self {
        case .original: return []
        case .signature: stops = [RGB(20, 61, 92), RGB(29, 223, 201), RGB(255, 215, 135)]
        case .bioluminescent: stops = [RGB(18, 40, 135), RGB(0, 190, 211), RGB(153, 255, 185)]
        case .darkFantasy: stops = [RGB(53, 30, 92), RGB(157, 89, 182), RGB(255, 106, 79)]
        case .synthwave: stops = [RGB(78, 22, 166), RGB(255, 36, 163), RGB(255, 196, 80)]
        case .surrealism: stops = [RGB(53, 29, 117), RGB(50, 200, 194), RGB(255, 158, 128)]
        case .woodblock: stops = [RGB(34, 74, 124), RGB(213, 72, 48), RGB(255, 232, 181)]
        case .ghibli: stops = [RGB(49, 95, 139), RGB(123, 192, 113), RGB(255, 238, 179)]
        case .lowPoly: stops = [RGB(9, 96, 97), RGB(71, 176, 246), RGB(248, 246, 124)]
        case .chiaroscuro: stops = [RGB(84, 38, 23), RGB(223, 134, 55), RGB(255, 246, 208)]
        case .ethereal: stops = [RGB(92, 70, 159), RGB(150, 190, 255), RGB(255, 219, 251)]
        case .pixel: stops = [RGB(95, 55, 186), RGB(12, 224, 213), RGB(255, 245, 54)]
        case .cosmic: stops = [RGB(11, 17, 68), RGB(58, 92, 223), RGB(221, 249, 255)]
        }
        let colors = [RGB(0, 0, 0)] + stops
        return (0...255).map { index in
            let level = self == .pixel ? (index / 32) * 255 / 7 : index
            let position = Double(level) / 85
            let lower = min(2, Int(position))
            return colors[lower].blended(toward: colors[lower + 1], by: position - Double(lower))
        }
    }
}
