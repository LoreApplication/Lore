import XCTest
@testable import LoreCore

/// #288 audit: the calendar names the night only through a stop that's kept. Each stop an
/// event names carries that event's title; the night takes the first kept stop's.
final class NightDraftEventTitleTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let dante = (lat: 40.7290, lon: -74.0003)
    private let employeesOnly = (lat: 40.7339, lon: -74.0055)

    private func at(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }

    private func event(_ title: String, _ location: String, _ from: Date, _ to: Date,
                       _ p: (lat: Double, lon: Double)?) -> ImportEvent {
        ImportEvent(id: title, title: title, startsAt: from, endsAt: to, location: location,
                    latitude: p?.lat, longitude: p?.lon)
    }

    func testEachStopCarriesTheTitleOfTheEventThatNamedIt() {
        let visit = DraftStop(source: .visit, arrival: at(12, 20), departure: at(12, 22),
                              latitude: dante.lat, longitude: dante.lon)
        let out = NightDraftRules.addingEvents([
            event("Dinner with Sam", "Dante", at(12, 20), at(12, 22), dante),
            event("  WV Holiday Bar Crawl ", "Employees Only", at(12, 23), at(13, 1), employeesOnly),
        ], to: [visit])
        XCTAssertEqual(out.map(\.eventTitle), ["Dinner with Sam", "WV Holiday Bar Crawl"])
    }

    func testAnEventThatNamesNoStopTitlesNothing() {
        // No map spot and no stop at its time: it names nothing, so it can't title the night.
        let out = NightDraftRules.addingEvents([event("Late show", "Somewhere", at(13, 2), at(13, 3), nil)], to: [
            DraftStop(source: .visit, arrival: at(12, 20), departure: at(12, 22), latitude: dante.lat, longitude: dante.lon),
        ])
        XCTAssertEqual(out.map(\.eventTitle), [nil])
    }

    func testTheNightTakesTheFirstKeptStopsEventTitle() {
        XCTAssertEqual(NightDraftText.title(names: ["Dante", "Employees Only"], eventTitles: [nil, "WV Holiday Bar Crawl"]),
                       "WV Holiday Bar Crawl")
        XCTAssertEqual(NightDraftText.title(names: ["Dante", "Bar Pisellino"], eventTitles: [nil, nil]),
                       "Dante, then Bar Pisellino")
        XCTAssertEqual(NightDraftText.title(names: [], eventTitles: []), "")
    }
}
