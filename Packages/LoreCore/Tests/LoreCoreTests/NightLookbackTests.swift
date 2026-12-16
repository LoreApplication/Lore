import XCTest
@testable import LoreCore

/// How far back "Add past nights" looks (Ben, Dec 13): 3 months, then 3 more each time fewer than
/// 5 nights turned up, up to 24 months or 30 nights.
final class NightLookbackTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/New_York")!
    private var now: Date {
        storedDayCalendar(timeZone: zone).date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12))!
    }

    /// One night for each number of days ago.
    private func nights(daysAgo: [Int]) -> [SuggestedNight] {
        daysAgo.map { SuggestedNight(date: storedDayString(now.addingTimeInterval(-Double($0) * 86_400), timeZone: zone),
                                     stops: []) }
    }
    private func look(_ daysAgo: [Int], _ config: NightImportConfig = .standard) -> NightLookback {
        NightLookback(nights(daysAgo: daysAgo), now: now, timeZone: zone, config: config)
    }

    func testTheNumbers() {
        let c = NightImportConfig.standard
        XCTAssertEqual([c.lookbackStepMonths, c.enoughNights, c.maxLookbackMonths, c.maxNights], [3, 5, 24, 30])
    }

    func testFiveInThreeMonthsIsEnough() {
        var l = look([10, 20, 30, 40, 80, 120, 400])
        let found = l.next(shown: 0)
        XCTAssertEqual(found, nights(daysAgo: [10, 20, 30, 40, 80]))
        XCTAssertEqual(l.months, 3)
        XCTAssertTrue(l.next(shown: 5).isEmpty, "five turned up, so it stops by itself")
        XCTAssertEqual(l.months, 3)
        XCTAssertTrue(l.hasOlder)
    }

    /// Every night in the window counts, not just the first five.
    func testAWindowIsTakenWhole() {
        var l = look(Array(1...12).map { $0 * 7 })
        XCTAssertEqual(l.next(shown: 0).count, 12)
        XCTAssertFalse(l.hasOlder)
    }

    func testFewerThanFiveGoesBackThreeMonthsAtATime() {
        var l = look([10, 20, 30, 40, 130, 250])
        XCTAssertEqual(l.next(shown: 0).count, 5, "4 in the first 3 months, 1 more by 6")
        XCTAssertEqual(l.months, 6)
    }

    func testItKeepsGoingUntilEnoughTurnUp() {
        var l = look([10, 200, 300, 400, 500, 600])
        XCTAssertEqual(l.next(shown: 0), nights(daysAgo: [10, 200, 300, 400, 500]))
        XCTAssertEqual(l.months, 18)
    }

    func testItStopsAtTwoYears() {
        var l = look([10, 700, 800])
        XCTAssertEqual(l.next(shown: 0), nights(daysAgo: [10, 700]))
        XCTAssertEqual(l.months, 24)
        XCTAssertTrue(l.next(shown: 2).isEmpty)
        var none = look([])
        XCTAssertTrue(none.next(shown: 0).isEmpty)
        XCTAssertEqual(none.months, 24, "it looked the whole way before saying there's nothing")
        XCTAssertFalse(none.hasOlder)
    }

    func testItStopsAtThirtyNightsAndTheRestCanStillBeHad() {
        var l = look(Array(1...45))
        XCTAssertEqual(l.next(shown: 0), nights(daysAgo: Array(1...30)))
        XCTAssertTrue(l.hasOlder)
        XCTAssertTrue(l.next(shown: 30).isEmpty)
        XCTAssertEqual(l.next(shown: 0), nights(daysAgo: Array(31...45)), "a new pass starts where the last one ended")
        XCTAssertEqual(l.months, 3)
    }

    /// Nights whose places couldn't be named were never shown, so they didn't turn up.
    func testNightsThatWereNotShownDoNotCount() {
        var l = look([10, 20, 30, 40, 50, 100, 110, 200])
        XCTAssertEqual(l.next(shown: 0).count, 5)
        XCTAssertEqual(l.next(shown: 3), nights(daysAgo: [100, 110]))
        XCTAssertEqual(l.months, 6)
    }

    func testTheEdgeOfThreeMonths() {
        // Sep 13 is the first night of the past 3 months from Dec 13; Sep 12 is the one before.
        XCTAssertEqual(lookbackStart(months: 3, now: now, timeZone: zone), "2026-09-13")
        var c = NightImportConfig()
        c.enoughNights = 1
        var l = NightLookback([SuggestedNight(date: "2026-09-13", stops: []), SuggestedNight(date: "2026-09-12", stops: [])],
                              now: now, timeZone: zone, config: c)
        XCTAssertEqual(l.next(shown: 0).map(\.date), ["2026-09-13"])
    }

    func testTheNumbersCanBeChanged() {
        var c = NightImportConfig()
        c.lookbackStepMonths = 5
        c.maxLookbackMonths = 12
        c.maxNights = 3
        var l = look([10, 200, 340, 350, 500], c)
        XCTAssertEqual(l.next(shown: 0).count, 3)
        XCTAssertEqual(l.months, 12, "5, 10, then 12, not 15")
        c.lookbackStepMonths = 0
        var stuck = look([500], c)
        XCTAssertTrue(stuck.next(shown: 0).isEmpty, "a step of 0 still ends")
    }

    func testLabels() {
        XCTAssertEqual([3, 6, 12, 15, 24].map(lookbackLabel), ["the past 3 months", "the past 6 months", "the past year",
                                                              "the past 15 months", "the past 2 years"])
    }
}
