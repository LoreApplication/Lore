import XCTest
@testable import LoreCore

/// What was shared or pasted (`ReservationSource`), and how the best reading is picked among the sites'
/// parsers (`ReservationConnectors`), with made-up connectors: the four real ones are Part 2.
final class ReservationSourceTests: XCTestCase {
    private let ny = ReservationSeed.calendar
    private var received: Date { ReservationSeed.at(2, 15, 4) }

    // MARK: The source

    func testSubjectAndFromAreSplitOffPastedMail() {
        let source = ReservationSource(text: """
        Subject: Your reservation at Carbone is confirmed
        From: Resy <no-reply@resy.com>

        Carbone
        Thu, Jan 14
        8:00 PM
        Party of 4
        """, receivedAt: received)
        XCTAssertEqual(source.subject, "Your reservation at Carbone is confirmed")
        XCTAssertEqual(source.sender, "Resy <no-reply@resy.com>")
        XCTAssertEqual(source.senderDomain, "resy.com")
        XCTAssertEqual(source.body, "Carbone\nThu, Jan 14\n8:00 PM\nParty of 4")
        XCTAssertEqual(source.receivedAt, received)
        XCTAssertEqual(source.urls, [])
        XCTAssertEqual(source.text, "Your reservation at Carbone is confirmed\nCarbone\nThu, Jan 14\n8:00 PM\nParty of 4")
    }

    func testABodyPastedAloneHasNoSubjectOrSender() {
        let source = ReservationSource(text: "Carbone\nThu, Jan 14\n8:00 PM\nParty of 4", receivedAt: received)
        XCTAssertNil(source.subject)
        XCTAssertNil(source.sender)
        XCTAssertNil(source.senderDomain)
        XCTAssertEqual(source.body, "Carbone\nThu, Jan 14\n8:00 PM\nParty of 4")
        XCTAssertEqual(source.text, source.body)
    }

    /// The day a forwarded mail was sent must never be read as the day of the table.
    func testAForwardedMailsOwnHeadersLeaveTheBody() {
        let source = ReservationSource(text: """
        see you there

        Begin forwarded message:

        From: Resy <no-reply@resy.com>
        Subject: Fwd: Your reservation at Carbone is confirmed
        Date: January 2, 2027 at 3:04:00 PM EST
        To: ben@example.com
        Reply-To: Resy <help@resy.com>

        Carbone
        Thu, Jan 14
        8:00 PM
        """, receivedAt: received)
        XCTAssertEqual(source.subject, "Your reservation at Carbone is confirmed")
        XCTAssertEqual(source.senderDomain, "resy.com")
        XCTAssertEqual(source.body, "see you there\n\nCarbone\nThu, Jan 14\n8:00 PM")
        XCTAssertEqual(ReservationText.day(in: source.body, reference: received, calendar: ny),
                       DateComponents(year: 2027, month: 1, day: 14))
        XCTAssertEqual(ReservationText.time(in: source.body), DateComponents(hour: 20, minute: 0))
    }

    func testGmailsHeaderOrderIsReadToo() {
        let source = ReservationSource(text: """
        ---------- Forwarded message ---------
        From: OpenTable <no-reply@opentable.com>
        Date: Sat, Jan 2, 2027 at 3:04 PM
        Subject: Your reservation confirmation for Gramercy Tavern
        To: <ben@example.com>

        > Table for 2 on Friday, January 15, 2027 at 7:30 PM
        """, receivedAt: received)
        XCTAssertEqual(source.subject, "Your reservation confirmation for Gramercy Tavern")
        XCTAssertEqual(source.senderDomain, "opentable.com")
        XCTAssertEqual(source.body, "Table for 2 on Friday, January 15, 2027 at 7:30 PM")
    }

    /// SevenRooms writes "Date:" as a label of its own. It is the table's day, and it stays.
    func testAConfirmationsOwnDateLabelStaysInTheBody() {
        let source = ReservationSource(text: """
        Subject: Reservation Confirmation for Dante
        From: Dante <reservations@sevenrooms.com>
        Date: Saturday, January 16, 2027
        Time: 9:15 PM
        Party Size: 6
        """, receivedAt: received)
        XCTAssertEqual(source.subject, "Reservation Confirmation for Dante")
        XCTAssertEqual(source.senderDomain, "sevenrooms.com")
        XCTAssertEqual(source.body, "Date: Saturday, January 16, 2027\nTime: 9:15 PM\nParty Size: 6")

        let bodyOnly = ReservationSource(text: "Dante\nDate: Saturday, January 16, 2027\nTime: 9:15 PM", receivedAt: received)
        XCTAssertNil(bodyOnly.subject)
        XCTAssertEqual(bodyOnly.body, "Dante\nDate: Saturday, January 16, 2027\nTime: 9:15 PM")
    }

