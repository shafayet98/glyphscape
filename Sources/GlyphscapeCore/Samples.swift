package enum Samples {
    package static func roseForest() throws -> Scene {
        try GalleryPick.roseForest.scene()
    }

    package static let ocean = make("#010407", [
        layer(.surf, 0.50, 0.50, 1, 1, "#28C6C3", ".:~-+xoO08%@", 1, 0.76)
    ])

    package static let moonlitOcean = make("#030C1D", [
        layer(.particles, 0.50, 0.25, 1.00, 0.48, "#6699CA", ".,+*", 0.08, 0.26),
        layer(.glow,      0.71, 0.23, 0.37, 0.48, "#284C82", ".:",   0.14, 0.82),
        layer(.disc,      0.71, 0.23, 0.078, 0.137, "#CBEBFF", "-=+O#", 0.10, 0.70),
        layer(.ridge,     0.50, 0.48, 1.50, 0.19, "#3E638F", ".:;/",  0.10, 0.60),
        layer(.waves,     0.50, 0.76, 1.20, 0.59, "#2D97B3", ".:~-=+", 1.10, 0.72),
        layer(.waves,     0.50, 0.91, 1.50, 0.24, "#54B6C2", ".,~-=+", 0.58, 0.48)
    ])

    package static let candle = make("#09050C", [
        layer(.glow,      0.50, 0.40, 0.94, 1.22, "#BD492B", ".,:~+xo", 0.58, 0.97),
        layer(.glow,      0.50, 0.38, 0.40, 0.59, "#FF781E", ".:~+xoO", 0.86, 0.96),
        layer(.particles, 0.50, 0.31, 0.63, 0.58, "#EB9855", ".,:+*",  0.44, 0.27),
        layer(.glow,      0.50, 0.81, 0.70, 0.14, "#EB7D3A", ".:~-+xo", 0.56, 0.95),
        layer(.bar,       0.50, 0.64, 0.106, 0.34, "#FFD99A", ".:;!|x0#%@", 0.52, 0.90),
        layer(.bar,       0.50, 0.47, 0.020, 0.09, "#FF9D43", ":|#",    0.30, 0.65),
        layer(.flame,     0.50, 0.31, 0.12, 0.31, "#FF831E", ".:+xoO08%@", 1.06, 0.80),
        layer(.flame,     0.50, 0.36, 0.074, 0.20, "#FFF6B8", ".:+xoO08%@", 1.06, 0.50)
    ])

    private static func make(_ background: String, _ layers: [SceneSpec.Layer]) -> Scene {
        try! Scene(SceneSpec(background: background, layers: layers))
    }

    private static func layer(
        _ kind: SceneSpec.Kind, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
        _ color: String, _ glyphs: String, _ speed: Double, _ density: Double
    ) -> SceneSpec.Layer {
        SceneSpec.Layer(kind: kind, x: x, y: y, width: width, height: height,
                        color: color, glyphs: glyphs, speed: speed, density: density)
    }
}
