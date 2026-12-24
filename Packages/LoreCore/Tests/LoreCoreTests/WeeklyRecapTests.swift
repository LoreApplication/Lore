import XCTest
@testable import LoreCore

final class WeeklyRecapTests: XCTestCase {

    private func night(_ id: String, _ date: String, person: String = "", title: String? = nil,
                       stops: [(String, Int)] = []) -> (Evening, [Venue]) {
        let venues = stops.enumerated().map { i, s in
            Venue(id: "\(id)-s\(i)", name: s.0, category: .dinner, eveningId: id, timeMinutes: s.1)
        }
        return (Evening(id: id, title: title ?? id, person: person, date: date, stopIds: venues.map(\.id)), venues)
    }

    private func db(_ nights: [(Evening, [Venue])], rank: [String] = []) -> AppDatabase {
        var d = AppDatabase()
        for (ev, vs) in nights {
            d.evenings[ev.id] = ev
            for v in vs { d.items[v.id] = v }
        }
        d.eveningRank = rank
        return d
    }

    // MARK: Week boundaries (Monday to Sunday)

    func testLastFullWeekFromWednesday() {
        let w = lastFullWeek(before: "2026-12-09")   // a Wednesday
        XCTAssertEqual(w?.start, "2026-11-30")
        XCTAssertEqual(w?.end, "2026-12-06")
    }

    func testLastFullWeekFromMondayAndSunday() {
        XCTAssertEqual(lastFullWeek(before: "2026-12-07")?.start, "2026-11-30")   // Monday
        XCTAssertEqual(lastFullWeek(before: "2026-12-13")?.start, "2026-11-30")   // Sunday, same week
        XCTAssertEqual(lastFullWeek(before: "2026-12-14")?.start, "2026-12-07")   // next Monday
    }

    func testLastFullWeekAcrossNewYear() {
        let w = lastFullWeek(before: "2027-01-01")
        XCTAssertEqual(w?.start, "2026-12-21")
        XCTAssertEqual(w?.end, "2026-12-27")
    }

    func testBadDateIsNil() {
        XCTAssertNil(lastFullWeek(before: "May 3"))
    }

    // MARK: Recap contents

    func testEmptyWeekIsNil() {
        let d = db([night("a", "2026-11-20", stops: [("Dante", 1200)])])
        XCTAssertNil(weeklyRecap(db: d, today: "2026-12-09"))
    }

    func testCountsOnlyTheWeeksNights() {
        let d = db([
            night("before", "2026-11-29", stops: [("Dante", 1200)]),
            night("mon", "2026-11-30", stops: [("Los Tacos", 1180), ("High Line", 1275)]),
            night("sun", "2026-12-06T21:00:00", stops: [("Bar Pisellino", 1300)]),
            night("after", "2026-12-07", stops: [("Lucien", 1200)]),
        ])
        let r = weeklyRecap(db: d, today: "2026-12-09")
        XCTAssertEqual(r?.nights, 2)
        XCTAssertEqual(r?.stops, 3)
        XCTAssertEqual(r?.headline, "2 nights out, 3 stops")
        XCTAssertEqual(r?.weekStart, "2026-11-30")
    }

    func testSingularHeadline() {
        let d = db([night("a", "2026-12-01", stops: [("Dante", 1200)])])
        XCTAssertEqual(weeklyRecap(db: d, today: "2026-12-09")?.headline, "1 night out, 1 stop")
    }

    func testNewSpotsSkipPlacesSeenBeforeIgnoringCaseAndAccents() {
        let d = db([
            night("old", "2026-10-01", stops: [("Café Mogador", 1200)]),
            night("a", "2026-12-01", stops: [("cafe  mogador", 1200), ("Dante", 1320)]),
            night("b", "2026-12-04", stops: [("DANTE", 1200), ("Lucien", 1300)]),
        ])
        XCTAssertEqual(weeklyRecap(db: d, today: "2026-12-09")?.newSpots, ["Dante", "Lucien"])
    }

    /// The recap goes out as an image: a friend's home was named on it as a "New spot".
    func testSomeonesPlaceIsNeverANewSpot() {
        var d = db([night("a", "2026-12-01", stops: [("Sam's place", 1200), ("Dante", 1320)])])
        d.items["a-s0"]?.subtype = PrivatePlace.subtype
        let r = weeklyRecap(db: d, today: "2026-12-09")
        XCTAssertEqual(r?.newSpots, ["Dante"])
        XCTAssertEqual(r?.stops, 2, "it still counts as a stop")
    }

    func testNewSpotsFollowTheNightsTimeline() {
        // 1 AM sorts after 11 PM in a night.
        let d = db([night("a", "2026-12-05", stops: [("Late", 60), ("Early", 1380)])])
        XCTAssertEqual(weeklyRecap(db: d, today: "2026-12-09")?.newSpots, ["Early", "Late"])
    }

    func testBestNightIsHighestRankedInTheWeek() {
        let d = db([
            night("x", "2026-10-01", title: "Old favorite"),
            night("a", "2026-12-01", title: "Tacos"),
            night("b", "2026-12-03", title: "Karaoke"),
        ], rank: ["x", "b", "a"])
        XCTAssertEqual(weeklyRecap(db: d, today: "2026-12-09")?.best,
                       RecapBest(title: "Karaoke", position: 2, total: 3))
    }

    func testUnrankedWeekHasNoBest() {
        let d = db([night("a", "2026-12-01")], rank: ["x"])
        XCTAssertNil(weeklyRecap(db: d, today: "2026-12-09")?.best)
    }

    func testPeopleDedupedAcrossTypedAndTagged() {
        let d = db([
            night("a", "2026-12-01", person: "Sam"),
            night("b", "2026-12-02", person: " sam "),
            night("c", "2026-12-03", person: ""),
        ])
        let r = weeklyRecap(db: d, today: "2026-12-09", extraPeople: ["b": ["Nia"], "c": ["Sam", "Jordan"]])
        XCTAssertEqual(r?.people, ["Sam", "Nia", "Jordan"])
    }

    func testPeopleLine() {
        XCTAssertEqual(recapPeopleLine([]), "")
        XCTAssertEqual(recapPeopleLine(["Sam"]), "Sam")
        XCTAssertEqual(recapPeopleLine(["Sam", "Nia"]), "Sam and Nia")
        XCTAssertEqual(recapPeopleLine(["Sam", "Nia", "Jordan"]), "Sam, Nia and Jordan")
        XCTAssertEqual(recapPeopleLine(["Sam", "Nia", "Jordan", "Mo", "Lee"]), "Sam, Nia, Jordan and 2 more")
    }
}
