import XCTest
@testable import LoreCore

/// Reading the place out of an evening's calendar events, and leaning a stop's guess towards it
/// (CalendarVenueMatch.swift). Made-up events, December 2026 in New York.
final class CalendarVenueMatchTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// Where the stop's photos were. Carbone is 35 m along, Corner Tap right there.
    private let here = (lat: 40.7279, lon: -74.0002)
    private func east(_ meters: Double) -> Double { here.lon + meters / (111_320 * cos(here.lat * .pi / 180)) }
    private var tap: ImportPlace { ImportPlace(name: "Corner Tap", category: .dinner, latitude: here.lat, longitude: here.lon) }
    private var carbone: ImportPlace { ImportPlace(name: "Carbone", category: .dinner, latitude: here.lat, longitude: east(35)) }

    private func event(_ title: String, location: String = "", notes: String? = nil, from: Date? = nil, to: Date? = nil,
                       allDay: Bool = false, spot: (lat: Double, lon: Double)? = nil,
                       status: CalendarEventStatus = .going) -> ImportEvent {
        var e = ImportEvent(id: title, title: title, startsAt: from ?? at(5, 20), endsAt: to ?? at(5, 22), isAllDay: allDay,
                            location: location, latitude: spot?.lat, longitude: spot?.lon)
        e.notes = notes
        e.status = status
        return e
    }

    private func plans(_ events: [ImportEvent], from: Date? = nil, to: Date? = nil) -> [PlannedVenue] {
        CalendarVenueMatch.plans(events, arrival: from ?? at(5, 20, 15), departure: to ?? at(5, 21, 30),
                                 latitude: here.lat, longitude: here.lon, calendar: cal)
    }

    private func guess(_ events: [ImportEvent], from: Date? = nil) -> [String] {
        let stop = StopFix(latitude: here.lat, longitude: here.lon, accuracy: 10)
        let clues = StopClues(plans: plans(events, from: from, to: from))
        return PlaceGuess.rank([tap, carbone], at: stop, hour: 20, clues: clues, radius: 120, allowsOther: false)
            .map(\.place.name)
    }

    // MARK: Invite styles

    func testEachInviteStyleNamesThePlace() {
        let cases: [(event: ImportEvent, name: String, source: InviteSource)] = [
            (event("Reservation at Carbone", notes: "Booked with Resy"), "Carbone", .resy),
            (event("Resy: Carbone"), "Carbone", .resy),
            (event("Carbone", notes: "Manage your booking at https://resy.com/r/1"), "Carbone", .resy),
            (event("Your reservation at Via Carota for 4 at 7:30 PM", notes: "OpenTable"), "Via Carota", .openTable),
            (event("Via Carota (OpenTable)"), "Via Carota", .openTable),
            (event("Mia's Holiday Thing", location: "Le Bain, 848 Washington St, New York",
                   notes: "https://partiful.com/e/abc"), "Le Bain", .partiful),
            (event("Founders Supper", notes: "https://lu.ma/xyz\nLocation: Nowadays, 56-06 Cooper Ave"), "Nowadays", .luma),
            (event("Dinner at Carbone with Sam"), "Carbone", .other),
            (event("Drinks @ Dante"), "Dante", .other),
            (event("drinks at Dante at 9"), "Dante", .other),
            (event("Dinner at 8 at Carbone"), "Carbone", .other),
            (event("Dinner: Via Carota 🍝"), "Via Carota", .other),
            (event("Show at Terminal 5"), "Terminal 5", .other),
            (event("Comedy at 54 Below on Friday"), "54 Below", .other),
            (event("Carbone reservation"), "Carbone", .other),
            (event("Birthday drinks at The Bar at Baccarat"), "The Bar at Baccarat", .other),
            (event("Team night out", notes: "Table for 8 is confirmed at Corner Tap. See you there!"), "Corner Tap", .other),
        ]
        for c in cases {
            let plan = CalendarVenueMatch.plan(c.event, calendar: cal)
            XCTAssertTrue(plan?.names.contains(c.name) ?? false,
                          "\"\(c.event.title)\" should name \(c.name), got \(plan?.names ?? [])")
            XCTAssertEqual(plan?.source, c.source, c.event.title)
        }
    }

    func testALocationWithAnAddressGivesBoth() throws {
        let comma = try XCTUnwrap(CalendarVenueMatch.plan(event("Dinner", location: "Carbone, 181 Thompson St, New York, NY"), calendar: cal))
        XCTAssertEqual(comma.names, ["Carbone"])
        XCTAssertEqual(comma.address, "181 Thompson St, New York, NY")
        let dash = try XCTUnwrap(CalendarVenueMatch.plan(event("Dinner", location: "Carbone - 181 Thompson St"), calendar: cal))
        XCTAssertEqual(dash.names, ["Carbone"])
        XCTAssertEqual(dash.address, "181 Thompson St")
        let lines = try XCTUnwrap(CalendarVenueMatch.plan(event("Dinner", location: "Carbone\n181 Thompson St, New York"), calendar: cal))
        XCTAssertEqual(lines.names, ["Carbone"])
        // The address is the location, and the name is in the title.
        let split = try XCTUnwrap(CalendarVenueMatch.plan(event("Dinner at Carbone", location: "181 Thompson St, New York"), calendar: cal))
        XCTAssertEqual(split.names, ["Carbone"])
        XCTAssertEqual(split.address, "181 Thompson St, New York")
        let title = try XCTUnwrap(CalendarVenueMatch.plan(event("Carbone - 181 Thompson St"), calendar: cal))
        XCTAssertEqual(title.names, ["Carbone"])
        XCTAssertEqual(title.address, "181 Thompson St")
        XCTAssertEqual(title.startsAt, at(5, 20))
    }

    func testEventsThatNameNoPlaceAreNoPlan() {
        for e in [event("Dinner"), event("Drinks with Sam"), event("Dinner at home"), event("Drinks at my place"),
                  event("Party at 12 Bedford St"), event("Call at 8"), event("Catch up", location: "https://zoom.us/j/1"),
                  event("Dentist at Village Dental"), event("Flight at JFK"), event("")] {
            XCTAssertNil(CalendarVenueMatch.plan(e, calendar: cal), e.title)
        }
    }

    // MARK: Which events count

    func testCancelledDeclinedAllDayAndOtherPeoplesCalendarsAreIgnored() {
        let title = "Dinner at Carbone"
        XCTAssertNotNil(CalendarVenueMatch.plan(event(title), calendar: cal))
        for status in [CalendarEventStatus(isCancelled: true), CalendarEventStatus(isDeclined: true),
                       CalendarEventStatus(isFromOthersCalendar: true)] {
            XCTAssertFalse(status.counts)
            XCTAssertNil(CalendarVenueMatch.plan(event(title, status: status), calendar: cal))
            XCTAssertEqual(guess([event(title, status: status)]), ["Corner Tap", "Carbone"], "no plan, no lean")
        }
        XCTAssertNil(CalendarVenueMatch.plan(event(title, allDay: true), calendar: cal))
    }

    func testOnlyEveningsCount() {
        let title = "Drinks at Dante"
        XCTAssertNil(CalendarVenueMatch.plan(event(title, from: at(5, 13), to: at(5, 14)), calendar: cal), "1 PM")
        XCTAssertNotNil(CalendarVenueMatch.plan(event(title, from: at(5, 17), to: at(5, 18)), calendar: cal), "5 PM")
        XCTAssertNotNil(CalendarVenueMatch.plan(event(title, from: at(6, 1), to: at(6, 3)), calendar: cal), "1 AM")
        XCTAssertNil(CalendarVenueMatch.plan(event(title, from: at(6, 4), to: at(6, 5)), calendar: cal), "4 AM")
        XCTAssertNil(CalendarVenueMatch.plan(event(title, from: at(5, 18), to: at(6, 12)), calendar: cal), "18 hours is a trip")
    }

    // MARK: Matching a stop

    func testAPlanAtTheStopsTimeMatches() {
        XCTAssertEqual(plans([event("Dinner at Carbone")]).map(\.names), [["Carbone"]])
        // Half an hour early, and photos after an invite that only said when it starts.
        XCTAssertEqual(plans([event("Dinner at Carbone")], from: at(5, 19, 30), to: at(5, 19, 40)).count, 1)
        XCTAssertEqual(plans([event("Dinner at Carbone", to: at(5, 20))], from: at(5, 21, 45), to: at(5, 21, 45)).count, 1)
    }

    func testAnotherTimeDoesNot() {
        XCTAssertEqual(plans([event("Dinner at Carbone")], from: at(6, 0, 30), to: at(6, 1)), [], "over by then")
        XCTAssertEqual(plans([event("Dinner at Carbone")], from: at(5, 18), to: at(5, 19)), [], "not yet")
        XCTAssertEqual(plans([event("Dinner at Carbone")], from: at(4, 20), to: at(4, 21)), [], "the night before")
        XCTAssertEqual(guess([event("Dinner at Carbone")], from: at(6, 0, 30)), ["Corner Tap", "Carbone"])
    }

    func testAnEventOnTheMapHasToBeNearTheStop() {
        XCTAssertEqual(plans([event("Dinner at Carbone", spot: (here.lat, east(60)))]).count, 1)
        XCTAssertEqual(plans([event("Dinner at Carbone", spot: (here.lat, east(900)))]), [], "another Carbone, across town")
        XCTAssertEqual(guess([event("Dinner at Carbone", spot: (here.lat, east(900)))]), ["Corner Tap", "Carbone"])
    }

    func testTheClosestInTimeComesFirst() {
        let found = plans([event("Late show at Dante", from: at(5, 22), to: at(5, 23)), event("Dinner at Carbone")])
        XCTAssertEqual(found.first?.names, ["Carbone"])
        XCTAssertEqual(found.count, 2)
    }

    // MARK: The guess

    func testAPlanBeatsTheNearerPlace() {
        XCTAssertEqual(guess([]), ["Corner Tap", "Carbone"], "no events: the nearer one, as before")
        XCTAssertEqual(guess([event("Dinner at Carbone")]), ["Carbone", "Corner Tap"], "a title is enough")
        XCTAssertEqual(guess([event("Dinner at Nobu")]), ["Corner Tap", "Carbone"], "a plan for somewhere else changes nothing")
    }

    func testAPlanNeverAddsAPlaceTheLookupDidNotFind() {
        XCTAssertFalse(guess([event("Dinner at Nobu")]).contains("Nobu"))
    }

    func testACorrectionStillWinsOverAPlan() {
        let pick = KnownPlace(name: "Corner Tap", category: .dinner, latitude: tap.latitude, longitude: tap.longitude)
        let history = PlaceHistory(corrections: PlaceHistory.remembering(pick, atLatitude: here.lat, longitude: here.lon,
                                                                         in: [], now: at(1, 12)))
        let clues = StopClues(plans: plans([event("Dinner at Carbone")]))
        let stop = StopFix(latitude: here.lat, longitude: here.lon, accuracy: 10)
        XCTAssertEqual(PlaceGuess.rank([tap, carbone], at: stop, hour: 20, history: history, clues: clues, radius: 120,
                                       allowsOther: false).first?.place, tap, "you told Lore it was the tap")
    }

    /// Events now come with their notes, and some have no location. The flows that read the location
    /// field see exactly what they did.
    func testAnEventWithNoLocationStillSuggestsNoNightOrStop() {
        let e = event("Dinner at Carbone", notes: "Table for 4")
        XCTAssertEqual(suggestNights(photos: [], events: [e], excludedDates: [], now: at(20, 12), timeZone: newYork), [])
        XCTAssertEqual(NightDraftRules.nightEvents([e], nightDate: "2026-12-05", calendar: cal), [])
    }
}
