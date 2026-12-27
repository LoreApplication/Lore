import XCTest
@testable import LoreCore

/// Nights on trips: any city, in that city's own time, with its places and none from home.
final class NightImportTripTests: XCTestCase {
    private typealias Spot = (lat: Double, lon: Double)
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let dante: Spot = (40.7288, -74.0018)
    private let westlight: Spot = (40.7222, -73.9569)
    private let austin: Spot = (30.2696, -97.7365)
    private let lisbon: Spot = (38.7107, -9.1437)
    private let tokyo: Spot = (35.6595, 139.7005)

    private func at(_ zone: String, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: TimeZone(identifier: zone)!)
            .date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private var now: Date { at("America/New_York", 12, 13, 12) }

    private func photos(_ start: Date, _ spot: Spot, count: Int = 3) -> [ImportPhoto] {
        (0..<count).map { ImportPhoto(id: "\(start.timeIntervalSince1970)-\($0)", takenAt: start.addingTimeInterval(Double($0) * 1200),
                                      latitude: spot.lat, longitude: spot.lon, accuracy: 10) }
    }
    private func event(_ start: Date, _ location: String, spot: Spot? = nil) -> ImportEvent {
        ImportEvent(id: location, title: "Friday dinner", startsAt: start, endsAt: start.addingTimeInterval(7200),
                    location: location, latitude: spot?.lat, longitude: spot?.lon)
    }
    private func suggest(_ p: [ImportPhoto] = [], _ e: [ImportEvent] = [], phone: TimeZone? = nil) -> [SuggestedNight] {
        suggestNights(photos: p, events: e, excludedDates: [], now: now, timeZone: phone ?? newYork)
    }
    private func place(_ name: String, _ area: String?, _ spot: Spot) -> ImportPlace {
        ImportPlace(name: name, category: .drinks, area: area, latitude: spot.lat, longitude: spot.lon)
    }

    // MARK: Photos

    func testPhotosInAnotherCityAreANight() {
        XCTAssertEqual(suggest(photos(at("America/Chicago", 10, 3, 21), austin)).map(\.date), ["2026-10-03"])
        XCTAssertEqual(suggest(photos(at("Asia/Tokyo", 10, 3, 21), tokyo)).map(\.date), ["2026-10-03"])
    }

    /// 9 PM in Lisbon is 4 PM in New York, and 1 PM in Lisbon is 8 AM there. The night and the time
    /// shown are Lisbon's.
    func testHoursAreTheCitysOwn() throws {
        let found = suggest(photos(at("Europe/Lisbon", 6, 12, 21, 20), lisbon) + photos(at("Europe/Lisbon", 6, 14, 13), lisbon))
        XCTAssertEqual(found.map(\.date), ["2026-06-12"])
        let stop = try XCTUnwrap(found.first?.stops.first)
        let matched = matchStop(stop, candidates: [place("Pavilhão Chinês", "Lisbon, Portugal", lisbon)])
        XCTAssertEqual(matched?.timeMinutes(), 21 * 60 + 15)
    }

    func testATripDoesNotHideHome() {
        let home = (1...6).flatMap { photos(at("America/New_York", 12, $0, 19), dante) }
        let trip = (1...3).flatMap { photos(at("America/Chicago", 10, $0, 22), austin) }
        XCTAssertEqual(suggest(home + trip).map(\.date), ["2026-10-03", "2026-10-02", "2026-10-01"])
    }

    // MARK: Calendar

    func testAnEventWithCoordinatesIsReadThere() {
        let found = suggest([], [event(at("Europe/Lisbon", 6, 12, 20), "Pavilhão Chinês, Lisboa", spot: lisbon)])
        XCTAssertEqual(found.map(\.date), ["2026-06-12"], "3 PM in New York, but an evening in Lisbon")
        XCTAssertEqual(found.first?.stops.first?.timeZone.identifier, "Europe/Lisbon")
    }

    /// No coordinates on the event, but the photos say where the person was.
    func testPhotosPlaceAnEventThatDoesNotSayWhere() throws {
        let found = suggest(photos(at("Europe/Lisbon", 6, 12, 14), lisbon, count: 1),
                            [event(at("Europe/Lisbon", 6, 12, 20), "Dante")])
        let stop = try XCTUnwrap(found.first?.stops.first)
        XCTAssertEqual(stop.timeZone.identifier, "Europe/Lisbon")
        let inLisbon = place("Dante", "Lisbon, Portugal", lisbon)
        XCTAssertEqual(matchStop(stop, candidates: [place("Dante", "New York, NY", dante), inLisbon])?.place, inLisbon)
    }

    /// A photo from another week says nothing about tonight.
    func testAPhotoFromAnotherDayDoesNotPlaceAnEvent() {
        let found = suggest(photos(at("Europe/Lisbon", 6, 9, 14), lisbon, count: 1),
                            [event(at("America/New_York", 6, 12, 20), "Dante")])
        XCTAssertEqual(found.first?.stops.first?.timeZone.identifier, "America/New_York")
    }

    func testANameAloneIsLookedUpWhereThePersonUsuallyIs() throws {
        let usual = [2, 9, 16].flatMap { photos(at("America/Chicago", 10, $0, 22), austin) }
        let trip = photos(at("America/New_York", 11, 20, 22), dante)
        let stop = try XCTUnwrap(suggest(usual + trip, [event(at("America/Chicago", 7, 4, 20), "Mohawk")],
                                         phone: TimeZone(identifier: "America/Chicago"))
            .first { $0.date == "2026-07-04" }?.stops.first)
        XCTAssertEqual(stop.near?.latitude ?? 0, austin.lat, accuracy: 0.01)
        XCTAssertNil(matchStop(stop, candidates: [place("Mohawk", "Brooklyn, NY", westlight)]))
        XCTAssertNotNil(matchStop(stop, candidates: [place("Mohawk", "Austin, TX", austin)]))
    }

