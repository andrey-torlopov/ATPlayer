// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RetroInterferenceKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "RetroInterferenceCore", targets: ["RetroInterferenceCore"]),
        .library(name: "RetroInterferenceMotion", targets: ["RetroInterferenceMotion"]),
        .library(name: "RetroInterferenceVisual", targets: ["RetroInterferenceVisual"])
    ],
    targets: [
        .target(name: "RetroInterferenceCore"),
        .target(name: "RetroInterferenceMotion", dependencies: ["RetroInterferenceCore"]),
        .target(name: "RetroInterferenceVisual", resources: [.process("Resources")]),
        .testTarget(name: "RetroInterferenceCoreTests", dependencies: ["RetroInterferenceCore"]),
        .testTarget(name: "RetroInterferenceVisualTests", dependencies: ["RetroInterferenceVisual"])
    ],
    swiftLanguageModes: [.v5]
)
