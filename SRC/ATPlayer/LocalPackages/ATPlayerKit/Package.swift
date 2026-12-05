// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ATPlayerKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "PlayerApplication", targets: ["PlayerApplication"]),
        .library(name: "PlaybackActivity", targets: ["PlaybackActivity"]),
        .library(name: "AppLocalization", targets: ["AppLocalization"])
    ],
    dependencies: [
        .package(path: "../RadioNoiseKit"),
        .package(path: "../RetroInterferenceKit")
    ],
    targets: [
        .target(name: "AppLocalization", resources: [.process("Resources")]),
        .target(name: "LibraryDomain"),
        .target(name: "FolderDomain", dependencies: ["AppLocalization"]),
        .target(name: "FolderFeature", dependencies: ["AppLocalization", "FolderDomain"]),
        .target(name: "PlaybackDomain", dependencies: ["AppLocalization"]),
        .target(name: "PlaybackActivity"),
        .target(name: "RadioDSP", dependencies: [
            .product(name: "RadioNoiseKit", package: "RadioNoiseKit")
        ], publicHeadersPath: "include"),
        .target(name: "PlayerInfrastructure", dependencies: [
            "AppLocalization", "LibraryDomain", "PlaybackDomain", "PlaybackActivity", "FolderDomain", "RadioDSP",
            .product(name: "RadioNoiseAssets", package: "RadioNoiseKit")
        ]),
        .target(name: "PlayerFeature", dependencies: ["AppLocalization", "LibraryDomain", "PlaybackDomain", "FolderDomain",
            .product(name: "RetroInterferenceCore", package: "RetroInterferenceKit"),
            .product(name: "RetroInterferenceMotion", package: "RetroInterferenceKit"),
            .product(name: "RetroInterferenceVisual", package: "RetroInterferenceKit")],
                resources: [.process("Resources")]),
        .target(name: "PlayerApplication", dependencies: ["AppLocalization", "PlayerFeature", "FolderFeature", "FolderDomain", "PlayerInfrastructure", "PlaybackDomain"]),
        .target(name: "LegacyPlaylistFixture", path: "Tests/LegacyPlaylistFixture"),
        .testTarget(name: "AppLocalizationTests", dependencies: ["AppLocalization"]),
        .testTarget(name: "PlaybackActivityTests", dependencies: ["PlaybackActivity"]),
        .testTarget(name: "PlayerInfrastructureTests", dependencies: ["PlayerInfrastructure", "PlayerFeature", "LibraryDomain", "FolderDomain", "LegacyPlaylistFixture", "RadioDSP"], resources: [.copy("Fixtures")]),
        .testTarget(name: "PlayerFeatureTests", dependencies: ["PlayerFeature", "PlaybackDomain", "LibraryDomain", "FolderDomain",
            .product(name: "RetroInterferenceCore", package: "RetroInterferenceKit")]),
        .testTarget(name: "FolderFeatureTests", dependencies: ["FolderFeature", "FolderDomain"])
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
