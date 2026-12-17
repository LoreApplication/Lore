import XCTest
import LoreCore

/// The shared night link (docs/night-link.md): what goes in it, and above all what never does.
final class NightLinkTests: XCTestCase {

    private let id = "0de00000-0000-4000-8000-000000000001"
    private let base = "https://loreapplication.github.io/Lore/invite.html?night=0de00000-0000-4000-8000-000000000001"

    private func person(_ name: String?, username: String? = "someone1", id: String = UUID().uuidString,
                        isPrivate: Bool = false) -> NightLink.Person {
        NightLink.Person(id: id, displayName: name, username: username, isPrivate: isPrivate)
    }

    private func night(id: String? = nil, title: String = "", date: String = "", isPrivate: Bool = false,
                       ownerUsername: String? = nil, people: [NightLink.Person] = [],
                       stops: [NightLink.Stop] = []) -> NightLink.Night {
        NightLink.Night(id: id ?? self.id, title: title, date: date, isPrivate: isPrivate,
                        ownerUsername: ownerUsername, people: people, stops: stops)
    }

    private func link(_ night: NightLink.Night, blocked: Set<String> = []) -> String? {
        NightLink.url(for: night, blockedIds: blocked)?.absoluteString
    }

    /// The values of one key after the #, still percent-encoded.
    private func values(_ key: String, _ night: NightLink.Night, blocked: Set<String> = []) -> [String] {
        let fragment = link(night, blocked: blocked)?.components(separatedBy: "#").dropFirst().first ?? ""
        return fragment.components(separatedBy: "&").filter { $0.hasPrefix(key + "=") }
            .map { String($0.dropFirst(key.count + 1)) }
    }

    // MARK: Format

    func testFullLink() {
        let n = night(title: "Dumplings, then dancing", date: "2026-12-12",
                      people: [person("Maya Fields"), person("Leo")],
                      stops: [.init(name: "Dumpling House", timeMinutes: 19 * 60, latitude: 40.718249, longitude: -73.990551),
                              .init(name: "Corner Bar", timeMinutes: 21 * 60 + 30),
                              .init(name: "Disco Basement")])
        XCTAssertEqual(link(n), base + "#title=Dumplings%2C%20then%20dancing&when=2026-12-12"
                       + "&with=Maya&with=Leo"
                       + "&stop=Dumpling%20House~19:00~40.7182,-73.9906"
                       + "&stop=Corner%20Bar~21:30&stop=Disco%20Basement")
    }

    func testNothingAboutTheNightIsSentToAServer() throws {
        let n = night(title: "Secret", date: "2026-12-12", people: [person("Maya")], stops: [.init(name: "Corner Bar")])
        let url = try XCTUnwrap(NightLink.url(for: n, blockedIds: []))
        XCTAssertEqual(url.query, "night=\(id)", "The only thing before the # is the id")
    }

    func testCoordinatesWithoutATimeLeaveTheTimeEmpty() {
        let n = night(stops: [.init(name: "Pier", latitude: 40.5, longitude: -74)])
        XCTAssertEqual(values("stop", n), ["Pier~~40.5000,-74.0000"])
    }

    func testAfterMidnightTimes() {
        let n = night(stops: [.init(name: "A", timeMinutes: 5), .init(name: "B", timeMinutes: 25 * 60)])
        XCTAssertEqual(values("stop", n), ["A~00:05", "B~01:00"])
    }

    func testBadCoordinatesAndHalfCoordinatesAreLeftOut() {
        let n = night(stops: [.init(name: "A", latitude: 120, longitude: 10),
                              .init(name: "B", latitude: .nan, longitude: 10),
                              .init(name: "C", latitude: 40)])
        XCTAssertEqual(values("stop", n), ["A", "B", "C"])
    }

    /// The characters that would break the format if they went in as they are.
    func testSeparatorsInNamesAreEncoded() {
        let n = night(title: "R&B = fun #1", stops: [.init(name: "Salt ~ Pepper + Co", timeMinutes: 60)])
        XCTAssertEqual(values("title", n), ["R%26B%20%3D%20fun%20%231"])
        XCTAssertEqual(values("stop", n), ["Salt%20%7E%20Pepper%20%2B%20Co~01:00"])
    }

