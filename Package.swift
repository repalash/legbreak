// swift-tools-version: 5.9
import PackageDescription

// LegbreakCore holds the settings, presets and the FFmpeg command builder. It only needs Foundation,
// so it builds and tests on Linux too. LegbreakEngine converts with AVFoundation instead of FFmpeg, for the
// iPhone and iPad app in iOS/. The Mac app is macOS-only (SwiftUI + AVKit).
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
products.append(.library(name: "LegbreakEngine", targets: ["LegbreakEngine"]))
products.append(.library(name: "LegbreakUI", targets: ["LegbreakUI"]))
targets += [
    .target(name: "LegbreakEngine", dependencies: ["LegbreakCore"]),
    // SwiftUI pieces shared by the Mac and iPhone apps
    .target(name: "LegbreakUI", dependencies: ["LegbreakCore"]),
    .testTarget(name: "LegbreakEngineTests", dependencies: ["LegbreakEngine", "LegbreakCore"]),
    .executableTarget(
        name: "Legbreak",
        dependencies: ["LegbreakCore", "LegbreakUI"],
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
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    targets: targets
)
