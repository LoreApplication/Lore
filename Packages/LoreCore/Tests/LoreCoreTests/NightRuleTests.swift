import XCTest
@testable import LoreCore

/// What counts as a past night from photos alone (`photosMakeANight`): a few places with one of them
/// in the evening, or one place late, for a while. Never the office.
final class NightRuleTests: XCTestCase {
    private typealias Spot = (lat: Double, lon: Double)
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let deli: Spot = (40.7288, -74.0018)
    private let bar: Spot = (40.7222, -73.9569)
    private let office: Spot = (40.7527, -73.9772)
    private let lisbon: Spot = (38.7107, -9.1437)
    private let lisbonBar: Spot = (38.7139, -9.1335)

    /// Month, day, hour and minute in 2026, where `zone` is. December 5 is a Saturday.
    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ zone: TimeZone? = nil) -> Date {
        storedDayCalendar(timeZone: zone ?? newYork)
            .date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private func photo(_ date: Date, _ spot: Spot) -> ImportPhoto {
        ImportPhoto(id: "\(date.timeIntervalSince1970)-\(spot.lat)", takenAt: date, latitude: spot.lat, longitude: spot.lon,
                    accuracy: 10)
    }
    private func nights(_ photos: [ImportPhoto], _ events: [ImportEvent] = [], phone: TimeZone? = nil) -> [String] {
        suggested(photos, events, phone: phone).map(\.date)
    }
    private func suggested(_ photos: [ImportPhoto], _ events: [ImportEvent] = [], phone: TimeZone? = nil) -> [SuggestedNight] {
        suggestNights(photos: photos, events: events, excludedDates: [], now: at(12, 20, 12), timeZone: phone ?? newYork)
    }

    // MARK: A few places

    func testASandwichIsNoNight() {
        XCTAssertEqual(nights([photo(at(12, 5, 15), deli), photo(at(12, 5, 15, 1), deli)]), [])
    }

    func testDinnerThenABarIsANight() {
        XCTAssertEqual(nights([photo(at(12, 5, 19), deli), photo(at(12, 5, 22), bar)]), ["2026-12-05"])
    }

    func testTwoPlacesBeforeEightAreNoNight() {
        XCTAssertEqual(nights([photo(at(12, 5, 15), deli), photo(at(12, 5, 19, 59), bar)]), [])
        XCTAssertEqual(nights([photo(at(12, 5, 15), deli), photo(at(12, 5, 20), bar)]), ["2026-12-05"], "8 PM is evening")
    }

    func testOncePlacesMakeANightTheAfternoonIsOnItToo() {
        let found = suggested([photo(at(12, 5, 15), office), photo(at(12, 5, 19), deli), photo(at(12, 5, 22), bar)])
        XCTAssertEqual(found.first?.stops.count, 3)
    }

    /// Back at the same place hours later is another stop, not another place.
    func testTheSamePlaceTwiceIsOnePlace() {
        XCTAssertEqual(nights([photo(at(12, 5, 15), deli), photo(at(12, 5, 21), deli)]), [])
    }

    // MARK: One place, late

    func testAnHourAtOneBarIsANight() {
        XCTAssertEqual(nights([0, 30, 60].map { photo(at(12, 5, 21).addingTimeInterval($0 * 60), bar) }), ["2026-12-05"])
        XCTAssertEqual(nights([0, 15, 30].map { photo(at(12, 5, 21, $0), bar) }), ["2026-12-05"], "half an hour is enough")
        XCTAssertEqual(nights([0, 15, 29].map { photo(at(12, 5, 21, $0), bar) }), [])
        XCTAssertEqual(nights([0, 30, 59].map { photo(at(12, 5, 20, $0), bar) }), [], "dinner, before 9")
    }

    func testABurstOrALonePhotoIsNoNight() {
        XCTAssertEqual(nights((0..<3).map { photo(at(12, 5, 22).addingTimeInterval(Double($0) * 20), bar) }), [])
        XCTAssertEqual(nights([photo(at(12, 5, 23), bar)]), [])
        XCTAssertEqual(nights([photo(at(12, 5, 21), bar), photo(at(12, 5, 23), bar)]), [], "two aren't three")
    }

    func testAfterMidnightIsStillTheNightBefore() {
        XCTAssertEqual(nights([photo(at(12, 5, 23, 30), bar), photo(at(12, 6, 0, 30), bar), photo(at(12, 6, 1, 30), bar)]),
                       ["2026-12-05"])
        XCTAssertEqual(nights([photo(at(12, 5, 18), deli), photo(at(12, 6, 1), bar)]), ["2026-12-05"])
    }

    /// Brunch doesn't make the evening before it a night.
    func testTheMorningAfterDoesntHelp() {
        XCTAssertEqual(nights([photo(at(12, 5, 21), bar), photo(at(12, 6, 9), bar), photo(at(12, 6, 9, 40), bar)]), [])
        XCTAssertEqual(nights([photo(at(12, 5, 21), bar), photo(at(12, 6, 10), deli)]), [])
    }

    // MARK: The office

    /// A photo at lunch on each of these December weekdays, 1 to 10.
    private func weekdays(_ days: [Int], _ spot: Spot, hour: Int = 13) -> [ImportPhoto] {
        days.map { photo(at(12, $0, hour), spot) }
    }

    func testTheOfficeNeverCounts() {
        let work = weekdays([1, 2, 3, 4, 7], office)
        let late = [0, 30, 60].map { photo(at(12, 9, 21).addingTimeInterval($0 * 60), office) }
        XCTAssertEqual(nights(work + late), [], "working late")
        XCTAssertEqual(nights(late), ["2026-12-09"], "somewhere it doesn't know")
        XCTAssertEqual(nights(work + [photo(at(12, 9, 16), office), photo(at(12, 9, 22), bar)]), [], "one other place")
        XCTAssertEqual(nights(work + [photo(at(12, 9, 16), office), photo(at(12, 9, 19), deli), photo(at(12, 9, 22), bar)]),
                       ["2026-12-09"])
        XCTAssertEqual(nights(weekdays([1, 2, 3, 4], office) + late), ["2026-12-09"], "four days aren't a habit")
    }

    func testAFavoriteBarIsNeverTakenForTheOffice() {
        // Six Saturdays and Fridays at one bar in a busy library, so it isn't home either.
        let bars = [(10, 3), (10, 10), (10, 17), (10, 24), (11, 6), (11, 14)]
        let there = bars.flatMap { m, d in [0, 30, 60].map { photo(at(m, d, 21).addingTimeInterval($0 * 60), bar) } }
        let around = (0..<30).map { i in
            photo(at(9, 1, 18).addingTimeInterval(Double(i) * 86_400), (lat: 40.60 + Double(i) * 0.004, lon: -73.90))
        }
        XCTAssertEqual(nights(there + around).count, 6)
        // Lunch there too, on as many days as nights out: still a place someone goes at night.
        let lunches = weekdays([1, 2, 3, 4, 7, 8], bar)
        XCTAssertEqual(nights(there + around + lunches).count, 6)
    }

    func testWeekendsAreNoHabit() {
        let brunches = [(10, 3), (10, 4), (10, 10), (10, 11), (10, 17), (10, 18)].map { photo(at($0.0, $0.1, 12), deli) }
        let late = [0, 30, 60].map { photo(at(12, 5, 21).addingTimeInterval($0 * 60), deli) }
        XCTAssertEqual(nights(brunches + late), ["2026-12-05"])
    }

    /// A share of the days, as for home: a week of lunches is lost in a busy year.
    func testAFewLunchesInABusyLibraryAreNoHabit() {
        let lunches = weekdays([1, 2, 3, 4, 7], deli)
        let elsewhere = (0..<60).map { i in
            photo(at(9, 1, 12).addingTimeInterval(Double(i) * 86_400), (lat: 40.50 + Double(i) * 0.004, lon: -73.90))
        }
        let late = [0, 30, 60].map { photo(at(12, 9, 21).addingTimeInterval($0 * 60), deli) }
        XCTAssertEqual(nights(lunches + elsewhere + late), ["2026-12-09"])
    }

    // MARK: The calendar, trips and clocks

    func testAPlanStillMakesANightByItself() {
        let dinner = ImportEvent(id: "e", title: "Dinner", startsAt: at(12, 5, 19), endsAt: at(12, 5, 21), location: "Dante")
        XCTAssertEqual(nights([], [dinner]), ["2026-12-05"])
        XCTAssertEqual(nights([photo(at(12, 5, 15), deli)], [dinner]), ["2026-12-05"])
    }

    /// The hours are the city's own: 10 PM in Lisbon is 5 PM in New York, and 5 PM in Lisbon is no night
    /// wherever the phone is now.
    func testATripIsReadInItsOwnTime() throws {
        let there = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon"))
        let out = [photo(at(6, 12, 19, 0, there), lisbon), photo(at(6, 12, 22, 0, there), lisbonBar)]
        XCTAssertEqual(nights(out), ["2026-06-12"])
        let afternoon = [photo(at(6, 13, 15, 0, there), lisbon), photo(at(6, 13, 17, 0, there), lisbonBar)]
        XCTAssertEqual(nights(afternoon, phone: TimeZone(identifier: "Asia/Tokyo")), [])
    }

    /// Nov 1, 2026: 1 AM comes twice, and half an hour is a real one. Mar 8: 2 AM is 3 AM.
    func testTheClocksChanging() {
        let one = at(11, 1, 0, 45)
        XCTAssertEqual(nights([0, 40, 80].map { photo(one.addingTimeInterval($0 * 60), bar) }), ["2026-10-31"])
        let short = at(3, 8, 1, 50)
        XCTAssertEqual(nights([0, 8, 15].map { photo(short.addingTimeInterval($0 * 60), bar) }), [],
                       "1:50 to 3:05 on the clock is 15 minutes")
        XCTAssertEqual(nights([0, 15, 30].map { photo(short.addingTimeInterval($0 * 60), bar) }), ["2026-03-07"])
    }

    // MARK: One photo at a bar, a restaurant, a club or a concert

    private func finds(_ photos: [ImportPhoto], _ events: [ImportEvent] = []) -> NightFinds {
        findNights(photos: photos, events: events, excludedDates: [], now: at(12, 20, 12), timeZone: newYork)
    }
    private func dates(_ finds: NightFinds, known: Set<String> = [], venue: Bool?) async -> [String] {
        await finds.settled(known: known) { _ in venue }.map(\.date)
    }

    func testOnePhotoAfterSixAtAVenueIsANight() async {
        let one = finds([photo(at(12, 5, 18), deli)])
        XCTAssertEqual(one.nights, [], "not by the photo alone")
        let yes = await dates(one, venue: true)
        XCTAssertEqual(yes, ["2026-12-05"])
        let no = await dates(one, venue: false)
        XCTAssertEqual(no, [])
        let late = await dates(finds([photo(at(12, 6, 1), bar)]), venue: true)
        XCTAssertEqual(late, ["2026-12-05"], "1 AM is still the night before")
    }

    func testBeforeSixIsNeverAskedAbout() {
        XCTAssertEqual(finds([photo(at(12, 5, 17, 59), deli)]).maybes, [])
        XCTAssertEqual(finds([photo(at(12, 5, 15), deli), photo(at(12, 5, 15, 1), deli)]).maybes, [])
    }

    func testOnlyTheEveningSpotIsAskedAbout() {
        let day = finds([photo(at(12, 5, 14), office), photo(at(12, 5, 18, 30), deli)])
        XCTAssertEqual(day.maybes.first?.checks.count, 1)
        XCTAssertEqual(day.maybes.first?.checks.first?.latitude ?? 0, deli.lat, accuracy: 0.0001)
        XCTAssertEqual(day.maybes.first?.night.stops.count, 2)
    }

    func testAVagueSpotOrTheOfficeIsNeverAskedAbout() {
        let vague = ImportPhoto(id: "v", takenAt: at(12, 5, 19), latitude: deli.lat, longitude: deli.lon, accuracy: 90)
        XCTAssertEqual(finds([vague]).maybes, [])
        let late = finds(weekdays([1, 2, 3, 4, 7, 8, 9], office) + [photo(at(12, 10, 19), office)])
        XCTAssertEqual(late.maybes, [])
    }

    func testANightAlreadyIsNotAskedAbout() {
        let night = finds([photo(at(12, 5, 19), deli), photo(at(12, 5, 22), bar)])
        XCTAssertEqual(night.nights.count, 1)
        XCTAssertEqual(night.maybes, [])
    }

    /// Offline, nothing new is suggested, and a night already found isn't taken away.
    func testWithNoAnswerOnlyAKnownNightStays() async {
        let two = finds([photo(at(12, 5, 19), deli), photo(at(12, 12, 19), bar)])
        let new = await dates(two, venue: nil)
        XCTAssertEqual(new, [])
        let known = await dates(two, known: ["2026-12-05"], venue: nil)
        XCTAssertEqual(known, ["2026-12-05"])
        let gone = await dates(two, known: ["2026-12-05"], venue: false)
        XCTAssertEqual(gone, [])
    }

    func testItAsksAboutSoManySpotsNewestFirstWithKnownNightsBefore() async {
        actor Log { var asked: [VenueCheck] = []; func add(_ c: VenueCheck) { asked.append(c) } }
        let log = Log()
        let found = finds((1...19).map { photo(at(12, $0, 19), (40.60 + Double($0) * 0.01, -73.99)) })
        var config = NightImportConfig.standard
        config.venueChecks = 3
        config.venueChecksAtOnce = 1
        let nights = await found.settled(known: ["2026-12-02"], config: config) { await log.add($0); return true }
        XCTAssertEqual(nights.map(\.date), ["2026-12-19", "2026-12-18", "2026-12-02"], "newest first")
        let asked = await log.asked
        XCTAssertEqual(asked.first?.latitude ?? 0, 40.62, accuracy: 0.0001)
        XCTAssertEqual(asked.count, 3)
    }

    func testTheNearestPlaceHasToBeAVenueAndClose() {
        let here = VenueCheck(latitude: 40.7288, longitude: -74.0018)
        func pin(_ meters: Double, _ venue: Bool) -> (latitude: Double, longitude: Double, isNightVenue: Bool) {
            (here.latitude + meters / 111_195, here.longitude, venue)
        }
        XCTAssertTrue(isAtNightVenue(here, among: [pin(30, true), pin(50, false)]))
        XCTAssertFalse(isAtNightVenue(here, among: [pin(30, true), pin(10, false)]), "the gym downstairs is nearer")
        XCTAssertFalse(isAtNightVenue(here, among: [pin(45, true)]), "down the block")
        XCTAssertFalse(isAtNightVenue(here, among: []))
    }
}
