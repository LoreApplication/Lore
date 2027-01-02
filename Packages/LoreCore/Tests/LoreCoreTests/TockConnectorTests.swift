import XCTest
@testable import LoreCore

/// Tock's parser (docs/universe/reservations.md, section 8): every fixture in its folder, then its
/// subjects, the experience, the prepaid receipt, its links and how it knows a mail is its own.
final class TockConnectorTests: XCTestCase {
    private let connector = TockConnector()
    private let ny = ReservationFixture.calendar
    private var received: Date { ReservationSeed.at(2, 15, 4) }
    private let sender = "Tock <no-reply@exploretock.com>"
    private let head = "Subject: Your reservation at Atomix is confirmed\nFrom: Tock <no-reply@exploretock.com>\n\n"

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
        XCTAssertGreaterThanOrEqual(try ReservationFixture.checkEvery(in: "tock", with: connector), 12)
    }

    // MARK: Subjects

    func testEverySubjectShape() {
        let named: [(String, ParsedReservation.Kind, String)] = [
            ("Your reservation at Atomix is confirmed", .confirmed, "Atomix"),
            ("Your reservation at Atomix is booked", .confirmed, "Atomix"),
            ("Reminder: your reservation at Atomix", .reminder, "Atomix"),
            ("Reminder: Chef's Counter Tasting Menu at Atomix", .reminder, "Atomix"),
            ("Reminder: Dinner at Atomix on Sat, Jan 23", .reminder, "Atomix"),
            ("Reminder: Dinner at Chef's Table at Brooklyn Fare", .reminder, "Chef's Table at Brooklyn Fare"),
            ("Your reservation at Atomix has been changed", .changed, "Atomix"),
            ("Your reservation at Atomix has been canceled", .cancelled, "Atomix"),
            ("Your reservation at The Restaurant at Meadowood has been cancelled", .cancelled, "The Restaurant at Meadowood"),
        ]
        for (subject, kind, venue) in named {
            let parsed = read(subject: subject)
            XCTAssertEqual(parsed?.kind, kind, subject)
            XCTAssertEqual(parsed?.venue?.name, venue, subject)
            XCTAssertEqual(parsed?.provider, .tock, subject)
        }
        // Subjects that name no venue: the venue is the body's.
        let body = "Atomix\nChef's Counter Tasting Menu\nSat, Jan 23, 2027 at 6:00 PM\nParty of 2"
        for (subject, kind) in [("Your reservation has been changed", ParsedReservation.Kind.changed),
                                ("Your reservation has been canceled", .cancelled), ("Your reservation was cancelled", .cancelled)] {
            let parsed = read(subject: subject, body: body)
            XCTAssertEqual(parsed?.kind, kind, subject)
            XCTAssertEqual(parsed?.venue?.name, "Atomix", subject)
            XCTAssertEqual(parsed?.confidence, .likely, "\(subject): a venue read as a heading is never exact")
        }
        XCTAssertNil(read(subject: "Your Tock account", body: "Welcome."))
    }

    // MARK: The experience

    func testTheExperienceIsALabelOrTheLineAboveTheDay() {
        func experience(_ body: String) -> String? { read(head + body)?.confirmation.experience }
        XCTAssertEqual(experience("Atomix\nChef's Counter Tasting Menu\nSat, Jan 23, 2027 at 6:00 PM\nParty of 2"), "Chef's Counter Tasting Menu")
        XCTAssertEqual(experience("Atomix\nSat, Jan 23, 2027 at 6:00 PM\nParty of 2\nExperience: Bar Tasting"), "Bar Tasting")
        XCTAssertEqual(experience("Chef's Counter Tasting Menu\n\nSat, Jan 23, 2027 at 6:00 PM"), "Chef's Counter Tasting Menu")
        // The venue's own line, a greeting and a sentence are not an experience.
        XCTAssertNil(experience("Atomix\nSat, Jan 23, 2027 at 6:00 PM\nParty of 2"))
        XCTAssertNil(experience("ATOMIX\nSat, Jan 23, 2027 at 6:00 PM"))
        XCTAssertNil(experience("Hi Sam,\nSat, Jan 23, 2027 at 6:00 PM"))
        XCTAssertNil(experience("Your reservation is confirmed\nSat, Jan 23, 2027 at 6:00 PM"))
        XCTAssertNil(experience("Party of 2\nSat, Jan 23, 2027 at 6:00 PM"))
        XCTAssertNil(experience("Party of 2"), "no day, no line above it")
    }

    // MARK: Prepaid

    /// A receipt sets "Prepaid" and is otherwise ignored (decision D8): no totals, and none of its
    /// numbers is the party.
    func testAReceiptMeansPrepaidAndIsOtherwiseIgnored() {
        let parsed = read(head + """
        Atomix
        Chef's Counter Tasting Menu

        Receipt
        6 guests x Chef's Counter Tasting Menu $2,250.00
        Purchased on Jan 2, 2027 at 3:04 PM
        Total paid $2,940.12

        Sat, Jan 23, 2027 at 6:00 PM
        Party of 2
        """)
        XCTAssertTrue(parsed?.confirmation.isPrepaid ?? false)
        XCTAssertEqual(parsed?.partySize, 2, "the receipt's quantity is not the party")
        XCTAssertEqual(ReservationFixture.text(day: parsed?.day), "2027-01-23", "the day it was bought is not the day of the table")
        XCTAssertEqual(ReservationFixture.text(time: parsed?.time), "18:00")
        XCTAssertNil(parsed?.notes)

        // With no party line, the receipt's quantity is still not read.
        XCTAssertNil(read(head + "Atomix\nSat, Jan 23, 2027 at 6:00 PM\n\nReceipt\n4 guests x Dinner $600.00\nTotal paid $780.00")?.partySize)
    }

    func testPrepaidInItsWords() {
        let block = "Atomix\nSat, Jan 23, 2027 at 6:00 PM\nParty of 2\n"
        for words in ["This reservation is prepaid.", "Prepaid", "PAID IN FULL", "Payment received, thank you.", "Total paid: $978.41",
                      "Amount paid $978.41", "Pre-paid experience"] {
            XCTAssertTrue(read(head + block + words)?.confirmation.isPrepaid ?? false, words)
        }
        for words in ["", "Pay at the restaurant.", "A card holds your table. You are only charged if you don't come.",
                      "We've been repaid in kind."] {
            XCTAssertFalse(read(head + block + words)?.confirmation.isPrepaid ?? true, words)
        }
    }

    // MARK: Links

    func testLinkShapes() throws {
        let booking = try XCTUnwrap(link("https://www.exploretock.com/atomix?date=2027-01-23&size=2&time=18:00"))
        XCTAssertEqual(booking.provider, .tock)
        XCTAssertEqual(booking.venue, ReservationVenue(name: "Atomix", providerSlug: "atomix"))
        XCTAssertEqual(booking.day, DateComponents(year: 2027, month: 1, day: 23))
        XCTAssertEqual(booking.time, DateComponents(hour: 18, minute: 0))
        XCTAssertEqual(booking.partySize, 2)
        XCTAssertEqual(booking.missing, [])
        XCTAssertEqual(booking.confidence, .guess)

        let experience = try XCTUnwrap(link("https://www.exploretock.com/atomix/experience/412233/chefs-counter-tasting-menu"))
        XCTAssertEqual(experience.venue?.providerSlug, "atomix")
        XCTAssertEqual(experience.confirmation.experience, "Chefs Counter Tasting Menu")
        XCTAssertEqual(experience.missing, [.day, .time, .partySize])
        XCTAssertFalse(experience.confirmation.isPrepaid)

        XCTAssertEqual(try link("https://exploretock.com/the-restaurant-at-meadowood/search?date=2027-01-23&size=4&time=17%3A15")?.venue?.name,
                       "The Restaurant at Meadowood")
        XCTAssertEqual(try link("https://exploretock.com/the-restaurant-at-meadowood/search?date=2027-01-23&size=4&time=17%3A15")?.time,
                       DateComponents(hour: 17, minute: 15))
        // A receipt's link still says where, and is kept as the way to manage it.
        XCTAssertEqual(try link("https://www.exploretock.com/atomix/receipt?purchaseId=318842")?.confirmation.manageURL?.absoluteString,
                       "https://www.exploretock.com/atomix/receipt?purchaseId=318842")
    }

    func testALinkWithNoVenueIsNothing() throws {
        for text in ["https://www.exploretock.com/", "https://www.exploretock.com/login", "https://www.exploretock.com/profile/upcoming",
                     "https://www.exploretock.com/city/new-york", "https://www.exploretock.com/images/tock-logo.png",
                     "https://www.exploretock.com/atomix/hero.jpg", "https://tock.example/atomix", "https://www.exploretock.com/12345"] {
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
        XCTAssertEqual(match(sender: "Atomix <atomix@mail.exploretock.com>"), .yes)
        XCTAssertEqual(match(body: "Saturday", urls: ["https://www.exploretock.com/atomix/receipt?purchaseId=318842"]), .yes)
        XCTAssertEqual(match(body: "Saturday", urls: ["https://www.exploretock.com/atomix"]), .maybe)
        XCTAssertEqual(match(urls: ["https://www.exploretock.com/atomix"]), .yes)
        XCTAssertEqual(match(body: "Sent by Tock"), .maybe)
        XCTAssertEqual(match(body: "booked on exploretock"), .maybe)
        XCTAssertEqual(match(body: "stocking up, restock, Tocks"), .no)
        XCTAssertEqual(match(sender: "OpenTable <no-reply@opentable.com>"), .no)
    }

    func testItNeverReadsAnotherSitesMail() throws {
        for folder in ["resy", "opentable", "sevenrooms"] {
            for fixture in try ReservationFixture.load(folder) where fixture.mentions.isEmpty {
                XCTAssertEqual(connector.recognizes(fixture.source), .no, fixture.path)
                XCTAssertNil(connector.parse(fixture.source, calendar: ny), fixture.path)
            }
        }
    }
}
