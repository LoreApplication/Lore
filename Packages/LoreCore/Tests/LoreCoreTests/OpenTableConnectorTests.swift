import XCTest
@testable import LoreCore

/// OpenTable's parser (docs/universe/reservations.md, section 8): every fixture in its folder, then
/// its subjects, its links (regional hosts too) and how it knows a mail is its own.
final class OpenTableConnectorTests: XCTestCase {
    private let connector = OpenTableConnector()
    private let ny = ReservationFixture.calendar
    private var received: Date { ReservationSeed.at(2, 15, 4) }
    private let sender = "OpenTable <no-reply@opentable.com>"

    private func read(_ text: String) -> ParsedReservation? {
        connector.parse(ReservationSource(text: text, receivedAt: received), calendar: ny)
    }

    private func read(subject: String, body: String = "") -> ParsedReservation? {
        connector.parse(ReservationSource(subject: subject, sender: sender, body: body, receivedAt: received), calendar: ny)
    }

    private func link(_ text: String) throws -> ParsedReservation? {
        connector.parse(link: try XCTUnwrap(URL(string: text), text))
    }

    func testEveryFixtureParsesToItsHeader() throws {
        XCTAssertGreaterThanOrEqual(try ReservationFixture.checkEvery(in: "opentable", with: connector), 12)
    }

    // MARK: Subjects

    func testEverySubjectShape() {
        let shapes: [(String, ParsedReservation.Kind, String)] = [
            ("Your reservation confirmation for Gramercy Tavern", .confirmed, "Gramercy Tavern"),
            ("Your reservation confirmation for Gramercy Tavern on Friday, January 15", .confirmed, "Gramercy Tavern"),
            ("Your reservation at Gramercy Tavern is confirmed", .confirmed, "Gramercy Tavern"),
            ("Reservation reminder for Gramercy Tavern", .reminder, "Gramercy Tavern"),
            ("Your reservation reminder for Gramercy Tavern on Jan 15", .reminder, "Gramercy Tavern"),
            ("Reminder: your reservation at Gramercy Tavern", .reminder, "Gramercy Tavern"),
            ("Your reservation at Gramercy Tavern has been modified", .changed, "Gramercy Tavern"),
            ("Your reservation for Gramercy Tavern has been updated", .changed, "Gramercy Tavern"),
            ("Your reservation at Gramercy Tavern has been cancelled", .cancelled, "Gramercy Tavern"),
            ("Your reservation at Gramercy Tavern has been canceled", .cancelled, "Gramercy Tavern"),
            ("Reservation cancellation confirmation for Gramercy Tavern", .cancelled, "Gramercy Tavern"),
            ("Fwd: Your reservation confirmation for Gramercy Tavern", .confirmed, "Gramercy Tavern"),
            // The "on" in a name is not the "on" before a day.
            ("Your reservation confirmation for Tavern on the Green", .confirmed, "Tavern on the Green"),
            ("Reservation reminder for Tavern on the Green on Friday, January 15", .reminder, "Tavern on the Green"),
            ("Your reservation confirmation for The Bar at Baccarat", .confirmed, "The Bar at Baccarat"),
            ("Your reservation confirmation for Smith & Wollensky", .confirmed, "Smith & Wollensky"),
        ]
        for (subject, kind, venue) in shapes {
            let parsed = read(subject: subject)
            XCTAssertEqual(parsed?.kind, kind, subject)
            XCTAssertEqual(parsed?.venue?.name, venue, subject)
            XCTAssertEqual(parsed?.provider, .openTable, subject)
        }
        XCTAssertNil(read(subject: "Sam, you have 1,200 points", body: "Dine again soon."))
    }

    // MARK: The body

    /// "Table for 2 on Friday, January 15, 2027 at 7:30 PM", in the ways the line is bent.
    func testTheTableLine() {
        func line(_ text: String) -> ParsedReservation? {
            read(subject: "Your reservation confirmation for Gramercy Tavern", body: text)
        }
        let cases: [(String, Int?, String?, String?)] = [
            ("Table for 2 on Friday, January 15, 2027 at 7:30 PM", 2, "2027-01-15", "19:30"),
            ("Table for two on Fri, Jan 15 at 7:30pm", 2, "2027-01-15", "19:30"),
            ("Party of 6, Friday, January 15, 2027, 12:15 PM", 6, "2027-01-15", "12:15"),
            ("2 people on 1/15/2027 at 19:30", 2, "2027-01-15", "19:30"),
            ("Friday, January 15, 2027\n7:30 PM\n2 guests", 2, "2027-01-15", "19:30"),
            // A weekday that disagrees with the date isn't read as that date.
            ("Table for 2 on Monday, January 15, 2027 at 7:30 PM", 2, nil, "19:30"),
        ]
        for (text, party, day, time) in cases {
            let parsed = line(text)
            XCTAssertEqual(parsed?.partySize, party, text)
            XCTAssertEqual(ReservationFixture.text(day: parsed?.day), day, text)
            XCTAssertEqual(ReservationFixture.text(time: parsed?.time), time, text)
        }
    }

