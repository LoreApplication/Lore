import XCTest
@testable import LoreCore

/// "Who was there?" search: matching, people from past nights, the faces before typing, the
/// grouped results, "+ Add", and the text that sends someone the night.
final class WhoSearchTests: XCTestCase {

    private let jess = SBFriend(id: "jess-id", username: "jessr", displayName: "Jess Rivera", avatarUrl: nil)
    private let jeremy = SBFriend(id: "jer-id", username: "jbot", displayName: "Jérémy Okafor", avatarUrl: nil)
    private let sam = SBFriend(id: "sam-id", username: "sam.k", displayName: "Sam", avatarUrl: nil)
    private let dj = SBFriend(id: "dj-id", username: "jeffdj", displayName: "DJ Marco", avatarUrl: nil)

    private func night(_ id: String, _ date: String, person: String = "") -> Evening {
        Evening(id: id, title: "Night \(id)", person: person, date: date, stopIds: [])
    }

    // MARK: Matching

    func testMatchesTheStartOfTheFirstOrLastName() {
        XCTAssertEqual(whoMatch("je", name: "Jess Rivera"), .firstName)
        XCTAssertEqual(whoMatch("riv", name: "Jess Rivera"), .lastName)
        XCTAssertNil(whoMatch("ss", name: "Jess Rivera"), "not the middle of a name")
        XCTAssertNil(whoMatch("ann", name: "Mary Ann Lee"), "a middle name isn't the first or last")
        XCTAssertEqual(whoMatch("jess r", name: "Jess Rivera"), .firstName, "a space matches the whole name's start")
        XCTAssertNil(whoMatch("", name: "Jess"))
        XCTAssertNil(whoMatch("   ", name: "Jess"))
    }

    func testCaseAndAccentsAreIgnored() {
        XCTAssertEqual(whoMatch("JER", name: "Jérémy Okafor"), .firstName)
        XCTAssertEqual(whoMatch("zoë", name: "Zoe Park"), .firstName)
        XCTAssertEqual(whoMatch("zoe", name: "ZOË Park"), .firstName)
        XCTAssertEqual(whoMatch("muller", name: "Anna Müller"), .lastName)
    }

    func testMatchesHandles() {
        XCTAssertEqual(whoMatch("jb", name: "Jérémy Okafor", handle: "jbot"), .handle)
        XCTAssertEqual(whoMatch("@jb", name: "Jérémy Okafor", handle: "jbot"), .handle)
        XCTAssertNil(whoMatch("@jer", name: "Jérémy Okafor", handle: "jbot"), "@ searches handles only")
        XCTAssertEqual(whoMatch("je", name: "Jess Rivera", handle: "jessr"), .firstName, "the name match wins")
    }

    // MARK: Past nights

    func testPastPeopleCountNightsAndKeepNamesNotOnLore() {
        let nights = [
            night("n1", "2026-11-01", person: "Jess Rivera, Theo and 2 more"),
            night("n2", "2026-11-20", person: "Theo"),
            night("n3", "2026-12-05", person: "theo and Mom"),
        ]
        let tags: [String: [NightTag]] = [
            "n1": [NightTag(friend: jess, stopId: nil), NightTag(friend: jess, stopId: "stop")],
            "n3": [NightTag(friend: jess, stopId: nil)],
        ]
        let past = whoPastPeople(evenings: nights, nightTags: tags)
        XCTAssertEqual(past.map(\.name), ["Theo", "Jess Rivera", "Mom"])
        XCTAssertEqual(past.map(\.nights), [3, 2, 1])
        XCTAssertEqual(past[0].lastDate, "2026-12-05")
        XCTAssertNil(past[0].friend)
        XCTAssertEqual(past[1].friend, jess, "a tagged name is the account, counted once a night")
        XCTAssertFalse(past.contains { $0.name == "2 more" }, "the shortened tail is not a person")
    }

    func testTheNightBeingEditedIsLeftOut() {
        let past = whoPastPeople(evenings: [night("n1", "2026-11-01", person: "Theo"), night("new", "2026-12-12", person: "Ana")],
                                 nightTags: [:], excludingNight: "new")
        XCTAssertEqual(past.map(\.name), ["Theo"])
    }

    func testTiesGoToTheMostRecent() {
        let past = whoPastPeople(evenings: [night("n1", "2026-10-01", person: "Ana"),
                                            night("n2", "2026-12-01", person: "Bea")], nightTags: [:])
        XCTAssertEqual(past.map(\.name), ["Bea", "Ana"])
    }

    // MARK: Faces before typing

