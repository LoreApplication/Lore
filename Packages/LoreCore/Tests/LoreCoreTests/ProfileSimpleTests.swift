import XCTest
@testable import LoreCore

/// The simplified Profile and feed card (round 3): the header line, "Your people", hiding
/// people, the Places unlock, night-row meta lines, the #1 card's cache key and the feed ••• menu.
final class ProfileSimpleTests: XCTestCase {

    // MARK: Header line

    func testHeaderLine() {
        let line = profileHeaderLine(nights: 8, people: 9, badges: 6)
        XCTAssertEqual(line.lead, "8 nights · 9 people")
        XCTAssertEqual(line.badges, "6 badges")
        XCTAssertEqual(line.full, "8 nights · 9 people · 6 badges")
    }

    func testHeaderLineSingularsAndZeros() {
        XCTAssertEqual(profileHeaderLine(nights: 1, people: 1, badges: 1).full, "1 night · 1 person · 1 badge")
        let empty = profileHeaderLine(nights: 0, people: 0, badges: 0)
        XCTAssertEqual(empty.full, "0 nights")
        XCTAssertNil(empty.badges)
        XCTAssertEqual(profileHeaderLine(nights: 3, people: 0, badges: 2).full, "3 nights · 2 badges")
    }

    // MARK: People names

    /// Profile stats count each person named, not the line ("Sam and Nia" was one person).
    func testNamedPeopleAreThePeopleInTheLine() {
        XCTAssertEqual(namedPeople(fromWithText: "Sam and Nia"), ["Sam", "Nia"])
        XCTAssertEqual(namedPeople(fromWithText: "Sam, Nia and 2 more"), ["Sam", "Nia"])
        XCTAssertEqual(namedPeople(fromWithText: "Sam"), ["Sam"])
        XCTAssertEqual(namedPeople(fromWithText: "  "), [])
    }

    func testNamesFromTheWithLine() {
        XCTAssertEqual(peopleNames(fromWithText: "Jess, Theo +3"), ["Jess", "Theo"])
        XCTAssertEqual(peopleNames(fromWithText: "Sam & Nia"), ["Sam", "Nia"])
        XCTAssertEqual(peopleNames(fromWithText: "Sam and Nia"), ["Sam", "Nia"])
        XCTAssertEqual(peopleNames(fromWithText: "you, Kemi"), ["Kemi"])
        XCTAssertEqual(peopleNames(fromWithText: "Sam, sam, +2"), ["Sam"])
        XCTAssertEqual(peopleNames(fromWithText: ""), [])
        XCTAssertEqual(peopleNames(fromWithText: "  "), [])
    }

    // MARK: Your people

    private let sam = PeopleNight.Tagged(userId: "U-SAM", username: "samokafor", displayName: "Sam Okafor")

    func testOrderedByNightsThenNewest() {
        let nights = [
            PeopleNight(nightId: "a", date: "2026-12-06", tagged: [], withText: "Jess"),
            PeopleNight(nightId: "b", date: "2026-11-21", tagged: [], withText: "Jess, Theo"),
            PeopleNight(nightId: "c", date: "2026-10-01", tagged: [], withText: "Nia"),
            PeopleNight(nightId: "d", date: "2026-12-01", tagged: [], withText: "Theo"),
            PeopleNight(nightId: "e", date: "2026-09-01", tagged: [], withText: "Lee"),
        ]
        let people = profilePeople(nights)
        XCTAssertEqual(people.map(\.name), ["Jess", "Theo", "Nia", "Lee"])
        XCTAssertEqual(people.map(\.nights), [2, 2, 1, 1])
        // Jess's newest night (Dec 6) is newer than Theo's (Dec 1).
        XCTAssertEqual(people[0].lastDate, "2026-12-06")
        XCTAssertEqual(people[0].nightIds, ["a", "b"])
        XCTAssertEqual(people[0].nightsLabel, "2 nights")
        XCTAssertEqual(people[3].nightsLabel, "1 night")
    }

