import Foundation
import XCTest
@testable import LoreCore

/// The morning after a table (docs/universe/reservations.md, section 11): the log opens filled in from
/// a reservation that is yours, was that evening, is over and wasn't cancelled. And a night that was
/// saved at the venue on that evening is the night the reservation became.
final class ReservationMorningTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let you = ReservationSeed.you
    /// Friday morning, after Thursday's table.
    private let morning = ReservationSeed.at(15, 10)

    /// Yours, at Carbone on Thursday January 14 at 8:00 PM. Not on a plan.
    private var table: Reservation {
        var table = ReservationSeed.resy()
        table.planId = nil
        return table
    }

    private func lastNights(_ night: String = "2027-01-14", in reservations: [Reservation], me: String? = ReservationSeed.you,
                            now: Date? = nil) -> Reservation? {
        ReservationMorning.reservation(for: night, in: reservations, ownerId: me, now: now ?? morning, calendar: calendar)
    }

    // MARK: Last night's table

    func testYoursThatEveningOnceItIsOver() {
        XCTAssertEqual(lastNights(in: [table]), table)
        XCTAssertEqual(lastNights("2027-01-14T00:00:00-05:00", in: [table]), table, "a night's date can carry a time")
        XCTAssertEqual(lastNights(in: [table], me: "YOU"), table)
        // Days later it is still that night's.
        XCTAssertEqual(lastNights(in: [table], now: ReservationSeed.at(19, 9)), table)
    }

    func testNotWhileTheEveningIsStillOn() {
        XCTAssertNil(lastNights(in: [table], now: ReservationSeed.at(14, 19)))
        XCTAssertNil(lastNights(in: [table], now: ReservationSeed.at(14, 23, 30)))
        // 3 AM is still Thursday night: the evening changes at 5.
        XCTAssertNil(lastNights(in: [table], now: ReservationSeed.at(15, 3)))
        XCTAssertEqual(lastNights(in: [table], now: ReservationSeed.at(15, 5, 1)), table)
    }

    func testNotSomebodyElsesNotACancelledOneNotOneThatIsANightAlready() {
        var theirs = table
        theirs.bookedBy = ReservationSeed.noah
        XCTAssertNil(lastNights(in: [theirs]))
        XCTAssertNil(lastNights(in: [table], me: nil))

        var cancelled = table
        cancelled.status = .cancelled(at: ReservationSeed.at(13, 9))
        XCTAssertNil(lastNights(in: [cancelled]))
        XCTAssertNil(lastNights("2027-01-13", in: [ReservationSeed.cancelled], now: ReservationSeed.at(20, 10)))

        var logged = table
        logged.status = .logged(nightId: "night-1")
        XCTAssertNil(lastNights(in: [logged]))
    }

    func testOnlyThatEvenings() {
        XCTAssertNil(lastNights("2027-01-13", in: [table]))
        XCTAssertNil(lastNights("2027-01-15", in: [table], now: ReservationSeed.at(16, 10)))
        XCTAssertNil(lastNights(in: []))
        // A 1 AM table belongs to the night before.
        var late = table
        late.startsAt = ReservationSeed.at(15, 1)
        XCTAssertEqual(lastNights(in: [late]), late)
        XCTAssertNil(lastNights("2027-01-15", in: [late], now: ReservationSeed.at(16, 10)))
    }

    func testTwoThatEveningTheEarlierTable() {
        let drinks = Reservation(id: "a-later", provider: .sevenRooms, venue: ReservationSeed.dante, startsAt: ReservationSeed.at(14, 22),
                             partySize: 4, bookedBy: you, updatedAt: ReservationSeed.at(2, 15))
        XCTAssertEqual(lastNights(in: [drinks, table]), table)
        XCTAssertEqual(lastNights(in: [table, drinks]), table)
    }

    // MARK: The night it became

    func testTheLoggedNightIsFoundByItsDateAndVenue() {
        let nights = [
            ReservationMorning.Night(id: "wednesday", date: "2027-01-13", stopNames: ["Carbone"]),
            ReservationMorning.Night(id: "elsewhere", date: "2027-01-14", stopNames: ["Dante", "Marie's Crisis"]),
            ReservationMorning.Night(id: "thursday", date: "2027-01-14T00:00:00Z", stopNames: ["Dante", "Carbone NYC"])
        ]
        XCTAssertEqual(ReservationMorning.loggedNight(for: table, in: nights, calendar: calendar), "thursday")
        XCTAssertNil(ReservationMorning.loggedNight(for: table, in: Array(nights.prefix(2)), calendar: calendar))
        XCTAssertNil(ReservationMorning.loggedNight(for: table, in: [], calendar: calendar))

        // After midnight it is still that evening's night.
        var late = table
        late.startsAt = ReservationSeed.at(15, 0, 30)
        XCTAssertEqual(ReservationMorning.loggedNight(for: late, in: nights, calendar: calendar), "thursday")
        // Two nights saved for that evening at the venue: always the same one.
        let twice = nights + [ReservationMorning.Night(id: "another", date: "2027-01-14", stopNames: ["carbone"])]
        XCTAssertEqual(ReservationMorning.loggedNight(for: table, in: twice, calendar: calendar), "another")
        XCTAssertEqual(ReservationMorning.loggedNight(for: table, in: twice.reversed(), calendar: calendar), "another")
    }
}
