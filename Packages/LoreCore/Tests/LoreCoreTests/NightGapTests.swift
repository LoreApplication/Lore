import XCTest
@testable import LoreCore

/// "Anywhere in between?": which stretches of a suggested night it's asked about.
final class NightGapTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let night = "2026-12-05"
    private let dante = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7288, longitude: -74.0018)
    private let smalls = ImportPlace(name: "Smalls", category: .club, latitude: 40.7344, longitude: -74.0027)

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private func stop(_ id: String, _ arrived: Date, until: Date? = nil, at place: ImportPlace? = nil,
                      nextDay: Bool = false) -> MatchedStop {
        var s = MatchedStop(id: id, place: place ?? dante, alternatives: [], arrivedAt: arrived, photoCount: 1,
                            eventTitle: nil, timeZone: newYork, isNextDay: nextDay)
        s.endsAt = until
        return s
    }
    private func ids(_ stops: [MatchedStop], putAway: [Date] = []) -> [String] {
        nightGaps(stops, putAway: putAway).map(\.id)
    }

    func testNinetyMinutesFromTheEndOfOneToTheNext() {
        XCTAssertEqual(ids([stop("a", at(5, 21)), stop("b", at(5, 22, 30))]), ["a>b"])
        XCTAssertEqual(ids([stop("a", at(5, 21)), stop("b", at(5, 22, 29))]), [])
        XCTAssertEqual(ids([stop("a", at(5, 21), until: at(5, 22)), stop("b", at(5, 23))]), [], "still there at 10")
        XCTAssertEqual(ids([stop("a", at(5, 22), until: at(5, 21)), stop("b", at(5, 23))]), [], "moved later by hand")
        XCTAssertEqual(ids([]), [])
        XCTAssertEqual(ids([stop("a", at(5, 21))]), [])
    }

    func testTheMiddleIsAfterMidnightWhenItShouldBe() throws {
        let stops = [stop("a", at(5, 22), until: at(5, 23)), stop("b", at(6, 2, 10))]
        let gap = try XCTUnwrap(nightGaps(stops).first)
        XCTAssertEqual(gap.minutes, 30, "12:35 AM, down to the quarter hour")
        let added = MatchedStop.added(id: "new", place: smalls, minutes: gap.minutes, nightDate: night, beside: stops)
        XCTAssertEqual(added.arrivedAt, at(6, 0, 30))
        XCTAssertEqual(inNightOrder(stops + [added]).map(\.id), ["a", "new", "b"])
    }

    func testOnlyTheTwoLongestInTheNightsOrder() {
        let stops = [stop("a", at(5, 17)), stop("b", at(5, 20)), stop("c", at(5, 21, 45)), stop("d", at(6, 0))]
        XCTAssertEqual(ids(stops), ["a>b", "c>d"])
        let middle = nightGaps(stops)[0].middle
        XCTAssertEqual(ids(stops, putAway: [middle]), ["c>d"], "closing one doesn't bring up the third")
    }

    func testAPlaceAddedThereAnswersIt() {
        let stops = [stop("a", at(5, 19)), stop("b", at(6, 1)), stop("c", at(6, 1, 30))]
        func with(_ minutes: Int) -> [MatchedStop] {
            inNightOrder(stops + [.added(id: "new", place: smalls, minutes: minutes, nightDate: night, beside: stops)])
        }
        XCTAssertEqual(ids(with(20 * 60)), [], "nor the five hours left after it")
        XCTAssertEqual(ids(with(3 * 60)), ["a>b"], "added somewhere else")
        XCTAssertEqual(ids(with(18 * 60)), ["a>b"])
    }

    /// Closed is closed, also once the stop on one side is taken off.
    func testAClosedOneStaysClosed() {
        let a = stop("a", at(5, 20)), b = stop("b", at(5, 23)), c = stop("c", at(5, 23, 30))
        let middle = nightGaps([a, b, c])[0].middle
        XCTAssertEqual(ids([a, b, c], putAway: [middle]), [])
        XCTAssertEqual(ids([a, c], putAway: [middle]), [])
    }

    func testNeverBesideSomeonesPlaceOrTheMorningAfter() {
        let home = DeepvisionHouseParty.place(latitude: 40.73, longitude: -74.0)
        let a = stop("a", at(5, 20)), c = stop("c", at(6, 2))
        XCTAssertEqual(ids([a, stop("home", at(5, 23), at: home), c]), [])
        XCTAssertEqual(ids([c, stop("brunch", at(6, 12), nextDay: true)]), [])
    }

    func testWhereToLook() {
        func spots(_ to: ImportPlace) -> [ImportSpot] {
            NightGap(from: stop("a", at(5, 20)), to: stop("b", at(5, 23), at: to)).searchSpots
        }
        XCTAssertEqual(spots(dante), [dante.spot])
        let three = spots(smalls)
        XCTAssertEqual(three.count, 3)
        XCTAssertEqual(three[0].latitude, 40.7316, accuracy: 0.0001)
        XCTAssertEqual(Array(three.dropFirst()), [dante.spot, smalls.spot])
        let boston = ImportPlace(name: "Drink", category: .drinks, latitude: 42.3514, longitude: -71.0486)
        XCTAssertEqual(spots(boston), [dante.spot, boston.spot])
        XCTAssertEqual(spots(ImportPlace(name: "Juniper Room", category: .drinks, latitude: 0, longitude: 0)), [dante.spot])
    }
}