    func testTaggedPersonAndTheirNameAreOnePerson() {
        let nights = [
            // Tagged and named on the same night: counted once.
            PeopleNight(nightId: "a", date: "2026-12-06", tagged: [sam], withText: "Sam"),
            // Named only, on another night: still Sam's account.
            PeopleNight(nightId: "b", date: "2026-09-25", tagged: [], withText: "Sam, Jess"),
        ]
        let people = profilePeople(nights)
        XCTAssertEqual(people.count, 2)
        XCTAssertEqual(people[0].id, "u:u-sam")
        XCTAssertEqual(people[0].name, "Sam")
        XCTAssertEqual(people[0].userId, "U-SAM")
        XCTAssertEqual(people[0].nights, 2)
        XCTAssertEqual(people[1].id, "n:jess")
        XCTAssertNil(people[1].userId)
    }

    func testAmbiguousNameStaysAName() {
        let other = PeopleNight.Tagged(userId: "U-SAM2", username: "sam_b", displayName: "Sam Brown")
        let nights = [
            PeopleNight(nightId: "a", date: "2026-12-06", tagged: [sam], withText: ""),
            PeopleNight(nightId: "b", date: "2026-12-05", tagged: [other], withText: ""),
            PeopleNight(nightId: "c", date: "2026-12-04", tagged: [], withText: "Sam"),
        ]
        let ids = Set(profilePeople(nights).map(\.id))
        XCTAssertEqual(ids, ["u:u-sam", "u:u-sam2", "n:sam"])
    }

    func testHiddenPeopleAreLeftOut() {
        let nights = [PeopleNight(nightId: "a", date: "2026-12-06", tagged: [sam], withText: "Theo")]
        XCTAssertEqual(profilePeople(nights, hidden: ["n:theo"]).map(\.id), ["u:u-sam"])
        XCTAssertEqual(profilePeople(nights, hidden: ["U:U-SAM"]).map(\.id), ["n:theo"])
    }

