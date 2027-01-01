import Foundation
import XCTest
import LoreCore

/// Regressions for the streak guardrail (docs/emotion-guardrails.md, Streak). Ben, Dec 17 2026:
/// "I want streaks on the weekly recap and yearly review". Streaks show on the profile, the
/// reveal, the weekly recap (the card on Nights, the recap sheet and its share image) and Year in
/// Review. This replaces the Dec 14 profile-only rule. The other streak rules stay: weeks not
/// days, a silent reset, no streak pushes and no streak on the feed. Reads the app's source from
/// the repo, like `BadgeCatalogTests`, so it stays offline.
final class GuardrailRegressionTests: XCTestCase {

    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        return url
    }()

    private func text(_ path: String) throws -> String {
        let url = Self.repoRoot.appendingPathComponent(path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("\(path) not reachable from this test run")
        }
        return text
    }

    /// The file's lines that aren't `//` comments.
    private func codeLines(_ path: String) throws -> [String] {
        try text(path).components(separatedBy: "\n").filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }
    }

    private func code(_ path: String) throws -> String {
        try codeLines(path).joined(separator: "\n")
    }

    // MARK: Weekly recap

    /// The recap card's footer draws the streak line, and the sheet and the share image pass the
    /// streak into it.
    func testWeeklyRecapShowsTheStreak() throws {
        let recap = try code("LoreApp/Views/WeeklyRecapView.swift")
        XCTAssertTrue(recap.contains("RankFunCopy.streak(weeks:"), "the recap card's streak line is gone")
        XCTAssertTrue(recap.contains("Self.streakLine(streak)"), "the recap card's footer doesn't draw the streak")
        XCTAssertTrue(recap.contains("WeeklyRecapCard(recap: recap, streak: streak)"),
                      "the sheet or the share image doesn't pass the streak to the card")
        XCTAssertTrue(recap.contains("static func shareImage(recap: WeeklyRecap, streak: Int?"),
                      "the share image doesn't take the streak")
        XCTAssertTrue(recap.contains("streak: recapStreak(for: $0)"), "the week's numbers don't count the streak")
        XCTAssertTrue(try code("LoreApp/Views/FeedView.swift").contains("WeeklyRecapView(recap: week.recap, streak: week.streak"),
                      "the recap sheet doesn't get the streak")
    }

    /// One recap a week, on the feed (Noah and Ben, Dec 28 2026), and no streak there: it's in the sheet.
    func testThereIsOneRecapAndNoStreakOnTheFeed() throws {
        let nights = try code("LoreApp/Views/NightsView.swift")
        XCTAssertFalse(nights.contains("WeeklyRecapView(") || nights.contains("lastWeekRecap"), "a second recap on Nights")
        let feed = try code("LoreApp/Views/FeedView.swift")
        XCTAssertEqual(feed.components(separatedBy: "WeekRecapCard(").count, 2, "the feed has one recap")
        let card = try code("LoreApp/Views/WeekRhythmViews.swift")
        XCTAssertFalse(card.lowercased().contains("streak"), "no streak on the feed")
    }

    /// The recap and the reveal count the streak the same way, from the nights in the library
    /// only: nights out. "Stayed in" is gone (Noah, Dec 19 2026), so nothing else keeps a week.
    func testRecapAndRevealStreaksCountNightsOutOnly() throws {
        let recap = try code("LoreApp/Views/WeeklyRecapView.swift")
        XCTAssertTrue(recap.contains("recapWeekStreak(nightDates: db.evenings.values.map(\\.date), weekEnd: recap.weekEnd)"),
                      "AppModel.recapStreak(for:) must count the library's nights only")
        let reveal = try code("LoreApp/RankSession.swift")
        XCTAssertTrue(reveal.contains("recapWeekStreak(nightDates: work.evenings.values.map(\\.date), weekEnd: flowDate)"),
                      "the reveal's streak must count the library's nights only")
        for (path, source) in [("WeeklyRecapView.swift", recap), ("RankSession.swift", reveal)] {
            XCTAssertFalse(source.contains("NightsInStore") || source.contains("nightsInDates"),
                           "\(path): the streak counts nights out only")
        }
    }

    /// "Stayed in" is out of the app: no view, sheet, store or copy for it in any app or LoreCore
    /// source (comments aside).
    func testStayedInIsGoneFromTheApp() throws {
        let fm = FileManager.default
        var checked = 0
        for dir in ["LoreApp", "Packages/LoreCore/Sources"] {
            let root = Self.repoRoot.appendingPathComponent(dir)
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: nil) else {
                throw XCTSkip("\(dir) not reachable from this test run")
            }
            for case let url as URL in files where url.pathExtension == "swift" {
                let text = try String(contentsOf: url, encoding: .utf8)
                let source = text.components(separatedBy: "\n")
                    .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                    .joined(separator: "\n")
                checked += 1
                for banned in ["\"Stayed in", "Nights in count", "Recharged.", "NightsInStore", "StayedInSheet",
                               "NightInKind", "saveNightIn"] {
                    XCTAssertFalse(source.contains(banned), "\(dir)/…/\(url.lastPathComponent) still has \(banned)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 0, "no app source was read")
    }

    /// The streak line reads "N-week streak" from 2 weeks on and is absent below 2.
    func testStreakLineWording() {
        XCTAssertNil(RankFunCopy.streak(weeks: 0))
        XCTAssertNil(RankFunCopy.streak(weeks: 1))
        XCTAssertEqual(RankFunCopy.streak(weeks: 2), "2-week streak")
        XCTAssertEqual(RankFunCopy.streak(weeks: 7), "7-week streak")
    }

    // MARK: Blocks

    /// Someone blocked while a page of the feed loads: every page is checked again once it's in, the
    /// first one too. It used to bring their cards back.
    func testEveryFeedPageLeavesOutSomeoneBlockedWhileItLoaded() throws {
        let feed = try codeLines("LoreApp/Views/FeedView.swift").map { $0.trimmingCharacters(in: .whitespaces) }
        let first = try XCTUnwrap(feed.firstIndex(of: "posts = page"), "the first page is put on screen elsewhere now")
        XCTAssertEqual(feed[first + 1], "hideBlocked()")
        let next = try XCTUnwrap(feed.firstIndex(of: "posts.append(contentsOf: fresh)"), "later pages are added elsewhere now")
        XCTAssertTrue(feed[next...].prefix(5).contains("hideBlocked()"))
    }

    // MARK: Year in Review

    func testYearInReviewShowsTheLongestWeeklyStreak() throws {
        let year = try code("LoreApp/Views/YearInReviewView.swift")
        XCTAssertTrue(year.contains("\"Longest weekly streak\""), "Year in Review lost its streak tile")
        XCTAssertTrue(year.contains("StatCard(icon: \"flame\", label: Self.streakTileLabel"),
                      "the streak tile should use the flame icon")
        XCTAssertTrue(year.contains("st.longestStreak"), "the streak tile should show the year's longest streak")
    }

    // MARK: Rules that stay

    /// No streak on the feed, and no streak pushes.
    func testNoStreakOnTheFeedOrInPushes() throws {
        for path in ["LoreApp/Views/FeedView.swift", "LoreApp/PushNotifications.swift"] {
            let hits = try codeLines(path).filter { $0.contains("\"") && $0.lowercased().contains("streak") }
            XCTAssertTrue(hits.isEmpty, "\(path) shows a streak:\n" + hits.joined(separator: "\n"))
        }
    }

    /// The guardrail doc says where streaks show now and keeps the other streak rules.
    func testGuardrailDocSaysWhereStreaksShow() throws {
        let doc = try text("docs/emotion-guardrails.md")
        XCTAssertFalse(doc.contains("profile only"), "the Dec 14 profile-only rule was replaced on Dec 17 2026")
        XCTAssertTrue(doc.contains("Dec 17 2026"), "the doc should date Ben's Dec 17 decision")
        for surface in ["**profile**", "**reveal**", "**weekly recap**", "**Year in Review**", "share image"] {
            XCTAssertTrue(doc.contains(surface), "the doc's Streak section should name \(surface)")
        }
        XCTAssertTrue(doc.contains("Weeks, not days"), "weeks, not days")
        XCTAssertTrue(doc.contains("A miss resets silently"), "a miss resets silently")
        XCTAssertTrue(doc.contains("No streak pushes, and no streak on the feed"), "no streak pushes or feed streaks")
    }

    /// The Ranking section's tap caps match the code (`LogRankCaps.standard`). The doc said 4 per
    /// stop and 12 per log after the code had moved to 2 and 10.
    func testGuardrailDocTapCapsMatchLogRankCaps() throws {
        let doc = try text("docs/emotion-guardrails.md")
        let caps = LogRankCaps.standard
        XCTAssertTrue(doc.contains("**\(caps.perStop) taps per stop**"), "the doc's per-stop cap should be \(caps.perStop)")
        XCTAssertTrue(doc.contains("**\(caps.perLog) for the whole log**"), "the doc's per-log cap should be \(caps.perLog)")
        XCTAssertTrue(doc.contains("`LogRankCaps`"), "the doc should name the code it follows")
    }

    /// Contacts, location and notifications left sign-up (Noah, Dec 30 2026), and a no is always fine.
    func testGuardrailDocAsksForEachPermissionWhenItIsFirstUseful() throws {
        let doc = try text("docs/emotion-guardrails.md")
        XCTAssertTrue(doc.contains("Contacts, location and notifications aren't asked for at sign-up"))
        XCTAssertFalse(doc.contains("Permissions are asked during onboarding"), "the order at sign-up was replaced")
        XCTAssertTrue(doc.contains("the first time someone searches for a place"), "location")
        XCTAssertTrue(doc.contains("the first time Lore is opened on a night out"), "notifications")
        XCTAssertTrue(doc.contains("**Always** and motion wait for the first night"), "one location ask before that")
        XCTAssertTrue(doc.contains("a page before an iOS prompt never has a way past the prompt"), "App Review 5.1.1(iv)")
        XCTAssertTrue(doc.contains("says that no is fine"), "a no is always fine, and said")
    }
}