    func testFacesAreTheMostFrequentNotOnTheNight() {
        let past = [
            WhoPastPerson(name: "Jess Rivera", friend: jess, nights: 5, lastDate: "2026-12-01"),
            WhoPastPerson(name: "Theo", friend: nil, nights: 4, lastDate: "2026-12-01"),
            WhoPastPerson(name: "Jess Rivera", friend: nil, nights: 2, lastDate: "2026-11-01"),
            WhoPastPerson(name: "Sam", friend: sam, nights: 1, lastDate: "2026-10-01"),
        ]
        let onNight = WhoPeople(person: "", tagged: [sam])
        let faces = whoFrequentFaces(past, onNight: onNight)
        XCTAssertEqual(faces.map(\.id), ["lore:jess-id", "name:theo"], "Sam is on already; Jess shows once, as the account")
        XCTAssertEqual(whoFrequentFaces(past, onNight: WhoPeople(person: "Theo", tagged: []), limit: 1).map(\.id),
                       ["lore:jess-id"])
    }

    // MARK: Grouped results

    private var contacts: [WhoContact] {
        [WhoContact(id: "c1", name: "Jenna Park", phone: "(555) 201-0001"),
         WhoContact(id: "c2", name: "Jess Rivera", phone: "(555) 201-0002"),
         WhoContact(id: "c3", name: "Alex Jensen", phone: "(555) 201-0003"),
         WhoContact(id: "c4", name: "Bob", phone: "(555) 201-0004")]
    }

    private var past: [WhoPastPerson] {
        [WhoPastPerson(name: "Jessie", friend: nil, nights: 3, lastDate: "2026-12-01"),
         WhoPastPerson(name: "Jérémy Okafor", friend: jeremy, nights: 4, lastDate: "2026-12-05"),
         WhoPastPerson(name: "Jeff", friend: nil, nights: 1, lastDate: "2026-09-01")]
    }

    func testTypingJeGroupsAllThreeSources() {
        let r = whoSearch("je", friends: [jess, sam, dj], past: past, contacts: contacts,
                          onNight: WhoPeople(person: "", tagged: []))
        // Jérémy (not followed, but tagged before) is on Lore: tagging doesn't need a follow.
        XCTAssertEqual(r.onLore.map(\.id), ["jer-id", "jess-id", "dj-id"],
                       "first names first (most nights first), then the handle match")
        XCTAssertEqual(r.contacts.map(\.id), ["c1", "c3"],
                       "Jess Rivera is the Lore account, so her card isn't repeated; last-name matches after")
        XCTAssertEqual(r.recent.map(\.name), ["Jessie", "Jeff"])
        XCTAssertNil(r.addName, "something matched")
    }

    func testPeopleOnTheNightAreLeftOut() {
        let onNight = WhoPeople(person: "Jessie", tagged: [jess])
        let r = whoSearch("je", friends: [jess], past: past, contacts: contacts, onNight: onNight,
                          addedPhones: ["+15552010001"])
        XCTAssertEqual(r.onLore.map(\.id), ["jer-id"])
        XCTAssertEqual(r.contacts.map(\.id), ["c3"], "Jess is tagged and Jenna's number is on the night already")
        XCTAssertEqual(r.recent.map(\.name), ["Jeff"])
    }

    func testEachGroupIsCapped() {
        let many = (0..<10).map { SBFriend(id: "f\($0)", username: "u\($0)", displayName: "Jo \($0)", avatarUrl: nil) }
        let r = whoSearch("jo", friends: many, past: [], contacts: [], onNight: WhoPeople(person: "", tagged: []), limit: 4)
        XCTAssertEqual(r.onLore.count, 4)
    }

    func testNothingTypedNothingShown() {
        XCTAssertEqual(whoSearch("  ", friends: [jess], past: past, contacts: contacts,
                                 onNight: WhoPeople(person: "", tagged: [])), WhoSearchResults())
    }

    // MARK: + Add

    func testANameThatMatchesNothingCanBeAdded() {
        let r = whoSearch("theo", friends: [jess], past: past, contacts: contacts,
                          onNight: WhoPeople(person: "", tagged: []))
        XCTAssertTrue(r.isEmpty)
        XCTAssertEqual(r.addName, "Theo", "typed in lowercase, added capitalized")
        XCTAssertEqual(whoAddTitle("Theo"), "Add “Theo” as just a name", "the last resort says so (name-only people)")
    }

    func testTheAddedNameKeepsWhatWasTyped() {
        let none = WhoPeople(person: "", tagged: [])
        XCTAssertEqual(whoNameToAdd("  theo   van  dyke ", onNight: none), "Theo Van Dyke")
        XCTAssertEqual(whoNameToAdd("DeShawn", onNight: none), "DeShawn", "capitals typed are kept")
        XCTAssertNil(whoNameToAdd("@theo", onNight: none), "a handle isn't a name")
        XCTAssertNil(whoNameToAdd("123", onNight: none))
        XCTAssertNil(whoNameToAdd(String(repeating: "a", count: 81), onNight: none))
        XCTAssertNil(whoNameToAdd("theo", onNight: WhoPeople(person: "Theo", tagged: [])), "already on the night")
    }

