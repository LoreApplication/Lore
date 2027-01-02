import XCTest
@testable import LoreCore

/// SevenRooms' parser (docs/universe/reservations.md, section 8): every fixture in its folder, then
/// its subjects, its label block, the venue as the sender, its links and how it knows a mail is its own.
final class SevenRoomsConnectorTests: XCTestCase {
    private let connector = SevenRoomsConnector()
    private let ny = ReservationFixture.calendar
    private var received: Date { ReservationSeed.at(2, 15, 4) }
    private let block = "Date: Saturday, January 16, 2027\nTime: 9:15 PM\nParty Size: 6\nConfirmation Number: SR-48213"

    private func read(_ text: String) -> ParsedReservation? {
        connector.parse(ReservationSource(text: text, receivedAt: received), calendar: ny)
    }

    private func read(subject: String?, sender: String = "Dante <reservations@sevenrooms.com>", body: String = "") -> ParsedReservation? {
        connector.parse(ReservationSource(subject: subject, sender: sender, body: body, receivedAt: received), calendar: ny)
    }

    private func link(_ text: String) throws -> ParsedReservation? {
        connector.parse(link: try XCTUnwrap(URL(string: text), text))
    }

    func testEveryFixtureParsesToItsHeader() throws {
        XCTAssertGreaterThanOrEqual(try ReservationFixture.checkEvery(in: "sevenrooms", with: connector), 12)
    }

    // MARK: Subjects

    func testEverySubjectShape() {
        let named: [(String, ParsedReservation.Kind, String)] = [
            ("Your reservation at Dante is confirmed", .confirmed, "Dante"),
            ("Reservation Confirmation for Dante", .confirmed, "Dante"),
            ("Reservation confirmed at Dante on Saturday, January 16", .confirmed, "Dante"),
            ("Reminder: your reservation at Dante", .reminder, "Dante"),
            ("Reservation Reminder for Dante", .reminder, "Dante"),
            ("Your reservation at Dante has been updated", .changed, "Dante"),
            ("Reservation update for Dante", .changed, "Dante"),
            ("Your reservation at Dante has been cancelled", .cancelled, "Dante"),
            ("Reservation cancellation for Dante", .cancelled, "Dante"),
            ("Reservation Confirmation for The Bar at Baccarat", .confirmed, "The Bar at Baccarat"),
        ]
        // The sender here is the site, so the venue can only be the subject's.
        for (subject, kind, venue) in named {
            let parsed = read(subject: subject, sender: "SevenRooms <no-reply@sevenrooms.com>")
            XCTAssertEqual(parsed?.kind, kind, subject)
            XCTAssertEqual(parsed?.venue?.name, venue, subject)
            XCTAssertEqual(parsed?.provider, .sevenRooms, subject)
        }
        // Subjects that name no venue: the kind is theirs, the venue is the sender's.
        let unnamed: [(String, ParsedReservation.Kind)] = [
            ("Your reservation has been updated", .changed), ("Your reservation was changed", .changed),
            ("Your reservation has been cancelled", .cancelled), ("Your reservation has been canceled", .cancelled),
            ("Reservation Cancelled", .cancelled), ("Reservation Updated", .changed),
        ]
        for (subject, kind) in unnamed {
            let parsed = read(subject: subject, body: block)
            XCTAssertEqual(parsed?.kind, kind, subject)
            XCTAssertEqual(parsed?.venue?.name, "Dante", subject)
            XCTAssertEqual(parsed?.missing, [], subject)
        }
    }

    // MARK: The venue as the sender