    func testAMailsOwnWordsAreNotAHeader() {
        let text = "Carbone\nFrom: all of us at Carbone\nTo: a great night"
        let source = ReservationSource(text: text, receivedAt: received)
        XCTAssertNil(source.sender)
        XCTAssertEqual(source.body, text)
        // Far down a long mail, a "Subject:" line is part of what it says.
        let long = (0..<40).map { "line \($0)" }.joined(separator: "\n") + "\nSubject: to change"
        XCTAssertNil(ReservationSource(text: long, receivedAt: received).subject)
    }

    func testTheSendersDomain() {
        func domain(_ sender: String?) -> String? { ReservationSource(sender: sender, body: "", receivedAt: received).senderDomain }
        XCTAssertEqual(domain("Resy <no-reply@resy.com>"), "resy.com")
        XCTAssertEqual(domain("no-reply@Mail.OpenTable.com"), "mail.opentable.com")
        XCTAssertEqual(domain("\"Dante\" <reservations@sevenrooms.com>,"), "sevenrooms.com")
        XCTAssertNil(domain("Resy"))
        XCTAssertNil(domain("someone@localhost"))
        XCTAssertNil(domain(nil))
    }

    func testLinksInTheTextJoinTheLinksHandedOver() throws {
        let shared = try XCTUnwrap(URL(string: "https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4"))
        let source = ReservationSource(text: """
        <p>Carbone</p><a href="https://resy.com/manage?a=1&amp;b=2">Manage reservation</a>
        <a href="https://maps.apple.com/?q=Carbone">Directions</a> https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4
        """, urls: [shared], receivedAt: received)
        XCTAssertEqual(source.urls.map(\.absoluteString), [
            "https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4",
            "https://resy.com/manage?a=1&b=2",
            "https://maps.apple.com/?q=Carbone",
        ])
        XCTAssertEqual(source.linkHosts, ["resy.com", "resy.com", "maps.apple.com"])
        XCTAssertFalse(source.body.contains("href"))
        XCTAssertTrue(source.body.contains("Manage reservation"))
    }

    /// Input is cut to 20,000 characters, so the share extension stays well inside its memory limit.
    func testTheBodyIsCut() {
        let long = ReservationSource(text: String(repeating: "Party of 4. ", count: 10_000), receivedAt: received)
        XCTAssertEqual(long.body.count, 20_000)
        let parts = ReservationSource(subject: String(repeating: "s", count: 5_000), sender: "a@b.co\nsecond line",
                                      body: String(repeating: "b", count: 30_000), receivedAt: received)
        XCTAssertEqual(parts.body.count, 20_000)
        XCTAssertEqual(parts.subject?.count, ReservationText.maxHeader)
        XCTAssertEqual(parts.sender, "a@b.co")
        let links = (0..<100).compactMap { URL(string: "https://example.com/\($0)") }
        XCTAssertEqual(ReservationSource(body: "", urls: links + links, receivedAt: received).urls.count, ReservationText.maxLinks)
    }

    func testAMegabyteGarbageAndNothingAllComeBackQuickly() {
        let started = Date()
        let megabyte = String(repeating: "<div>&nbsp;Party of 4 on Thu, Jan 14 at 8:00 PM https://resy.com/x</div>\n", count: 15_000)
        XCTAssertGreaterThan(megabyte.utf8.count, 1_000_000)
        XCTAssertLessThanOrEqual(ReservationSource(text: megabyte, receivedAt: received).body.count, 20_000)
        let garbage = String((0..<200_000).map { _ in "<>&;#\u{0}\u{200B}\n>-: ".randomElement() ?? " " })
        XCTAssertLessThanOrEqual(ReservationSource(text: garbage, receivedAt: received).body.count, 20_000)
        let empty = ReservationSource(text: "", receivedAt: received)
        XCTAssertEqual(empty.body, "")
        XCTAssertNil(empty.subject)
        XCTAssertEqual(empty.urls, [])
        XCTAssertLessThan(Date().timeIntervalSince(started), 20, "reading a megabyte should take a moment, not minutes")
    }

    // MARK: Picking the best reading

    /// A made-up site's parser: it answers what it is told to.
    private struct StubConnector: ReservationConnector {
        var provider: ReservationProvider
        var match: ReservationMatch
        var parsed: ParsedReservation?
        var fromLink: ParsedReservation?

        func recognizes(_ source: ReservationSource) -> ReservationMatch { match }
        func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation? { parsed }
        func parse(link: URL) -> ParsedReservation? { link.host == "book.example" ? fromLink : nil }
    }

    private func whole(_ provider: ReservationProvider, confidence: ParsedReservation.Confidence = .likely) -> ParsedReservation {
        var parsed = ReservationSeed.parsedResy
        parsed.provider = provider
        parsed.confidence = confidence
        return parsed
    }