    // MARK: The night's text

    private let link = "https://loreapplication.github.io/Lore/invite.html?code=AB12CD"

    private func text(_ title: String, photos: Int? = nil, route: String? = nil, holdsSpot: Bool = true,
                      from sender: String? = "Noah") -> String {
        nightInviteMessage(senderName: sender, nightTitle: title, photos: photos, route: route, link: link, holdsSpot: holdsSpot,
                           oneButton: false)
    }

    /// `LaunchFlags.inviteIsTheNight`: one line in your own words, then the link.
    func testTheTextIsOneLineAndTheLink() {
        func one(_ title: String, holdsSpot: Bool = true) -> String {
            nightInviteMessage(senderName: "Sam", nightTitle: title, photos: 12, route: "Dante → Smalls", link: link,
                               holdsSpot: holdsSpot, oneButton: true)
        }
        XCTAssertEqual(one("WV Holiday Bar Crawl"),
                       "I put WV Holiday Bar Crawl on Lore. You were there, so it's yours too.\n\(link)")
        XCTAssertEqual(one("sam_k's Saturday night"), "I put Saturday night on Lore. You were there, so it's yours too.\n\(link)")
        XCTAssertEqual(one("Your night night"), one(""))
        XCTAssertEqual(one(" "), "I put a night on Lore. You were there, so it's yours too.\n\(link)")
        XCTAssertEqual(one("Smalls", holdsSpot: false), "I put Smalls on Lore. You were there.\n\(link)",
                       "without a spot it isn't said to be theirs")
    }

    func testTheTextLeadsWithTheNight() {
        XCTAssertEqual(text("WV Holiday Bar Crawl", photos: 12, route: "Dante → Smalls"),
                       "Noah added you to WV Holiday Bar Crawl. 12 photos, and you were there.\nDante → Smalls\nYour spot is saved: \(link)")
        XCTAssertEqual(text("Jess's birthday"), "Noah added you to Jess's birthday, a night you were at.\nYour spot is saved: \(link)")
        XCTAssertTrue(text("Who's counting?", photos: 2).hasPrefix("Noah added you to Who's counting? 2 photos, and"))
    }

    func testPhotosAreCountedPlainlyAndLeftOutAtNone() {
        XCTAssertTrue(text("Smalls", photos: 1).hasPrefix("Noah added you to Smalls. 1 photo, and you were there."))
        XCTAssertEqual(text("Smalls", photos: 0), text("Smalls"))
        XCTAssertTrue(text("", photos: 3).hasPrefix("Noah added you to a night you were at. It has 3 photos.\n"))
    }

    func testTheTextWithoutATitle() {
        XCTAssertEqual(text("  "), "Noah added you to a night you were at.\nYour spot is saved: \(link)")
        XCTAssertEqual(text("noahb's Friday night"), text(""), "the title Lore made up isn't quoted back")
    }

    func testWithoutASpotNothingIsPromised() {
        XCTAssertEqual(text("Smalls", holdsSpot: false), "Noah added you to Smalls, a night you were at.\nIt's on Lore: \(link)")
    }

    func testTheTextIsThreeLinesAtMostWithNoEmoji() {
        for title in ["", "WV Holiday Bar Crawl"] {
            for photos in [nil, 0, 1, 12] as [Int?] {
                for holds in [true, false] {
                    let t = text(title, photos: photos, route: "Dante → Smalls", holdsSpot: holds)
                    XCTAssertLessThanOrEqual(t.split(separator: "\n").count, 3)
                    XCTAssertFalse(t.unicodeScalars.contains { $0.properties.isEmojiPresentation }, t)
                }
            }
        }
    }

    func testOnlyTheFirstNameSigns() {
        XCTAssertEqual(inviteSenderFirstName("Noah  Butler"), "Noah")
        XCTAssertTrue(text("", from: " Noah Butler ").hasPrefix("Noah added you"))
    }

    func testNoNameIsAFriend() {
        XCTAssertEqual(inviteSenderFirstName(nil), "A friend")
        XCTAssertEqual(inviteSenderFirstName("   "), "A friend")
        XCTAssertEqual(text("", from: nil), "A friend added you to a night you were at.\nYour spot is saved: \(link)")
    }

    func testMadeUpTitles() {
        XCTAssertTrue(isAutoNightTitle("noah's Friday night"))
        XCTAssertTrue(isAutoNightTitle("chris' Saturday night"))
        XCTAssertTrue(isAutoNightTitle("Your Sunday night"))
        XCTAssertFalse(isAutoNightTitle("Friday at Trick Dog"))
        XCTAssertFalse(isAutoNightTitle("Jess's birthday"))
        XCTAssertFalse(isAutoNightTitle("Friday night"), "no possessive: someone typed it")
    }
}
