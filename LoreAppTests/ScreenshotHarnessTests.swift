import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The screenshot harness's pages (`people-list@2`) and its recap, Year in Review and ranking
/// screens, which the #335 audit found missing. Offline: made-up data only.
@MainActor
final class ScreenshotHarnessTests: XCTestCase {

    func testAPageIsReadOffTheEndOfAScreensName() {
        XCTAssertEqual(ShotPage("people-list").screen, "people-list")
        XCTAssertEqual(ShotPage("people-list").page, 1)
        XCTAssertEqual(ShotPage("people-list@2").screen, "people-list")
        XCTAssertEqual(ShotPage("people-list@2").page, 2)
        XCTAssertEqual(ShotPage("share-end-dark@3").screen, "share-end-dark")
        XCTAssertEqual(ShotPage("who@0").page, 1)
        XCTAssertEqual(ShotPage("who@x").screen, "who@x")
        // RankShotScreen reads its own page.
        XCTAssertEqual(ShotPage("rank-year@3").screen, "rank-year@3")
        XCTAssertEqual(RankShotScreen.Shot("rank-year@3")?.page, 3)
    }

    /// The recap shots' account went out last week on a run of weeks, so the card, the sheet and the
    /// shared image all show the streak line (Ben, Dec 17 2026).
    func testTheRecapShotsHaveAStreakToShow() throws {
        let model = AppModel()
        model.db = RankShotScreen.demoDatabase()
        let recap = try XCTUnwrap(model.lastWeekRecap())
        let streak = model.recapStreak(for: recap)
        XCTAssertGreaterThanOrEqual(streak, 2)
        XCTAssertNotNil(WeeklyRecapCard.streakLine(streak))
        XCTAssertNotNil(WeeklyRecapView.shareImage(recap: recap, streak: streak, colorScheme: .light, scale: 1))
    }

    func testEachRankingShotOpensOnItsOwnStep() throws {
        let db = RankShotScreen.demoDatabase()
        let gut = try XCTUnwrap(RankShotScreen.demoRanking(view: "gut", db: db)?.ranker?.step)
        guard case .gut = gut else { return XCTFail("gut opens on \(gut)") }
        let showdown = try XCTUnwrap(RankShotScreen.demoRanking(view: "showdown", db: db)?.ranker?.step)
        guard case .showdown = showdown else { return XCTFail("showdown opens on \(showdown)") }
        let compare = try XCTUnwrap(RankShotScreen.demoRanking(view: "compare", db: db)?.ranker?.step)
        guard case .compare = compare else { return XCTFail("compare opens on \(compare)") }
        let night = try XCTUnwrap(RankShotScreen.demoRanking(view: "night", db: db))
        let nightStep = try XCTUnwrap(night.ranker?.step)
        guard case .night = nightStep else { return XCTFail("night opens on \(nightStep)") }
        XCTAssertNil(RankShotScreen.demoRanking(view: "recap", db: db))
    }

    /// `profile-v2-nights-pinned-dark` stayed at the top of Profile at XL: the nights start below the first
    /// screen there, and scrolling to one that isn't built does nothing. The real screen, at the sizes that
    /// broke, ends with the slim card and the tabs at the top and one of Lately's nights part way behind them.
    func testThePinnedTabsShotReachesTheNightsAtLargeText() throws {
        let before = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        defer { before?.makeKey() }
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let shot = ProfileV2ShotScreen(name: "profile-v2-nights-pinned-dark", auth: AuthModel())
            try ScreenElements.onScreen(shot, size: size, height: XLLayoutProbe.phone.height) { root in
                // `ShotPage` scrolls the key window's page.
                root.window?.makeKey()
                var seen = "nothing"
                @MainActor func isPinnedOverANight() -> Bool {
                    let elements = ScreenElements.elements(in: root)
                    guard let gallery = ScreenElements.button("Gallery", in: elements)?.accessibilityFrame else {
                        seen = "no Gallery tab: \(ScreenElements.labels(elements).prefix(12))"
                        return false
                    }
                    let slim = elements.contains { $0.accessibilityHint == "Back to the top" }
                    let nights = elements.filter { ($0.accessibilityLabel ?? "").hasPrefix("Lately, ") }
                        .map(\.accessibilityFrame)
                    seen = "slim card \(slim), Gallery \(gallery), nights \(nights)"
                    return slim && nights.contains { $0.minY < gallery.maxY - 1 && $0.maxY > gallery.maxY + 1 }
                }
                // There, and still there a second and a half later: it ends here.
                let deadline = Date().addingTimeInterval(20)
                var since: Date?
                while Date() < deadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
                    guard isPinnedOverANight() else { since = nil; continue }
                    let start = since ?? Date()
                    since = start
                    if Date().timeIntervalSince(start) >= 1.5 { return }
                }
                XCTFail("\(size): the shot isn't scrolled to the pinned tabs (\(seen))")
            }
        }
    }
}
