import XCTest
@testable import LoreCore

/// The reservation models (docs/universe/reservations.md, sections 5 to 7): the flags as a value, what
/// a connector read, a kept reservation and its limits. Pure: no network, no clock but the one passed in.
final class ReservationModelTests: XCTestCase {
    private let ny = ReservationSeed.calendar
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    private func reservation(party: Int = 4, notes: String? = nil, startsAt: Date? = nil) -> Reservation {
        Reservation(id: "r1", provider: .resy, venue: ReservationSeed.carbone, startsAt: startsAt ?? at(14, 20),
                    partySize: party, notes: notes, bookedBy: "me", updatedAt: at(2, 15))
    }

    // MARK: Flags

    /// Not for 1.1: every switch is off in every build.
    func testEveryReservationFlagIsOff() {
        XCTAssertFalse(LaunchFlags.reservationImport)
        XCTAssertFalse(LaunchFlags.reservationOnPlans)
        XCTAssertFalse(LaunchFlags.reservationReminders)
        XCTAssertFalse(LaunchFlags.reservationRequests)
        XCTAssertEqual(ReservationFlags.launch, .allOff)
        XCTAssertFalse(ReservationFlags.launch.any)
    }

    func testFlagsAsAValue() {
        XCTAssertTrue(ReservationFlags.allOn.any)
        XCTAssertFalse(ReservationFlags.allOff.any)
        XCTAssertTrue(ReservationFlags.allOn.importing && ReservationFlags.allOn.onPlans
                      && ReservationFlags.allOn.reminders && ReservationFlags.allOn.requests)
        // Any one of them is "any".
        XCTAssertTrue(ReservationFlags(importing: true, onPlans: false, reminders: false, requests: false).any)
        XCTAssertTrue(ReservationFlags(importing: false, onPlans: true, reminders: false, requests: false).any)
        XCTAssertTrue(ReservationFlags(importing: false, onPlans: false, reminders: true, requests: false).any)
        XCTAssertTrue(ReservationFlags(importing: false, onPlans: false, reminders: false, requests: true).any)
        var flags = ReservationFlags.allOff
        flags.reminders = true
        XCTAssertNotEqual(flags, .allOff)
    }

    // MARK: Providers

    func testProvidersHaveTheirNamesAndStoredValues() {
        XCTAssertEqual(ReservationProvider.allCases.map(\.name), ["Resy", "OpenTable", "SevenRooms", "Tock", "Lore"])
        XCTAssertEqual(ReservationProvider.allCases.map(\.rawValue), ["resy", "opentable", "sevenrooms", "tock", "lore"])
        XCTAssertEqual(ReservationProvider(rawValue: "opentable"), .openTable)
        XCTAssertNil(ReservationProvider(rawValue: "yelp"))
    }

    func testASiteOwnsOnlyItsOwnHosts() {
        XCTAssertTrue(ReservationProvider.resy.owns(host: "resy.com"))
        XCTAssertTrue(ReservationProvider.resy.owns(host: "WWW.Resy.com"))
        XCTAssertTrue(ReservationProvider.openTable.owns(host: "www.opentable.co.uk"))
        XCTAssertTrue(ReservationProvider.sevenRooms.owns(host: "www.sevenrooms.com"))
        XCTAssertTrue(ReservationProvider.tock.owns(host: "www.exploretock.com"))
        // A look-alike is not the site.
        XCTAssertFalse(ReservationProvider.resy.owns(host: "notresy.com"))
        XCTAssertFalse(ReservationProvider.resy.owns(host: "resy.com.evil.example"))
        XCTAssertFalse(ReservationProvider.resy.owns(host: "opentable.com"))
        XCTAssertFalse(ReservationProvider.resy.owns(host: nil))
        XCTAssertFalse(ReservationProvider.resy.owns(host: ""))
        // A table asked for through Lore has no manage link at all.
        XCTAssertEqual(ReservationProvider.lore.linkHosts, [])
        XCTAssertFalse(ReservationProvider.lore.owns(host: "loreapplication.github.io"))
    }

    // MARK: What a connector read

