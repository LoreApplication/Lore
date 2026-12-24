import XCTest
@testable import LoreCore

/// Times on the page a suggested night is edited on: after midnight is the next day, and the stops
/// stay in the night's order.
final class NightStopTimesTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let night = "2026-12-05"
    private let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
    private let smalls = ImportPlace(name: "Smalls", category: .club, latitude: 40.7344, longitude: -74.0027)

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func stop(_ id: String, _ arrived: Date, nextDay: Bool = false) -> MatchedStop {
        MatchedStop(id: id, place: dante, alternatives: [], arrivedAt: arrived, photoCount: 1, eventTitle: nil,
                    timeZone: newYork, isNextDay: nextDay)
    }

    func testAfterMidnightIsTheNextDay() {
        XCTAssertEqual(nightMoment(nightDate: night, minutes: 23 * 60, timeZone: newYork), at(5, 23))
        XCTAssertEqual(nightMoment(nightDate: night, minutes: 90, timeZone: newYork), at(6, 1, 30))
        XCTAssertEqual(nightMoment(nightDate: night, minutes: 12 * 60, nextDay: true, timeZone: newYork), at(6, 12))
        XCTAssertNil(nightMoment(nightDate: "last Friday", minutes: 90, timeZone: newYork))
        // Over the end of a month.
        XCTAssertEqual(nightMoment(nightDate: "2026-11-30", minutes: 60, timeZone: newYork), at(1, 1))
    }

    func testMovingAStop() {
        var s = stop("1", at(5, 23, 50))
        s.setClock(0, nightDate: night)
        XCTAssertEqual(s.arrivedAt, at(6, 0))
        XCTAssertEqual(s.timeMinutes(), 0)
        s.setClock(22 * 60 + 15, nightDate: night)
        XCTAssertEqual(s.arrivedAt, at(5, 22, 15), "back before midnight")
        XCTAssertFalse(s.isNextDay)
    }

    /// 6:45 AM and on is the morning after, not 7 AM on the day the night began.
    func testPastSevenAStopGoesOnToTheMorningAfter() {
        var s = stop("1", at(6, 6, 45))
        s.setClock(7 * 60, nightDate: night)
        XCTAssertTrue(s.isNextDay)
        XCTAssertEqual(s.arrivedAt, at(6, 7))
        s.setClock(6 * 60 + 45, nightDate: night)
        XCTAssertFalse(s.isNextDay)
        XCTAssertEqual(s.arrivedAt, at(6, 6, 45))
        var matinee = stop("2", at(5, 14))
        matinee.setClock(13 * 60 + 45, nightDate: night)
        XCTAssertFalse(matinee.isNextDay, "an early start stays at the start")
        XCTAssertEqual(matinee.arrivedAt, at(5, 13, 45))
    }

    func testTheNightsOrder() {
        let stops = [stop("brunch", at(6, 12), nextDay: true), stop("late", at(6, 1)), stop("first", at(5, 20)),
                     stop("same", at(5, 20, 5))]
        XCTAssertEqual(inNightOrder(stops).map(\.id), ["first", "same", "late", "brunch"])
    }

    func testAnAddedPlaceHasNothingLeftToAsk() {
        let s = MatchedStop.added(id: "a", place: smalls, minutes: 90, nightDate: night, beside: [])
        XCTAssertEqual(s.arrivedAt, at(6, 1, 30))
        XCTAssertEqual(s.photoCount, 0)
        XCTAssertTrue(s.pickedByHand)
        XCTAssertFalse(s.isUnsure)
        // A home has no spot to read a clock from: the night's own.
        let home = ImportPlace(name: "Sam's place", category: .other, subtype: PrivatePlace.subtype, latitude: 0, longitude: 0)
        let there = MatchedStop.added(id: "b", place: home, minutes: 23 * 60, nightDate: night, beside: [stop("1", at(5, 20))])
        XCTAssertEqual(there.timeZone, newYork)
        XCTAssertEqual(there.arrivedAt, at(5, 23))
        XCTAssertTrue(importMapPins([there]).isEmpty)
    }
}