    func testEmptyPiecesAreLeftOut() {
        XCTAssertEqual(link(night(title: "  ", date: "May 3", stops: [.init(name: " \n ")])), base)
    }

    // MARK: Caps

    func testCaps() {
        let long = String(repeating: "a", count: 100)
        let n = night(title: long, people: (0..<20).map { _ in person("Maya") } + [person(long)],
                      stops: (0..<20).map { .init(name: "Stop \($0) " + long) })
        XCTAssertEqual(values("title", n).first?.count, 60)
        XCTAssertEqual(values("with", n).count, 8)
        XCTAssertEqual(values("others", n), ["13"], "The 13 names past the 8 are counted, not dropped")
        XCTAssertEqual(values("stop", n).count, 12)
        XCTAssertTrue(values("stop", n).allSatisfy { ($0.removingPercentEncoding ?? "").count <= 60 })
        XCTAssertEqual(NightLink.firstName(long, username: nil)?.count, 60)
    }

    /// A blocked person doesn't use up one of the 8 places, and a private one isn't named.
    func testTheCapCountsOnlyNamesThatShow() {
        let blocked = (0..<8).map { person("Sam", id: "blocked-\($0)") }
        let privates = (0..<8).map { person("Nia", id: "private-\($0)", isPrivate: true) }
        let n = night(people: blocked + privates + [person("dj_night99", username: "dj_night99"), person("Maya")])
        let ids = Set((0..<8).map { "blocked-\($0)" })
        XCTAssertEqual(values("with", n, blocked: ids), ["dj_night99", "Maya"])
        XCTAssertEqual(values("others", n, blocked: ids), ["8"], "Blocked people aren't counted")
    }

    func testCapNeverCutsAnEmojiInHalf() throws {
        let title = String(repeating: "a", count: 58) + "👩‍👩‍👧"
        let shown = try XCTUnwrap(values("title", night(title: title)).first?.removingPercentEncoding)
        XCTAssertEqual(shown, String(repeating: "a", count: 58))
    }

    // MARK: Privacy

    func testPrivateNightHasNoLink() {
        XCTAssertNil(link(night(title: "Quiet one", isPrivate: true)))
    }

    func testNightThatIsNotOnTheServerHasNoLink() {
        XCTAssertNil(link(night(id: "id1001", title: "Draft")))
        XCTAssertNil(link(night(id: "")))
    }

    func testBlockedPeopleAreLeftOutWhateverTheIdsCase() {
        let n = night(people: [person("Maya", id: "AAAA"), person("Leo", id: "bbbb"), person("Sam", id: "cccc")])
        XCTAssertEqual(values("with", n, blocked: ["aaaa", "BBBB"]), ["Sam"])
    }

    func testSomeoneTaggedOnSeveralStopsIsListedOnce() {
        let n = night(people: [person("Maya", id: "a1"), person("Maya", id: "A1")])
        XCTAssertEqual(values("with", n), ["Maya"])
    }

    func testFirstNamesOnly() {
        XCTAssertEqual(NightLink.firstName("Maya Fields", username: "mfields"), "Maya")
        XCTAssertEqual(NightLink.firstName("  Maya\u{00A0}Fields ", username: nil), "Maya")
        XCTAssertEqual(NightLink.firstName("José", username: nil), "José")
        XCTAssertEqual(NightLink.firstName("Anne-Marie O'Neil", username: nil), "Anne-Marie")
        XCTAssertEqual(NightLink.firstName("J.R. Smith", username: nil), "J.R.")
        XCTAssertEqual(NightLink.firstName("Maya 2", username: nil), "Maya")
        // A typed first name is kept when the username is the same word.
        XCTAssertEqual(NightLink.firstName("Maya", username: "maya"), "Maya")
    }

    func testHandlesEmailsPhonesAndMissingNamesAreLeftOut() {
        for name in ["dj_night", "maya99", "@maya", "@maya Fields", "maya_b Fields", "maya.fields",
                     "maya@example.com", "+1 555 0101", "555-0101", "Fields, Maya", "🎉", "", "   ",
                     "https://example.com"] {
            XCTAssertNil(NightLink.firstName(name, username: nil), name)
        }
        XCTAssertNil(NightLink.firstName(nil, username: "maya"), "firstName itself never falls back")
        XCTAssertNil(NightLink.firstName("nightowl", username: "nightowl"), "A display name that is the username")
    }

