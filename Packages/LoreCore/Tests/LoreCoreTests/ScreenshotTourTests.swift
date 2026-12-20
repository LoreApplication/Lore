import Foundation
import XCTest

/// The PR screenshot tour (`DEFAULT_SCREENS` in scripts/ci-screenshots.sh) shoots the screens a PR
/// changes. #292 review S1: Settings > Privacy's "Link my nights with friends automatically" (on,
/// and after a failed save) wasn't in it. Reads the repo's files, like `GuardrailRegressionTests`,
/// so it stays offline.
final class ScreenshotTourTests: XCTestCase {

    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        return url
    }()

    private func text(_ path: String) throws -> String {
        guard let text = try? String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8) else {
            throw XCTSkip("\(path) not reachable from this test run")
        }
        return text
    }

    /// The names in the script's `DEFAULT_SCREENS="…"`.
    private func defaultScreens() throws -> [String] {
        let script = try text("scripts/ci-screenshots.sh")
        guard let start = script.range(of: "DEFAULT_SCREENS=\""),
              let end = script.range(of: "\"", range: start.upperBound..<script.endIndex) else {
            XCTFail("no DEFAULT_SCREENS in scripts/ci-screenshots.sh")
            return []
        }
        return script[start.upperBound..<end.lowerBound]
            .split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
    }

    func testTheAutoLinkSettingIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["overlap-settings", "overlap-settings-failed"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The new-user empty states (Dec 17) are shot on PRs at standard and XL text, and each is a
    /// harness screen.
    func testTheEmptyStatesAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift") + text("LoreApp/Views/EmptyStateScreenshots.swift")
        for name in ["feed-quiet", "feed-quiet-own", "empty-profile-nights", "empty-profile-gallery",
                     "empty-profile-gallery-solo", "empty-activity", "empty-contacts-none", "empty-contacts-off"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }

    /// The invite loop (Dec 19): "Who was there?" (returning, added, new user, picked contacts,
    /// light and dark) and the ask rows are shot on PRs, and each is a harness screen.
    func testTheInviteLoopIsInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/Views/WhoSuggestions.swift") + text("LoreApp/Views/NightAsks.swift")
        for name in ["invite-who", "invite-who-dark", "invite-who-light", "invite-who-added", "invite-who-new", "invite-who-new-picked", "invite-who-new-dark", "invite-who-story-hint", "invite-activity-ask", "invite-activity-ask-light", "invite-night-ask", "invite-night-asked", "invite-night-ask-light"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            XCTAssertTrue(harness.contains("\"\(name)\""), "\(name) isn't a harness screen")
        }
    }
}
