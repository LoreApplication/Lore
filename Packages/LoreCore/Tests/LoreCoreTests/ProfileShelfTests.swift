import XCTest
@testable import LoreCore

/// A profile's Nights tab: the #1 card, Lately, the next few ranked nights, and a friend's #1 from
/// the server.
final class ProfileShelfTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    // MARK: Lately

    func testLatelyIsTheNewestThreeWithoutTheTopNight() {
        let nights = [ShelfCandidate(id: "a", day: "2026-11-21"), ShelfCandidate(id: "b", day: "2026-12-12"),
                      ShelfCandidate(id: "c", day: "2026-12-05"), ShelfCandidate(id: "d", day: "2026-12-10"),
                      ShelfCandidate(id: "e", day: "2026-10-01")]
        XCTAssertEqual(ProfileShelf.lately(nights, excluding: nil), ["b", "d", "c"])
        // The #1 on the card isn't shown twice.
        XCTAssertEqual(ProfileShelf.lately(nights, excluding: "D"), ["b", "c", "a"])
        XCTAssertEqual(ProfileShelf.lately(nights, excluding: "b", limit: 2), ["d", "c"])
        XCTAssertEqual(ProfileShelf.lately([], excluding: nil), [])
    }

    func testLatelyNeverShowsPrivateNights() {
        let nights = [ShelfCandidate(id: "a", day: "2026-12-12", isPrivate: true),
                      ShelfCandidate(id: "b", day: "2026-12-10"),
                      ShelfCandidate(id: "c", day: "2026-12-01", isPrivate: true)]
        XCTAssertEqual(ProfileShelf.lately(nights, excluding: nil), ["b"])
    }

    func testLatelyKeepsOrderOnTheSameDayAndDropsRepeats() {
        let nights = [ShelfCandidate(id: "a", day: "2026-12-12"), ShelfCandidate(id: "b", day: "2026-12-12"),
                      ShelfCandidate(id: "A", day: "2026-12-12")]
        XCTAssertEqual(ProfileShelf.lately(nights, excluding: nil), ["a", "b"])
    }

    func testLatelyLook() {
        XCTAssertEqual(ProfileShelf.latelyLook(count: 0, accessibilitySize: false), .none)
        XCTAssertEqual(ProfileShelf.latelyLook(count: 1, accessibilitySize: false), .single)
        XCTAssertEqual(ProfileShelf.latelyLook(count: 3, accessibilitySize: false), .swipe)
        XCTAssertEqual(ProfileShelf.latelyLook(count: 1, accessibilitySize: true), .single)
        XCTAssertEqual(ProfileShelf.latelyLook(count: 3, accessibilitySize: true), .list)
    }

    // MARK: The next few ranked nights

    private func rows(_ ranked: [String], top: String?, lately: [String] = [], landed: String? = nil) -> TopRows {
        ProfileShelf.topRows(rankedIds: ranked, topId: top, lately: lately, landed: landed)
    }

    func testAHandfulThenAllNights() {
        let ranked = (1...200).map { "n\($0)" }
        XCTAssertEqual(rows(ranked, top: "n1", lately: ["n9", "n40", "n2"]),
                       TopRows(nightIds: ["n2", "n3", "n4", "n5"], hasMore: true))
        // Exactly the top 5: nothing more to open.
        XCTAssertEqual(rows(Array(ranked.prefix(5)), top: "N1", lately: ["n5"]),
                       TopRows(nightIds: ["n2", "n3", "n4", "n5"], hasMore: false))
    }

    func testNothingIsShownTwiceOnANewAccount() {
        let none = TopRows(nightIds: [], hasMore: false)
        XCTAssertEqual(rows([], top: nil), none)
        XCTAssertEqual(rows(["a"], top: "a"), none)
        XCTAssertEqual(rows(["a", "b"], top: "a", lately: ["B"]), none)
        XCTAssertEqual(rows(["a", "b", "c", "d"], top: "a", lately: ["d", "b", "c"]), none)
        // A private night is never on Lately, so it needs its row.
        XCTAssertEqual(rows(["a", "b"], top: "a"), TopRows(nightIds: ["b"], hasMore: false))
    }

    func testAHiddenTopNightIsNotPutFirstInstead() {
        XCTAssertEqual(rows(["a", "b", "c"], top: nil, lately: []), TopRows(nightIds: ["b", "c"], hasMore: false))
    }

    func testANightJustLoggedAlwaysHasAPlace() {
        let ranked = (1...30).map { "n\($0)" }
        // Far down the ranking: after the handful, in ranking order.
        XCTAssertEqual(rows(ranked, top: "n1", landed: "N20"),
                       TopRows(nightIds: ["n2", "n3", "n4", "n5", "n20"], hasMore: true))
        // Already there, or the big card: no extra row.
        XCTAssertEqual(rows(ranked, top: "n1", landed: "n3").nightIds, ["n2", "n3", "n4", "n5"])
        XCTAssertEqual(rows(ranked, top: "n1", landed: "n1").nightIds, ["n2", "n3", "n4", "n5"])
        // A new account's Lately stands alone and shows it.
        XCTAssertEqual(rows(["a", "b"], top: "a", lately: ["b"], landed: "b").nightIds, [])
        // The #1 is hidden and the new night took its place: your own page still shows it.
        XCTAssertEqual(rows(["a", "b", "c"], top: nil, lately: [], landed: "a").nightIds, ["a", "b", "c"])
        // Not one of the ranked nights (deleted since): ignored.
        XCTAssertEqual(rows(["a"], top: "a", landed: "gone"), TopRows(nightIds: [], hasMore: false))
    }

    // MARK: Copy

    func testCardCopy() {
        XCTAssertEqual(ProfileShelf.topDetail(day: "2026-08-15", detail: "2 stops · West Village", locale: us),
                       "Aug 2026 · 2 stops · West Village")
        XCTAssertEqual(ProfileShelf.topDetail(day: "", detail: "1 stop", locale: us), "1 stop")
        XCTAssertEqual(ProfileShelf.topDetail(day: "2026-08-15", detail: nil, locale: us), "Aug 2026")
        XCTAssertNil(ProfileShelf.topDetail(day: "2026-02-30", detail: nil, locale: us))
        XCTAssertEqual(ProfileShelf.latelyLine(day: "2026-12-12", detail: "With you", locale: us), "Dec 12 · With you")
        XCTAssertNil(ProfileShelf.latelyLine(day: "", detail: nil, locale: us))
        // Big text: no dot left at the end of a line (audit #335, 168).
        XCTAssertEqual(ProfileShelf.stacked("Aug 2026 · 4 stops · Chelsea Market"), "Aug 2026\n4 stops\nChelsea Market")
        XCTAssertEqual(ProfileShelf.shortDay("2026-12-12", locale: us), "Dec 12")
        XCTAssertNil(ProfileShelf.shortDay("soon", locale: us))
        XCTAssertEqual(ProfileShelf.calendarHeading(), "Your year")
        XCTAssertEqual(ProfileShelf.calendarHeading(friendFirstName: "Sam"), "Sam's year")
        XCTAssertEqual(ProfileShelf.calendarHeading(friendFirstName: " "), "Your year")
    }

    func testStopsLines() {
        XCTAssertEqual(ProfileShelf.stopsLine(stops: 2, area: "West Village"), "2 stops · West Village")
        XCTAssertEqual(ProfileShelf.stopsLine(stops: 1, area: nil), "1 stop")
        XCTAssertEqual(ProfileShelf.stopsLine(stops: 0, area: " West Village "), "West Village")
        XCTAssertNil(ProfileShelf.stopsLine(stops: 0, area: "  "))
        XCTAssertEqual(ProfileShelf.latelyDetail(stops: 3, withYou: false), "3 stops")
        XCTAssertEqual(ProfileShelf.latelyDetail(stops: 3, withYou: true), "With you")
        XCTAssertNil(ProfileShelf.latelyDetail(stops: 0, withYou: false))
    }

    func testAccessibilityLabels() {
        XCTAssertEqual(ProfileShelf.topAccessibilityLabel(day: "2026-08-15", title: "Dante, then Employees Only",
                                                          locale: us),
                       "#1 all time, Aug 2026: Dante, then Employees Only")
        XCTAssertEqual(ProfileShelf.latelyAccessibilityLabel(day: "2026-12-12", title: "WV Holiday Bar Crawl",
                                                             withYou: true, locale: us),
                       "Lately, Dec 12: WV Holiday Bar Crawl, with you")
        XCTAssertEqual(ProfileShelf.latelyAccessibilityLabel(day: "", title: "Dante", withYou: false, locale: us),
                       "Lately: Dante")
    }

    /// No counts, comparisons or pressure on the shelf.
    func testShelfCopyHasNoPressure() {
        let copy = [ProfileShelf.topRowsHeading, ProfileShelf.latelyHeading, ProfileShelf.allNights,
                    ProfileShelf.calendarHeading(),
                    ProfileShelf.hide, ProfileShelf.share, ProfileShelf.menuLabel, ProfileShelf.hiddenLine,
                    ProfileShelf.showAgain, ProfileShelf.rankLabel]
        for line in copy {
            for banned in ["follower", "miss", "behind"] {
                XCTAssertFalse(line.lowercased().contains(banned), "\(line) says \(banned)")
            }
        }
    }

    // MARK: profile_shelf

    func testAFriendsNumberOne() {
        let body = Data("""
        [{"show_top_night": true, "top_night_id": "d001", "top_night_title": "Employees Only till close",
          "top_night_date": "2026-06-20", "top_night_stops": 2, "top_night_area": "West Village"}]
        """.utf8)
        XCTAssertEqual(shelfTopNight(fromRPCBody: body),
                       ShelfTopNight(id: "d001", title: "Employees Only till close", day: "2026-06-20",
                                     stops: 2, area: "West Village"))
        let one = Data(#"{"show_top_night": true, "top_night_id": "d002", "top_night_stops": -1}"#.utf8)
        XCTAssertEqual(shelfTopNight(fromRPCBody: one), ShelfTopNight(id: "d002", title: "", day: "", stops: 0, area: nil))
    }

    /// A visitor's answer: the owner's show_top_night setting is null (it's private to the owner),
    /// and the night alone decides whether there is a card.
    func testAVisitorsAnswerHasNoFlag() {
        let shown = Data("""
        [{"show_top_night": null, "top_night_id": "d001", "top_night_title": "Employees Only till close",
          "top_night_date": "2026-06-20", "top_night_stops": 2, "top_night_area": "West Village"}]
        """.utf8)
        XCTAssertEqual(shelfTopNight(fromRPCBody: shown),
                       ShelfTopNight(id: "d001", title: "Employees Only till close", day: "2026-06-20",
                                     stops: 2, area: "West Village"))
        // Hidden, private or nothing ranked all look the same: no flag and no night.
        XCTAssertNil(shelfTopNight(fromRPCBody: Data(#"[{"show_top_night": null, "top_night_id": null}]"#.utf8)))
    }

    func testNoCardWhenHiddenUnseenOrUnreadable() {
        // Hidden: no card, even if a night came back.
        XCTAssertNil(shelfTopNight(fromRPCBody: Data(#"[{"show_top_night": false, "top_night_id": "d001"}]"#.utf8)))
        // Private, not followed, or nothing ranked: the server sends no night.
        XCTAssertNil(shelfTopNight(fromRPCBody: Data(#"[{"show_top_night": true, "top_night_id": null}]"#.utf8)))
        // Blocked or signed out: no row.
        XCTAssertNil(shelfTopNight(fromRPCBody: Data("[]".utf8)))
        XCTAssertNil(shelfTopNight(fromRPCBody: Data("null".utf8)))
        // An error body or junk.
        XCTAssertNil(shelfTopNight(fromRPCBody: Data(#"{"code": "PGRST202", "message": "no"}"#.utf8)))
        XCTAssertNil(shelfTopNight(fromRPCBody: Data("oops".utf8)))
    }
}
