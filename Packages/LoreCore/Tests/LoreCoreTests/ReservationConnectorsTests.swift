import XCTest
@testable import LoreCore

/// The four sites' parsers together (docs/universe/reservations.md, section 8), through
/// `ReservationConnectors.parse` as the app calls it: each fixture goes to its own site and no other,
/// what isn't a reservation reads as nothing, and nothing shared can hang or crash it.
final class ReservationConnectorsTests: XCTestCase {
    private let ny = ReservationFixture.calendar
    private var received: Date { ReservationSeed.at(2, 15, 4) }

    private func parse(_ text: String, urls: [URL] = []) -> ParsedReservation? {
        ReservationConnectors.parse(ReservationSource(text: text, urls: urls, receivedAt: received), calendar: ny)
    }

    private func connector(_ provider: ReservationProvider) throws -> any ReservationConnector {
        try XCTUnwrap(ReservationConnectors.all.first { $0.provider == provider }, provider.rawValue)
    }

    // MARK: The registry

    func testAllFourSitesAreRegisteredOnce() {
        XCTAssertEqual(ReservationConnectors.all.map(\.provider), [.resy, .openTable, .sevenRooms, .tock])
        XCTAssertEqual(ReservationConnectors.all.map(\.provider.rawValue), ReservationFixture.sites, "a folder per site, by its raw value")
    }

    // MARK: The fixtures

    func testEveryFixtureIsClaimedByItsOwnSiteAndNoOther() throws {
        let fixtures = try ReservationFixture.loadSites()
        XCTAssertGreaterThanOrEqual(fixtures.count, 48)
        for fixture in fixtures {
            let own = try XCTUnwrap(fixture.provider, fixture.path)
            // Through every connector at once, it reads exactly as its header says.
            fixture.check(ReservationConnectors.parse(fixture.source, calendar: ny))
            XCTAssertTrue(ReservationConnectors.recognizes(fixture.source), fixture.path)
            for other in ReservationConnectors.all {
                let match = other.recognizes(fixture.source)
                if other.provider == own {
                    XCTAssertGreaterThan(match, .no, "\(fixture.path): its own site doesn't know it")
                } else if fixture.mentions.contains(other.provider) {
                    XCTAssertEqual(match, .maybe, "\(fixture.path): \(other.provider.name) is named in it, and is not the sender")
                } else {
                    XCTAssertEqual(match, .no, "\(fixture.path): \(other.provider.name) thinks it is theirs")
                    XCTAssertNil(other.parse(fixture.source, calendar: ny), "\(fixture.path): \(other.provider.name) read it")
                }
            }
        }
    }

