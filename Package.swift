// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Glyphscape",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "glyphscape", targets: ["Glyphscape"])],
    targets: [
        .target(name: "GlyphscapeCore", resources: [.process("Resources")]),
        .executableTarget(name: "Glyphscape", dependencies: ["GlyphscapeCore"]),
        .testTarget(name: "GlyphscapeCoreTests", dependencies: ["GlyphscapeCore"])
    ]
)