    /// Calendar only, with nothing placed: the phone's own time zone is the last guess.
    func testWithNothingToGoByTheLookupStartsFromThePhonesTimeZone() throws {
        let stop = try XCTUnwrap(suggest([], [event(at("America/New_York", 12, 4, 19), "Dante")]).first?.stops.first)
        XCTAssertNotNil(matchStop(stop, candidates: [place("Dante", "New York, NY", dante)]))
        XCTAssertNil(matchStop(stop, candidates: [place("Dante", "Austin, TX", austin)]), "dropped, not guessed")
    }

    func testTheCityInTheEventWins() throws {
        let home = photos(at("America/New_York", 12, 5, 21), dante)
        let stop = try XCTUnwrap(suggest(home, [event(at("America/New_York", 11, 1, 20), "Mohawk, 912 Red River St, Austin, TX 78701")])
            .first { $0.date == "2026-11-01" }?.stops.first)
        XCTAssertEqual(stop.city, "Austin, TX")
        let there = place("Mohawk", "Austin, TX", austin), here = place("Mohawk", "New York, NY", dante)
        XCTAssertEqual(matchStop(stop, candidates: [here, there])?.place, there)
        XCTAssertNil(matchStop(stop, candidates: [here]), "never the one at home")
    }

    /// An event says "New York", Apple Maps says "Brooklyn". Same state, same city around it.
    func testABoroughIsStillTheCity() throws {
        let stop = try XCTUnwrap(suggest([], [event(at("America/New_York", 12, 4, 19), "Westlight, New York, NY")]).first?.stops.first)
        XCTAssertNotNil(matchStop(stop, candidates: [place("Westlight", "Brooklyn, NY", westlight)]))
    }

    func testCitiesInLocationFields() {
        XCTAssertEqual(placeCity(inLocation: "Dante\n79-81 MacDougal St\nNew York, NY 10012"), "New York, NY")
        XCTAssertEqual(placeCity(inLocation: "Mohawk, Austin, TX"), "Austin, TX")
        XCTAssertEqual(placeCity(inLocation: "Le Mary Celeste, 1 Rue Commines, 75003 Paris, France"), "Paris, France")
        XCTAssertNil(placeCity(inLocation: "Dante"))
        XCTAssertNil(placeCity(inLocation: "Dante, 79-81 MacDougal St"))
        XCTAssertNil(placeCity(inLocation: "Dante, ask for Sam at the door"), "a note, not a city")
    }

    // MARK: Place names

    func testPlaceAreas() {
        XCTAssertEqual(placeAreaLabel(city: "Austin", region: "TX", country: "United States", countryCode: "US"), "Austin, TX")
        XCTAssertEqual(placeAreaLabel(city: "Toronto", region: "ON", country: "Canada", countryCode: "CA"), "Toronto, ON")
        XCTAssertEqual(placeAreaLabel(city: "Paris", region: "Île-de-France", country: "France", countryCode: "FR"),
                       "Paris, France")
        XCTAssertEqual(placeAreaLabel(city: "Singapore", region: nil, country: "Singapore", countryCode: "SG"), "Singapore")
        XCTAssertEqual(placeAreaLabel(city: nil, region: "Bali", country: "Indonesia", countryCode: "ID"), "Indonesia")
        XCTAssertEqual(placeAreaLabel(city: "New York", region: "NY", country: nil, countryCode: nil), "New York, NY")
        XCTAssertNil(placeAreaLabel(city: nil, region: nil, country: nil, countryCode: nil))
    }

    // MARK: Time zones

    func testEveryListedZoneIsReal() {
        for entry in importCityList {
            XCTAssertNotNil(TimeZone(identifier: entry.zone), entry.zone)
            XCTAssertFalse(entry.cities.isEmpty, entry.zone)
            for (lat, lon) in entry.cities {
                XCTAssertEqual(localTimeZone(latitude: lat, longitude: lon).identifier, entry.zone, "\(lat), \(lon)")
            }
        }
    }

    /// Places that aren't in the list get their neighbor's time, in winter and in summer.
    func testPlacesBetweenCitiesGetTheRightTime() {
        let towns: [(String, Double, Double, String)] = [
            ("Savannah", 32.08, -81.09, "America/New_York"), ("Madison", 43.07, -89.40, "America/Chicago"),
            ("Aspen", 39.19, -106.82, "America/Denver"), ("Palm Springs", 33.83, -116.55, "America/Los_Angeles"),
            ("Scottsdale", 33.49, -111.92, "America/Phoenix"), ("Key West", 24.56, -81.78, "America/New_York"),
            ("Bath", 51.38, -2.36, "Europe/London"), ("Lyon", 45.75, 4.85, "Europe/Paris"),
            ("Florence", 43.77, 11.26, "Europe/Rome"), ("Ibiza", 38.91, 1.43, "Europe/Madrid"),
            ("Mykonos", 37.45, 25.33, "Europe/Athens"), ("Kyoto", 35.01, 135.77, "Asia/Tokyo"),
            ("Byron Bay", -28.64, 153.61, "Australia/Brisbane"),
        ]
        let winter = at("UTC", 1, 15, 12)
        for (name, lat, lon, zone) in towns {
            let found = localTimeZone(latitude: lat, longitude: lon)
            XCTAssertEqual(found.secondsFromGMT(for: winter),
                           TimeZone(identifier: zone)!.secondsFromGMT(for: winter), name)
        }
    }
}