    func testTheVenueIsTheSendersNameWhenTheMailIsOnItsBehalf() {
        func venue(_ sender: String) -> String? {
            read(subject: "Your reservation has been updated", sender: sender, body: block)?.venue?.name
        }
        XCTAssertEqual(venue("Dante <reservations@sevenrooms.com>"), "Dante")
        XCTAssertEqual(venue("Dante via SevenRooms <notifications@sevenrooms.com>"), "Dante")
        XCTAssertEqual(venue("\"Peak Restaurant & Bar\" <no-reply@email.sevenrooms.com>"), "Peak Restaurant & Bar")
        XCTAssertEqual(venue("The Bar at Baccarat <reservations@sevenrooms.com>"), "The Bar at Baccarat")
        // The site itself, or a mailbox, is not a venue.
        XCTAssertNil(venue("SevenRooms <no-reply@sevenrooms.com>"))
        XCTAssertNil(venue("Reservations <reservations@sevenrooms.com>"))
        XCTAssertNil(venue("no-reply@sevenrooms.com"))
        // A sender somewhere else is anybody: its name is not taken for the venue.
        XCTAssertNil(read(subject: "Your reservation has been updated", sender: "Sam Rivera <sam@example.com>",
                          body: block + "\nPowered by SevenRooms")?.venue)
    }

    func testAVenuesOwnAddressWithTheFooterIsStillRead() {
        let parsed = read("""
        Subject: See you Saturday
        From: Dante <hello@dante-nyc.example>

        Your reservation is confirmed.

        Venue: Dante
        \(block)

        Powered by SevenRooms
        """)
        XCTAssertEqual(parsed?.provider, .sevenRooms)
        XCTAssertEqual(parsed?.venue?.name, "Dante")
        XCTAssertEqual(parsed?.missing, [])
        XCTAssertEqual(parsed?.confidence, .exact)
    }

    // MARK: The label block

    func testTheLabelBlockInTheWaysItIsWritten() {
        let cases: [(String, Int?, String?, String?)] = [
            (block, 6, "2027-01-16", "21:15"),
            ("Date: 01/16/2027\nTime: 9:15 PM\nGuests: 6", 6, "2027-01-16", "21:15"),
            ("Date: Sat, Jan 16\nTime: 21:15\nNumber of Guests: 6", 6, "2027-01-16", "21:15"),
            ("Reservation Date: 16 January 2027\nArrival Time: 9:15pm\nParty Size - 6", 6, "2027-01-16", "21:15"),
            ("Date & Time: Saturday, January 16, 2027 at 9:15 PM\nParty Size: 6", 6, "2027-01-16", "21:15"),
            // The label is believed before a day written higher up.
            ("Booked on Jan 4, 2027\nDate: Saturday, January 16, 2027\nTime: 9:15 PM\nParty Size: 6", 6, "2027-01-16", "21:15"),
            // What isn't written is missing.
            ("Date: Saturday, January 16, 2027\nParty Size: 6", 6, "2027-01-16", nil),
            ("Time: 9:15 PM", nil, nil, "21:15"),
        ]
        for (text, party, day, time) in cases {
            let parsed = read(subject: "Reservation Confirmation for Dante", body: text)
            XCTAssertEqual(parsed?.partySize, party, text)
            XCTAssertEqual(ReservationFixture.text(day: parsed?.day), day, text)
            XCTAssertEqual(ReservationFixture.text(time: parsed?.time), time, text)
        }
    }

    func testTheNameTheNumberAndTheNotes() {
        let parsed = read(subject: "Reservation Confirmation for Dante", body: """
        Reservation Name: Sam Rivera
        \(block)
        Seating area: Garden
        Special requests: A corner, if you have one.

        We hold tables for 15 minutes. Parties of 8 or more have a set menu at $95 per person.
        """)
        XCTAssertEqual(parsed?.confirmation.nameOnBooking, "Sam Rivera")
        XCTAssertEqual(parsed?.confirmation.number, "SR-48213")
        XCTAssertEqual(parsed?.confirmation.experience, "Garden")
        XCTAssertEqual(parsed?.notes, "A corner, if you have one.")
        XCTAssertEqual(parsed?.partySize, 6, "the policy's numbers are not the party")
    }

    // MARK: Links

