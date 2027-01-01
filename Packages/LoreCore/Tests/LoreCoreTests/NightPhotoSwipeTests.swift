import XCTest
@testable import LoreCore

final class NightPhotoSwipeTests: XCTestCase {
    private func settles(_ from: Int, _ moved: Double, _ speed: Double = 0, of count: Int = 5) -> Int {
        NightPhotoSwipe.settles(from: from, of: count, moved: moved, speed: speed, width: 340)
    }

    func testFarEnoughOrFastEnoughGoesOn() {
        XCTAssertEqual(settles(1, -150), 2)
        XCTAssertEqual(settles(1, 150), 0)
        XCTAssertEqual(settles(1, -60), 1, "a little comes back")
        XCTAssertEqual(settles(1, -30, -600), 2, "a flick")
        XCTAssertEqual(settles(1, -200, 600), 1, "flicked back")
        XCTAssertEqual(settles(1, -900, -3000), 2, "one at a time")
    }

    func testItStopsAtTheEnds() {
        XCTAssertEqual(settles(0, 300, 900), 0)
        XCTAssertEqual(settles(4, -300, -900), 4)
        XCTAssertEqual(settles(7, -300, of: 3), 2, "photos taken off meanwhile")
        XCTAssertEqual(settles(0, -300, of: 0), 0)
        XCTAssertEqual(NightPhotoSwipe.offset(90, at: 0, of: 5, width: 340), 30)
        XCTAssertEqual(NightPhotoSwipe.offset(-90, at: 4, of: 5, width: 340), -30)
        XCTAssertEqual(NightPhotoSwipe.offset(-90, at: 0, of: 5, width: 340), -90)
        XCTAssertEqual(NightPhotoSwipe.offset(-900, at: 0, of: 5, width: 340), -340)
    }

    func testOnlyTheOnesNextToItLoad() {
        XCTAssertEqual(NightPhotoSwipe.near(0, of: 5), [0, 1])
        XCTAssertEqual(NightPhotoSwipe.near(2, of: 5), [1, 2, 3])
        XCTAssertEqual(NightPhotoSwipe.near(4, of: 5), [3, 4])
        XCTAssertEqual(NightPhotoSwipe.near(9, of: 2), [0, 1])
        XCTAssertEqual(NightPhotoSwipe.near(0, of: 1), [0])
        XCTAssertEqual(NightPhotoSwipe.near(0, of: 0), [])
    }

    func testMostlyUpOrDownIsTheFeeds() {
        XCTAssertTrue(NightPhotoSwipe.begins(x: -12, y: 3))
        XCTAssertFalse(NightPhotoSwipe.begins(x: 10, y: 10))
        XCTAssertFalse(NightPhotoSwipe.begins(x: 2, y: -12))
        XCTAssertFalse(NightPhotoSwipe.begins(x: 0, y: 0))
    }

    func testWhereYouAre() {
        XCTAssertEqual(NightPhotoSwipe.place(1, of: 5), "2 of 5")
        XCTAssertEqual(NightPhotoSwipe.place(8, of: 3), "3 of 3")
    }
}
