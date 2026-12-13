import XCTest
@testable import LoreCore

/// The simplified night page (round 3): the meta line, each stop's meta line, the people line,
/// the verdict line, the ••• menu and the comments link.
final class NightPageSimpleTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    /// The lines keep a no-break space before each "·" (and in "2 more"); compared as plain spaces.
    private func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{00A0}", with: " ") }

    // MARK: Meta line

    func testDateWithWeekday() {
        XCTAssertEqual(formatDateLabelWeekday("2026-10-31", locale: us), "Sat, Oct 31")
        XCTAssertEqual(formatDateLabelWeekday("not a date", locale: us), "not a date")
    }

    func testMetaLineForYourBestNight() {
        let meta = nightPageMeta(date: "2026-10-31", stopCount: 4, position: 1, total: 24, locale: us)
        XCTAssertEqual(plain(meta.lead), "Sat, Oct 31 · 4 stops")
        XCTAssertEqual(meta.rank, "your #1 of 24")
        XCTAssertTrue(meta.isFirst, "only the #1 is drawn in the accent")
        XCTAssertEqual(plain(meta.full), "Sat, Oct 31 · 4 stops · your #1 of 24")
    }

    func testMetaLineForOtherNights() {
        let meta = nightPageMeta(date: "2026-12-06", stopCount: 1, position: 5, total: 24, locale: us)
        XCTAssertEqual(plain(meta.full), "Sun, Dec 6 · 1 stop · #5 of 24")
        XCTAssertFalse(meta.isFirst)
        let unranked = nightPageMeta(date: "2026-12-06", stopCount: 0, position: nil, total: 24, locale: us)
        XCTAssertEqual(plain(unranked.full), "Sun, Dec 6")
        XCTAssertNil(unranked.rank)
    }

    func testStopMetaLineHasNoIcons() {
        XCTAssertEqual(plain(nightStopMeta(timeMinutes: 23 * 60 + 45, category: .club, subtype: nil, area: "Gowanus")),
                       "11:45 PM · Club · Gowanus")
        XCTAssertEqual(plain(nightStopMeta(timeMinutes: 22 * 60, category: .drinks, subtype: "Cocktail bar", area: nil)),
                       "10 PM · Cocktail bar")
        XCTAssertEqual(plain(nightStopMeta(timeMinutes: nil, category: .dinner, subtype: " ", area: "")), "Dinner")
        XCTAssertEqual(plain(nightStopMeta(timeMinutes: 26 * 60 + 30, category: .dinner, subtype: nil, area: nil)),
                       "2:30 AM · Dinner", "after midnight wraps")
    }

    // MARK: People line

    func testPeopleLineTaggedThenTyped() {
        let people = nightPeople(tagged: [(name: "Sam Okafor", username: "samokafor"),
                                          (name: "Ben Ito", username: "ben")],
                                 withText: "Sam, Ben, Maya")
        XCTAssertEqual(people.names, ["You", "Sam", "Ben", "Maya"])
        XCTAssertEqual(people.taggedCount, 2)
        XCTAssertEqual(plain(people.line), "You, Sam, Ben and Maya")
    }

    func testPeopleLineMatchesTypedUsernamesAndFullNames() {
        let people = nightPeople(tagged: [(name: "Sam Okafor", username: "samokafor")],
                                 withText: "samokafor & Sam Okafor")
        XCTAssertEqual(people.names, ["You", "Sam"])
        XCTAssertEqual(plain(people.line), "You and Sam")
    }

    func testPeopleLineCountsUnnamedPeople() {
        let people = nightPeople(tagged: [], withText: "Jess, Theo +3")
        XCTAssertEqual(plain(people.line), "You, Jess, Theo and 3 more")
        XCTAssertEqual(plain(nightPeople(tagged: [], withText: "Sam, Priya and 2 more").line), "You, Sam, Priya and 2 more")
    }

    func testLinesNeverBreakBeforeADot() {
        XCTAssertFalse(nightStopMeta(timeMinutes: 23 * 60 + 45, category: .club, subtype: nil, area: "Gowanus")
            .contains(" ·"), "a no-break space sits before each dot")
        XCTAssertTrue(nightPeople(tagged: [], withText: "Jess +2").line?.contains("2\u{00A0}more") == true)
    }

    func testSoloNightHasNoPeopleLine() {
        XCTAssertNil(nightPeople(tagged: [], withText: "").line)
        XCTAssertNil(nightPeople(tagged: [], withText: "  you ").line)
    }

    func testUsernameStandsInForAMissingName() {
        XCTAssertEqual(nightPeople(tagged: [(name: "", username: "maya_r")], withText: "").names, ["You", "maya_r"])
    }

    // MARK: Verdict line

    private func side(_ name: String, _ position: Int?, _ bucket: Bucket?, me: Bool = false) -> CompareSide {
        CompareSide(name: name, position: position, bucket: bucket, isMe: me)
    }

    func testTopThreeForAllFour() {
        let sides = [side("You", 1, .loved, me: true), side("Sam", 1, .loved), side("Ben", 3, .loved),
                     side("Maya", 2, .loved)]
        XCTAssertEqual(nightVerdictLine(sides), "Top 3 for all four of you")
    }

    func testNumberOneForBoth() {
        XCTAssertEqual(nightVerdictLine([side("You", 1, .loved, me: true), side("Sam", 1, .loved)]),
                       "#1 for both of you")
    }

    func testAllLovedWhenRanksAreLower() {
        XCTAssertEqual(nightVerdictLine([side("You", 8, .loved, me: true), side("Sam", 4, .loved),
                                         side("Ben", 12, .loved)]),
                       "All three of you loved it")
        XCTAssertEqual(nightVerdictLine([side("You", 8, .loved, me: true), side("Sam", 9, .loved)]),
                       "You both loved it")
    }

    func testNoVerdictWithoutTheData() {
        XCTAssertNil(nightVerdictLine([]), "no compare data")
        XCTAssertNil(nightVerdictLine([side("You", 1, .loved, me: true)]), "only you")
        XCTAssertNil(nightVerdictLine([side("You", 1, .loved, me: true), side("Sam", nil, nil)]),
                     "Sam hasn't ranked yet")
        XCTAssertNil(nightVerdictLine([side("You", 1, .loved, me: true), .anonymous]),
                     "a private copy says nothing")
        XCTAssertNil(nightVerdictLine([side("Sam", 1, .loved), side("Ben", 1, .loved)]), "not your night")
        XCTAssertNil(nightVerdictLine([side("You", 9, .fine, me: true), side("Sam", 2, .loved)]),
                     "nothing worth a line")
    }

    // MARK: ••• menu

    func testMenuOnAServerNightWithPhotos() {
        XCTAssertEqual(nightPageMenuItems(onServer: true, photoCount: 6, coversAvailable: true, rerankEnabled: true),
                       [.addStop, .addPhotos, .setCover, .rerank, .editDetails])
        XCTAssertEqual(NightPageMenuItem.allCases.map(\.title),
                       ["Add a stop", "Add photos", "Set cover", "Re-rank", "Edit details"])
    }

    func testMenuHidesWhatCannotWork() {
        XCTAssertEqual(nightPageMenuItems(onServer: true, photoCount: 0, coversAvailable: true, rerankEnabled: true),
                       [.addStop, .addPhotos, .rerank, .editDetails], "no photos, no cover to set")
        XCTAssertEqual(nightPageMenuItems(onServer: true, photoCount: 3, coversAvailable: false, rerankEnabled: false),
                       [.addStop, .addPhotos, .editDetails], "covers not on the server yet; re-rank off")
        XCTAssertEqual(nightPageMenuItems(onServer: false, photoCount: 0, coversAvailable: true, rerankEnabled: true),
                       [.addStop, .rerank, .editDetails], "a phone-only night can't take photos")
    }

    // MARK: Comments link

    func testCommentsLink() {
        XCTAssertEqual(nightCommentsLink(total: 0, shown: 0), "Add a comment")
        XCTAssertEqual(nightCommentsLink(total: 2, shown: 2), "Add a comment")
        XCTAssertEqual(nightCommentsLink(total: 5, shown: 2), "See all 5 comments")
    }
}