    func testMissingIsWhatCouldNotBeRead() {
        var parsed = ParsedReservation(provider: .resy)
        XCTAssertEqual(parsed.missing, [.venue, .day, .time, .partySize])
        XCTAssertEqual(Set(ParsedReservation.Field.allCases), parsed.missing)

        parsed.venue = ReservationVenue(name: "Carbone")
        XCTAssertEqual(parsed.missing, [.day, .time, .partySize])
        parsed.day = DateComponents(year: 2027, month: 1, day: 14)
        XCTAssertEqual(parsed.missing, [.time, .partySize])
        parsed.time = DateComponents(hour: 20, minute: 0)
        XCTAssertEqual(parsed.missing, [.partySize])
        parsed.partySize = 4
        XCTAssertEqual(parsed.missing, [])
    }

    func testAnEmptyNameOrHalfADayIsMissing() {
        var parsed = ReservationSeed.parsedResy
        XCTAssertEqual(parsed.missing, [])
        parsed.venue = ReservationVenue(name: "   ")
        XCTAssertEqual(parsed.missing, [.venue])
        parsed = ReservationSeed.parsedResy
        parsed.day = DateComponents(month: 1, day: 14)
        XCTAssertEqual(parsed.missing, [.day], "a day with no year isn't a day yet")
        parsed = ReservationSeed.parsedResy
        parsed.time = DateComponents(minute: 30)
        XCTAssertEqual(parsed.missing, [.time])
    }

    func testStartsAtReadsTheWallClockInTheCalendar() throws {
        let parsed = ReservationSeed.parsedResy
        let start = try XCTUnwrap(parsed.startsAt(calendar: ny))
        XCTAssertEqual(start, at(14, 20))
        XCTAssertEqual(ny.dateComponents([.year, .month, .day, .hour, .minute], from: start),
                       DateComponents(year: 2027, month: 1, day: 14, hour: 20, minute: 0))

        // The same words on a phone in Los Angeles are 8 PM there: three hours later.
        var la = Calendar(identifier: .gregorian)
        la.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        XCTAssertEqual(parsed.startsAt(calendar: la), start.addingTimeInterval(3 * 3600))

        // A time with no minutes is on the hour.
        var onTheHour = parsed
        onTheHour.time = DateComponents(hour: 19)
        XCTAssertEqual(onTheHour.startsAt(calendar: ny), at(14, 19))
    }

    func testStartsAtIsNilUntilTheDayAndTimeAreBothThere() {
        var parsed = ReservationSeed.parsedResy
        parsed.time = nil
        XCTAssertNil(parsed.startsAt(calendar: ny))
        parsed = ReservationSeed.parsedResy
        parsed.day = nil
        XCTAssertNil(parsed.startsAt(calendar: ny))
        XCTAssertNil(ReservationSeed.parsedBareLink.startsAt(calendar: ny))
    }

    func testStartsAtRefusesADayOrTimeThatDoesNotExist() {
        var parsed = ReservationSeed.parsedResy
        parsed.day = DateComponents(year: 2027, month: 2, day: 30)
        XCTAssertNil(parsed.startsAt(calendar: ny), "February 30 must not roll into March")
        parsed.day = DateComponents(year: 2027, month: 13, day: 1)
        XCTAssertNil(parsed.startsAt(calendar: ny))
        parsed = ReservationSeed.parsedResy
        parsed.time = DateComponents(hour: 24, minute: 0)
        XCTAssertNil(parsed.startsAt(calendar: ny))
        parsed.time = DateComponents(hour: 20, minute: 75)
        XCTAssertNil(parsed.startsAt(calendar: ny))
        // A leap day is a real day.
        parsed.day = DateComponents(year: 2028, month: 2, day: 29)
        parsed.time = DateComponents(hour: 20, minute: 0)
        XCTAssertNotNil(parsed.startsAt(calendar: ny))
    }

    func testConfidenceAndMatchAreOrdered() {
        XCTAssertLessThan(ParsedReservation.Confidence.guess, .likely)
        XCTAssertLessThan(ParsedReservation.Confidence.likely, .exact)
        XCTAssertLessThan(ReservationMatch.no, .maybe)
        XCTAssertLessThan(ReservationMatch.maybe, .yes)
    }

    // MARK: Confirmation details

