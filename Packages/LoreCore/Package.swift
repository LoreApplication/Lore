// swift-tools-version:5.9
// LoreCore: Lore's pure logic (scores, ranking, leaderboards, invite text, date labels).
// No UI, no network, no database calls, so its tests run on a Mac in seconds:
//   swift test --package-path Packages/LoreCore
// The app links the LoreCore library; see AGENTS.md, "How to run the tests".

import PackageDescription

let package = Package(
    name: "LoreCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v13),
    ],
    products: [
        // DeepvisionVision rides along in the same product, so the app can `import DeepvisionVision`
        // without a second package product in the Xcode project.
        .library(name: "LoreCore", targets: ["LoreCore", "DeepvisionVision"]),
        // The Deepvision test harness, for a Mac's command line (docs/deepvision-harness.md):
        //   swift run --package-path Packages/LoreCore DeepvisionHarness <photo-folder>
        .executable(name: "DeepvisionHarness", targets: ["DeepvisionHarness"]),
    ],
    targets: [
        // Resources: bundled data files, read with `Bundle.module` (nyc-recommendations.json).
        .target(name: "LoreCore", resources: [.process("Resources")]),
        // Deepvision's on-device reading of a photo (words, faces, sharpness, EXIF) with Apple's
        // Vision and ImageIO. Shared by the app and the harness. No UIKit, no network.
        .target(name: "DeepvisionVision", dependencies: ["LoreCore"]),
        .executableTarget(name: "DeepvisionHarness", dependencies: ["LoreCore", "DeepvisionVision"]),
        // Test resources: sample files read with `Bundle.module` (a Google Takeout zip for Maps import).
        .testTarget(name: "LoreCoreTests", dependencies: ["LoreCore"], resources: [.copy("Resources")]),
        .testTarget(name: "DeepvisionVisionTests", dependencies: ["LoreCore", "DeepvisionVision"]),
    ],
    swiftLanguageVersions: [.v5]
)