    // MARK: Who was there (Ben's answers on #245, Dec 15)

    /// Q4: someone with no display name is shown by their username, not left out.
    func testNoDisplayNameIsShownByUsername() {
        XCTAssertEqual(NightLink.shownName(person(nil, username: "leo_r")), "leo_r")
        XCTAssertEqual(NightLink.shownName(person("  ", username: "leo_r")), "leo_r")
        XCTAssertEqual(NightLink.shownName(person("Leo Rossi", username: "leo_r")), "Leo")
        XCTAssertEqual(values("with", night(people: [person(nil, username: "leo_r")])), ["leo_r"])
    }

    /// A display name that isn't safe to show (an email, a phone number) gives way to the
    /// username: the email or number never goes in the link.
    func testAnUnsafeDisplayNameGivesWayToTheUsername() {
        XCTAssertEqual(NightLink.shownName(person("maya@example.com", username: "maya_b")), "maya_b")
        XCTAssertEqual(NightLink.shownName(person("+1 555 0101", username: "maya_b")), "maya_b")
        let link = link(night(people: [person("maya@example.com", username: "maya_b")])) ?? ""
        XCTAssertFalse(link.contains("example"))
    }

    func testSomeoneWithNoNameAtAllIsCounted() {
        let n = night(people: [person("Maya"), person(nil, username: nil)])
        XCTAssertEqual(values("with", n), ["Maya"])
        XCTAssertEqual(values("others", n), ["1"])
    }

    /// Q2: a tagged person whose account is private is counted, never named.
    func testPrivateAccountsAreCountedNotNamed() throws {
        let n = night(people: [person("Ben Ortiz", username: "ben_o"),
                               person("Sam Kowalski", username: "sam.k", isPrivate: true),
                               person("Noah"), person(nil, username: "dee_k", isPrivate: true)])
        XCTAssertEqual(values("with", n), ["Ben", "Noah"])
        XCTAssertEqual(values("others", n), ["2"])
        let url = try XCTUnwrap(link(n))
        for word in ["Sam", "Kowalski", "sam.k", "dee_k"] {
            XCTAssertFalse(url.contains(word), word)
        }
    }

    func testOnlyPrivatePeopleGiveACountAndNoNames() {
        let n = night(people: [person("Sam", isPrivate: true), person("Nia", isPrivate: true)])
        XCTAssertEqual(values("with", n), [])
        XCTAssertEqual(values("others", n), ["2"])
    }

    func testNobodyThereLeavesOutWithAndOthers() {
        XCTAssertEqual(link(night(title: "Solo")), base + "#title=Solo")
    }

    /// Q3: the owner is listed as one of the people, under the same rules, and not marked out.
    func testTheOwnerIsJustOneOfThePeople() {
        let owner = person("Maya Fields", username: "maya_b")
        let n = night(title: "maya_b's Friday night", ownerUsername: "maya_b", people: [owner, person("Sam")])
        XCTAssertEqual(values("with", n), ["Maya", "Sam"])
        XCTAssertEqual(values("title", n), ["Friday%20night"])
        let privateOwner = night(people: [person("Maya", isPrivate: true), person("Sam")])
        XCTAssertEqual(values("with", privateOwner), ["Sam"])
        XCTAssertEqual(values("others", privateOwner), ["1"])
    }

    func testBlockedPeopleAreNeitherNamedNorCounted() {
        let n = night(people: [person("Maya", id: "a"), person("Sam", id: "b", isPrivate: true)])
        XCTAssertEqual(values("with", n, blocked: ["A", "b"]), [])
        XCTAssertEqual(values("others", n, blocked: ["A", "b"]), [])
    }