    func testTheGroupNeverGetsTheNumberTheLinkOrTheName() throws {
        let mine = ReservationSeed.tock().confirmation
        XCTAssertTrue(mine.hasPrivateDetails)
        let theirs = mine.forGroup
        XCTAssertNil(theirs.number)
        XCTAssertNil(theirs.manageURL)
        XCTAssertNil(theirs.nameOnBooking)
        XCTAssertFalse(theirs.hasPrivateDetails)
        // The seating and "Prepaid" are facts about the table, and stay.
        XCTAssertEqual(theirs.experience, "Chef's Counter")
        XCTAssertTrue(theirs.isPrepaid)
        XCTAssertFalse(ReservationConfirmation.none.hasPrivateDetails)
        XCTAssertEqual(ReservationConfirmation.none.forGroup, .none)
    }

    // MARK: Limits

    func testPartySizeIsOneToFifty() {
        XCTAssertEqual(ReservationRules.maxParty, 50)
        for size in [1, 2, 6, 50] {
            XCTAssertTrue(ReservationRules.isValidParty(size), "\(size)")
            XCTAssertTrue(ReservationRules.isValid(reservation(party: size), now: ReservationSeed.now), "\(size)")
        }
        for size in [0, -1, 51, 9_999] {
            XCTAssertFalse(ReservationRules.isValidParty(size), "\(size)")
            XCTAssertEqual(ReservationRules.problems(reservation(party: size)), [.partySize], "\(size)")
            XCTAssertFalse(ReservationRules.isValid(reservation(party: size), now: ReservationSeed.now), "\(size)")
        }
    }

    func testNotesAreAtMost280Characters() {
        XCTAssertEqual(ReservationRules.maxNotes, 280)
        XCTAssertTrue(ReservationRules.isValid(reservation(notes: String(repeating: "a", count: 280)), now: ReservationSeed.now))
        XCTAssertEqual(ReservationRules.problems(reservation(notes: String(repeating: "a", count: 281))), [.notes])
        // Counted in characters a person sees, not bytes.
        XCTAssertTrue(ReservationRules.problems(reservation(notes: String(repeating: "\u{1F37D}\u{FE0F}", count: 280))).isEmpty)
        XCTAssertEqual(ReservationRules.notes("  by the window \n"), "by the window")
        XCTAssertNil(ReservationRules.notes("   "))
        XCTAssertNil(ReservationRules.notes(nil))
        XCTAssertEqual(ReservationRules.notes(String(repeating: "b", count: 400))?.count, 280)
    }

    func testAStartIsFromADayAgoToAYearAhead() {
        let now = ReservationSeed.now
        XCTAssertTrue(ReservationRules.isValidStart(now, now: now))
        XCTAssertTrue(ReservationRules.isValidStart(now.addingTimeInterval(-86_400), now: now))
        XCTAssertFalse(ReservationRules.isValidStart(now.addingTimeInterval(-86_401), now: now))
        XCTAssertTrue(ReservationRules.isValidStart(now.addingTimeInterval(365 * 86_400), now: now))
        XCTAssertFalse(ReservationRules.isValidStart(now.addingTimeInterval(365 * 86_400 + 1), now: now))
        // The limits are about when, so they aren't in `problems`.
        let old = reservation(startsAt: now.addingTimeInterval(-40 * 86_400))
        XCTAssertTrue(ReservationRules.problems(old).isEmpty)
        XCTAssertFalse(ReservationRules.isValid(old, now: now))
    }

    func testAReservationNeedsAnIdAVenueABookerAndARealSpot() {
        var r = reservation()
        XCTAssertTrue(ReservationRules.problems(r).isEmpty)
        r.venue.name = "  "
        XCTAssertEqual(ReservationRules.problems(r), [.venue])
        r.venue.name = String(repeating: "x", count: 121)
        XCTAssertEqual(ReservationRules.problems(r), [.venue])
        r = reservation()
        r.bookedBy = ""
        XCTAssertEqual(ReservationRules.problems(r), [.booker])
        r = reservation()
        r.venue.latitude = 91
        XCTAssertEqual(ReservationRules.problems(r), [.place])
        r.venue.latitude = 40.7
        r.venue.longitude = nil
        XCTAssertEqual(ReservationRules.problems(r), [.place], "half a spot is no spot")
        r.venue.latitude = nil
        XCTAssertTrue(ReservationRules.problems(r).isEmpty, "a venue with no spot is fine")
        r = reservation()
        r.revision = 0
        XCTAssertEqual(ReservationRules.problems(r), [.revision])
        let blank = Reservation(id: " ", provider: .resy, venue: ReservationSeed.carbone, startsAt: at(14, 20), partySize: 4,
                                bookedBy: "me", updatedAt: at(2, 15))
        XCTAssertEqual(ReservationRules.problems(blank), [.id])
    }

