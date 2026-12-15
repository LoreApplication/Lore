import XCTest
@testable import LoreCore

/// `LeftNights`: where the app offers Undo or Rejoin after you leave a friend's night.
final class LeftNightsTests: XCTestCase {

    func testJustLeftOffersUndoOnTheNightAndOnYourCopy() {
        var nights = LeftNights()
        nights.leave("NIGHT-1", copy: "Copy-1")
        XCTAssertEqual(nights.left("night-1")?.actionTitle, "Undo")
        XCTAssertEqual(nights.left(copy: "COPY-1")?.nightId, "night-1")
        XCTAssertNil(nights.left("copy-1"), "your copy isn't a night you left")
        XCTAssertNil(nights.left(copy: "night-1"))
    }

    func testLeavingWithoutACopy() {
        var nights = LeftNights()
        nights.leave("night-1", copy: nil)
        XCTAssertEqual(nights.left("night-1")?.copyIds, [])
    }

    /// Later, or on another phone, the list comes from the server.
    func testTheServersListOffersRejoin() {
        let nights = LeftNights(rows: [LeftNightRow(nightId: "NIGHT-1", copyId: "copy-1"),
                                       LeftNightRow(nightId: "night-1", copyId: "COPY-2"),
                                       LeftNightRow(nightId: "night-2", copyId: nil)])
        XCTAssertEqual(nights.left("night-1")?.actionTitle, "Rejoin")
        XCTAssertEqual(nights.left("night-1")?.copyIds, ["copy-1", "copy-2"])
        XCTAssertEqual(nights.left(copy: "copy-2")?.nightId, "night-1")
        XCTAssertEqual(nights.left("night-2")?.copyIds, [])
        XCTAssertNil(nights.left("night-3"))
    }

    func testRejoiningTakesItOffTheList() {
        var nights = LeftNights(rows: [LeftNightRow(nightId: "night-1", copyId: "copy-1"),
                                       LeftNightRow(nightId: "night-2", copyId: nil)])
        XCTAssertEqual(nights.rejoin("NIGHT-1")?.copyIds, ["copy-1"])
        XCTAssertNil(nights.left("night-1"))
        XCTAssertNil(nights.left(copy: "copy-1"))
        XCTAssertNil(nights.rejoin("night-1"))
        XCTAssertFalse(nights.isEmpty, "the other one is still there")
    }
}