    func testHiddenStoreIsPerUserAndUndoes() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ProfileSimpleTests.\(UUID().uuidString)"))
        let mine = HiddenPeopleStore(defaults: defaults, userId: "me")
        let theirs = HiddenPeopleStore(defaults: defaults, userId: "someone-else")
        mine.hide("n:Theo")
        XCTAssertEqual(mine.hidden(), ["n:theo"])
        XCTAssertEqual(theirs.hidden(), [])
        mine.unhide("n:theo")
        XCTAssertEqual(mine.hidden(), [])
        // Signed out: nothing is stored or read.
        let nobody = HiddenPeopleStore(defaults: defaults, userId: nil)
        nobody.hide("n:theo")
        XCTAssertEqual(nobody.hidden(), [])
    }

    // MARK: Places

    func testPlacesUnlockAtTenNights() {
        XCTAssertFalse(placesUnlocked(nightCount: 0))
        XCTAssertFalse(placesUnlocked(nightCount: 9))
        XCTAssertTrue(placesUnlocked(nightCount: 10))
        XCTAssertTrue(placesUnlocked(nightCount: 24))
    }

    // MARK: Rows

    func testNightRowMeta() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(nightRowMeta(person: "Jess, Theo +3", date: "2026-11-21", locale: en), "Jess, Theo +3 · Nov 21")
        XCTAssertEqual(nightRowMeta(person: "", date: "2026-09-13", locale: en), "Sep 13")
        XCTAssertEqual(nightRowMeta(person: "Sam", date: "", locale: en), "Sam")
    }

    func testTogetherRowMetaAndHeading() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(togetherRowMeta(myRank: 4, date: "2026-12-05", locale: en), "You ranked it #4 · Dec 5")
        XCTAssertEqual(togetherRowMeta(myRank: nil, date: "2026-12-05", locale: en), "Dec 5")
        let heading = togetherHeading(friendFirstName: "Sam", nights: 3)
        XCTAssertEqual(heading.title, "You & Sam")
        XCTAssertEqual(heading.detail, "3 nights together")
        XCTAssertEqual(togetherHeading(friendFirstName: "Sam", nights: 1).detail, "1 night together")
    }

    // MARK: Card cache

    func testHeroCardKeyChangesWithWhatIsDrawn() {
        func key(score: Double? = 9.4, photos: [String] = ["a", "b"], dark: Bool = true) -> String {
            heroCardCacheKey(nightId: "N1", title: "Tacos", person: "Sam", score: score, bandLabel: nil,
                             date: "2026-12-06", stops: ["Los Tacos", "Dante"], photoURLs: photos, dark: dark)
        }
        XCTAssertEqual(key(), key())
        XCTAssertNotEqual(key(), key(score: 9.5))
        XCTAssertNotEqual(key(), key(score: nil))
        XCTAssertNotEqual(key(), key(photos: ["b", "a"]))
        XCTAssertNotEqual(key(), key(dark: false))
    }

    // MARK: Feed card

    func testFeedRouteLine() {
        XCTAssertEqual(feedRouteLine(["Noodle Bar", "Song Room"]), "Noodle Bar → Song Room")
        XCTAssertEqual(feedRouteLine(["Smalls"]), "Smalls")
        XCTAssertEqual(feedRouteLine([" ", "Dante"]), "Dante")
        XCTAssertEqual(feedRouteLine([]), "")
    }

    func testFeedMenu() {
        XCTAssertEqual(feedCardMenuItems(canModerate: true), [.share, .report, .block])
        XCTAssertEqual(feedCardMenuItems(canModerate: false), [.share])
    }

    func testTryThisNightComesFirstInTheMenu() {
        XCTAssertEqual(feedCardMenuItems(canModerate: true, canTry: true), [.tryThisNight, .share, .report, .block])
        XCTAssertEqual(feedCardMenuItems(canModerate: false, canTry: true), [.tryThisNight, .share])
        // Want to try is in no menu.
        XCTAssertFalse(FeedCardMenuItem.allCases.map(\.rawValue).contains { $0.lowercased().contains("want") })
    }

    // MARK: Hidden from your people (Settings)

    func testHiddenStoreKeepsNamesAndTellsProfile() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ProfileSimpleTests.\(UUID().uuidString)"))
        let store = HiddenPeopleStore(defaults: defaults, userId: "me")
        let changed = expectation(forNotification: HiddenPeopleStore.didChange, object: nil)
        changed.expectedFulfillmentCount = 2
        store.hide("u:U-SAM", name: "Sam")
        XCTAssertEqual(store.names(), ["u:u-sam": "Sam"])
        store.unhide("u:u-sam")
        XCTAssertEqual(store.names(), [:])
        XCTAssertEqual(store.hidden(), [])
        wait(for: [changed], timeout: 1)
    }

    func testHiddenRowsNameEveryoneAtoZ() {
        let nights = [PeopleNight(nightId: "a", date: "2026-12-06", tagged: [sam], withText: "Theo"),
                      PeopleNight(nightId: "b", date: "2026-12-01", tagged: [sam], withText: "")]
        let everyone = profilePeople(nights)
        let rows = hiddenPeopleRows(hidden: ["u:u-sam", "n:theo", "n:kemi ade", "u:gone", "u:kept"],
                                    everyone: everyone, keptNames: ["u:kept": "Nia"])
        XCTAssertEqual(rows.map(\.name), ["Kemi Ade", "Nia", "Sam", "Someone", "Theo"])
        XCTAssertEqual(rows.first { $0.id == "u:u-sam" }?.detail, "2 nights")
        XCTAssertEqual(rows.first { $0.id == "n:theo" }?.detail, "1 night")
        XCTAssertNil(rows.first { $0.id == "u:kept" }?.detail)
        XCTAssertEqual(rows.first { $0.id == "n:theo" }?.initial, "T")
        XCTAssertTrue(hiddenPeopleRows(hidden: [], everyone: everyone).isEmpty)
    }
}
