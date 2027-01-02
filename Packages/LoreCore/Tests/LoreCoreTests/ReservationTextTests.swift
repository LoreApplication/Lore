import XCTest
@testable import LoreCore

/// The helpers every site's parser shares (docs/universe/reservations.md, section 8): a day, a time, a
/// party size and a labelled value out of mail text, and pasted mail made plain. Pure: only characters.
final class ReservationTextTests: XCTestCase {
    private let ny = ReservationSeed.calendar
    /// Saturday, January 2, 2027, 3:04 PM in New York: when the fixtures' mail arrives.
    private var received: Date { ReservationSeed.at(2, 15, 4) }

    private func day(_ text: String, received: Date? = nil) -> String? {
        guard let d = ReservationText.day(in: text, reference: received ?? self.received, calendar: ny),
              let y = d.year, let m = d.month, let dd = d.day else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, dd)
    }

    private func time(_ text: String, twentyFourHour: Bool = false) -> String? {
        guard let t = ReservationText.time(in: text, twentyFourHour: twentyFourHour), let h = t.hour, let m = t.minute else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        ny.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }

    // MARK: The day

    func testEveryWrittenFormOfADay() {
        XCTAssertEqual(day("Thursday, January 14, 2027"), "2027-01-14")
        XCTAssertEqual(day("Thu, Jan 14"), "2027-01-14")
        XCTAssertEqual(day("Jan 14, 2027"), "2027-01-14")
        XCTAssertEqual(day("1/14/27"), "2027-01-14")
        XCTAssertEqual(day("01/14/2027"), "2027-01-14")
        XCTAssertEqual(day("2027-01-14"), "2027-01-14")
        XCTAssertEqual(day("14 January 2027"), "2027-01-14")
        // And the ways a site bends them.
        XCTAssertEqual(day("THURSDAY, JANUARY 14, 2027"), "2027-01-14")
        XCTAssertEqual(day("Thurs. Jan. 14"), "2027-01-14")
        XCTAssertEqual(day("January 14th"), "2027-01-14")
        XCTAssertEqual(day("Thu 14 Jan"), "2027-01-14")
        XCTAssertEqual(day("the 14th of January, 2027"), "2027-01-14")
        XCTAssertEqual(day("Sept 3, 2027"), "2027-09-03")
        XCTAssertEqual(day("dateTime=2027-01-15T19:30"), "2027-01-15")
    }

    func testADayIsFoundInsideASentence() {
        XCTAssertEqual(day("Table for 2 on Friday, January 15, 2027 at 7:30 PM"), "2027-01-15")
        XCTAssertEqual(day("Sat, Jan 23, 2027 at 6:00 PM"), "2027-01-23")
        XCTAssertEqual(day("Date: Saturday, January 16, 2027\nTime: 9:15 PM\nParty Size: 6"), "2027-01-16")
        XCTAssertEqual(day("Carbone\nThu, Jan 14 \u{00B7} 8:00 PM\nParty of 4"), "2027-01-14")
        // The first day written is the one.
        XCTAssertEqual(day("Sat, Jan 16 at 9:15 PM. Cancel by Fri, Jan 15."), "2027-01-16")
    }

    /// With no year it is the next such day on or after the day the mail came.
    func testAYearIsWorkedOutAcrossANewYear() {
        let december = date(2026, 12, 28)
        XCTAssertEqual(day("Thu, Jan 14", received: december), "2027-01-14", "a December mail for a January table")
        XCTAssertEqual(day("Dec 31", received: december), "2026-12-31")
        XCTAssertEqual(day("Dec 28", received: december), "2026-12-28", "tonight is still this year")
        XCTAssertEqual(day("Dec 20", received: december), "2027-12-20", "a day already gone is next year's")
        XCTAssertEqual(day("Jan 2", received: received), "2027-01-02", "the day it came, whatever the hour")
        XCTAssertEqual(day("Jan 1", received: received), "2028-01-01")
        // February 29 waits for a leap year.
        XCTAssertEqual(day("Feb 29", received: received), "2028-02-29")
        // A written year is believed, even one gone by.
        XCTAssertEqual(day("Jan 14, 2026", received: received), "2026-01-14")
        XCTAssertEqual(day("1/14/26", received: received), "2026-01-14")
    }

    /// A named weekday has to agree, or the day isn't read.
    func testAWeekdayThatDisagreesIsNotRead() {
        XCTAssertNil(day("Friday, January 14, 2027"), "January 14, 2027 is a Thursday")
        XCTAssertNil(day("Fri, Jan 14"))
        XCTAssertNil(day("Mon 14 Jan 2027"))
        XCTAssertEqual(day("Thursday, January 14, 2027"), "2027-01-14")
        // The next day that does agree is read instead.
        XCTAssertEqual(day("Fri, Jan 14 was wrong. Sat, Jan 16 is right."), "2027-01-16")
        // With no year, the weekday is checked against the year that was worked out.
        XCTAssertEqual(day("Thu, Dec 31", received: date(2026, 12, 28)), "2026-12-31")
        XCTAssertNil(day("Fri, Dec 31", received: date(2026, 12, 28)))
    }

    func testWhatIsNotADay() {
        XCTAssertNil(day("Party of 4 at 8:00 PM"))
        XCTAssertNil(day("February 30, 2027"))
        XCTAssertNil(day("13/40/27"))
        XCTAssertNil(day("2027-13-01"))
        XCTAssertNil(day("2027-02-31"))
        XCTAssertNil(day("1/2 off bottles"), "a slashed day needs its year")
        XCTAssertNil(day("Jan 8:00 PM"), "a time after a month is not a day")
        XCTAssertNil(day("March on in, we may 40 be late"))
        XCTAssertNil(day(""))
    }

    func testADayBesideANumberThatIsNotItsYear() {
        XCTAssertEqual(day("Party of 4 Jan 14"), "2027-01-14", "not the 4th of January")
        XCTAssertEqual(day("14 Jan 8:00 PM"), "2027-01-14")
        XCTAssertEqual(day("Jan 14 8:00 PM"), "2027-01-14")
        XCTAssertEqual(day("Jan 14, 1200 Broadway"), "2027-01-14", "a street number isn't a year")
        XCTAssertEqual(day("Confirmation 20270114. Jan 14, 2027"), "2027-01-14")
    }

    /// Always the Gregorian calendar, as a confirmation is, whatever the phone's own calendar.
    func testAPhoneOnAnotherCalendarReadsTheSameDay() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = ny.timeZone
        let parts = ReservationText.day(in: "Thu, Jan 14", reference: received, calendar: buddhist)
        XCTAssertEqual(parts, DateComponents(year: 2027, month: 1, day: 14))
    }

    // MARK: The time

    func testEveryWrittenFormOfATime() {
        XCTAssertEqual(time("8:00 PM"), "20:00")
        XCTAssertEqual(time("8 PM"), "20:00")
        XCTAssertEqual(time("8:00pm"), "20:00")
        XCTAssertEqual(time("20:00"), "20:00")
        XCTAssertEqual(time("8.00 pm"), "20:00")
        // And the ways a site bends them.
        XCTAssertEqual(time("7:30 p.m."), "19:30")
        XCTAssertEqual(time("9:15 PM"), "21:15")
        XCTAssertEqual(time("11 AM"), "11:00")
        XCTAssertEqual(time("12:00 AM"), "00:00")
        XCTAssertEqual(time("12:30 PM"), "12:30")
        XCTAssertEqual(time("8:00\u{202F}PM"), "20:00", "iOS writes a narrow space before PM")
        XCTAssertEqual(time("at noon"), "12:00")
        XCTAssertEqual(time("dateTime=2027-01-15T19:30"), "19:30")
        XCTAssertEqual(time("19:30:00"), "19:30")
    }

    func testATimeIsFoundInsideASentence() {
        XCTAssertEqual(time("Table for 2 on Friday, January 15, 2027 at 7:30 PM"), "19:30")
        XCTAssertEqual(time("Sat, Jan 23, 2027 at 6:00 PM"), "18:00")
        XCTAssertEqual(time("Time: 9:15 PM"), "21:15")
        XCTAssertEqual(time("Doors at 6:00 PM, dinner at 8:00 PM"), "18:00", "the first time written")
    }

    /// A time with no AM or PM is read only when it can't be mistaken. A parser never guesses.
    func testABareTimeIsNotGuessed() {
        XCTAssertNil(time("7:30"), "morning or evening: the review page asks")
        XCTAssertNil(time("10:30"))
        XCTAssertEqual(time("09:30"), "09:30")
        XCTAssertEqual(time("00:15"), "00:15")
        XCTAssertEqual(time("13:00"), "13:00")
        // A link's query is always 24-hour.
        XCTAssertEqual(time("10:30", twentyFourHour: true), "10:30")
        XCTAssertEqual(time("7:30", twentyFourHour: true), "07:30")
        XCTAssertEqual(time("18:00", twentyFourHour: true), "18:00")
    }

    func testWhatIsNotATime() {
        XCTAssertNil(time("Party of 4"))
        XCTAssertNil(time("25:00"))
        XCTAssertNil(time("8:75 PM"))
        XCTAssertNil(time("13 PM"))
        XCTAssertNil(time("0 PM"))
        XCTAssertNil(time("2027 PM"))
        XCTAssertNil(time("Confirmation 12:345"))
        XCTAssertNil(time("I am here"))
        XCTAssertNil(time(""))
    }

    // MARK: The party

    func testEveryWrittenFormOfAPartySize() {
        XCTAssertEqual(ReservationText.partySize(in: "Party of 4"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "Table for 4"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "4 guests"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "4 people"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "for 4"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "Guests: 4"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "Party Size: 4"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "2 adults"), 2)
        // And the ways a site bends them.
        XCTAssertEqual(ReservationText.partySize(in: "PARTY OF 4"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "4 Guests"), 4)
        XCTAssertEqual(ReservationText.partySize(in: "1 guest"), 1)
        XCTAssertEqual(ReservationText.partySize(in: "Party of two"), 2)
        XCTAssertEqual(ReservationText.partySize(in: "Table for one"), 1)
        XCTAssertEqual(ReservationText.partySize(in: "a table for six"), 6)
        XCTAssertEqual(ReservationText.partySize(in: "14 guests"), 14)
        XCTAssertEqual(ReservationText.partySize(in: "Party of 50"), 50)
    }

    func testAPartySizeIsFoundInsideASentence() {
        XCTAssertEqual(ReservationText.partySize(in: "Table for 2 on Friday, January 15, 2027 at 7:30 PM"), 2)
        XCTAssertEqual(ReservationText.partySize(in: "Your reservation for 2 at 7:30 PM"), 2)
        XCTAssertEqual(ReservationText.partySize(in: "Date: Saturday, January 16, 2027\nTime: 9:15 PM\nParty Size: 6"), 6)
        XCTAssertEqual(ReservationText.partySize(in: "Carbone\nThu, Jan 14 \u{00B7} 8:00 PM\nParty of 4\nDining Room"), 4)
        // A label is believed before a loose "for 2".
        XCTAssertEqual(ReservationText.partySize(in: "Thanks for 2 great visits. Party Size: 6"), 6)
        XCTAssertEqual(ReservationText.partySize(in: "Good for 2 drinks on us. Party of 5"), 5)
    }

    func testWhatIsNotAPartySize() {
        XCTAssertNil(ReservationText.partySize(in: "Reserved for 8:00 PM"))
        XCTAssertNil(ReservationText.partySize(in: "Reserved for 8 PM"))
        XCTAssertNil(ReservationText.partySize(in: "Held for 15 minutes"))
        XCTAssertNil(ReservationText.partySize(in: "Yours for 2 hours"))
        XCTAssertNil(ReservationText.partySize(in: "Your reservation for 14 January 2027"))
        XCTAssertNil(ReservationText.partySize(in: "Your reservation for 1/14/27"))
        XCTAssertNil(ReservationText.partySize(in: "Party of 0"))
        XCTAssertNil(ReservationText.partySize(in: "Party of 99"), "past the largest party Lore keeps")
        XCTAssertNil(ReservationText.partySize(in: "Party of 9999"))
        XCTAssertNil(ReservationText.partySize(in: "Confirmation #: 2110045873"))
        XCTAssertNil(ReservationText.partySize(in: ""))
    }

    // MARK: Labelled values

    func testTheValueAfterALabel() {
        XCTAssertEqual(ReservationText.labelled(["Confirmation #"], in: "Confirmation #: 2110045873"), "2110045873")
        XCTAssertEqual(ReservationText.labelled(["Confirmation Number"], in: "Confirmation Number: SR-48213"), "SR-48213")
        XCTAssertEqual(ReservationText.labelled(["Reservation ID"], in: "Reservation ID: ABCD1234"), "ABCD1234")
        XCTAssertEqual(ReservationText.labelled(["Reservation Name"], in: "Party Size: 6\nReservation Name: Ben Wilson\nNotes: none"),
                       "Ben Wilson")
        // Any case, loose spaces, and a label in the middle of a line.
        XCTAssertEqual(ReservationText.labelled(["Confirmation #"], in: "CONFIRMATION #:   2110045873  "), "2110045873")
        XCTAssertEqual(ReservationText.labelled(["Confirmation #"], in: "Table for 2. Confirmation # 99887"), "99887")
        // A label with a line to itself, as a table cell has: the value is the next line with words.
        XCTAssertEqual(ReservationText.labelled(["Confirmation Number"], in: "Confirmation Number:\n\nSR-48213\nGuests: 6"), "SR-48213")
        // The first label that is there wins.
        XCTAssertEqual(ReservationText.labelled(["Seating", "Experience"], in: "Experience: Chef's Counter"), "Chef's Counter")
    }

    func testALabelNeedsItsColonAndItsOwnWord() {
        XCTAssertNil(ReservationText.labelled(["Confirmation"], in: "Your confirmation is on its way"))
        XCTAssertNil(ReservationText.labelled(["Guests"], in: "Our guests love the patio"))
        XCTAssertNil(ReservationText.labelled(["Name"], in: "Surname: Wilson"), "not the end of another word")
        XCTAssertNil(ReservationText.labelled(["Confirmation Number"], in: "Confirmation Number:"))
        XCTAssertNil(ReservationText.labelled([], in: "Confirmation #: 1"))
        XCTAssertEqual(ReservationText.labelled(["Notes"], in: "Notes: " + String(repeating: "n", count: 500))?.count,
                       ReservationRules.maxDetail)
    }

    func testTheConfirmationNumber() {
        XCTAssertEqual(ReservationText.confirmationNumber(in: "Confirmation #: 2110045873"), "2110045873")
        XCTAssertEqual(ReservationText.confirmationNumber(in: "Confirmation Number: SR-48213 (keep this)"), "SR-48213")
        XCTAssertEqual(ReservationText.confirmationNumber(in: "Reservation ID: ABCD1234"), "ABCD1234")
        XCTAssertEqual(ReservationText.confirmationNumber(in: "Confirmation: TK-318842"), "TK-318842")
        XCTAssertEqual(ReservationText.confirmationNumber(in: "Confirmation Code: QWERTY"), "QWERTY")
        // Words after a label are not a number.
        XCTAssertNil(ReservationText.confirmationNumber(in: "Confirmation: see below"))
        XCTAssertNil(ReservationText.confirmationNumber(in: "Confirmation: your table is held"))
        XCTAssertNil(ReservationText.confirmationNumber(in: "Your confirmation is on its way"))
        XCTAssertNil(ReservationText.confirmationNumber(in: "Party of 4"))
    }

    // MARK: Slugs

    func testASlugBecomesAName() {
        XCTAssertEqual(ReservationText.deslug("bar-pisellino"), "Bar Pisellino")
        XCTAssertEqual(ReservationText.deslug("carbone"), "Carbone")
        XCTAssertEqual(ReservationText.deslug("the-bar-at-baccarat"), "The Bar at Baccarat")
        XCTAssertEqual(ReservationText.deslug("gramercy-tavern"), "Gramercy Tavern")
        XCTAssertEqual(ReservationText.deslug("joe_and_pats"), "Joe and Pats")
        XCTAssertEqual(ReservationText.deslug("l%27artusi"), "L'artusi")
        XCTAssertEqual(ReservationText.deslug("4-charles-prime-rib"), "4 Charles Prime Rib")
        XCTAssertEqual(ReservationText.deslug(""), "")
        XCTAssertEqual(ReservationText.deslug(String(repeating: "a-", count: 500)).count, ReservationRules.maxVenueName)
    }

    // MARK: Plain text

    private func lines(_ text: String) -> [String] { text.components(separatedBy: "\n").filter { !$0.isEmpty } }

    func testHTMLComesOff() {
        let html = """
        <html><head><title>Resy</title><style>p { color: #333; } .x > b { margin: 0 }</style></head>
        <body><!-- preheader -->
        <table><tr><td><h1>Carbone</h1></td></tr>
        <tr><td><p>Thu, Jan&nbsp;14 &middot; 8:00&nbsp;PM</p><p>Party of 4 &amp;
        a high chair</p></td></tr></table>
        <a href="https://resy.com/manage?a=1&amp;b=2" style="color:red">Manage reservation</a><br/>
        <img src="https://track.example/o.gif" width="1"><script>var a = "<p>no</p>";</script>
        </body></html>
        """
        XCTAssertEqual(lines(ReservationText.plain(html)),
                       ["Carbone", "Thu, Jan 14 \u{00B7} 8:00 PM", "Party of 4 & a high chair", "Manage reservation"])
    }

    func testEntitiesAreReadOnce() {
        XCTAssertEqual(ReservationText.plain("Joe &amp; Pat&#39;s"), "Joe & Pat's")
        XCTAssertEqual(ReservationText.plain("L&#x2019;Artusi"), "L\u{2019}Artusi")
        XCTAssertEqual(ReservationText.plain("Caf&eacute; Altro Para&iacute;so"), "Caf\u{00E9} Altro Para\u{00ED}so")
        XCTAssertEqual(ReservationText.plain("&amp;lt;b&amp;gt;"), "&lt;b&gt;", "decoded once, not twice")
        XCTAssertEqual(ReservationText.plain("AT&T; and &bogus; stay"), "AT&T; and &bogus; stay")
        XCTAssertEqual(ReservationText.plain("8:00&nbsp;PM &ndash; 10:00&nbsp;PM"), "8:00 PM \u{2013} 10:00 PM")
    }

    func testAnAddressInAngleBracketsIsNotATag() {
        XCTAssertEqual(ReservationText.plain("From: Resy <no-reply@resy.com>"), "From: Resy <no-reply@resy.com>")
        XCTAssertEqual(ReservationText.plain("Party < 6 or > 2"), "Party < 6 or > 2")
        XCTAssertEqual(ReservationText.plain("Manage <https://resy.com/manage?x=1>"), "Manage <https://resy.com/manage?x=1>")
        // A stray tag in otherwise plain text comes off, and the line breaks stay.
        XCTAssertEqual(ReservationText.plain("<b>Carbone</b>\nParty of 4"), "Carbone\nParty of 4")
    }

    func testInvisibleCharactersComeOff() {
        XCTAssertEqual(ReservationText.plain("Car\u{200B}bone\u{FEFF}"), "Carbone")
        XCTAssertEqual(ReservationText.plain("8:00\u{202F}PM\u{00A0}sharp"), "8:00 PM sharp")
        XCTAssertEqual(ReservationText.plain("\u{034F}\u{200C}\u{00AD}Party of 4\u{200D}"), "Party of 4")
    }

    func testAppleMailsForwardingComesOff() {
        let mail = """
        see you there

        Begin forwarded message:

        From: Resy <no-reply@resy.com>
        Subject: Fwd: Your reservation at Carbone is confirmed
        Date: January 2, 2027 at 3:04:00 PM EST
        To: ben@example.com

        Carbone
        Thu, Jan 14
        """
        let plain = ReservationText.plain(mail)
        XCTAssertFalse(plain.lowercased().contains("begin forwarded message"))
        XCTAssertTrue(plain.contains("Subject: Your reservation at Carbone is confirmed"), plain)
        XCTAssertFalse(plain.contains("Fwd:"))
        XCTAssertTrue(plain.hasPrefix("see you there\n\nFrom: Resy <no-reply@resy.com>"), plain)
    }

    func testGmailsForwardingAndQuoteMarksComeOff() {
        let mail = """
        ---------- Forwarded message ---------
        From: OpenTable <no-reply@opentable.com>
        Date: Sat, Jan 2, 2027 at 3:04 PM
        Subject: FW: Fw: Your reservation confirmation for Gramercy Tavern
        To: <ben@example.com>

        > Gramercy Tavern
        > > Table for 2 on Friday, January 15, 2027 at 7:30 PM
        >
        >Confirmation #: 2110045873

        On Sat, Jan 2, 2027 at 3:10 PM Ben <ben@example.com> wrote:
        > thanks
        """
        let plain = ReservationText.plain(mail)
        XCTAssertFalse(plain.contains("Forwarded message"))
        XCTAssertFalse(plain.contains(">  ") || plain.contains("\n>"), plain)
        XCTAssertTrue(plain.contains("Subject: Your reservation confirmation for Gramercy Tavern"), plain)
        XCTAssertTrue(plain.contains("\nGramercy Tavern\nTable for 2 on Friday, January 15, 2027 at 7:30 PM\n"), plain)
        XCTAssertTrue(plain.contains("Confirmation #: 2110045873"))
        XCTAssertFalse(plain.contains("wrote:"), "a reply's header carries a date that isn't the table's")
        XCTAssertTrue(plain.hasSuffix("thanks"))
    }

    func testASubjectsForwardPrefixesComeOff() {
        XCTAssertEqual(ReservationText.plain("Fwd: Your reservation at Dante is confirmed"), "Your reservation at Dante is confirmed")
        XCTAssertEqual(ReservationText.plain("FW: Fwd: fw: Reminder"), "Reminder")
        XCTAssertEqual(ReservationText.plain("Subject: Fwd: Reminder"), "Subject: Reminder")
        XCTAssertEqual(ReservationText.plain("Forward to a friend"), "Forward to a friend")
    }

    func testBlankLinesAndSpacesAreTidied() {
        XCTAssertEqual(ReservationText.plain("\n\n  Carbone  \r\n\r\n\r\n\r\nParty   of\t4\n\n\n"), "Carbone\n\nParty of 4")
        XCTAssertEqual(ReservationText.plain(""), "")
        XCTAssertEqual(ReservationText.plain("   \n \n"), "")
    }

    /// The whole way through: a pasted HTML mail, then each helper on what is left.
    func testAPastedMailReadsEndToEnd() {
        let html = "<div><b>Dante</b></div><div>Date: Saturday, January&nbsp;16, 2027</div><div>Time: 9:15&nbsp;PM</div>"
            + "<div>Party Size: 6</div><div>Confirmation Number: SR-48213</div>"
        let plain = ReservationText.plain(html)
        XCTAssertEqual(day(plain), "2027-01-16")
        XCTAssertEqual(time(plain), "21:15")
        XCTAssertEqual(ReservationText.partySize(in: plain), 6)
        XCTAssertEqual(ReservationText.confirmationNumber(in: plain), "SR-48213")
    }

    // MARK: Links

    func testTheLinksInText() {
        let text = """
        Manage: https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4.
        <a href="https://www.opentable.com/booking/view?a=1&amp;confnumber=2">Manage</a>
        (https://www.exploretock.com/atomix) and again https://www.exploretock.com/atomix, and http://example.com/x!
        mailto:ben@example.com ftp://files.example/x
        """
        XCTAssertEqual(ReservationText.links(in: text).map(\.absoluteString), [
            "https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4",
            "https://www.opentable.com/booking/view?a=1&confnumber=2",
            "https://www.exploretock.com/atomix",
            "http://example.com/x",
        ])
        XCTAssertEqual(ReservationText.links(in: "no links here"), [])
        // A mail of nothing but links is capped.
        let many = (0..<500).map { "https://example.com/\($0)" }.joined(separator: " ")
        XCTAssertEqual(ReservationText.links(in: many).count, ReservationText.maxLinks)
    }

    // MARK: The cut

    func testTheBodyIsCutToTwentyThousandCharacters() {
        XCTAssertEqual(ReservationText.maxBody, 20_000)
        XCTAssertEqual(ReservationText.cut(String(repeating: "a", count: 20_000)).count, 20_000)
        XCTAssertEqual(ReservationText.cut(String(repeating: "a", count: 20_001)).count, 20_000)
        XCTAssertEqual(ReservationText.cut("short"), "short")
        // Characters a person sees, so an emoji is never cut in half.
        let cut = ReservationText.cut(String(repeating: "\u{1F37D}\u{FE0F}", count: 25_000))
        XCTAssertEqual(cut.count, 20_000)
        XCTAssertEqual(cut.last, "\u{1F37D}\u{FE0F}")
    }
}