    func testLinkShapes() throws {
        let booking = try XCTUnwrap(link("https://www.sevenrooms.com/reservations/dante?date=2027-01-16&party_size=6"))
        XCTAssertEqual(booking.provider, .sevenRooms)
        XCTAssertEqual(booking.venue, ReservationVenue(name: "Dante", providerSlug: "dante"))
        XCTAssertEqual(booking.day, DateComponents(year: 2027, month: 1, day: 16))
        XCTAssertEqual(booking.partySize, 6)
        XCTAssertEqual(booking.missing, [.time])
        XCTAssertEqual(booking.confidence, .guess)
        XCTAssertNil(booking.confirmation.manageURL, "a booking page is not a booking")

        let explore = try XCTUnwrap(link("https://www.sevenrooms.com/explore/peak-restaurant-bar/reservations/create/search?date=2027-01-16&party_size=2&start_time=18:00"))
        XCTAssertEqual(explore.venue?.name, "Peak Restaurant Bar")
        XCTAssertEqual(explore.time, DateComponents(hour: 18, minute: 0))
        XCTAssertEqual(explore.missing, [])
        XCTAssertNil(explore.confirmation.manageURL)

        // A booking's own link still says where, and is kept as the way to manage it.
        let manage = try XCTUnwrap(link("https://www.sevenrooms.com/reservations/dante/b3f9c2d4e5"))
        XCTAssertEqual(manage.venue?.providerSlug, "dante")
        XCTAssertEqual(manage.confirmation.manageURL?.absoluteString, "https://www.sevenrooms.com/reservations/dante/b3f9c2d4e5")
        XCTAssertNil(try link("http://www.sevenrooms.com/reservations/dante/b3f9c2d4e5")?.confirmation.manageURL, "not https")
    }

    func testALinkWithNoVenueIsNothing() throws {
        for text in ["https://www.sevenrooms.com/", "https://www.sevenrooms.com/reservations", "https://www.sevenrooms.com/login",
                     "https://www.sevenrooms.com/explore", "https://sevenrooms.com/?utm_source=conf",
                     "https://www.sevenrooms.com/static/venues/dante/logo.png", "https://sevenrooms.example/reservations/dante"] {
            XCTAssertNil(try link(text), text)
        }
    }

    // MARK: Whose it is

    func testRecognizes() {
        func match(sender: String? = nil, body: String = "", urls: [String] = []) -> ReservationMatch {
            connector.recognizes(ReservationSource(sender: sender, body: body, urls: urls.compactMap { URL(string: $0) },
                                                   receivedAt: received))
        }
        XCTAssertEqual(match(sender: "Dante <reservations@sevenrooms.com>"), .yes)
        XCTAssertEqual(match(sender: "Dante <no-reply@email.sevenrooms.com>"), .yes)
        XCTAssertEqual(match(body: "Saturday", urls: ["https://www.sevenrooms.com/reservations/dante/b3f9c2d4e5"]), .yes)
        XCTAssertEqual(match(body: "Saturday", urls: ["https://www.sevenrooms.com/reservations/dante"]), .maybe)
        XCTAssertEqual(match(urls: ["https://www.sevenrooms.com/reservations/dante"]), .yes)
        XCTAssertEqual(match(sender: "Dante <hello@dante-nyc.example>", body: "Powered by SevenRooms"), .maybe)
        XCTAssertEqual(match(body: "booked through Seven Rooms"), .maybe)
        XCTAssertEqual(match(body: "a house with seven bedrooms"), .no)
        XCTAssertEqual(match(sender: "Tock <no-reply@exploretock.com>"), .no)
    }

    func testItNeverReadsAnotherSitesMail() throws {
        for folder in ["resy", "opentable", "tock"] {
            for fixture in try ReservationFixture.load(folder) where fixture.mentions.isEmpty {
                XCTAssertEqual(connector.recognizes(fixture.source), .no, fixture.path)
                XCTAssertNil(connector.parse(fixture.source, calendar: ny), fixture.path)
            }
        }
    }
}
