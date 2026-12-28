import XCTest
@testable import LoreCore

final class NightReplayTests: XCTestCase {
    func testItTakesTwoToThreeSeconds() {
        for stops in 2...30 {
            let replay = NightReplay(stops: stops)
            XCTAssertTrue((2...3).contains(replay.duration), "\(stops)")
            XCTAssertEqual(replay.head(at: 0), 0, accuracy: 0.0001)
            XCTAssertEqual(replay.head(at: replay.duration), Double(stops - 1), accuracy: 0.0001)
            for i in 0..<stops { XCTAssertEqual(replay.settled(i, at: replay.duration), 1, accuracy: 0.0001) }
        }
    }

    func testAPinSettlesOnlyOnceTheLineIsThere() {
        let replay = NightReplay(stops: 4)
        for i in 0..<4 {
            let at = replay.arrival(i)
            XCTAssertEqual(replay.head(at: at), Double(i), accuracy: 0.0001)
            XCTAssertEqual(replay.settled(i, at: at), 0, accuracy: 0.0001)
            XCTAssertGreaterThan(replay.settled(i, at: at + 0.2), 0)
        }
        var before = -1.0
        for step in 0...60 {
            let head = replay.head(at: Double(step) / 20)
            XCTAssertGreaterThanOrEqual(head, before)
            before = head
        }
    }

    /// The end of a skipped or finished replay is the whole route at rest.
    func testInfinityIsTheWholeNight() {
        let replay = NightReplay(stops: 3)
        XCTAssertEqual(replay.head(at: .infinity), 2)
        XCTAssertEqual(replay.settled(2, at: .infinity), 1)
    }

    func testOneStopHasNothingToDraw() {
        for stops in 0...1 {
            XCTAssertFalse(NightReplay(stops: stops).plays)
            XCTAssertEqual(NightReplay(stops: stops).settled(0, at: 0), 1)
        }
    }

    func testANightDrawsItselfOnce() {
        var drawn = DrawnNights()
        XCTAssertFalse(drawn.contains("A"))
        drawn.add("A")
        drawn.add("a")
        XCTAssertTrue(drawn.contains("a"))
        XCTAssertEqual(drawn.ids.count, 1)
        for i in 0..<DrawnNights.limit { drawn.add("n\(i)") }
        XCTAssertEqual(drawn.ids.count, DrawnNights.limit)
        XCTAssertFalse(drawn.contains("a"), "the oldest goes")
        XCTAssertTrue(drawn.contains("n\(DrawnNights.limit - 1)"))
    }

    func testTheThumbFindsItsPhoto() {
        XCTAssertEqual(PhotoScrub.index(at: 0, width: 300, count: 3), 0)
        XCTAssertEqual(PhotoScrub.index(at: 99, width: 300, count: 3), 0)
        XCTAssertEqual(PhotoScrub.index(at: 101, width: 300, count: 3), 1)
        XCTAssertEqual(PhotoScrub.index(at: -40, width: 300, count: 3), 0)
        XCTAssertEqual(PhotoScrub.index(at: 900, width: 300, count: 3), 2)
        XCTAssertNil(PhotoScrub.index(at: 10, width: 0, count: 3))
        XCTAssertNil(PhotoScrub.index(at: 10, width: 300, count: 0))
        XCTAssertEqual(PhotoScrub.spoken(1, of: 6), "Photo 2 of 6")
    }
}
