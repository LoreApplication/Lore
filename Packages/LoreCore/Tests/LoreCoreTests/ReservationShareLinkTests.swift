import Foundation
import XCTest
@testable import LoreCore

/// The `lore://reservation` link the share extension hands the app (docs/universe/reservations.md,
/// section 11). It carries only what was read, every field survives the trip, and a link somebody
/// else made is cut down or refused: any app can open a `lore://` link.
final class ReservationShareLinkTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now

    /// A reservation with every field a link can carry.
    private var whole: ParsedReservation {
        ParsedReservation(
            provider: .resy, kind: .changed,
            venue: ReservationVenue(name: "Carbone", address: "181 Thompson St, New York, NY 10012", area: "Greenwich Village",
                                    latitude: 40.727981, longitude: -74.000244, providerSlug: "carbone", category: .drinks),
            day: DateComponents(year: 2027, month: 1, day: 14), time: DateComponents(hour: 20, minute: 30), partySize: 4,
            confirmation: ReservationConfirmation(number: "RESY-7H2K9Q",
                                                  manageURL: URL(string: "https://resy.com/account/reservations-and-notify?ref=7H2K9Q&x=a+b"),
                                                  nameOnBooking: "Sam Rivera", experience: "Dining Room", isPrepaid: true),
            notes: "A quiet table if there is one.", confidence: .exact)
    }

    private func link(_ query: String) throws -> URL {
        try XCTUnwrap(URL(string: "lore://reservation?" + query))
    }

    private func parsed(_ query: String, file: StaticString = #filePath, line: UInt = #line) throws -> ParsedReservation {
        guard case .parsed(let parsed)? = ReservationShareLink.parse(try link(query)) else {
            XCTFail("not a reservation: \(query.prefix(120))", file: file, line: line)
            throw ReservationFixture.Problem(description: "not a reservation")
        }
        return parsed
    }

    // MARK: The round trip

    func testEveryFieldSurvivesTheLink() throws {
        let url = try XCTUnwrap(ReservationShareLink.link(for: .parsed(whole)))
        XCTAssertEqual(url.scheme, "lore")
        XCTAssertEqual(url.host, ReservationShareLink.host)
        XCTAssertEqual(ReservationShareLink.parse(url), .parsed(whole))
    }

    func testOnlyWhatWasReadIsInTheLink() throws {
        let url = try XCTUnwrap(ReservationShareLink.link(for: .parsed(ReservationSeed.parsedBareLink)))
        XCTAssertEqual(url.absoluteString, "lore://reservation?v=1&p=resy&k=confirmed&n=Bar%20Pisellino&g=bar-pisellino&q=guess")
        XCTAssertEqual(ReservationShareLink.parse(url), .parsed(ReservationSeed.parsedBareLink))
    }

    func testOddCharactersAndAPlusSignSurvive() throws {
        var odd = whole
        odd.venue?.name = "L'Artusi & Sons + Co. #2 (50% off?) = café 東京 🍝"
        odd.venue?.address = "1 + 1 Main St; Suite #4 / Rear, \"Back\" door"
        odd.confirmation.number = "A+B/C=D&E?F#G"
        odd.confirmation.nameOnBooking = "Zoë O'Neil-Smith + 1"
        odd.confirmation.experience = "Chef's Counter & Bar"
        odd.notes = "Window table + a high chair.\nBirthday: no candles & no singing = fine"
        let url = try XCTUnwrap(ReservationShareLink.link(for: .parsed(odd)))
        XCTAssertFalse(url.query?.contains("+") ?? true, "a bare plus would come back as a space")
        XCTAssertEqual(ReservationShareLink.parse(url), .parsed(odd))
    }

    /// Part 2's real parsers, on every synthetic confirmation: what was read is what the app gets.
    func testEveryFixtureSurvivesTheLink() throws {
        var reviewed = 0
        for fixture in try ReservationFixture.loadSites() {
            guard let shared = ReservationShareLink.read(fixture.source, calendar: ReservationFixture.calendar) else {
                XCTFail("\(fixture.path): nothing to share")
                continue
            }
            let url = try XCTUnwrap(ReservationShareLink.link(for: shared), fixture.path)
            XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, ReservationShareLink.maxLink, fixture.path)
            guard case .parsed(let read) = shared else {
                XCTFail("\(fixture.path): a confirmation, and it wasn't read")
                continue
            }
            reviewed += 1
            XCTAssertEqual(read.provider, fixture.provider, fixture.path)
            XCTAssertEqual(ReservationShareLink.parse(url), shared, fixture.path)
            // The share sheet's way in gives the same link.
            XCTAssertEqual(ReservationShareLink.link(sharedURLs: [], texts: [fixture.text], now: fixture.received,
                                                     calendar: ReservationFixture.calendar), url, fixture.path)
        }
        XCTAssertEqual(reviewed, 64)
    }

    // MARK: What isn't a reservation

    /// Nothing in the `none` folder is a reservation. What a site may have sent opens the paste page
    /// with the start of it; the rest is nobody's.
    func testNothingThatIsNotAReservationBecomesOne() throws {
        for fixture in try ReservationFixture.load("none") {
            let shared = ReservationShareLink.read(fixture.source, calendar: ReservationFixture.calendar)
            if fixture.recognized.isEmpty {
                XCTAssertNil(shared, fixture.path)
                XCTAssertNil(ReservationShareLink.link(sharedURLs: [], texts: [fixture.text], now: fixture.received,
                                                       calendar: ReservationFixture.calendar), fixture.path)
                continue
            }
            guard case .unread(let provider, let text)? = shared else {
                XCTFail("\(fixture.path): \(String(describing: shared))")
                continue
            }
            XCTAssertTrue(provider.map(fixture.recognized.contains) ?? false, fixture.path)
            XCTAssertLessThanOrEqual(text.count, ReservationShareLink.maxRaw, fixture.path)
            let url = try XCTUnwrap(ReservationShareLink.link(for: .unread(provider: provider, text: text)), fixture.path)
            guard case .unread(let back, let words)? = ReservationShareLink.parse(url) else {
                XCTFail("\(fixture.path): the link didn't come back unread")
                continue
            }
            XCTAssertEqual(back, provider, fixture.path)
            XCTAssertFalse(words.isEmpty, fixture.path)
        }
    }

    func testAMapsShareIsNotAReservation() throws {
        let maps = try XCTUnwrap(URL(string: "https://maps.apple.com/?address=181%20Thompson%20St&ll=40.727981,-74.000244&q=Carbone"))
        XCTAssertNil(ReservationShareLink.link(sharedURLs: [maps], texts: ["Carbone"], now: now, calendar: calendar))
        XCTAssertNil(ReservationShareLink.link(sharedURLs: [], texts: ["Carbone\n181 Thompson St\n" + maps.absoluteString],
                                               now: now, calendar: calendar))
        XCTAssertNil(ReservationShareLink.link(sharedURLs: [], texts: [], now: now, calendar: calendar))
    }

    func testOtherLoreLinksAreNotReservationLinks() throws {
        for text in ["lore://save?url=https%3A%2F%2Fmaps.apple.com%2F%3Fq%3DCarbone&name=Carbone",
                     "lore://plan/0123456789abcdef0123456789abcdef",
                     "lore://plan?v=1&p=resy&n=Carbone",
                     "lore://night/abc",
                     "lore://reservations?v=1&p=resy&n=Carbone",
                     "https://reservation?v=1&p=resy&n=Carbone",
                     "https://lore.app/reservation?v=1&p=resy&n=Carbone",
                     "lore://reservation",
                     "lore://reservation?p=resy&n=Carbone",
                     "lore://reservation?v=2&p=resy&n=Carbone",
                     "lore://reservation?v=1&n=Carbone&d=2027-01-14&t=20:00&s=4",
                     "lore://reservation?v=1&p=yelp&n=Carbone&d=2027-01-14&t=20:00&s=4",
                     "lore://reservation?v=1&p=lore&n=Carbone&d=2027-01-14&t=20:00&s=4"] {
            XCTAssertNil(ReservationShareLink.parse(try XCTUnwrap(URL(string: text))), text)
        }
        // The same words with the right front are one.
        XCTAssertEqual(try parsed("v=1&p=resy&n=Carbone&d=2027-01-14&t=20:00&s=4").venue?.name, "Carbone")
        XCTAssertEqual(try parsed("V=1&P=RESY&N=Carbone").provider, .resy)
    }

    // MARK: A bare venue link

    /// A venue's page shared on purpose is a reservation with the rest to ask for. The same link in a
    /// newsletter is not one (Part 2's note for Part 3).
    func testAVenueLinkAloneIsReviewedAndOneInProseIsNot() throws {
        let venueLink = "https://resy.com/cities/ny/venues/bar-pisellino"
        let alone = ReservationShareLink.read(ReservationSource(text: venueLink, receivedAt: now), calendar: calendar)
        guard case .parsed(let read)? = alone else { return XCTFail("\(String(describing: alone))") }
        XCTAssertEqual(read.provider, .resy)
        XCTAssertEqual(read.confidence, .guess)
        XCTAssertTrue(read.missing.isSuperset(of: [.day, .time, .partySize]))
        XCTAssertTrue(ReservationShareLink.isWorthReviewing(read, from: ReservationSource(text: venueLink, receivedAt: now)))

        // As Safari shares a page: its title, and the link beside it.
        let titled = ReservationSource(text: "Bar Pisellino | New York", urls: [try XCTUnwrap(URL(string: venueLink))], receivedAt: now)
        XCTAssertTrue(ReservationShareLink.isWorthReviewing(read, from: titled))

        let prose = String(repeating: "Five places we keep going back to this winter, and why. ", count: 6)
        let inProse = ReservationSource(text: prose + "\n" + venueLink + "\n" + prose, receivedAt: now)
        XCTAssertFalse(ReservationShareLink.isWorthReviewing(read, from: inProse))
        if case .parsed? = ReservationShareLink.read(inProse, calendar: calendar) {
            XCTFail("a link in a page of prose was taken for a reservation")
        }

        // Anything better than a guess is reviewed, whatever is around it.
        var likely = read
        likely.confidence = .likely
        XCTAssertTrue(ReservationShareLink.isWorthReviewing(likely, from: inProse))
        var dated = read
        dated.day = DateComponents(year: 2027, month: 1, day: 14)
        XCTAssertTrue(ReservationShareLink.isWorthReviewing(dated, from: inProse))
    }

    // MARK: Unread text

    func testUnreadTextIsCutTo1500Characters() throws {
        let long = String(repeating: "Resy has tables for you this week. ", count: 200)
        XCTAssertGreaterThan(long.count, 5_000)
        let url = try XCTUnwrap(ReservationShareLink.link(for: .unread(provider: .resy, text: long)))
        guard case .unread(let provider, let text)? = ReservationShareLink.parse(url) else { return XCTFail("not unread") }
        XCTAssertEqual(provider, .resy)
        XCTAssertLessThanOrEqual(text.count, ReservationShareLink.maxRaw)
        XCTAssertGreaterThan(text.count, ReservationShareLink.maxRaw - 40)
        XCTAssertTrue(long.hasPrefix(text))

        // A link somebody else made, with more in it than Lore ever puts there.
        let made = try link("v=1&p=tock&raw=" + String(repeating: "a", count: 5_000))
        guard case .unread(let site, let words)? = ReservationShareLink.parse(made) else { return XCTFail("not unread") }
        XCTAssertEqual(site, .tock)
        XCTAssertEqual(words.count, ReservationShareLink.maxRaw)

        // No site, or one Lore doesn't know: still only text to look at.
        XCTAssertEqual(ReservationShareLink.parse(try link("v=1&raw=hello%20there")), .unread(provider: nil, text: "hello there"))
        XCTAssertEqual(ReservationShareLink.parse(try link("v=1&p=yelp&raw=hello")), .unread(provider: nil, text: "hello"))
        XCTAssertEqual(ReservationShareLink.parse(try link("v=1&p=lore&raw=hello")), .unread(provider: nil, text: "hello"))
    }

    // MARK: A hostile link

    func testAPartyThatCannotBeOneIsAskedFor() throws {
        for size in ["9999", "0", "-3", "51", "four", "4.5", "99999999999999999999"] {
            let read = try parsed("v=1&p=resy&n=Carbone&d=2027-01-14&t=20:00&s=" + size)
            XCTAssertNil(read.partySize, size)
            XCTAssertEqual(read.missing, [.partySize], size)
        }
        XCTAssertEqual(try parsed("v=1&p=resy&n=Carbone&d=2027-01-14&t=20:00&s=50").partySize, 50)
    }

    func testADayOrATimeThatCannotBeOneIsAskedFor() throws {
        for day in ["1999-01-14", "2027-02-30", "2027-13-01", "2027-1-14", "14/01/2027", "2027-01-14T20:00", "3027-01-14", "tomorrow"] {
            let read = try parsed("v=1&p=resy&n=Carbone&t=20:00&s=4&d=" + day)
            XCTAssertNil(read.day, day)
            XCTAssertTrue(read.missing.contains(.day), day)
        }
        for time in ["25:00", "20:61", "8pm", "2000", "-1:00"] {
            let read = try parsed("v=1&p=resy&n=Carbone&d=2027-01-14&s=4&t=" + time)
            XCTAssertNil(read.time, time)
            XCTAssertTrue(read.missing.contains(.time), time)
        }
        // A real day long ago is read, and the review page says it has passed.
        let old = try parsed("v=1&p=resy&n=Carbone&d=2001-01-14&t=20:00&s=4")
        XCTAssertEqual(ReservationEdits(old).problem(now: now, calendar: calendar), .past)
    }

    func testAManageLinkOnAnotherHostIsDropped() throws {
        func manage(_ value: String, provider: String = "resy") throws -> URL? {
            let encoded = try XCTUnwrap(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
            return try parsed("v=1&p=\(provider)&n=Carbone&d=2027-01-14&t=20:00&s=4&u=" + encoded).confirmation.manageURL
        }
        XCTAssertEqual(try manage("https://resy.com/account/reservations-and-notify?ref=7H2K9Q")?.host, "resy.com")
        for bad in ["https://resy.com.evil.example/account", "https://evil.example/resy.com", "http://resy.com/account",
                    "https://user:pass@resy.com/account", "javascript:alert(1)", "lore://save?url=x", "tel:+15551234567",
                    "https://www.opentable.com/booking/view?x=1"] {
            XCTAssertNil(try manage(bad), bad)
        }
        XCTAssertNotNil(try manage("https://www.opentable.com/booking/view?x=1", provider: "opentable"))
    }

    func testALinkTooLongToBeAReservationIsRefused() throws {
        let name = String(repeating: "A", count: 50_000)
        XCTAssertNil(ReservationShareLink.parse(try link("v=1&p=resy&n=\(name)&d=2027-01-14&t=20:00&s=4")))
    }

    func testEveryFieldIsCutToItsLimit() throws {
        let long = String(repeating: "Carbone%20", count: 300)
        let read = try parsed("v=1&p=resy&n=\(long)&a=\(long)&r=\(long)&c=\(long)&b=\(long)&x=\(long)&o=\(long)&d=2027-01-14&t=20:00&s=4")
        XCTAssertEqual(read.venue?.name.count ?? 0, ReservationRules.maxVenueName, accuracy: 1)
        XCTAssertLessThanOrEqual(read.venue?.name.count ?? .max, ReservationRules.maxVenueName)
        XCTAssertLessThanOrEqual(read.venue?.address?.count ?? .max, ReservationRules.maxAddress)
        XCTAssertLessThanOrEqual(read.venue?.area?.count ?? .max, ReservationRules.maxDetail)
        XCTAssertLessThanOrEqual(read.confirmation.number?.count ?? .max, ReservationRules.maxDetail)
        XCTAssertLessThanOrEqual(read.confirmation.nameOnBooking?.count ?? .max, ReservationRules.maxDetail)
        XCTAssertLessThanOrEqual(read.confirmation.experience?.count ?? .max, ReservationRules.maxDetail)
        XCTAssertLessThanOrEqual(read.notes?.count ?? .max, ReservationRules.maxNotes)
        XCTAssertEqual(read.missing, [])
    }

    func testWhatCannotBeSeenIsTakenOutOfAField() throws {
        // A NUL, a line break, a tab, a right-to-left override and a zero-width space in a name.
        let read = try parsed("v=1&p=resy&n=%20Car%00bone%0A%09%E2%80%AEevil%E2%80%8B%20%20&c=%0AAB%0D%0ACD&o=one%0A%0A%0A%0Atwo%00")
        XCTAssertEqual(read.venue?.name, "Carbone evil")
        XCTAssertEqual(read.confirmation.number, "AB CD")
        XCTAssertEqual(read.notes, "one\n\ntwo")
        // A name of nothing but those is no name.
        XCTAssertNil(try parsed("v=1&p=resy&n=%00%E2%80%8B%20&d=2027-01-14").venue)
    }

    func testOtherFieldsThatCannotBeRightAreLeftOut() throws {
        let read = try parsed("v=1&p=resy&k=refunded&n=Carbone&ll=400,900&g=..%2F..%2Fetc&cat=casino&pp=yes&q=exact")
        XCTAssertEqual(read.kind, .confirmed)
        XCTAssertNil(read.venue?.latitude)
        XCTAssertNil(read.venue?.longitude)
        XCTAssertNil(read.venue?.providerSlug)
        XCTAssertEqual(read.venue?.category, .dinner)
        XCTAssertFalse(read.confirmation.isPrepaid)
        XCTAssertEqual(read.confidence, .likely, "sure of everything is only true when everything is there")
        XCTAssertEqual(try parsed("v=1&p=resy&n=Carbone&d=2027-01-14&t=20:00&s=4&q=exact").confidence, .exact)
        XCTAssertEqual(try parsed("v=1&p=resy&n=Carbone&q=nonsense").confidence, .likely)
    }

    /// A link that names a site and says nothing about a table only opens the page that asks for one.
    func testALinkWithNothingReadOpensThePastePage() throws {
        XCTAssertEqual(ReservationShareLink.parse(try link("v=1&p=resy")), .unread(provider: .resy, text: ""))
        XCTAssertEqual(ReservationShareLink.parse(try link("v=1&p=resy&c=ABC123&s=9999&d=1999-01-01")), .unread(provider: .resy, text: ""))
    }

    /// The first of a repeated field counts, so a second `p` or `n` can't override what is shown.
    func testARepeatedFieldIsReadOnce() throws {
        let read = try parsed("v=1&p=resy&p=tock&n=Carbone&n=Evil&s=4&s=2")
        XCTAssertEqual(read.provider, .resy)
        XCTAssertEqual(read.venue?.name, "Carbone")
        XCTAssertEqual(read.partySize, 4)
    }
}