    private func partial(_ provider: ReservationProvider) -> ParsedReservation {
        ParsedReservation(provider: provider, venue: ReservationVenue(name: "Carbone"))
    }

    private var source: ReservationSource { ReservationSource(body: "Carbone, Thu, Jan 14, 8:00 PM, party of 4", receivedAt: received) }

    private func best(_ connectors: [StubConnector], in source: ReservationSource? = nil) -> ParsedReservation? {
        ReservationConnectors.parse(source ?? self.source, connectors: connectors, calendar: ny)
    }

    func testWithNoConnectorNothingIsRead() {
        XCTAssertNil(ReservationConnectors.parse(source, connectors: [], calendar: ny))
        XCTAssertFalse(ReservationConnectors.recognizes(source, connectors: []))
    }

    /// Whatever is registered, each site is there once, and Lore is not a site to import from.
    func testTheRegisteredConnectorsAreOnePerSite() {
        let providers = ReservationConnectors.all.map(\.provider)
        XCTAssertEqual(Set(providers).count, providers.count)
        XCTAssertFalse(providers.contains(.lore))
    }

    /// A mail that mentions two sites goes to the one whose sender or manage link it is.
    func testTheConnectorSurestItIsTheirsWins() {
        let ad = StubConnector(provider: .tock, match: .maybe, parsed: whole(.tock, confidence: .exact))
        let sender = StubConnector(provider: .openTable, match: .yes, parsed: partial(.openTable))
        XCTAssertEqual(best([ad, sender])?.provider, .openTable)
        XCTAssertEqual(best([sender, ad])?.provider, .openTable)
    }

    func testThenTheFullestParseThenTheSurestThenTheFirst() {
        let thin = StubConnector(provider: .resy, match: .yes, parsed: partial(.resy))
        let full = StubConnector(provider: .tock, match: .yes, parsed: whole(.tock))
        XCTAssertEqual(best([thin, full])?.provider, .tock)
        XCTAssertEqual(best([full, thin])?.provider, .tock)

        let exact = StubConnector(provider: .sevenRooms, match: .yes, parsed: whole(.sevenRooms, confidence: .exact))
        XCTAssertEqual(best([full, exact])?.provider, .sevenRooms)
        XCTAssertEqual(best([exact, full])?.provider, .sevenRooms)

        let twin = StubConnector(provider: .openTable, match: .yes, parsed: whole(.openTable))
        XCTAssertEqual(best([full, twin])?.provider, .tock, "a tie keeps the earlier connector")
        XCTAssertEqual(best([twin, full])?.provider, .openTable)
    }

    func testAConnectorThatSaysNoIsNeverBelieved() {
        let no = StubConnector(provider: .resy, match: .no, parsed: whole(.resy, confidence: .exact),
                               fromLink: whole(.resy, confidence: .exact))
        XCTAssertNil(best([no]))
        XCTAssertFalse(ReservationConnectors.recognizes(source, connectors: [no]))
        let maybe = StubConnector(provider: .tock, match: .maybe, parsed: partial(.tock))
        XCTAssertEqual(best([no, maybe])?.provider, .tock)
        XCTAssertTrue(ReservationConnectors.recognizes(source, connectors: [no, maybe]))
    }

    /// Recognised but not readable: nothing is parsed, and the hand-off can still say whose it looks like.
    func testRecognisedButNotReadableIsNil() {
        let blank = StubConnector(provider: .resy, match: .yes, parsed: nil)
        XCTAssertNil(best([blank]))
        XCTAssertTrue(ReservationConnectors.recognizes(source, connectors: [blank]))
    }

    func testAConnectorThatCannotReadTheTextIsAskedAboutEachLink() throws {
        let fromLink = ParsedReservation(provider: .resy, venue: ReservationVenue(name: "Carbone", providerSlug: "carbone"),
                                         day: DateComponents(year: 2027, month: 1, day: 14), partySize: 4, confidence: .guess)
        let linkOnly = StubConnector(provider: .resy, match: .yes, parsed: nil, fromLink: fromLink)
        let links = [try XCTUnwrap(URL(string: "https://maps.apple.com/?q=Carbone")),
                     try XCTUnwrap(URL(string: "https://book.example/carbone?date=2027-01-14&seats=4"))]
        let shared = ReservationSource(body: "", urls: links, receivedAt: received)
        XCTAssertEqual(best([linkOnly], in: shared), fromLink)
        XCTAssertEqual(best([linkOnly], in: shared)?.missing, [.time])
        // With no link it knows, there is nothing.
        XCTAssertNil(best([linkOnly], in: ReservationSource(body: "", urls: [links[0]], receivedAt: received)))
        // The text, when it reads, is believed before a link.
        let both = StubConnector(provider: .resy, match: .yes, parsed: whole(.resy), fromLink: fromLink)
        XCTAssertEqual(best([both], in: shared), whole(.resy))
    }
}
