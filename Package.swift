// swift-tools-version: 5.9
import PackageDescription

// LegbreakCore holds everything that turns settings into an FFmpeg command. It only needs Foundation,
// so it builds and tests on Linux too. The app itself is macOS-only (SwiftUI + AVKit).
var products: [Product] = [
    .library(name: "LegbreakCore", targets: ["LegbreakCore"]),
    .executable(name: "legbreak-matrix", targets: ["legbreak-matrix"]),
]

var targets: [Target] = [
    .target(name: "LegbreakCore"),
    .executableTarget(name: "legbreak-matrix", dependencies: ["LegbreakCore"]),
    .testTarget(name: "LegbreakCoreTests", dependencies: ["LegbreakCore"]),
]

#if os(macOS)
products.append(.executable(name: "Legbreak", targets: ["Legbreak"]))
targets += [
    .executableTarget(
        name: "Legbreak",
        dependencies: ["LegbreakCore"],
        linkerSettings: [.linkedFramework("AVKit")]
    ),
    .testTarget(
        name: "LegbreakTests",
        dependencies: ["Legbreak", "LegbreakCore"],
        exclude: ["Fixtures"]
    ),
]
#endif

let package = Package(
    name: "Legbreak",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
