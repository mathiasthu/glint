// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glint",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GlintCore"),
        .executableTarget(name: "Glint", dependencies: ["GlintCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "GlintCoreTests", dependencies: ["GlintCore"]),
    ]
)
