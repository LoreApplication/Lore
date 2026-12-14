import XCTest
@testable import LoreCore

/// The nights-first Profile's words and small decisions: tabs, the list under the #1 hero, the
/// stats strip, the hero ticket, night-card thumbs and route, and the strip on a friend's night
/// you were tagged on.
final class ProfileLayoutTests: XCTestCase {

    // MARK: Tabs

    func testOwnAndFriendTabs() {
        XCTAssertEqual(ProfileTab.own.map(\.title), ["Nights", "Spots", "Map", "Stats"])
        XCTAssertEqual(ProfileTab.friend.map(\.title), ["Nights", "Spots", "Map"])
    }

    /// At accessibility sizes the tabs go two to a row, so none runs off the page.
    func testTabRowsAtAccessibilitySizes() {
        XCTAssertEqual(profileTabRows(ProfileTab.own), [[.nights, .spots], [.map, .stats]])
        XCTAssertEqual(profileTabRows(ProfileTab.friend), [[.nights, .spots], [.map]])
        XCTAssertEqual(profileTabRows(ProfileTab.own, perRow: 0), [[.nights], [.spots], [.map], [.stats]])
        XCTAssertEqual(profileTabRows([]), [])
        // Every tab, once, in order.
        XCTAssertEqual(profileTabRows(ProfileTab.own, perRow: 3).flatMap { $0 }, ProfileTab.own)
    }

    func testTabAccessibilityLabel() {
        XCTAssertEqual(ProfileTab.nights.accessibilityLabel(count: 24), "Nights, 24")
        XCTAssertEqual(ProfileTab.map.accessibilityLabel(count: nil), "Map")
    }

    // MARK: Nights list

    func testBestFirstSkipsTheHero() {
        XCTAssertEqual(profileListNightIds(rankedIds: ["a", "b", "c"], dates: [:], order: .best), ["b", "c"])
        XCTAssertEqual(profileListNightIds(rankedIds: ["a"], dates: [:], order: .best), [])
        XCTAssertEqual(profileListNightIds(rankedIds: [], dates: [:], order: .best), [])
    }

    func testNewestFirstSortsByDateAndKeepsRankOnTies() {
        let dates = ["a": "2026-12-06", "b": "2026-09-25", "c": "2026-12-10", "d": "2026-12-10", "e": "2026-11-21"]
        let ids = profileListNightIds(rankedIds: ["a", "b", "c", "d", "e"], dates: dates, order: .newest)
        XCTAssertEqual(ids, ["c", "d", "e", "b"])
    }

    func testOrderTitles() {
        XCTAssertEqual(ProfileNightsOrder.best.title, "Best first")
        XCTAssertEqual(ProfileNightsOrder.newest.title, "Newest first")
    }

    func testListMeta() {
        XCTAssertNil(profileListMeta(nightCount: 0))
        XCTAssertEqual(profileListMeta(nightCount: 1), "Your #1 is up top")
        XCTAssertEqual(profileListMeta(nightCount: 24), "Your #1 is up top · 23 more")
    }

    // MARK: Stats strip

    /// No streak cell: a streak shows only on the reveal (docs/emotion-guardrails.md, Streak).
    func testStatsStrip() {
        let cells = profileStatsStrip(nightCount: 24, spotCount: 61, best: 9.44, scoresVisible: true)
        XCTAssertEqual(cells.map(\.value), ["24", "61", "9.4"])
        XCTAssertEqual(cells.map(\.label), ["Nights", "Spots", "Best night"])
        XCTAssertEqual(cells[2].accessibilityLabel, "Best night, score 9.4")
        XCTAssertFalse(cells.contains { $0.label.lowercased().contains("streak") })
    }