    func testAManageLinkIsKeptOnlyOnHttpsAndTheSitesOwnHosts() throws {
        let good = try XCTUnwrap(URL(string: "https://resy.com/account/reservations?x=1"))
        XCTAssertEqual(ReservationRules.manageURL(good, for: .resy), good)
        XCTAssertEqual(ReservationRules.manageURL(URL(string: "https://www.opentable.com/booking/view?x=1"), for: .openTable)?.host,
                       "www.opentable.com")
        for bad in ["http://resy.com/account", "https://resy.com.evil.example/account", "https://evil.example/?u=resy.com",
                    "https://user:pass@resy.com/account", "lore://reservation", "javascript:alert(1)",
                    "https://www.opentable.com/booking"] {
            XCTAssertNil(ReservationRules.manageURL(URL(string: bad), for: .resy), bad)
        }
        XCTAssertNil(ReservationRules.manageURL(nil, for: .resy))
        XCTAssertNil(ReservationRules.manageURL(good, for: .lore), "a Lore table has no manage link")
        XCTAssertNil(ReservationRules.manageURL(URL(string: "https://resy.com/" + String(repeating: "a", count: 2_100)), for: .resy))

        var r = reservation()
        r.confirmation.manageURL = URL(string: "https://evil.example/cancel")
        XCTAssertEqual(ReservationRules.problems(r), [.manageLink])
        r.confirmation.manageURL = good
        XCTAssertTrue(ReservationRules.problems(r).isEmpty)
    }

    // MARK: Over

    /// 12 hours after it starts, as `PlanInvite.isOver`.
    func testAReservationIsOverTwelveHoursAfterItStarts() {
        let r = reservation()
        XCTAssertFalse(r.isOver(now: r.startsAt.addingTimeInterval(-3600)))
        XCTAssertFalse(r.isOver(now: r.startsAt))
        XCTAssertFalse(r.isOver(now: r.startsAt.addingTimeInterval(12 * 3600 - 1)))
        XCTAssertTrue(r.isOver(now: r.startsAt.addingTimeInterval(12 * 3600)))
        XCTAssertTrue(r.isOver(now: r.startsAt.addingTimeInterval(3 * 86_400)))
        let plan = PlanInvite(id: "p", title: "Thursday at Carbone", startsAt: r.startsAt, stops: [])
        for hours in [0.0, 11.9, 12, 12.1] {
            let now = r.startsAt.addingTimeInterval(hours * 3600)
            XCTAssertEqual(r.isOver(now: now), plan.isOver(now: now), "\(hours) hours in")
        }
    }

    // MARK: Codable