    func testWithLine() {
        func line(_ names: [String], _ others: Int) -> String? {
            NightLink.withLine(NightLink.People(names: names, others: others))
        }
        XCTAssertEqual(line(["Ben", "Noah"], 1), "With Ben, Noah and 1 other")
        XCTAssertEqual(line(["Ben"], 2), "With Ben and 2 others")
        XCTAssertEqual(line(["Ben", "Noah"], 0), "With Ben and Noah")
        XCTAssertEqual(line(["Ben", "Noah", "Maya"], 0), "With Ben, Noah and Maya")
        XCTAssertEqual(line(["Ben"], 0), "With Ben")
        XCTAssertEqual(line([], 1), "With 1 person")
        XCTAssertEqual(line([], 3), "With 3 people")
        XCTAssertNil(line([], 0))
    }

    func testPublicPeopleKeepsTheOrderAndListsEachPersonOnce() {
        let people = NightLink.publicPeople([person("Maya", id: "m"), person("Sam", id: "s", isPrivate: true),
                                             person("Leo", id: "l"), person("Maya", id: "M")], blockedIds: [])
        XCTAssertEqual(people, NightLink.People(names: ["Maya", "Leo"], others: 1))
    }

    func testPublicTitleAndStopNameMatchTheLink() {
        XCTAssertEqual(NightLink.publicTitle(" maya_b's  Friday\nnight ", ownerUsername: "maya_b"), "Friday night")
        XCTAssertEqual(NightLink.publicStopName("Sam's apartment", isPrivatePlace: true), "A private place")
        XCTAssertEqual(NightLink.publicStopName(" Corner\u{200B} Bar ", isPrivatePlace: false), "Corner Bar")
    }

    /// Lore's own titles start with the username ("maya_b's Friday night").
    func testTheOwnersUsernameIsTakenOutOfTheTitle() {
        XCTAssertEqual(values("title", night(title: "maya_b's Friday night", ownerUsername: "maya_b")), ["Friday%20night"])
        XCTAssertEqual(values("title", night(title: "chris' Friday night", ownerUsername: "chris")), ["Friday%20night"])
        XCTAssertEqual(values("title", night(title: "Mayas Friday night", ownerUsername: "maya")), ["Mayas%20Friday%20night"])
    }

    /// A house party: where it was is nobody else's business.
    func testPrivatePlaceHasNoNameOrCoordinates() {
        let n = night(stops: [.init(name: "Sam's apartment", timeMinutes: 22 * 60, latitude: 40.7, longitude: -73.9,
                                    isPrivatePlace: true)])
        XCTAssertEqual(values("stop", n), ["A%20private%20place~22:00"])
    }

    func testInvisibleAndControlCharactersAreRemoved() {
        XCTAssertEqual(values("title", night(title: "Late\n\u{202E}night\u{200B}")), ["Late%20night"])
    }

    // MARK: Reading a link

    func testReadsAppAndWebLinks() {
        for s in ["lore://night/\(id)", "LORE://NIGHT/\(id.uppercased())", "lore://night/\(id)/",
                  "lore://night/\(id)?code=ABC123", base, base + "&code=ABC123",
                  base + "#title=Dumplings&stop=Corner%20Bar"] {
            XCTAssertEqual(NightLink.nightId(from: URL(string: s)!), id, s)
        }
    }

    func testReadsBackItsOwnLink() throws {
        let url = try XCTUnwrap(NightLink.url(for: night(title: "Dumplings", stops: [.init(name: "A & B")]), blockedIds: []))
        XCTAssertEqual(NightLink.nightId(from: url), id)
    }

    func testOtherLinksAreNotNightLinks() {
        for s in ["lore://night", "lore://night/", "lore://night/not-an-id", "lore://night/\(id)/extra",
                  "lore://invite/ABC123", "lore://invite/\(id)", "lore://reset-password#access_token=a",
                  "https://loreapplication.github.io/Lore/invite.html?code=ABC123",
                  "https://loreapplication.github.io/Lore/invite.html?night=",
                  "https://loreapplication.github.io/Lore/invite.html?night=1%20or%201",
                  "https://loreapplication.github.io/Lore/invite.html#night=\(id)"] {
            XCTAssertNil(NightLink.nightId(from: URL(string: s)!), s)
        }
    }

    func testANightLinkIsNotAnInviteCode() {
        XCTAssertNil(Invite.code(from: URL(string: "lore://night/\(id)")!))
        XCTAssertEqual(Invite.code(from: URL(string: "lore://night/\(id)?code=abc123")!), "ABC123")
    }
}
