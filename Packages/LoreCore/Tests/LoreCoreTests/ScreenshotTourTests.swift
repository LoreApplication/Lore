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
    private func defaultScreens() throws -> [String] { try screens(in: "DEFAULT_SCREENS") }

    /// The names in one of the script's lists: `DEFAULT_SCREENS`, or `XL_SCREENS` (only shot at the
    /// accessibility sizes).
    private func screens(in list: String) throws -> [String] {
        let script = try text("scripts/ci-screenshots.sh")
        guard let start = script.range(of: "\n\(list)=\""),
              let end = script.range(of: "\"", range: start.upperBound..<script.endIndex) else {
            XCTFail("no \(list) in scripts/ci-screenshots.sh")
            return []
        }
        return script[start.upperBound..<end.lowerBound]
            .split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
    }

    /// The #335 audit found no picture of the weekly recap, Year in Review or ranking, so nobody
    /// could see that streaks show on the recap card, its sheet, the image it shares and Year in
    /// Review (Ben, Dec 17 2026). They're shot on every PR, at standard and XL text.
    func testTheRecapYearAndRankingAreInTheTour() throws {
        let screens = try defaultScreens()
        let harness = try text("LoreApp/LoreApp.swift")
        for name in ["rank-recapcard", "rank-recap", "rank-recapimage", "rank-year", "rank-reveal",
                     "rank-board-top10", "rank-profile-top10", "rank-gut", "rank-showdown", "rank-compare",
                     "rank-night"] {
            XCTAssertTrue(screens.contains(name), "\(name) isn't shot on PRs")
            let view = String(name.split(separator: "-")[1])
            XCTAssertTrue(harness.contains("\"\(view)\""), "\(name) isn't a harness screen")
        }
    }

    /// Each XL-only shot is a further page (`@2`) of a screen that is also shot from the top, and
    /// no screen is shot twice.
    func testXLPagesAreOfScreensInTheTour() throws {
        let standard = try defaultScreens()
        let xl = try screens(in: "XL_SCREENS")
        XCTAssertFalse(xl.isEmpty)
        XCTAssertEqual(Set(standard + xl).count, standard.count + xl.count, "a screen is listed twice")
        for name in xl {
            let parts = name.split(separator: "@")
            XCTAssertEqual(parts.count, 2, "\(name) has no page")
            XCTAssertTrue(standard.contains(String(parts[0])), "\(name)'s first page isn't shot")
        }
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

    /// Log a night v2: every step of the approved mockup is shot on PRs (dark, plus the light
    /// ones the mockup shows), and each is a step of the harness's LogNightShotScreen.
    func testEveryLogANightStepIsInTheTour() throws {
        let screens = try defaultScreens()
        let shots = try text("LoreApp/Views/LogNightRitual.swift")
        let harness = try text("LoreApp/LoreApp.swift")
        XCTAssertTrue(harness.contains("LogNightShotScreen.screens.contains(name)"), "not in the harness")
        let steps = ["sun", "stars", "stops", "named", "guess", "add", "nophotos", "gut", "gut-guess",
                     "showdown", "faceoff", "reveal", "reveal-good", "reveal-meh", "reveal-reduce",
                     "who", "who-added", "end"]
        for step in steps {
            XCTAssertTrue(screens.contains("lognight-\(step)-dark"), "lognight-\(step)-dark isn't shot on PRs")
            XCTAssertTrue(shots.contains("\"\(step)\""), "\(step) isn't a LogNightShotScreen step")
        }
        for light in ["stops", "gut", "reveal", "end"] {
            XCTAssertTrue(screens.contains("lognight-\(light)"), "lognight-\(light) isn't shot on PRs")
        }
    }
}