    private func roundTrip<T: Codable & Equatable>(_ value: T, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(T.self, from: data), value, file: file, line: line)
    }

    func testEveryStatusRoundTrips() throws {
        try roundTrip(ReservationStatus.booked)
        try roundTrip(ReservationStatus.cancelled(at: at(11, 10)))
        try roundTrip(ReservationStatus.logged(nightId: "night-1"))
        XCTAssertTrue(ReservationStatus.booked.isBooked)
        XCTAssertTrue(ReservationStatus.cancelled(at: at(11, 10)).isCancelled)
        XCTAssertFalse(ReservationStatus.cancelled(at: at(11, 10)).isBooked)
        XCTAssertTrue(ReservationStatus.logged(nightId: "n").isLogged)
        XCTAssertFalse(ReservationStatus.logged(nightId: "n").isBooked)
    }

    func testEverySeedReservationRoundTrips() throws {
        for r in ReservationSeed.reservations() { try roundTrip(r) }
        var logged = ReservationSeed.resy()
        logged.status = .logged(nightId: "night-1")
        try roundTrip(logged)
        try roundTrip(ReservationSeed.reservations())
    }

    func testThePartsRoundTrip() throws {
        try roundTrip(ReservationSeed.carbone)
        try roundTrip(ReservationVenue(name: "L'Artusi"))
        try roundTrip(ReservationSeed.tock().confirmation)
        try roundTrip(ReservationConfirmation.none)
        try roundTrip(ReservationChange(kind: .time, from: at(16, 21, 15), to: at(16, 21, 45), at: at(11, 18), revision: 2))
        try roundTrip(ReservationChange(kind: .partySize, fromParty: 4, toParty: 6, at: at(11, 18), revision: 3))
        try roundTrip(ReservationChange(kind: .cancelled, from: at(13, 18, 30), at: at(11, 10), revision: 2))
        for provider in ReservationProvider.allCases { try roundTrip(provider) }
        try roundTrip(ReservationSeed.juniperRoom)
        try roundTrip(ReservationSeed.crawlSlot)
        for status in ReservationRequestStatus.allCases { try roundTrip(ReservationSeed.request(status)) }
    }

    /// The stored words are the draft schema's (`provider in ('resy', 'opentable', …)`).
    func testAProviderIsStoredAsTheSchemasWord() throws {
        let json = String(decoding: try JSONEncoder().encode(ReservationSeed.openTable()), as: UTF8.self)
        XCTAssertTrue(json.contains(#""provider":"opentable""#), json)
        XCTAssertTrue(json.contains(#""id":"seed-opentable""#), json)
    }

    // MARK: Copy

    func testTheSharedLines() {
        XCTAssertEqual(ReservationCopy.table(for: 4), "Table for 4")
        XCTAssertEqual(ReservationCopy.table(for: 4, at: "Carbone"), "Table for 4 at Carbone")
        XCTAssertEqual(ReservationCopy.when(at(14, 20), calendar: ny), "Thu, Jan 14 \u{00B7} 8 PM")
        XCTAssertEqual(ReservationCopy.when(at(15, 19, 30), calendar: ny), "Fri, Jan 15 \u{00B7} 7:30 PM")
        XCTAssertEqual(ReservationCopy.booked(by: nil, isYou: true, on: .resy), "You booked it on Resy")
        XCTAssertEqual(ReservationCopy.booked(by: "Noah", isYou: false, on: .sevenRooms), "Noah booked it on SevenRooms")
        XCTAssertEqual(ReservationCopy.booked(by: "Noah", isYou: false, on: .lore), "Noah booked it")
        XCTAssertEqual(ReservationCopy.booked(by: " ", isYou: false, on: .tock), "Booked on Tock")
        XCTAssertEqual(ReservationCopy.booked(by: nil, isYou: false, on: .lore), "Booked")
        XCTAssertEqual(ReservationCopy.prepaid, "Prepaid")
    }

    func testTheLineForAChange() {
        XCTAssertNil(ReservationCopy.changeLine(nil, calendar: ny))
        XCTAssertEqual(ReservationCopy.changeLine(ReservationSeed.sevenRoomsMoved.lastChange, calendar: ny), "Moved to 9:45 PM")
        XCTAssertEqual(ReservationCopy.moved(to: at(14, 20, 30), calendar: ny), "Moved to 8:30 PM")
        XCTAssertEqual(ReservationCopy.changeLine(ReservationChange(kind: .partySize, fromParty: 4, toParty: 6, at: at(11, 18), revision: 2),
                                                  calendar: ny), "Now a table for 6")
        XCTAssertEqual(ReservationCopy.changeLine(ReservationSeed.cancelled.lastChange, calendar: ny), "Cancelled")
    }

    /// Decision D4: the booking's size is the booking's size. Nothing says "4 of 6" or counts who is in.
    func testNoSharedLineCountsPeople() {
        let lines = [ReservationCopy.table(for: 6), ReservationCopy.table(for: 6, at: "Dante"), ReservationCopy.nowFor(6),
                     ReservationCopy.booked(by: "Noah", isYou: false, on: .sevenRooms), ReservationCopy.cancelled]
        for line in lines {
            XCTAssertNil(line.range(of: #"\d+\s+of\s+\d+"#, options: .regularExpression), line)
            for word in ["are in", "is in", "haven't", "hasn't", "waiting"] {
                XCTAssertFalse(line.lowercased().contains(word), "\(line): \(word)")
            }
        }
    }
}