    func testEverySiteHasTheSameTwelveSituations() throws {
        let names = ["01": "plain", "02": "html", "03": "no-year", "04": "forwarded-apple-mail", "05": "forwarded-gmail",
                     "06": "body-only", "07": "reminder", "08": "changed", "09": "cancelled", "10": "booking-link",
                     "11": "venue-link", "12": "name-with-at"]
        for site in ReservationFixture.sites {
            let fixtures = try ReservationFixture.load(site)
            XCTAssertGreaterThanOrEqual(fixtures.count, 12, site)
            for (number, name) in names {
                XCTAssertEqual(fixtures.filter { $0.path == "\(site)/\(number)-\(name).txt" }.count, 1, "\(site)/\(number)-\(name).txt")
            }
            let byNumber = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.number, $0) })
            XCTAssertEqual(byNumber.count, fixtures.count, "\(site): two fixtures share a number")
            // Each situation is what its name says.
            XCTAssertTrue(byNumber["02"]?.text.contains("<html") ?? false, site)
            XCTAssertTrue(byNumber["03"]?.text.range(of: "2027") == nil, "\(site): the no-year fixture writes no year")
            XCTAssertTrue(byNumber["04"]?.text.contains("Begin forwarded message:") ?? false, site)
            XCTAssertTrue(byNumber["05"]?.text.contains("---------- Forwarded message ---------\n") ?? false, site)
            XCTAssertTrue(byNumber["05"]?.text.contains("\n> ") ?? false, "\(site): the Gmail forward is quoted")
            XCTAssertNil(byNumber["06"]?.source.subject, site)
            XCTAssertNil(byNumber["06"]?.source.sender, site)
            XCTAssertEqual(byNumber["07"]?.kind, .reminder, site)
            XCTAssertEqual(byNumber["08"]?.kind, .changed, site)
            XCTAssertEqual(byNumber["09"]?.kind, .cancelled, site)
            XCTAssertEqual(byNumber["10"]?.confidence, .guess, site)
            XCTAssertNotNil(byNumber["10"]?.day, site)
            XCTAssertNotNil(byNumber["10"]?.partySize, site)
            XCTAssertEqual(byNumber["11"]?.missing, [.day, .time, .partySize], site)
            XCTAssertEqual(byNumber["11"]?.confidence, .guess, site)
            // The hard names: an "at", an apostrophe, an ampersand, an accent, all capitals.
            let hard = fixtures.filter { $0.number >= "12" }.compactMap(\.venue)
            XCTAssertTrue(hard.contains { $0.contains(" at ") }, "\(site): \(hard)")
            XCTAssertTrue(hard.contains { $0.contains("'") || $0.contains("\u{2019}") }, "\(site): \(hard)")
            XCTAssertTrue(hard.contains { $0.contains("&") }, "\(site): \(hard)")
            XCTAssertTrue(hard.contains { $0.unicodeScalars.contains { $0.value > 127 && $0.properties.isAlphabetic } }, "\(site): \(hard)")
            XCTAssertTrue(hard.contains { $0 == $0.uppercased() && $0.contains(where: \.isLetter) }, "\(site): \(hard)")
        }
    }

    /// A December mail for a January table: the day the mail came decides the year.
    func testTheNoYearFixturesComeInDecember() throws {
        for site in ReservationFixture.sites {
            let fixture = try XCTUnwrap(try ReservationFixture.load(site).first { $0.number == "03" }, site)
            let parts = ny.dateComponents([.year, .month], from: fixture.received)
            XCTAssertEqual(parts.year, 2026, fixture.path)
            XCTAssertEqual(parts.month, 12, fixture.path)
            XCTAssertTrue(fixture.day?.hasPrefix("2027-01-") ?? false, fixture.path)
        }
    }

    /// A header that says a field is missing and also gives it is a typo.
    func testEveryFixturesHeaderAgreesWithItself() throws {
        for fixture in try ReservationFixture.loadSites() {
            XCTAssertEqual(fixture.missing.contains(.venue), fixture.venue == nil, "\(fixture.path): venue")
            XCTAssertEqual(fixture.missing.contains(.day), fixture.day == nil, "\(fixture.path): day")
            XCTAssertEqual(fixture.missing.contains(.time), fixture.time == nil, "\(fixture.path): time")
            XCTAssertEqual(fixture.missing.contains(.partySize), fixture.partySize == nil, "\(fixture.path): party")
            XCTAssertFalse(fixture.text.isEmpty, fixture.path)
            if fixture.confidence == .exact { XCTAssertEqual(fixture.missing, [], "\(fixture.path): exact means nothing is missing") }
            if let manage = fixture.manage { XCTAssertTrue(fixture.text.replacingOccurrences(of: "&amp;", with: "&").contains(manage), fixture.path) }
        }
    }

    func testTheLoaderRefusesABadHeader() {
        func load(_ contents: String) throws -> ReservationFixture { try ReservationFixture(path: "test/00.txt", contents: contents) }
        let good = "# provider: resy\n# kind: confirmed\n# venue: Carbone\n# confidence: likely\n# missing: day, time, partySize\n"
            + "# received: 2027-01-02T15:04:00-05:00\n---\nSubject: hello\n\nCarbone\n"
        XCTAssertEqual(try load(good).venue, "Carbone")
        XCTAssertEqual(try load(good).missing, [.day, .time, .partySize])
        XCTAssertEqual(try load(good).text, "Subject: hello\n\nCarbone", "the mail, without the file's last newline")
        XCTAssertEqual(try load(good).received, ReservationSeed.at(2, 15, 4))
        XCTAssertThrowsError(try load(good.replacingOccurrences(of: "# venue:", with: "# vennue:")), "a key nothing reads")
        XCTAssertThrowsError(try load(good.replacingOccurrences(of: "resy", with: "yelp")))
        XCTAssertThrowsError(try load(good.replacingOccurrences(of: "# missing: day, time, partySize\n", with: "")))
        XCTAssertThrowsError(try load(good.replacingOccurrences(of: "partySize", with: "party")))
        XCTAssertThrowsError(try load(good.replacingOccurrences(of: "\n---\n", with: "\n")))
        XCTAssertThrowsError(try load(good.replacingOccurrences(of: "2027-01-02T15:04:00-05:00", with: "Jan 2")))
        XCTAssertNil(try load("# provider: none\n# received: 2027-01-02T15:04:00-05:00\n---\n").provider)
        XCTAssertEqual(try load("# provider: none\n# received: 2027-01-02T15:04:00-05:00\n---\n").text, "")
    }

    // MARK: What isn't a reservation

    func testTheNoneFolderParsesToNil() throws {
        let fixtures = try ReservationFixture.load("none")
        XCTAssertGreaterThanOrEqual(fixtures.count, 5)
        for name in ["maps-share", "partiful-invite", "newsletter-mentions-resy", "delivery-receipt", "empty"] {
            XCTAssertTrue(fixtures.contains { $0.path.hasSuffix("-\(name).txt") }, name)
        }
        for fixture in fixtures {
            XCTAssertNil(fixture.provider, fixture.path)
            fixture.check(ReservationConnectors.parse(fixture.source, calendar: ny))
            for connector in ReservationConnectors.all {
                XCTAssertNil(connector.parse(fixture.source, calendar: ny), "\(fixture.path): \(connector.provider.name) read it")
                XCTAssertEqual(connector.recognizes(fixture.source) > .no, fixture.recognized.contains(connector.provider),
                               "\(fixture.path): \(connector.provider.name)")
            }
            XCTAssertEqual(ReservationConnectors.recognizes(fixture.source), !fixture.recognized.isEmpty, fixture.path)
        }
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("   \n\n  "))
    }

    // MARK: Two sites in one mail

    /// An OpenTable confirmation with a Tock ad in it goes to OpenTable: it is the sender.
    func testAMailNamingTwoSitesGoesToTheSenders() throws {
        let mail = """
        Subject: Your reservation confirmation for Gramercy Tavern
        From: OpenTable <no-reply@opentable.com>

        Gramercy Tavern
        Table for 2 on Friday, January 15, 2027 at 7:30 PM
        Confirmation #: 2110045873

        More for your weekend: the Chef's Counter at Atomix is on Tock.
        https://www.exploretock.com/atomix?date=2027-01-23&size=2&time=18:00
        """
        let source = ReservationSource(text: mail, receivedAt: received)
        XCTAssertEqual(try connector(.openTable).recognizes(source), .yes)
        XCTAssertEqual(try connector(.tock).recognizes(source), .maybe, "named in it, and not the sender")
        XCTAssertNotNil(try connector(.tock).parse(source, calendar: ny), "Tock can read it, which is why being surest has to decide")
        let parsed = ReservationConnectors.parse(source, calendar: ny)
        XCTAssertEqual(parsed?.provider, .openTable)
        XCTAssertEqual(parsed?.venue?.name, "Gramercy Tavern")
        XCTAssertEqual(ReservationFixture.text(day: parsed?.day), "2027-01-15")
        XCTAssertEqual(parsed?.partySize, 2)
        // The order the connectors are asked in doesn't matter.
        XCTAssertEqual(ReservationConnectors.parse(source, connectors: ReservationConnectors.all.reversed(), calendar: ny)?.provider, .openTable)
    }

    /// With no sender (a pasted body), the site whose manage link it is wins.
    func testAPastedBodyNamingTwoSitesGoesToTheManageLinks() throws {
        let body = """
        Atomix
        Chef's Counter Tasting Menu
        Sat, Jan 23, 2027 at 6:00 PM
        Party of 2
        Confirmation: TK-318842
        View your reservation: https://www.exploretock.com/atomix/receipt?purchaseId=318842

        Also booked for you on Resy? See https://resy.com/cities/ny/carbone
        """
        let source = ReservationSource(text: body, receivedAt: received)
        XCTAssertEqual(try connector(.tock).recognizes(source), .yes)
        XCTAssertEqual(try connector(.resy).recognizes(source), .maybe)
        for connectors in [ReservationConnectors.all, ReservationConnectors.all.reversed()] {
            let parsed = ReservationConnectors.parse(source, connectors: connectors, calendar: ny)
            XCTAssertEqual(parsed?.provider, .tock)
            XCTAssertEqual(parsed?.venue?.name, "Atomix")
            XCTAssertEqual(parsed?.confirmation.manageURL?.host, "www.exploretock.com")
        }
    }

    // MARK: Links inside a confirmation

    /// A "directions" link to Apple Maps or Google Maps doesn't make a confirmation a Maps share.
    func testAConfirmationWithADirectionsLinkIsStillAReservation() {
        for directions in ["https://maps.apple.com/?address=181%20Thompson%20St&ll=40.727981,-74.000244&q=Carbone",
                           "https://www.google.com/maps/dir/?api=1&destination=Carbone+181+Thompson+St",
                           "https://maps.app.goo.gl/AbCdEf123456"] {
            let parsed = parse("""
            Subject: Your reservation at Carbone is confirmed
            From: Resy <no-reply@resy.com>

            Carbone
            Thu, Jan 14
            8:00 PM
            Party of 4

            Get directions: \(directions)
            """)
            XCTAssertEqual(parsed?.provider, .resy, directions)
            XCTAssertEqual(parsed?.venue?.name, "Carbone", directions)
            XCTAssertEqual(parsed?.missing, [], directions)
            XCTAssertNil(parsed?.confirmation.manageURL, "a Maps link is nobody's manage link")
            // The same links as the share sheet hands them over, apart from the text.
            let shared = ReservationSource(subject: "Your reservation at Carbone is confirmed", sender: "Resy <no-reply@resy.com>",
                                           body: "Carbone\nThu, Jan 14\n8:00 PM\nParty of 4", urls: [URL(string: directions)].compactMap { $0 },
                                           receivedAt: received)
            XCTAssertEqual(ReservationConnectors.parse(shared, calendar: ny)?.venue?.name, "Carbone", directions)
        }
        // A Maps share with no reservation in it is nobody's.
        XCTAssertNil(parse("Carbone\nhttps://maps.apple.com/?q=Carbone&ll=40.727981,-74.000244"))
    }

    /// A manage link is kept only when it is https and on the site's own hosts (decision D3).
    func testAManageLinkOffTheSitesHostsIsDropped() {
        func manage(_ link: String) -> URL? {
            parse("""
            Subject: Your reservation at Carbone is confirmed
            From: Resy <no-reply@resy.com>

            Carbone
            Thu, Jan 14
            8:00 PM
            Party of 4

            Manage reservation: \(link)
            """)?.confirmation.manageURL
        }
        XCTAssertEqual(manage("https://resy.com/account/reservations-and-notify?ref=7H2K9Q")?.absoluteString,
                       "https://resy.com/account/reservations-and-notify?ref=7H2K9Q")
        XCTAssertEqual(manage("https://www.resy.com/account/reservations-and-notify")?.host, "www.resy.com")
        for link in ["http://resy.com/account/reservations-and-notify?ref=7H2K9Q",
                     "https://resy.com.evil.example/account/reservations-and-notify?ref=7H2K9Q",
                     "https://evil.example/resy.com/account/reservations-and-notify",
                     "https://notresy.com/account/reservations-and-notify",
                     "https://user:secret@resy.com/account/reservations-and-notify",
                     "https://www.opentable.com/booking/view?confnumber=2110045873",
                     // On the site, but not a link that manages anything.
                     "https://resy.com/cities/ny/carbone", "https://resy.com/about"] {
            XCTAssertNil(manage(link), link)
        }
        // Every connector, on a link that is another site's.
        let foreign = ["https://resy.com/account/reservations-and-notify?ref=1", "https://www.opentable.com/booking/view?confnumber=1",
                       "https://www.sevenrooms.com/reservations/dante/b3f9c2d4e5", "https://www.exploretock.com/atomix/receipt?purchaseId=1"]
        for (i, connector) in ReservationConnectors.all.enumerated() {
            for (j, link) in foreign.enumerated() where i != j {
                XCTAssertNil(URL(string: link).flatMap { connector.parse(link: $0) }, "\(connector.provider.name): \(link)")
            }
        }
    }

    /// Mail pasted with its Subject and From lines above an HTML body. Making the HTML plain folds those
    /// lines into one, so the sender is lost, and the subject and the site's own link still say whose it is.
    func testHeadersAboveAnHTMLBodyStillRead() {
        let parsed = parse("""
        Subject: Your reservation at Carbone is confirmed
        From: Resy <no-reply@resy.com>

        <html><body><table>
        <tr><td><h2>Carbone</h2></td></tr>
        <tr><td>Thu, Jan 14, 2027</td></tr>
        <tr><td>8:00&nbsp;PM</td></tr>
        <tr><td>Party of 4</td></tr>
        <tr><td><a href="https://resy.com/account/reservations-and-notify?ref=7H2K9Q">Manage reservation</a></td></tr>
        </table></body></html>
        """)
        XCTAssertEqual(parsed?.provider, .resy)
        XCTAssertEqual(parsed?.kind, .confirmed)
        XCTAssertEqual(parsed?.venue?.name, "Carbone")
        XCTAssertEqual(parsed?.missing, [])
        XCTAssertEqual(parsed?.confirmation.manageURL?.host, "resy.com")
    }

    // MARK: Bare links

    func testABareLinkIsReadByItsSiteWhateverElseWasShared() throws {
        let links: [(String, ReservationProvider, String)] = [
            ("https://resy.com/cities/ny/carbone?date=2027-01-14&seats=4", .resy, "Carbone"),
            ("https://www.opentable.com/r/gramercy-tavern-new-york?dateTime=2027-01-15T19:30&covers=2", .openTable, "Gramercy Tavern New York"),
            ("https://www.sevenrooms.com/reservations/dante?date=2027-01-16&party_size=6", .sevenRooms, "Dante"),
            ("https://www.exploretock.com/atomix?date=2027-01-23&size=2&time=18:00", .tock, "Atomix"),
        ]
        for (text, provider, venue) in links {
            let url = try XCTUnwrap(URL(string: text))
            // As text, as a link handed over by the share sheet, and with a page title beside it.
            for source in [ReservationSource(text: text, receivedAt: received),
                           ReservationSource(text: "", urls: [url], receivedAt: received),
                           ReservationSource(text: "Book a table", urls: [url], receivedAt: received)] {
                let parsed = ReservationConnectors.parse(source, calendar: ny)
                XCTAssertEqual(parsed?.provider, provider, text)
                XCTAssertEqual(parsed?.venue?.name, venue, text)
                XCTAssertEqual(parsed?.confidence, .guess, "\(text): a name made from a link is a guess")
                XCTAssertNotNil(parsed?.day, text)
                XCTAssertNotNil(parsed?.partySize, text)
            }
            // The link's own characters are never read as mail: "seats=4" is not a sentence.
            XCTAssertNil(try connector(provider).parse(ReservationSource(text: text, receivedAt: received), calendar: ny), text)
        }
        XCTAssertNil(parse("https://example.com/cities/ny/carbone?date=2027-01-14&seats=4"))
    }

    // MARK: Nothing fetched, nothing hung

    func testGarbageAMegabyteAndNothingComeBackQuicklyAndDoNotCrash() {
        let started = Date()
        XCTAssertNil(parse(""))
        // A megabyte of mail that every site thinks may be its own.
        let line = "<div>Your reservation at Carbone is confirmed &nbsp; Thu, Jan 14 at 8:00 PM, party of 4. Resy OpenTable SevenRooms Tock https://resy.com/x</div>\n"
        let megabyte = String(repeating: line, count: 1_000_000 / line.utf8.count + 1)
        XCTAssertGreaterThan(megabyte.utf8.count, 1_000_000)
        XCTAssertEqual(parse(megabyte)?.venue?.name, "Carbone")
        // One line with no end, built to make a pattern walk it again and again.
        for piece in ["Your reservation at ", "reservation at Carbone for ", "Table for 2 on Friday, January 15, 2027 at ", "Date: Time: Party Size: ",
                      "moved from 8:00 PM to ", "at at at at ", "12 12 12 12 St "] {
            // Five times what is kept of a body, so the cut is part of what is tried.
            let endless = "Resy OpenTable SevenRooms Tock " + String(repeating: piece, count: 100_000 / piece.utf8.count)
            _ = parse(endless)
            _ = ReservationConnectors.parse(ReservationSource(subject: String(endless.prefix(5_000)), sender: "Resy <no-reply@resy.com>",
                                                              body: endless, receivedAt: received), calendar: ny)
        }
        // Noise: every site's name, then characters a mail is padded and broken with.
        var generator = SystemRandomNumberGenerator()
        let alphabet = Array("<>&;#:/@$%.,'\"\u{0}\u{200B}\u{2019}\n\r\t >-0123456789 aeiou PM am Jan for at of")
        for sender in ["Resy <no-reply@resy.com>", "OpenTable <no-reply@opentable.com>", "Dante <r@sevenrooms.com>", "Tock <t@exploretock.com>"] {
            let garbage = String((0..<60_000).map { _ in alphabet.randomElement(using: &generator) ?? " " })
            let source = ReservationSource(text: "Subject: \(garbage.prefix(200))\nFrom: \(sender)\n\n" + garbage, receivedAt: received)
            let parsed = ReservationConnectors.parse(source, calendar: ny)
            // Whatever comes out of noise stays inside the limits.
            XCTAssertLessThanOrEqual(parsed?.venue?.name.count ?? 0, ReservationRules.maxVenueName)
            XCTAssertLessThanOrEqual(parsed?.notes?.count ?? 0, ReservationRules.maxNotes)
            XCTAssertLessThanOrEqual(parsed?.venue?.address?.count ?? 0, ReservationRules.maxAddress)
            if let party = parsed?.partySize { XCTAssertTrue(ReservationRules.isValidParty(party)) }
        }
        // Links that are not links.
        for text in ["https://resy.com/cities/ny/" + String(repeating: "a", count: 5_000), "https://resy.com/cities/%%%/carbone",
                     "https://resy.com/cities/ny/carbone?date=" + String(repeating: "9", count: 3_000), "https://resy.com:99999/cities/ny/x",
                     "https://www.exploretock.com/" + String(repeating: "\u{1F37B}", count: 40)] {
            _ = parse(text)
            if let url = URL(string: text) { for connector in ReservationConnectors.all { _ = connector.parse(link: url) } }
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 20, "reading a megabyte should take a moment, not minutes")
    }

    /// Nothing is ever fetched (decision D7): the parsers and the API stubs name nothing that could.
    func testNoConnectorOrClientCanReachANetwork() throws {
        let files = ["ReservationConnector", "ResyConnector", "OpenTableConnector", "SevenRoomsConnector", "TockConnector",
                     "ReservationAPIClient"]
        for name in files {
            let url = CopyLintTests.repoRoot.appendingPathComponent("Packages/LoreCore/Sources/LoreCore/\(name).swift")
            let source = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(source.isEmpty, name)
            for banned in ["URLSession", "URLRequest", "contentsOf:", "NSURLConnection", "dataTask", "WKWebView", "SupabaseAPI",
                           "import Network", "CFNetwork", "InputStream", "FileManager", "UserDefaults"] {
                XCTAssertFalse(source.contains(banned), "\(name).swift has \(banned): a parser reads characters and nothing else")
            }
            XCTAssertTrue(source.hasPrefix("import Foundation\n"), name)
            XCTAssertEqual(source.components(separatedBy: "\nimport ").count, 1, "\(name).swift imports only Foundation")
        }
    }

    /// The same characters always read the same way, whatever the phone's own calendar and clock are.
    func testAReadingDoesNotDependOnThePhone() throws {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for fixture in try ReservationFixture.loadSites() where fixture.number != "03" {
            let here = ReservationConnectors.parse(fixture.source, calendar: ny)
            for calendar in [tokyo, buddhist] {
                let there = ReservationConnectors.parse(fixture.source, calendar: calendar)
                XCTAssertEqual(there, here, "\(fixture.path): read differently under \(calendar.identifier)")
            }
            XCTAssertEqual(ReservationConnectors.parse(fixture.source, calendar: ny), here, "\(fixture.path): read twice")
        }
    }
}
