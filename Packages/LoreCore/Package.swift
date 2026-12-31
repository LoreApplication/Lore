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
        // Hydra V2 is apart from it on purpose: Deepvision never links the face count, and neither do
        // the widget, the clip and the share sheet. Only the app does.
        .library(name: "Hydra", targets: ["Hydra"]),
        // The Deepvision test harness, for a Mac's command line (docs/deepvision-harness.md):
        //   swift run --package-path Packages/LoreCore DeepvisionHarness <photo-folder>
        .executable(name: "DeepvisionHarness", targets: ["DeepvisionHarness"]),
    ],
    targets: [
        // Resources: bundled data files, read with `Bundle.module` (nyc-recommendations.json).
        .target(name: "LoreCore", resources: [.process("Resources")]),
        // Deepvision V6's on-device reading of a photo (words, scene, sharpness, EXIF) with Apple's
        // Vision and ImageIO. Shared by the app and the harness. No UIKit, no network, no faces.
        .target(name: "DeepvisionVision", dependencies: ["LoreCore"]),
        .executableTarget(name: "DeepvisionHarness", dependencies: ["LoreCore", "DeepvisionVision"]),
        // Hydra V2: how many faces are in a photo, on the phone. It depends on nothing here, and no other
        // target may depend on it (HydraBoundaryTests). Deepvision's scorer is in LoreCore, so not on LoreCore.
        .target(name: "Hydra"),
        // Test resources: sample files read with `Bundle.module` (a Google Takeout zip for Maps import).
        .testTarget(name: "LoreCoreTests", dependencies: ["LoreCore"], resources: [.copy("Resources")]),
        .testTarget(name: "DeepvisionVisionTests", dependencies: ["LoreCore", "DeepvisionVision"]),
        // The count, and the wall between it and Deepvision and everything that sends.
        .testTarget(name: "HydraTests", dependencies: ["Hydra"]),
    ],
    swiftLanguageVersions: [.v5]
)
