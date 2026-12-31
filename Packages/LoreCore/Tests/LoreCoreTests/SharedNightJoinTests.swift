import XCTest
@testable import LoreCore

/// Joining a friend's night when stop counts differ: the invitee has more, fewer, or the same.
final class SharedNightJoinTests: XCTestCase {
    private func stop(_ name: String, _ time: Int) -> SharedNightJoinStop {
        SharedNightJoinStop(name: name, timeMinutes: time)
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
}
