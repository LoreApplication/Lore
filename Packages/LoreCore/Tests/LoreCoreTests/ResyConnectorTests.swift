import XCTest
@testable import LoreCore

/// Resy's parser (docs/universe/reservations.md, section 8): every fixture in its folder, then its
/// subjects, its links and how it knows a mail is its own. Pure: only characters, nothing fetched.
final class ResyConnectorTests: XCTestCase {
    private let connector = ResyConnector()
    private let ny = ReservationFixture.calendar
    /// Saturday, January 2, 2027, 3:04 PM in New York.
    private var received: Date { ReservationSeed.at(2, 15, 4) }
    private let sender = "Resy <no-reply@resy.com>"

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
        XCTAssertGreaterThanOrEqual(try ReservationFixture.checkEvery(in: "resy", with: connector), 12)
    }

    // MARK: Subjects

    func testEverySubjectShape() {
        let shapes: [(String, ParsedReservation.Kind, String)] = [
            ("Your reservation at Carbone is confirmed", .confirmed, "Carbone"),
            ("Your reservation at Carbone is booked", .confirmed, "Carbone"),
            ("You're booked at Carbone", .confirmed, "Carbone"),
            ("You\u{2019}re all set at Carbone!", .confirmed, "Carbone"),
            ("Reminder: your reservation at Carbone", .reminder, "Carbone"),
            ("Reminder: Your reservation at Carbone is coming up", .reminder, "Carbone"),
            ("Reminder: your reservation at Carbone is tomorrow", .reminder, "Carbone"),
            ("Reminder your reservation at Carbone on Thu, Jan 14", .reminder, "Carbone"),
            ("Your reservation at Carbone has been updated", .changed, "Carbone"),
            ("Your reservation at Carbone was changed", .changed, "Carbone"),
            ("Your reservation at Carbone has been canceled", .cancelled, "Carbone"),
            ("Your reservation at Carbone has been cancelled", .cancelled, "Carbone"),
            ("Your reservation at Carbone was canceled", .cancelled, "Carbone"),
            ("Fwd: Your reservation at Carbone is confirmed", .confirmed, "Carbone"),
            ("FW: Re: Your reservation at Carbone is confirmed", .confirmed, "Carbone"),
            // Names that look like the words around them.
            ("Your reservation at Tavern on the Green is confirmed", .confirmed, "Tavern on the Green"),
            ("Reminder: your reservation at Sunday in Brooklyn on Sun, Jan 17", .reminder, "Sunday in Brooklyn"),
            ("Reminder: your reservation at St. Anselm", .reminder, "St. Anselm"),
            ("Your reservation at The Bar at Baccarat has been updated", .changed, "The Bar at Baccarat"),
            ("Your reservation at 4 Charles Prime Rib is confirmed", .confirmed, "4 Charles Prime Rib"),
        ]
        for (subject, kind, venue) in shapes {
            let parsed = read(subject: subject)
            XCTAssertEqual(parsed?.kind, kind, subject)
            XCTAssertEqual(parsed?.venue?.name, venue, subject)
            XCTAssertEqual(parsed?.provider, .resy, subject)
            XCTAssertEqual(parsed?.missing, [.day, .time, .partySize], "\(subject): a subject alone says nothing of when")
        }
    }

    func testASubjectThatIsNotAboutATableReadsNothing() {
        XCTAssertNil(read(subject: "New on Resy this week", body: "Ten new openings."))
        XCTAssertNil(read(subject: "Your receipt", body: "Thanks for dining."))
        XCTAssertNil(read(subject: "Welcome to Resy"))
    }

    // MARK: The body

    func testTheSeatingIsALabelOrALineOfItsOwn() {
        let head = "Subject: Your reservation at Carbone is confirmed\nFrom: \(sender)\n\nCarbone\nThu, Jan 14\n8:00 PM\nParty of 4\n"
        XCTAssertEqual(read(head + "Patio")?.confirmation.experience, "Patio")
        XCTAssertEqual(read(head + "chef's counter")?.confirmation.experience, "Chef's Counter", "as the table writes it")
        XCTAssertEqual(read(head + "Seating: Garden Room")?.confirmation.experience, "Garden Room")
        XCTAssertNil(read(head + "See you at the bar.")?.confirmation.experience, "a sentence with a seating in it isn't the seating")
        XCTAssertNil(read(head)?.confirmation.experience)
    }

    /// A change says what the table is now. What it was is never read as the time.
    func testAChangeReadsTheNewTime() {
        let lines = read("""
        Subject: Your reservation at Carbone has been updated
        From: \(sender)

        Was: Thu, Jan 14 at 8:00 PM, party of 4

        Carbone
        Fri, Jan 15
        8:30 PM
        Party of 6
        """)
        XCTAssertEqual(ReservationFixture.text(day: lines?.day), "2027-01-15")
        XCTAssertEqual(ReservationFixture.text(time: lines?.time), "20:30")
        XCTAssertEqual(lines?.partySize, 6)

        let sentence = read("""
        Subject: Your reservation at Carbone has been updated
        From: \(sender)

        Your table has moved from Thu, Jan 14 at 8:00 PM to Thu, Jan 14 at 9:45 PM.
        Party of 4
        """)
        XCTAssertEqual(sentence?.kind, .changed)
        XCTAssertEqual(ReservationFixture.text(day: sentence?.day), "2027-01-14")
        XCTAssertEqual(ReservationFixture.text(time: sentence?.time), "21:45")
    }

    /// What can't be read is left out, never guessed: the review page asks for it.
    func testWhatCannotBeReadIsMissing() {
        let parsed = read("""
        Subject: Your reservation at Carbone is confirmed
        From: \(sender)

        Carbone
        Thursday at 7:30
        Your party
        """)
        XCTAssertEqual(parsed?.venue?.name, "Carbone")
        XCTAssertEqual(parsed?.missing, [.day, .time, .partySize], "a bare 7:30 and a weekday with no date are not read")
        XCTAssertEqual(parsed?.confidence, .likely)
    }

    /// With no subject to say so, the body's own words decide what kind of mail it is. A policy line
    /// ("if your reservation is cancelled late") is not a cancellation, and its numbers are not the table's.
    func testPolicyWordsAreNotTheTable() {
        let parsed = read("""
        From: \(sender)

        Your reservation at Carbone is confirmed.

        Thu, Jan 14
        8:00 PM
        Party of 4

        Cancel your reservation at least 24 hours ahead. If your reservation is cancelled late, a fee of $50 per person applies.
        Tables are held for 15 minutes. Doors close at 11:30 PM.
        """)
        XCTAssertEqual(parsed?.kind, .confirmed)
        XCTAssertEqual(parsed?.venue?.name, "Carbone", "not \"least 24 hours ahead\"")
        XCTAssertEqual(parsed?.partySize, 4)
        XCTAssertEqual(ReservationFixture.text(time: parsed?.time), "20:00")
        XCTAssertEqual(parsed?.confidence, .exact)

        // The same mail once it has been cancelled says so, and reads as one.
        let cancelled = read("From: \(sender)\n\nYour reservation at Carbone has been canceled.\n\nThu, Jan 14\n8:00 PM\nParty of 4")
        XCTAssertEqual(cancelled?.kind, .cancelled)
        XCTAssertEqual(cancelled?.venue?.name, "Carbone")
    }

    /// A label is one at the head of a line. The same word in the middle of a sentence is not.
    func testALabelIsOnlyALabelAtTheHeadOfALine() {
        let parsed = read("""
        From: \(sender)

        Your reservation is confirmed.

        Booking date: Jan 2, 2027
        Carbone
        Thu, Jan 14
        8:00 PM
        Party of 4

        Questions? Call the restaurant: (212) 254-3000
        We sent this to your email address: sam@example.com
        Outdoor seating: weather permitting, ask when you arrive.
        Your name: as it is on your Resy account.
        """)
        XCTAssertEqual(parsed?.venue?.name, "Carbone", "not a phone number")
        XCTAssertEqual(ReservationFixture.text(day: parsed?.day), "2027-01-14", "not the day it was booked")
        XCTAssertEqual(ReservationFixture.text(time: parsed?.time), "20:00")
        XCTAssertNil(parsed?.venue?.address, "not an email address")
        XCTAssertNil(parsed?.confirmation.experience)
        XCTAssertNil(parsed?.confirmation.nameOnBooking)
        XCTAssertEqual(parsed?.confidence, .likely, "the venue is only a heading here")

        // At the head of a line, each is read, with a bullet or not.
        let labelled = read("""
        From: \(sender)

        Your reservation is confirmed.

        Restaurant: Carbone
        \u{2022} Date: Thu, Jan 14
        \u{2022} Time: 8:00 PM
        Party of 4
        Address: 181 Thompson St, New York, NY 10012
        Seating: Patio
        Name: Sam Rivera
        Special request:
        A booth, if there is one.
        """)
        XCTAssertEqual(labelled?.venue, ReservationVenue(name: "Carbone", address: "181 Thompson St, New York, NY 10012"))
        XCTAssertEqual(ReservationFixture.text(day: labelled?.day), "2027-01-14")
        XCTAssertEqual(ReservationFixture.text(time: labelled?.time), "20:00")
        XCTAssertEqual(labelled?.confirmation.experience, "Patio")
        XCTAssertEqual(labelled?.confirmation.nameOnBooking, "Sam Rivera")
        XCTAssertEqual(labelled?.notes, "A booth, if there is one.", "the value on the line under its label")
        XCTAssertEqual(labelled?.confidence, .exact)
    }

    /// A venue named in a sentence: the period in "St. Anselm" and "Le B." is not the sentence's end.
    func testTheVenueInASentence() {
        let names = ["Carbone", "St. Anselm", "Le B.", "The Bar at Baccarat", "Tavern on the Green", "4 Charles Prime Rib", "Rolo\u{2019}s"]
        for name in names {
            for sentence in ["Your reservation at \(name) is confirmed.", "You're all set. Your table at \(name) is booked for Thursday.",
                             "Thanks for booking. We'll see you at \(name) on Thu, Jan 14.", "See you soon at \(name)!",
                             "Your reservation at \(name) for 4 is confirmed."] {
                let parsed = read("From: \(sender)\n\n\(sentence)\n\nThu, Jan 14\n8:00 PM\nParty of 4")
                XCTAssertEqual(parsed?.venue?.name, name, sentence)
            }
        }
        // A policy's "at" is not a venue, and neither is the restaurant speaking of itself.
        for sentence in ["Please cancel your reservation at least 24 hours ahead.", "Your table at 8:00 PM is confirmed.",
                         "Thank you for booking with us. Your reservation is confirmed.", "Your reservation at our restaurant is confirmed."] {
            let parsed = read("From: \(sender)\n\nYour reservation is confirmed.\n\(sentence)\n\nThu, Jan 14\n8:00 PM\nParty of 4")
            XCTAssertNil(parsed?.venue, sentence)
            XCTAssertEqual(parsed?.missing, [.venue], sentence)
        }
    }

    /// A pasted block with no sentence that says so still reads, when it looks like a booking. A
    /// paragraph with a date in it does not.
    func testABlockReadsAndAParagraphDoesNot() {
        let block = read("Carbone\nThu, Jan 14\n8:00 PM\nParty of 4\nhttps://resy.com/account/reservations-and-notify?ref=1")
        XCTAssertEqual(block?.venue?.name, "Carbone")
        XCTAssertEqual(block?.kind, .confirmed)
        XCTAssertEqual(block?.confidence, .likely)
        XCTAssertNil(read("Got us a Resy. Carbone is the plan for Thursday, January 14, dinner is at 8:00 PM and it is a table for 4 so bring nobody."))
        XCTAssertNil(read("Resy\nThu, Jan 14\n8:00 PM"), "no party size beside it")
        XCTAssertNil(read("Resy\nThu, Jan 14\nParty of 4\nDining Room\nSee the menu\nBring a coat\nOpen until 11:00 PM"),
                     "the time is nowhere near the day")
    }

    // MARK: Links

    func testLinkShapes() throws {
        let booking = try XCTUnwrap(link("https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4"))
        XCTAssertEqual(booking.provider, .resy)
        XCTAssertEqual(booking.venue, ReservationVenue(name: "Carbone", providerSlug: "carbone"))
        XCTAssertEqual(booking.day, DateComponents(year: 2027, month: 1, day: 14))
        XCTAssertNil(booking.time)
        XCTAssertEqual(booking.partySize, 4)
        XCTAssertEqual(booking.confidence, .guess)
        XCTAssertEqual(booking.confirmation, .none)
        XCTAssertEqual(booking.missing, [.time])

        let venues = try XCTUnwrap(link("https://resy.com/cities/new-york-ny/venues/via-carota?date=2027-02-03&seats=2&time=19:45"))
        XCTAssertEqual(venues.venue?.name, "Via Carota")
        XCTAssertEqual(venues.venue?.providerSlug, "via-carota")
        XCTAssertEqual(venues.time, DateComponents(hour: 19, minute: 45))
        XCTAssertEqual(venues.missing, [])

        XCTAssertEqual(try link("https://www.resy.com/cities/ny/4-charles-prime-rib")?.venue?.name, "4 Charles Prime Rib")
        XCTAssertEqual(try link("http://resy.com/cities/ny/Carbone")?.venue?.providerSlug, "carbone")
        XCTAssertEqual(try link("https://resy.com/cities/ny/the-bar-at-baccarat")?.venue?.name, "The Bar at Baccarat")
        XCTAssertEqual(try link("https://resy.com/cities/ny/carbone")?.missing, [.day, .time, .partySize])
    }

    func testALinkWithNoVenueIsNothing() throws {
        for text in ["https://resy.com/", "https://resy.com/cities/ny", "https://resy.com/cities/ny/venues",
                     "https://resy.com/account/reservations-and-notify?ref=7H2K9Q", "https://resy.com/cities/ny/12345",
                     "https://resy.com.evil.example/cities/ny/carbone", "https://notresy.com/cities/ny/carbone",
                     "https://www.opentable.com/r/carbone", "ftp://resy.com/cities/ny/carbone", "mailto:help@resy.com",
                     "https://image.e.resy.com/cities/ny/logo.png"] {
            XCTAssertNil(try link(text), text)
        }
    }

    func testALinksQueryIsReadStrictly() throws {
        func query(_ q: String) throws -> ParsedReservation? { try link("https://resy.com/cities/ny/carbone?" + q) }
        XCTAssertNil(try query("date=2027-02-30")?.day, "a day that doesn't exist")
        XCTAssertNil(try query("date=1999-01-14")?.day)
        XCTAssertNil(try query("date=14-01-2027")?.day)
        XCTAssertNil(try query("date=tomorrow")?.day)
        XCTAssertEqual(try query("DATE=2027-01-14")?.day, DateComponents(year: 2027, month: 1, day: 14))
        for seats in ["0", "51", "9999", "four", "-2", ""] {
            XCTAssertNil(try query("seats=" + seats)?.partySize, seats)
        }
        XCTAssertEqual(try query("seats=50")?.partySize, 50)
        XCTAssertNil(try query("time=25:00")?.time)
        XCTAssertNil(try query("time=8pm")?.time)
        XCTAssertEqual(try query("time=08:05")?.time, DateComponents(hour: 8, minute: 5))
        XCTAssertEqual(try query("date=2027-01-14&date=2027-01-20")?.day, DateComponents(year: 2027, month: 1, day: 14), "the first")
    }

    // MARK: Whose it is

    func testRecognizes() throws {
        func match(subject: String? = nil, sender: String? = nil, body: String = "", urls: [String] = []) -> ReservationMatch {
            connector.recognizes(ReservationSource(subject: subject, sender: sender, body: body,
                                                   urls: urls.compactMap { URL(string: $0) }, receivedAt: received))
        }
        XCTAssertEqual(match(sender: "Resy <no-reply@resy.com>"), .yes)
        XCTAssertEqual(match(sender: "hello@mail.resy.com"), .yes)
        XCTAssertEqual(match(sender: "Resy <no-reply@resy.com.evil.example>", body: "hello"), .maybe, "only the name: the domain isn't Resy's")
        XCTAssertEqual(match(sender: "Sam <sam@example.com>", body: "dinner"), .no)
        // A link that manages a booking is theirs for sure. Any other link to the site may be.
        XCTAssertEqual(match(body: "Dinner!", urls: ["https://resy.com/account/reservations-and-notify?ref=1"]), .yes)
        XCTAssertEqual(match(body: "Dinner!", urls: ["https://resy.com/cities/ny/carbone"]), .maybe)
        XCTAssertEqual(match(body: "Dinner!", urls: ["http://resy.com/account/reservations-and-notify?ref=1"]), .maybe, "not https")
        // Nothing but the link was shared.
        XCTAssertEqual(match(urls: ["https://resy.com/cities/ny/carbone"]), .yes)
        XCTAssertEqual(connector.recognizes(ReservationSource(text: "https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4\n",
                                                              receivedAt: received)), .yes)
        // The site's name in the words.
        XCTAssertEqual(match(body: "Got us a Resy for Thursday"), .maybe)
        XCTAssertEqual(match(subject: "booked on RESY"), .maybe)
        XCTAssertEqual(match(body: "presynaptic, Resyn and resymbolize"), .no)
        XCTAssertEqual(match(body: "Carbone, Thu, Jan 14, 8:00 PM, party of 4", urls: ["https://maps.apple.com/?q=Carbone"]), .no)
        XCTAssertEqual(match(), .no)
    }

    /// A connector never reads another site's mail, however much it looks like a confirmation.
    func testItNeverReadsAnotherSitesMail() throws {
        for folder in ["opentable", "sevenrooms", "tock"] {
            for fixture in try ReservationFixture.load(folder) where fixture.mentions.isEmpty {
                XCTAssertEqual(connector.recognizes(fixture.source), .no, fixture.path)
                XCTAssertNil(connector.parse(fixture.source, calendar: ny), fixture.path)
            }
        }
    }
}
