import XCTest
@testable import LoreCore

/// New stops' default times. A big night (9+ stops) put stop 9 at 7:00 AM, which sorts before
/// 7 PM, so stops 9 and on jumped to the top of the route and were saved as the night's first.
final class DefaultStopTimeTests: XCTestCase {
    func testTheUsualNightIsUnchanged() {
        // 7 PM, 8:30, 10, 11:30, 1 AM, 2:30, 4, 5:30.
        XCTAssertEqual((0...7).map(defaultStopTime), [1140, 1230, 1320, 1410, 60, 150, 240, 330])
    }

    func testABigNightKeepsItsOrder() {
        let keys = (0...40).map { nightTimelineKey(defaultStopTime($0)) }
        for i in 1..<keys.count {
            XCTAssertGreaterThanOrEqual(keys[i], keys[i - 1], "stop \(i + 1) never comes before stop \(i)")
        }
        XCTAssertGreaterThan(nightTimelineKey(defaultStopTime(8)), nightTimelineKey(defaultStopTime(7)))
        XCTAssertGreaterThan(nightTimelineKey(defaultStopTime(11)), nightTimelineKey(defaultStopTime(10)),
                             "a 12-stop night is strictly in order")
    }

    func testAlwaysATimeOfDayAndNeverMorning() {
        for n in 0...40 {
            let t = defaultStopTime(n)
            XCTAssertTrue((0..<1440).contains(t), "stop \(n + 1): \(t)")
            XCTAssertFalse((nightAfterMidnightEndHour * 60..<19 * 60).contains(t),
                           "stop \(n + 1) lands in the 7 AM–7 PM gap: \(t)")
        }
        XCTAssertEqual(defaultStopTime(8), 335, "5:35 AM, not 7:00 AM")
        XCTAssertEqual(defaultStopTime(100), 419, "6:59 AM at most")
        XCTAssertEqual(defaultStopTime(-1), 1140)
        // `newStopTime` keeps to them while the stops do.
        for n in 0...12 {
            let usual = (0..<n).map(defaultStopTime)
            XCTAssertEqual(newStopTime(after: usual), defaultStopTime(n))
        }
    }

    func testANewStopGoesAfterTheLastOne() {
        XCTAssertEqual(newStopTime(after: [23 * 60, 30]), 60, "11 PM and 12:30 AM from photos: 1 AM, not 10 PM")
        XCTAssertEqual(newStopTime(after: [30, 23 * 60]), 60, "in any order")
        XCTAssertEqual(newStopTime(after: [18 * 60]), 20 * 60 + 30, "the usual time when that's later")
        XCTAssertEqual(newStopTime(after: [6 * 60 + 50]), 6 * 60 + 59, "never past the end of the night")
    }
}