    /// Profile night cards show a heart, never a like count (docs/emotion-guardrails.md, Profile).
    /// Reads the app's source from the repo, like `BadgeCatalogTests`, so it stays offline.
    func testNightCardFooterShowsNoLikeCount() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }   // LoreCoreTests, Tests, LoreCore, Packages, repo
        let file = url.appendingPathComponent("LoreApp/Views/ProfileParts.swift")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            throw XCTSkip("ProfileParts.swift not reachable from this test run")
        }
        XCTAssertTrue(text.contains("struct NightCardFooter"))
        XCTAssertFalse(text.contains("Text(\"\\(likes)\")"), "a night card shows its like count")
    }

    func testStatsStripSingularAndLocked() {
        let cells = profileStatsStrip(nightCount: 1, spotCount: 1, best: 8.0, scoresVisible: false)
        XCTAssertEqual(cells.map(\.label), ["Night", "Spot", "Best night"])
        XCTAssertEqual(cells[0].accessibilityLabel, "1 night")
        // Scores locked: no number.
        XCTAssertEqual(cells[2].value, "—")
    }

    func testFriendSummaryLine() {
        XCTAssertNil(friendSummaryLine(nights: 0, moreToLoad: false, spots: 0, best: nil, scoresVisible: true))
        XCTAssertEqual(friendSummaryLine(nights: 31, moreToLoad: false, spots: 74, best: 9.6, scoresVisible: true),
                       "31 nights · 74 spots · 9.6 best")
        XCTAssertEqual(friendSummaryLine(nights: 20, moreToLoad: true, spots: 40, best: 9.6, scoresVisible: false),
                       "20+ nights · 40 spots")
        XCTAssertEqual(friendSummaryLine(nights: 1, moreToLoad: false, spots: 1, best: nil, scoresVisible: true),
                       "1 night · 1 spot")
    }

    // MARK: Hero

    func testHeroChipTotal() {
        XCTAssertEqual(heroChipTotal(24), "of 24")
        XCTAssertNil(heroChipTotal(1))
        XCTAssertNil(heroChipTotal(nil))
    }

    func testHeroTicketDate() {
        let en = Locale(identifier: "en_US")
        let date = heroTicketDate("2026-12-06", locale: en)
        XCTAssertEqual(date.day, "Dec 6")
        XCTAssertEqual(date.year, "2026")
        let odd = heroTicketDate("last week", locale: en)
        XCTAssertEqual(odd.day, "last week")
        XCTAssertNil(odd.year)
    }

    func testTicketScoreAndLabel() {
        XCTAssertEqual(ticketScoreText(9.44, scoresVisible: true), "9.4")
        XCTAssertNil(ticketScoreText(9.4, scoresVisible: false))
        XCTAssertNil(ticketScoreText(nil, scoresVisible: true))
        XCTAssertEqual(ticketAccessibilityLabel(score: 9.4, scoresVisible: true, bandLabel: "Loved it"), "Score 9.4")
        XCTAssertEqual(ticketAccessibilityLabel(score: 9.4, scoresVisible: false, bandLabel: "Loved it"), "Loved it")
    }

    // MARK: Night card

    func testThumbs() {
        XCTAssertEqual(NightThumbs(photoCount: 0), NightThumbs(photoCount: 0, limit: 4))
        XCTAssertEqual(NightThumbs(photoCount: 0).shown, 0)
        XCTAssertEqual(NightThumbs(photoCount: 3).shown, 3)
        XCTAssertEqual(NightThumbs(photoCount: 3).more, 0)
        XCTAssertEqual(NightThumbs(photoCount: 4).more, 0)
        XCTAssertEqual(NightThumbs(photoCount: 9).shown, 4)
        XCTAssertEqual(NightThumbs(photoCount: 9).more, 5)
    }

    func testRouteStartTime() {
        XCTAssertEqual(routeStartTime(20 * 60), "8 PM")
        XCTAssertEqual(routeStartTime(19 * 60 + 30), "7:30 PM")
        XCTAssertEqual(routeStartTime(15), "12:15 AM")
        XCTAssertEqual(routeStartTime(25 * 60), "1 AM")
    }

    func testRouteSpokenLabel() {
        let stops = [RouteStop(name: "Los Tacos No. 1", starred: false), RouteStop(name: "Dante", starred: true)]
        XCTAssertEqual(routeSpokenLabel(start: "8 PM", stops: stops),
                       "8 PM, Los Tacos No. 1, then Dante, the highlight.")
        XCTAssertEqual(routeSpokenLabel(start: nil, stops: []), "")
    }

    // MARK: Tagged strip

    func testTaggedStripBeforeRanking() {
        let strip = taggedNightStrip(copyId: nil, rankedIds: ["a"], score: nil, scoresVisible: true)
        XCTAssertEqual(strip, .rankIt)
        XCTAssertEqual(strip.lead, "You were there.")
        XCTAssertEqual(strip.action, "Rank it too")
    }

    func testTaggedStripAfterRanking() {
        let strip = taggedNightStrip(copyId: "C2", rankedIds: ["a", "c2", "b"], score: 9.12, scoresVisible: true)
        XCTAssertEqual(strip, .ranked(rank: 2, score: "9.1"))
        XCTAssertEqual(strip.lead, "You ranked it #2 · 9.1")
        XCTAssertEqual(strip.action, "Compare your ranks")
    }

    func testTaggedStripCopyNotOnThisPhone() {
        let strip = taggedNightStrip(copyId: "zz", rankedIds: ["a"], score: nil, scoresVisible: false)
        XCTAssertEqual(strip.lead, "You ranked it.")
        let locked = taggedNightStrip(copyId: "a", rankedIds: ["a"], score: 9.0, scoresVisible: false)
        XCTAssertEqual(locked.lead, "You ranked it #1")
    }
}