    func testTheNameTheNumberAndTheRequest() {
        let parsed = read("""
        Subject: Your reservation confirmation for 4 Charles Prime Rib
        From: \(sender)

        4 Charles Prime Rib
        Table for 2 on Friday, January 15, 2027 at 11:00 PM
        Diner name: Sam Rivera
        Confirmation Number: 2110045999
        4 Charles St, New York, NY 10014
        Special requests: Booth, please. It is our 10th anniversary.

        Manage: http://www.opentable.com/booking/view?confnumber=2110045999
        """)
        XCTAssertEqual(parsed?.venue?.name, "4 Charles Prime Rib")
        XCTAssertEqual(parsed?.partySize, 2, "the 4 in the name and the address is not the party")
        XCTAssertEqual(parsed?.confirmation.nameOnBooking, "Sam Rivera")
        XCTAssertEqual(parsed?.confirmation.number, "2110045999")
        XCTAssertEqual(parsed?.venue?.address, "4 Charles St, New York, NY 10014")
        XCTAssertEqual(parsed?.notes, "Booth, please. It is our 10th anniversary.")
        XCTAssertNil(parsed?.confirmation.manageURL, "a manage link that isn't https is dropped")
        XCTAssertFalse(parsed?.confirmation.isPrepaid ?? true)
    }

    func testNotesAreCutToTheLimit() {
        let long = String(repeating: "Window. ", count: 80)
        let parsed = read(subject: "Your reservation confirmation for Gramercy Tavern",
                          body: "Table for 2 on Friday, January 15, 2027 at 7:30 PM\nSpecial request: \(long)")
        XCTAssertLessThanOrEqual(parsed?.notes?.count ?? 0, ReservationRules.maxNotes)
        XCTAssertTrue(parsed?.notes?.hasPrefix("Window. Window.") ?? false)
    }

    // MARK: Links

    func testLinkShapes() throws {
        let booking = try XCTUnwrap(link("https://www.opentable.com/r/gramercy-tavern-new-york?dateTime=2027-01-15T19:30&covers=2"))
        XCTAssertEqual(booking.provider, .openTable)
        XCTAssertEqual(booking.venue, ReservationVenue(name: "Gramercy Tavern New York", providerSlug: "gramercy-tavern-new-york"))
        XCTAssertEqual(booking.day, DateComponents(year: 2027, month: 1, day: 15))
        XCTAssertEqual(booking.time, DateComponents(hour: 19, minute: 30))
        XCTAssertEqual(booking.partySize, 2)
        XCTAssertEqual(booking.confidence, .guess)
        XCTAssertEqual(booking.missing, [])

        // Regional hosts, and the older link with the venue straight after the host.
        let london = try XCTUnwrap(link("https://www.opentable.co.uk/r/dishoom-covent-garden-london?dateTime=2027-03-05T18%3A00%3A00&covers=6"))
        XCTAssertEqual(london.venue?.name, "Dishoom Covent Garden London")
        XCTAssertEqual(london.time, DateComponents(hour: 18, minute: 0))
        XCTAssertEqual(london.partySize, 6)
        XCTAssertEqual(try link("https://www.opentable.com/gramercy-tavern")?.venue?.providerSlug, "gramercy-tavern")
        XCTAssertEqual(try link("https://www.opentable.com/r/gramercy-tavern-new-york?date=2027-01-15&time=12:00&partySize=3")?.missing, [])
        XCTAssertEqual(try link("https://www.opentable.com/r/gramercy-tavern-new-york?dateTime=2027-01-15")?.missing, [.time, .partySize])
    }

    func testALinkWithNoVenueIsNothing() throws {
        for text in ["https://www.opentable.com/", "https://www.opentable.com/booking/view?rid=942&confnumber=2110045873",
                     "https://www.opentable.com/restaurant/profile/942", "https://www.opentable.com/s?term=tavern",
                     "https://www.opentable.com/r", "https://www.opentable.com/my/profile", "https://www.opentable.com/r/942",
                     "https://opentable.com.evil.example/r/gramercy-tavern", "https://resy.com/cities/ny/carbone"] {
            XCTAssertNil(try link(text), text)
        }
    }

    // MARK: Whose it is

    func testRecognizes() {
        func match(sender: String? = nil, body: String = "", urls: [String] = []) -> ReservationMatch {
            connector.recognizes(ReservationSource(sender: sender, body: body, urls: urls.compactMap { URL(string: $0) },
                                                   receivedAt: received))
        }
        XCTAssertEqual(match(sender: sender), .yes)
        XCTAssertEqual(match(sender: "OpenTable <noreply@opentable.co.uk>"), .yes)
        XCTAssertEqual(match(sender: "member_services@mail.opentable.com"), .yes)
        XCTAssertEqual(match(body: "See you Friday", urls: ["https://www.opentable.com/booking/view?rid=1&confnumber=2"]), .yes)
        XCTAssertEqual(match(body: "See you Friday", urls: ["https://www.opentable.de/r/nobelhart-und-schmutzig-berlin"]), .maybe)
        XCTAssertEqual(match(urls: ["https://www.opentable.com/r/gramercy-tavern-new-york"]), .yes, "nothing but the link")
        XCTAssertEqual(match(body: "Booked on OpenTable"), .maybe)
        XCTAssertEqual(match(body: "booked it on Open Table"), .maybe)
        XCTAssertEqual(match(body: "an open table by the window"), .maybe, "its name in words: the parser still has to find a table")
        XCTAssertEqual(match(body: "a table by the window"), .no)
        XCTAssertEqual(match(sender: "Resy <no-reply@resy.com>", body: "Carbone"), .no)
    }

    func testItNeverReadsAnotherSitesMail() throws {
        for folder in ["resy", "sevenrooms", "tock"] {
            for fixture in try ReservationFixture.load(folder) where fixture.mentions.isEmpty {
                XCTAssertEqual(connector.recognizes(fixture.source), .no, fixture.path)
                XCTAssertNil(connector.parse(fixture.source, calendar: ny), fixture.path)
            }
        }
        XCTAssertNil(read("an open table by the window, Friday if you like"), "its name in words is not a reservation")
    }
}
