import XCTest
@testable import LoreCore

/// Last night's draft with the calendar: events name stops, or become "Were you here?" stops.
/// Fixtures only (made-up places and times), no EventKit.
final class NightDraftCalendarTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let night = "2026-12-12"
    private let dante = (lat: 40.7290, lon: -74.0003)
    private let pisellino = (lat: 40.7337, lon: -74.0059)
    private let employeesOnly = (lat: 40.7339, lon: -74.0055)

    private func at(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }

    private func event(_ title: String, _ location: String, _ from: Date, _ to: Date,
                       _ p: (lat: Double, lon: Double)? = nil, allDay: Bool = false) -> ImportEvent {
        ImportEvent(id: title, title: title, startsAt: from, endsAt: to, isAllDay: allDay, location: location,
                    latitude: p?.lat, longitude: p?.lon)
    }

    private func visitStop(_ p: (lat: Double, lon: Double), _ from: Date, _ to: Date) -> DraftStop {
        DraftStop(source: .visit, arrival: from, departure: to, latitude: p.lat, longitude: p.lon)
    }

    func testOnlyTimedEventsWithAPlaceInsideTheNight() {
        let events = [
            event("Dinner", "Dante, 79 MacDougal St", at(12, 20), at(12, 22), dante),
            event("Lunch", "Dante", at(12, 13), at(12, 14), dante),               // before 6 PM
            event("Day off", "Dante", at(12, 0), at(13, 0), dante, allDay: true),  // all day
            event("Call", "", at(12, 21), at(12, 22)),                              // no place
            event("Errand", "79 MacDougal St", at(12, 21), at(12, 22), dante),     // street only
        ]
        XCTAssertEqual(NightDraftRules.nightEvents(events, nightDate: night, calendar: calendar).map(\.title), ["Dinner"])
    }

    func testPlaceNameIsTheLocationsFirstPart() {
        XCTAssertEqual(NightDraftRules.eventPlaceName(event("x", "Bar Pisellino, 52 Grove St, New York", at(12, 20), at(12, 21))),
                       "Bar Pisellino")
        XCTAssertNil(NightDraftRules.eventPlaceName(event("x", "  ", at(12, 20), at(12, 21))))
        XCTAssertNil(NightDraftRules.eventPlaceName(event("x", "52 Grove St", at(12, 20), at(12, 21))))
    }

    func testAnEventAtAStopsTimeAndPlaceNamesIt() {
        let stops = [visitStop(dante, at(12, 20, 10), at(12, 21, 50))]
        let out = NightDraftRules.addingEvents([event("Dinner", "Dante", at(12, 20), at(12, 22), dante)], to: stops)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].eventName, "Dante")
        XCTAssertEqual(out[0].source, .visit)
    }

    func testAnEventWithAPlaceAndNoStopBecomesACalendarStop() {
        let stops = [visitStop(dante, at(12, 20), at(12, 22))]
        let out = NightDraftRules.addingEvents([event("Drinks", "Employees Only", at(12, 23), at(13, 1), employeesOnly)],
                                               to: stops)
        XCTAssertEqual(out.map(\.source), [.visit, .calendar])
        XCTAssertEqual(out[1].eventName, "Employees Only")
        XCTAssertEqual(out[1].arrival, at(12, 23))
    }

    func testAnEventFarFromTheStopAtTheSameTimeIsItsOwnStop() {
        let stops = [visitStop(dante, at(12, 20), at(12, 22))]
        let far = (lat: 40.7800, lon: -73.9500)
        let out = NightDraftRules.addingEvents([event("Drinks", "Uptown Bar", at(12, 20), at(12, 22), far)], to: stops)
        XCTAssertEqual(out.count, 2)
        XCTAssertNil(out.first { $0.source == .visit }?.eventName)
        XCTAssertEqual(out.first { $0.source == .calendar }?.eventName, "Uptown Bar")
    }

    func testAnEventWithNoMapSpotOnlyNamesAStopAtItsTime() {
        let stops = [visitStop(dante, at(12, 20), at(12, 22))]
        XCTAssertEqual(NightDraftRules.addingEvents([event("Dinner", "Dante", at(12, 20), at(12, 21))], to: stops)
            .map(\.eventName), ["Dante"])
        XCTAssertEqual(NightDraftRules.addingEvents([event("Late", "Somewhere", at(13, 2), at(13, 3))], to: stops).count, 1)
    }

    func testTheCalendarsPlaceWinsOverANearerOne() throws {
        var stop = visitStop(pisellino, at(12, 21), at(12, 23))
        stop.eventName = "Employees Only"
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: [
            DraftPlaceCandidate(name: "Bar Pisellino", category: .drinks, latitude: pisellino.lat, longitude: pisellino.lon),
            DraftPlaceCandidate(name: "Employees Only", category: .drinks, latitude: employeesOnly.lat, longitude: employeesOnly.lon),
        ]))
        XCTAssertEqual(match.place.name, "Employees Only")
    }

    func testACalendarStopIsOfferedButAlwaysAsked() {
        let stop = DraftStop(source: .calendar, arrival: at(12, 23), departure: at(13, 1),
                             latitude: employeesOnly.lat, longitude: employeesOnly.lon, eventName: "Employees Only")
        let match = NightDraftRules.pickVenue(for: stop, candidates: [
            DraftPlaceCandidate(name: "Employees Only", category: .drinks, latitude: employeesOnly.lat, longitude: employeesOnly.lon),
        ])
        let assessment = NightDraftRules.assess([stop], matches: [match])
        XCTAssertTrue(assessment.offers)
        XCTAssertFalse(assessment.stops[0].isSure)
        XCTAssertTrue(NightDraftRules.hasDraftMaterial([stop]))
    }

    func testTitleIsTheFirstEventsTitle() {
        XCTAssertEqual(NightDraftRules.eventTitle([event("  ", "Dante", at(12, 20), at(12, 21)),
                                                   event("WV Holiday Bar Crawl", "Dante", at(12, 21), at(12, 23))]),
                       "WV Holiday Bar Crawl")
        XCTAssertNil(NightDraftRules.eventTitle([]))
    }

    func testSourceLineNamesTheCalendar() {
        XCTAssertEqual(NightDraftText.source(fromVisits: true, fromPhotos: true), "from your phone's visits and photos")
        XCTAssertEqual(NightDraftText.source(fromVisits: false, fromPhotos: true, fromCalendar: true),
                       "from your photos and calendar")
        XCTAssertEqual(NightDraftText.source(fromVisits: false, fromPhotos: false, fromCalendar: true), "from your calendar")
        XCTAssertEqual(NightDraftText.source(fromVisits: true, fromPhotos: true, fromCalendar: true),
                       "from your phone's visits, photos and calendar")
    }
}
