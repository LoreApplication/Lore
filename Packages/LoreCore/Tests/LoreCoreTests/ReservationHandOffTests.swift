import Foundation
import XCTest
@testable import LoreCore

/// What the share extension opens (docs/universe/reservations.md, section 11, hook H4). With the flag
/// off, which is every build, it is exactly what `MapsLink.saveLink` answers, whatever was shared. With
/// it on, a reservation confirmation opens its review page and a plain Maps share is still a Maps save.
final class ReservationHandOffTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now

    private let mapsLink = "https://maps.apple.com/?address=181%20Thompson%20St,%20New%20York,%20NY%2010012&auid=1180632021&ll=40.727981,-74.000244&q=Carbone"

    private func handOff(urls: [String] = [], texts: [String], flag: Bool) -> URL? {
        ReservationShareLink.handOff(sharedURLs: urls.compactMap(URL.init(string:)), texts: texts, flag: flag, now: now,
                                     calendar: calendar)
    }

    private func confirmation() throws -> ReservationFixture {
        try XCTUnwrap(ReservationFixture.load("resy").first { $0.number == "01" })
    }

    // MARK: Flag off

    func testWithTheFlagOffItIsExactlyTheMapsAnswer() throws {
        let mail = try confirmation().text
        let shares: [(urls: [String], texts: [String])] = [
            ([mapsLink], ["Carbone"]),                                   // a Maps share
            ([], ["Carbone\n181 Thompson St\n" + mapsLink]),             // the same, as text
            ([], [mail]),                                                // a reservation share
            ([], [mail + "\nDirections: " + mapsLink]),                  // one with a Maps link in it
            (["https://resy.com/cities/ny/venues/bar-pisellino"], ["Bar Pisellino"]),
            ([], ["hello"]),                                             // nonsense
            ([], []),
            (["https://example.com/"], ["", "   "])
        ]
        for share in shares {
            let urls = share.urls.compactMap(URL.init(string:))
            XCTAssertEqual(handOff(urls: share.urls, texts: share.texts, flag: false),
                           MapsLink.saveLink(sharedURLs: urls, texts: share.texts), "\(share)")
        }
        XCTAssertNil(handOff(texts: [mail], flag: false), "a reservation opens nothing while the flag is off")
        XCTAssertEqual(handOff(urls: [mapsLink], texts: ["Carbone"], flag: false)?.host, MapsLink.saveHost)
    }

    /// Every fixture, the sites' and the ones that are nobody's: off is off.
    func testWithTheFlagOffNoFixtureOpensAReservation() throws {
        for fixture in try ReservationFixture.loadSites() + ReservationFixture.load("none") {
            let link = handOff(texts: [fixture.text], flag: false)
            XCTAssertEqual(link, MapsLink.saveLink(sharedURLs: [], texts: [fixture.text]), fixture.path)
            XCTAssertNotEqual(link?.host, ReservationShareLink.host, fixture.path)
        }
    }

    // MARK: Flag on

    func testWithTheFlagOnAConfirmationOpensItsReviewPage() throws {
        let fixture = try confirmation()
        let link = try XCTUnwrap(handOff(texts: [fixture.text], flag: true))
        XCTAssertEqual(link.scheme, "lore")
        XCTAssertEqual(link.host, ReservationShareLink.host)
        guard case .parsed(let read)? = ReservationShareLink.parse(link) else { return XCTFail("not a reservation") }
        XCTAssertEqual(read.provider, .resy)
        XCTAssertEqual(read.venue?.name, "Carbone")
        XCTAssertEqual(read.day, DateComponents(year: 2027, month: 1, day: 14))
        XCTAssertEqual(read.time?.hour, 20)
        XCTAssertEqual(read.partySize, 4)
        XCTAssertEqual(read.confirmation.number, "RESY-7H2K9Q")
        XCTAssertEqual(read.missing, [])
    }

    /// A confirmation often has a "Directions" link to Maps in it. It is still a reservation.
    func testAConfirmationWithAMapsLinkInItIsAReservation() throws {
        let mail = try confirmation().text + "\n\nDirections: " + mapsLink
        XCTAssertEqual(MapsLink.saveLink(sharedURLs: [], texts: [mail])?.host, MapsLink.saveHost,
                       "the Maps reader alone would take it for a place")
        let link = try XCTUnwrap(handOff(texts: [mail], flag: true))
        XCTAssertEqual(link.host, ReservationShareLink.host)
        guard case .parsed(let read)? = ReservationShareLink.parse(link) else { return XCTFail("not a reservation") }
        XCTAssertEqual(read.venue?.name, "Carbone")
        XCTAssertEqual(read.partySize, 4)

        // The same when the Maps link comes beside the text.
        let beside = try XCTUnwrap(handOff(urls: [mapsLink], texts: [try confirmation().text], flag: true))
        XCTAssertEqual(beside.host, ReservationShareLink.host)
    }

    func testWithTheFlagOnAPlainMapsShareIsStillAMapsSave() throws {
        let shares: [(urls: [String], texts: [String])] = [([mapsLink], ["Carbone"]), ([], ["Carbone\n181 Thompson St\n" + mapsLink])]
        for share in shares {
            let urls = share.urls.compactMap(URL.init(string:))
            let link = try XCTUnwrap(handOff(urls: share.urls, texts: share.texts, flag: true))
            XCTAssertEqual(link, MapsLink.saveLink(sharedURLs: urls, texts: share.texts))
            XCTAssertEqual(link.host, MapsLink.saveHost)
        }
        let maps = try XCTUnwrap(ReservationFixture.load("none").first { $0.number == "01" })
        XCTAssertEqual(handOff(texts: [maps.text], flag: true)?.host, MapsLink.saveHost)
    }

    /// Something one of the sites sent with no table in it: the paste page, unless a Maps link came too.
    func testWhatASiteSentWithNoTableOpensThePastePageAndNeverBeatsAPlace() throws {
        let marketing = try XCTUnwrap(ReservationFixture.load("none").first { $0.number == "06" })
        let link = try XCTUnwrap(handOff(texts: [marketing.text], flag: true))
        XCTAssertEqual(link.host, ReservationShareLink.host)
        guard case .unread(let provider, let text)? = ReservationShareLink.parse(link) else { return XCTFail("not unread") }
        XCTAssertEqual(provider, .resy)
        XCTAssertFalse(text.isEmpty)

        let withPlace = try XCTUnwrap(handOff(urls: [mapsLink], texts: [marketing.text], flag: true))
        XCTAssertEqual(withPlace.host, MapsLink.saveHost)
    }

    func testWithTheFlagOnNonsenseOpensNothing() throws {
        XCTAssertNil(handOff(texts: ["hello"], flag: true))
        XCTAssertNil(handOff(texts: [], flag: true))
        XCTAssertNil(handOff(urls: ["https://example.com/"], texts: ["An article"], flag: true))
        for fixture in try ReservationFixture.load("none") where fixture.recognized.isEmpty && fixture.number != "01" {
            XCTAssertNil(handOff(texts: [fixture.text], flag: true), fixture.path)
        }
    }

    /// The share sheet can hand the same text over twice (as plain text and as a link's title).
    func testTheSameTextTwiceIsReadOnce() throws {
        let fixture = try confirmation()
        XCTAssertEqual(handOff(texts: [fixture.text, fixture.text, "  " + fixture.text + "\n"], flag: true),
                       handOff(texts: [fixture.text], flag: true))
    }
}
