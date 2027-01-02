import Foundation
import XCTest
@testable import LoreCore

/// A change or a cancellation shared later (docs/universe/reservations.md, section 11): it finds the
/// reservation it is about by the confirmation number, else by the site, the venue and the day, and
/// what matches nothing is a new one. Part 2's real parsers read the synthetic mails.
final class ReservationMergeTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now
    private let you = ReservationSeed.you

    /// Carbone on Resy, Thursday January 14 at 8:00 PM for 4, confirmation RESY-7H2K9Q.
    private let carbone = ReservationSeed.resy()
    /// Gramercy Tavern on OpenTable, Friday January 15 at 7:30 PM for 2, confirmation 2110045873.
    private let gramercy = ReservationSeed.openTable()
    private var kept: [Reservation] { [gramercy, carbone] }

    private func mail(_ site: String, _ number: String) throws -> ParsedReservation {
        let fixture = try XCTUnwrap(ReservationFixture.load(site).first { $0.number == number }, "\(site)/\(number)")
        return try XCTUnwrap(ReservationConnectors.parse(fixture.source, calendar: calendar), fixture.path)
    }

    private func step(_ parsed: ParsedReservation, in kept: [Reservation]? = nil, me: String? = nil) -> ReservationMerge.Step {
        ReservationMerge.step(for: parsed, in: kept ?? self.kept, bookedBy: me ?? you, now: now, calendar: calendar)
    }

    private func carboneMail(_ kind: ParsedReservation.Kind, number: String? = nil, day: Int = 14, hour: Int = 20, minute: Int = 0,
                             party: Int? = 4, venue: String = "Carbone", provider: ReservationProvider = .resy) -> ParsedReservation {
        ParsedReservation(provider: provider, kind: kind, venue: ReservationVenue(name: venue),
                          day: DateComponents(year: 2027, month: 1, day: day), time: DateComponents(hour: hour, minute: minute),
                          partySize: party, confirmation: ReservationConfirmation(number: number))
    }

    // MARK: By confirmation number

    func testAnUpdatedMailChangesTheOneWithItsNumber() throws {
        let updated = try mail("resy", "08")
        XCTAssertEqual(updated.kind, .changed)
        XCTAssertEqual(step(updated), .change(carbone, startsAt: ReservationSeed.at(14, 20, 30), partySize: 6))
        XCTAssertEqual(step(try mail("opentable", "08")), .change(gramercy, startsAt: ReservationSeed.at(15, 20, 15), partySize: 4))
    }

    func testACancelledMailCancelsTheOneWithItsNumber() throws {
        let cancelled = try mail("resy", "09")
        XCTAssertEqual(cancelled.kind, .cancelled)
        XCTAssertEqual(step(cancelled), .cancel(carbone))
        XCTAssertEqual(step(try mail("opentable", "09")), .cancel(gramercy))
    }

    func testTheNumberFindsItOnAnotherDayAndUnderAnotherName() {
        // Moved to Saturday, and the site writes the name its own way.
        let moved = carboneMail(.changed, number: " resy-7h2k9q ", day: 16, hour: 19, venue: "Carbone New York (Thompson St)")
        XCTAssertEqual(step(moved), .change(carbone, startsAt: ReservationSeed.at(16, 19), partySize: nil))
        // The number comes before the venue and the day: two tables at Carbone that night.
        let second = Reservation(id: "seed-resy-2", provider: .resy, venue: ReservationSeed.carbone, startsAt: ReservationSeed.at(14, 18),
                             partySize: 2, confirmation: ReservationConfirmation(number: "RESY-OTHER1"), bookedBy: you,
                             updatedAt: ReservationSeed.at(2, 15))
        XCTAssertEqual(step(carboneMail(.cancelled, number: "RESY-7H2K9Q"), in: [second, carbone]), .cancel(carbone))
        XCTAssertEqual(step(carboneMail(.cancelled, number: "RESY-OTHER1"), in: [second, carbone]), .cancel(second))
    }

    // MARK: By site, venue and day

    func testWithNoNumberItIsFoundBySiteVenueAndDay() throws {
        XCTAssertEqual(step(carboneMail(.changed, hour: 21, party: nil)), .change(carbone, startsAt: ReservationSeed.at(14, 21), partySize: nil))
        XCTAssertEqual(step(carboneMail(.cancelled, venue: "carbone nyc")), .cancel(carbone))
        XCTAssertEqual(step(carboneMail(.changed, party: 5)), .change(carbone, startsAt: nil, partySize: 5))
        // A reminder carries no number. It is the one already kept.
        let reminder = try mail("resy", "07")
        XCTAssertNil(reminder.confirmation.number)
        XCTAssertEqual(step(reminder), .already(carbone))
    }

    func testTwoThatDayAtTheVenueTheOneAtThatTimeIsIt() {
        let early = Reservation(id: "a-early", provider: .resy, venue: ReservationSeed.carbone, startsAt: ReservationSeed.at(14, 17, 30),
                                partySize: 2, bookedBy: you, updatedAt: ReservationSeed.at(2, 15))
        XCTAssertEqual(step(carboneMail(.cancelled), in: [early, carbone]), .cancel(carbone))
        XCTAssertEqual(step(carboneMail(.cancelled, hour: 17, minute: 30), in: [early, carbone]), .cancel(early))
    }

    func testAnUpdateToAnotherDayFindsTheOnlyOneAheadThere() {
        let moved = carboneMail(.changed, day: 17, hour: 19)
        XCTAssertEqual(step(moved), .change(carbone, startsAt: ReservationSeed.at(17, 19), partySize: nil))
        // Two ahead at the venue: which one moved can't be told, so it is reviewed as a new one.
        let another = Reservation(id: "another", provider: .resy, venue: ReservationSeed.carbone, startsAt: ReservationSeed.at(20, 20),
                                  partySize: 2, bookedBy: you, updatedAt: ReservationSeed.at(2, 15))
        XCTAssertEqual(step(moved, in: [carbone, another]), .new)
        // Only an "updated" mail is read that way: a confirmation for another day is another table.
        XCTAssertEqual(step(carboneMail(.confirmed, day: 17, hour: 19)), .new)
        XCTAssertEqual(step(carboneMail(.cancelled, day: 17, hour: 19)), .nothingToCancel)
    }

    // MARK: Kept already

    func testTheSameConfirmationAgainIsKeptAlready() throws {
        XCTAssertEqual(step(ReservationSeed.parsedResy), .already(carbone))
        // The mail the seed's table was made from, forwarded or pasted or as HTML.
        for number in ["01", "02", "04", "05", "06"] {
            XCTAssertEqual(step(try mail("resy", number)), .already(carbone), "resy/\(number)")
        }
    }

    // MARK: No match

    func testWhatMatchesNothingIsNew() throws {
        XCTAssertEqual(step(ReservationSeed.parsedResy, in: []), .new)
        XCTAssertEqual(step(carboneMail(.confirmed, venue: "Dante")), .new)
        XCTAssertEqual(step(carboneMail(.confirmed, number: "RESY-NEW123", day: 21)), .new)
        XCTAssertEqual(step(carboneMail(.changed, venue: "Dante")), .new)
        XCTAssertEqual(step(ReservationSeed.parsedBareLink), .new)
        XCTAssertEqual(step(try mail("tock", "01")), .new)
    }

    func testTheSiteMustBeTheSame() {
        XCTAssertEqual(step(carboneMail(.changed, hour: 21, provider: .openTable)), .new)
        XCTAssertEqual(step(carboneMail(.cancelled, number: "RESY-7H2K9Q", provider: .tock)), .nothingToCancel)
    }

    func testOnlyYoursAndOnlyWhatIsStillBookedIsTouched() {
        XCTAssertEqual(step(carboneMail(.cancelled, number: "RESY-7H2K9Q"), me: ReservationSeed.noah), .nothingToCancel)
        XCTAssertEqual(step(carboneMail(.changed, number: "RESY-7H2K9Q", hour: 21), me: ReservationSeed.noah), .new)
        var gone = carbone
        gone.status = .cancelled(at: ReservationSeed.at(6, 8))
        XCTAssertEqual(step(carboneMail(.cancelled, number: "RESY-7H2K9Q"), in: [gone]), .nothingToCancel)
        XCTAssertEqual(step(ReservationSeed.parsedResy, in: [gone]), .new, "booked again after cancelling is a new one")
        var logged = carbone
        logged.status = .logged(nightId: "night-1")
        XCTAssertEqual(step(carboneMail(.changed, number: "RESY-7H2K9Q", hour: 21), in: [logged]), .new)
    }

    func testACancellationOfWhatWasNeverKeptIsNothingToDo() throws {
        XCTAssertEqual(step(try mail("resy", "09"), in: []), .nothingToCancel)
        XCTAssertEqual(step(try mail("sevenrooms", "09")), .nothingToCancel)
        XCTAssertNil(ReservationMerge.target(for: try mail("resy", "09"), in: [], bookedBy: you, now: now, calendar: calendar))
    }

    /// Every site's "updated" and "cancelled" mail (fixtures 08 and 09), against a reservation kept from
    /// the same site's plain confirmation (01): it is always about that one.
    func testEverySitesChangeAndCancellationFindItsConfirmation() throws {
        for site in ReservationFixture.sites {
            let fixtures = try ReservationFixture.load(site)
            let plain = try XCTUnwrap(fixtures.first { $0.number == "01" })
            let read = try XCTUnwrap(ReservationConnectors.parse(plain.source, calendar: calendar), plain.path)
            let kept = try XCTUnwrap(ReservationEdits(read).reservation(from: read, id: "kept-\(site)", bookedBy: you,
                                                                         now: plain.received, calendar: calendar), plain.path)
            let later = fixtures.filter { $0.number == "08" || $0.number == "09" }
            XCTAssertEqual(later.map(\.kind), [.changed, .cancelled], site)
            for fixture in later {
                let parsed = try XCTUnwrap(ReservationConnectors.parse(fixture.source, calendar: calendar), fixture.path)
                let step = ReservationMerge.step(for: parsed, in: [kept], bookedBy: you, now: fixture.received, calendar: calendar)
                switch (fixture.kind, step) {
                case (.cancelled?, .cancel(let target)), (.changed?, .change(let target, _, _)):
                    XCTAssertEqual(target.id, kept.id, fixture.path)
                default:
                    XCTFail("\(fixture.path): \(step)")
                }
            }
        }
    }
}
