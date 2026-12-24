import XCTest
@testable import LoreCore

/// Dragging a stop along the night (`NightTrackDrag`) and the stretch of night it's dragged on.
final class NightTrackTests: XCTestCase {
    private let evening = NightRibbonLayout.evening(keys: [21 * 60 + 10, 23 * 60 + 5, 25 * 60 + 20])

    private func drag(_ key: Int, on layout: NightRibbonLayout? = nil, last: Int = NightTrackDrag.latest) -> NightTrackDrag {
        let l = layout ?? evening
        return NightTrackDrag(key: key, layout: l, touch: l.position(key: key), last: last)
    }

    // MARK: The stretch of night

    func testTheEveningIsTheRibbonsOwnForAUsualNight() throws {
        let ribbon = try XCTUnwrap(NightRibbonLayout(stopMinutes: [21 * 60 + 10, 23 * 60 + 5, 80]))
        XCTAssertEqual(evening, ribbon)
        XCTAssertEqual(evening.ticks(atMost: 8), ribbon.ticks)
    }

    func testOneStopHasTheWholeEveningToMoveIn() {
        for key in [21 * 60, 22 * 60 + 30, 25 * 60 + 45] {
            XCTAssertEqual(NightRibbonLayout.evening(keys: [key]).rangeLabel, "9 PM to 1 AM")
        }
        XCTAssertEqual(NightRibbonLayout.evening(keys: []).rangeLabel, "9 PM to 1 AM")
    }

    func testItReachesOutToALunchAndADiner() {
        let long = NightRibbonLayout.evening(keys: [15 * 60 + 15, 29 * 60])
        XCTAssertEqual(long.rangeLabel, "3 PM to 5 AM")
        XCTAssertTrue(long.covers(key: 15 * 60 + 15))
        XCTAssertTrue(long.covers(key: 29 * 60))
        XCTAssertFalse(evening.covers(key: 15 * 60))
        let labels = long.ticks(atMost: 8).map(\.label)
        XCTAssertEqual(labels, ["3 PM", "5", "7", "9", "11", "1", "3", "5 AM"])
        XCTAssertLessThanOrEqual(long.ticks(atMost: 3).count, 3)
    }

    // MARK: Dragging

    func testItLandsOnQuarterHours() {
        var d = drag(21 * 60 + 10)
        XCTAssertTrue(d.move(to: evening.position(key: 22 * 60 + 4)))
        XCTAssertEqual(d.key, 22 * 60)
        XCTAssertFalse(d.move(to: evening.position(key: 22 * 60 + 5)), "the same quarter hour: no tap")
        XCTAssertEqual(d.position, evening.position(key: 22 * 60 + 5), accuracy: 0.0001, "the dot stays under the finger")
        d.move(to: evening.position(key: 21 * 60 + 11))
        XCTAssertEqual(d.key, 21 * 60 + 10, "it can go back to the time it had")
    }

    func testAfterMidnightIsLater() {
        var d = drag(23 * 60)
        d.move(to: evening.position(key: 24 * 60 + 45))
        XCTAssertEqual(d.key, 24 * 60 + 45)
        XCTAssertEqual(d.minutes, 45)
        XCTAssertGreaterThan(nightTimelineKey(d.minutes), nightTimelineKey(23 * 60 + 45))
    }

    /// Picked up a little off its middle, the dot doesn't jump. Further away, it comes to the finger.
    func testPickingItUpDoesntMoveIt() {
        let at = evening.position(key: 22 * 60)
        var near = NightTrackDrag(key: 22 * 60, layout: evening, touch: at + 0.05)
        XCTAssertFalse(near.move(to: at + 0.05))
        XCTAssertEqual(near.key, 22 * 60)
        var far = NightTrackDrag(key: 22 * 60, layout: evening, touch: evening.position(key: 24 * 60))
        XCTAssertTrue(far.move(to: evening.position(key: 24 * 60)))
        XCTAssertEqual(far.key, 24 * 60)
    }

    // MARK: Held at an end

    func testTheScaleNeverChangesDuringADrag() {
        var d = drag(21 * 60)
        let span = d.layout.spanEnd - d.layout.spanStart
        d.move(to: 0.5)
        XCTAssertFalse(d.slide(), "only at an end")
        XCTAssertEqual(d.layout, evening)
        d.move(to: -0.2)
        XCTAssertEqual(d.edge, -1)
        XCTAssertEqual(d.position, 0)
        for _ in 0..<5 { XCTAssertTrue(d.slide()) }
        XCTAssertEqual(d.layout.spanEnd - d.layout.spanStart, span)
        XCTAssertEqual(d.key, 21 * 60 - 30 - 75)
    }

    func testHoldingAtAnEndReachesTheWholeNightAndStops() {
        var early = drag(21 * 60)
        early.move(to: 0)
        var steps = 0
        while early.slide() { steps += 1; XCTAssertLessThan(steps, 200) }
        XCTAssertEqual(early.key, NightTrackDrag.earliest)
        XCTAssertEqual(early.minutes, 7 * 60)

        var late = drag(25 * 60)
        late.move(to: 1.4)
        steps = 0
        while late.slide() { steps += 1; XCTAssertLessThan(steps, 200) }
        XCTAssertEqual(late.minutes, 6 * 60 + 45, "never into the next night")
        XCTAssertEqual(late.position, late.layout.position(key: late.key), accuracy: 0.05)
    }

    func testAStopFromTheMorningAfterStaysAfterTheNight() {
        let noon = 24 * 60 + 12 * 60
        let layout = NightRibbonLayout.evening(keys: [22 * 60, noon])
        var d = drag(noon, on: layout, last: NightTrackDrag.latestMorningAfter)
        XCTAssertEqual(d.minutes, 12 * 60)
        d.move(to: layout.position(key: noon - 60))
        XCTAssertEqual(d.minutes, 11 * 60)
        XCTAssertGreaterThan(d.position, layout.position(key: 22 * 60))
    }

    // MARK: Which stop

    func testAFingerTakesTheNearestStop() {
        let keys = [21 * 60 + 10, 21 * 60 + 40, 25 * 60]
        func pick(_ key: Int) -> Int? {
            NightTrackDrag.nearest(to: evening.position(key: key), keys: keys, layout: evening)
        }
        XCTAssertEqual(pick(21 * 60 + 20), 0)
        XCTAssertEqual(pick(21 * 60 + 30), 1)
        XCTAssertEqual(pick(25 * 60 + 10), 2)
        XCTAssertNil(pick(23 * 60 + 15), "nothing there to pick up")
        XCTAssertEqual(NightTrackDrag.nearest(to: 0.5, keys: [1395, 1395], layout: evening), 1)
        XCTAssertNil(NightTrackDrag.nearest(to: 0.5, keys: [], layout: evening))
    }
}
