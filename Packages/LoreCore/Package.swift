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
        .library(name: "LoreCore", targets: ["LoreCore"]),
    ],
    targets: [
        // Resources: bundled data files, read with `Bundle.module` (nyc-recommendations.json).
        .target(name: "LoreCore", resources: [.process("Resources")]),
        // Test resources: sample files read with `Bundle.module` (a Google Takeout zip for Maps import).
        .testTarget(name: "LoreCoreTests", dependencies: ["LoreCore"], resources: [.copy("Resources")]),
    ],
    swiftLanguageVersions: [.v5]
)
