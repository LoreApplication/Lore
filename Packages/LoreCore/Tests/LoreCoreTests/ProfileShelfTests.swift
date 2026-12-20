import XCTest
@testable import LoreCore

/// Profile v2's shelf (mockups 4A, 4B, 4E, 5A): the #1 card, Lately, and a friend's #1 from the
/// server.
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

    func testLayout() {
        XCTAssertEqual(ProfileShelf.layout(hasTop: false, latelyCount: 0), .none)
        XCTAssertEqual(ProfileShelf.layout(hasTop: true, latelyCount: 0), .card)
        XCTAssertEqual(ProfileShelf.layout(hasTop: true, latelyCount: 2), .row)
        XCTAssertEqual(ProfileShelf.layout(hasTop: false, latelyCount: 3), .row)
    }

    // MARK: Copy

    func testCardCopy() {
        XCTAssertEqual(ProfileShelf.cardLabel(day: "2026-08-15", locale: us), "#1 all time · Aug 2026")
        XCTAssertEqual(ProfileShelf.cardLabel(day: "", locale: us), "#1 all time")
        XCTAssertEqual(ProfileShelf.cardLabel(day: "2026-02-30", locale: us), "#1 all time")
        // The narrow tile: no dot left at the end of a line (audit #335, 168).
        XCTAssertEqual(ProfileShelf.stacked(ProfileShelf.cardLabel(day: "2026-08-15", locale: us)),
                       "#1 all time\nAug 2026")
        XCTAssertEqual(ProfileShelf.stacked(ProfileShelf.cardLabel(day: "", locale: us)), "#1 all time")
        XCTAssertEqual(ProfileShelf.stacked("4 stops · Chelsea Market"), "4 stops\nChelsea Market")
        XCTAssertEqual(ProfileShelf.shortDay("2026-12-12", locale: us), "Dec 12")
        XCTAssertNil(ProfileShelf.shortDay("soon", locale: us))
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
        let copy = [ProfileShelf.topHeading, ProfileShelf.latelyHeading, ProfileShelf.listHeading,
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
