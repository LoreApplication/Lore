import XCTest
@testable import LoreCore

/// Joining a friend's night when stop counts differ: the invitee has more, fewer, or the same.
final class SharedNightJoinTests: XCTestCase {
    private func stop(_ name: String, _ time: Int) -> SharedNightJoinStop {
        SharedNightJoinStop(name: name, timeMinutes: time)
    }

    private func night(_ id: String, _ date: String, _ stops: [SharedNightJoinStop]) -> SharedNightJoinNight {
        SharedNightJoinNight(id: id, date: date, stops: stops)
    }

    /// Grace logged one stop. Ben logged that place and one more, later. The extra stop stays,
    /// in time order.
    func testCreatorHasFewerStopsThanTheInvitee() {
        let grace = [stop("Dante", 21 * 60)]
        let ben = [stop("Dante", 21 * 60 + 10), stop("Smalls", 23 * 60)]
        let merged = SharedNightJoin.merged(creator: grace, invitee: ben)
        XCTAssertEqual(merged.map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(merged.map(\.timeMinutes), [21 * 60, 23 * 60], "the creator's time stays on the shared place")
    }

    /// Grace logged two stops. Ben only went to the first. Both of hers stay.
    func testCreatorHasMoreStopsThanTheInvitee() {
        let grace = [stop("Dante", 21 * 60), stop("Smalls", 23 * 60)]
        let ben = [stop("Dante", 21 * 60)]
        XCTAssertEqual(SharedNightJoin.merged(creator: grace, invitee: ben).map(\.name), ["Dante", "Smalls"])
    }

    /// Same places, same order.
    func testCreatorAndInviteeHaveTheSameStops() {
        let stops = [stop("Dante", 21 * 60), stop("Smalls", 23 * 60)]
        XCTAssertEqual(SharedNightJoin.merged(creator: stops, invitee: stops).map(\.name), ["Dante", "Smalls"])
    }

    /// An extra stop earlier in the night comes first, including after midnight.
    func testAnEarlierExtraStopLeadsAndAfterMidnightIsLast() {
        let grace = [stop("Dante", 22 * 60)]
        let ben = [stop("Lucien", 19 * 60), stop("Dante", 22 * 60), stop("Pacha", 75)]
        XCTAssertEqual(SharedNightJoin.merged(creator: grace, invitee: ben).map(\.name),
                       ["Lucien", "Dante", "Pacha"])
    }

    func testPlaceNamesMatchIgnoringCaseAndSpaces() {
        let grace = [stop("Bar  Pisellino", 22 * 60)]
        let ben = [stop("bar pisellino", 22 * 60 + 5), stop("Le Bain", 23 * 60)]
        XCTAssertEqual(SharedNightJoin.merged(creator: grace, invitee: ben).map(\.name),
                       ["Bar  Pisellino", "Le Bain"])
    }

    func testOwnNightOnTheFriendsDate() {
        let evenings = [(id: "mine", date: "2026-12-12T00:00:00"), (id: "other", date: "2026-12-11")]
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", evenings: evenings), "mine")
        XCTAssertNil(SharedNightJoin.ownNightId(on: "2026-12-13", evenings: evenings))
        XCTAssertNil(SharedNightJoin.ownNightId(on: nil, evenings: evenings))
    }

    func testJoinRoutePrefersTheCopyThenTheNightThatDate() {
        XCTAssertEqual(SharedNightJoin.route(knownCopy: "copy", ownNightId: "mine"), .editCopy("copy"))
        XCTAssertEqual(SharedNightJoin.route(knownCopy: nil, ownNightId: "mine"), .addToExisting(nightId: "mine"))
        XCTAssertEqual(SharedNightJoin.route(knownCopy: nil, ownNightId: nil), .rankCopy)
        XCTAssertEqual(SharedNightJoin.route(knownCopy: "", ownNightId: ""), .rankCopy)
    }

    /// Already broken: the short ranked copy is only Dante, and Ben's own night still has Smalls.
    /// Reopening merges the union onto his night and opens that, not the short copy.
    func testAPreBrokenShortCopyRepairsOntoTheOwnNight() {
        let copy = [stop("Dante", 21 * 60)]
        let own = [stop("Dante", 21 * 60), stop("Smalls", 23 * 60)]
        XCTAssertTrue(SharedNightJoin.copyIsShort(copyStops: copy, ownStops: own))
        XCTAssertEqual(SharedNightJoin.merged(creator: copy, invitee: own).map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(SharedNightJoin.route(knownCopy: "short-copy", ownNightId: "mine",
                                             copyStops: copy, ownStops: own),
                       .repairOwnNight(nightId: "mine"))
        XCTAssertEqual(SharedNightJoin.route(knownCopy: "mine", ownNightId: "mine",
                                             copyStops: own, ownStops: own),
                       .editCopy("mine"), "the copy is the night itself: nothing to repair")
        XCTAssertEqual(SharedNightJoin.route(knownCopy: "copy", ownNightId: "mine",
                                             copyStops: own, ownStops: own),
                       .editCopy("copy"), "same stops: the ranked copy still opens")
    }

    /// Two nights that date: pick the one that shares a place with the friend's night, even when
    /// it is listed second.
    func testTwoNightsPrefersTheOneThatSharesAStop() {
        let friend = [stop("Dante", 21 * 60)]
        let nights = [
            night("other", "2026-12-12", [stop("Lucien", 19 * 60)]),
            night("shared", "2026-12-12", [stop("Dante", 21 * 60), stop("Smalls", 23 * 60)]),
        ]
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights, friendStops: friend), "shared")
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights.reversed(), friendStops: friend),
                       "shared")
    }

    /// Neither night shares a place: pick the one whose time range overlaps the friend's most.
    func testTwoNightsPrefersTheGreaterTimeOverlap() {
        let friend = [stop("Dante", 21 * 60), stop("Smalls", 23 * 60)]
        let nights = [
            night("early", "2026-12-12", [stop("Breakfast", 10 * 60), stop("Lunch", 13 * 60)]),
            night("evening", "2026-12-12", [stop("Drinks", 20 * 60), stop("Late", 23 * 60 + 30)]),
        ]
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights, friendStops: friend), "evening")
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights.reversed(), friendStops: friend),
                       "evening")
    }

    /// No shared place and the same overlap: the latest-started night wins.
    func testTwoNightsFallsBackToTheLatestStarted() {
        let friend = [stop("Dante", 22 * 60)]
        let nights = [
            night("early", "2026-12-12", [stop("Coffee", 18 * 60)]),
            night("late", "2026-12-12", [stop("Club", 23 * 60)]),
        ]
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights, friendStops: friend), "late")
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights.reversed(), friendStops: friend),
                       "late")
    }

    /// The short copy is skipped so the original night with the extra stop is the one found.
    func testOwnNightSkipsTheShortCopy() {
        let friend = [stop("Dante", 21 * 60)]
        let nights = [
            night("short-copy", "2026-12-12", [stop("Dante", 21 * 60)]),
            night("mine", "2026-12-12", [stop("Dante", 21 * 60), stop("Smalls", 23 * 60)]),
        ]
        XCTAssertEqual(SharedNightJoin.ownNightId(on: "2026-12-12", nights: nights, friendStops: friend,
                                                  excluding: "short-copy"), "mine")
    }
}
