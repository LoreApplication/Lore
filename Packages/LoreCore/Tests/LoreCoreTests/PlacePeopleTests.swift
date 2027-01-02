import XCTest
@testable import LoreCore

final class PlacePeopleTests: XCTestCase {
    private let sam = SBFriend(id: "SAM", username: "sam", displayName: "Sam", avatarUrl: nil)
    private let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil)
    private let stops = ["Dante", "Smalls", "Insa"]

    private func at(_ tags: [NightTag]) -> [String: Set<String>] { PlacePeople.at(stops, tags: tags) }

    func testEveryoneIsEverywhereToStartWith() {
        XCTAssertEqual(at([NightTag(friend: sam, stopId: nil)]), ["Dante": ["sam"], "Smalls": ["sam"], "Insa": ["sam"]])
        XCTAssertEqual(at([]), ["Dante": [], "Smalls": [], "Insa": []])
    }

    /// The server's rule: a tag on any one place means only the places they're tagged at.
    func testATagOnAPlaceMeansOnlyThosePlaces() {
        let tags = [NightTag(friend: sam, stopId: nil), NightTag(friend: sam, stopId: "SMALLS"), NightTag(friend: ava, stopId: nil)]
        XCTAssertEqual(at(tags), ["Dante": ["ava"], "Smalls": ["sam", "ava"], "Insa": ["ava"]])
        XCTAssertEqual(at([NightTag(friend: sam, stopId: "gone")])["Dante"], ["sam"], "a place that's gone says nothing")
    }

    func testComingOffOnePlaceKeepsTheOthers() {
        let tags = PlacePeople.setting(["ava"], at: "Dante", of: stops, in: [NightTag(friend: sam, stopId: nil), NightTag(friend: ava, stopId: nil)])
        XCTAssertEqual(at(tags), ["Dante": ["ava"], "Smalls": ["sam", "ava"], "Insa": ["sam", "ava"]])
        let back = PlacePeople.setting(["sam", "ava"], at: "Dante", of: stops, in: tags)
        XCTAssertEqual(at(back)["Dante"], ["sam", "ava"])
        XCTAssertEqual(at(PlacePeople.setting(["sam", "ava", "jo"], at: "Dante", of: stops, in: back))["Dante"], ["sam", "ava"],
                       "nobody comes on the night unless they're handed over")
        let jo = SBFriend(id: "JO", username: "jo", displayName: "Jo", avatarUrl: nil)
        XCTAssertEqual(at(PlacePeople.setting(["sam", "ava", "jo"], at: "Dante", of: stops, in: back, adding: [jo, ava])),
                       ["Dante": ["sam", "ava", "jo"], "Smalls": ["sam", "ava"], "Insa": ["sam", "ava"]])
    }

    func testThePlaceCanBeJustYouButNobodyLosesTheirLastOne() {
        var tags = PlacePeople.setting([], at: "Dante", of: stops, in: [NightTag(friend: sam, stopId: nil)])
        XCTAssertEqual(at(tags)["Dante"], [])
        tags = PlacePeople.setting([], at: "Smalls", of: stops, in: tags)
        let night = NightPlaces(places: stops.map { .init(id: $0, name: $0) }, people: [sam], there: at(tags))
        XCTAssertTrue(night.canComeOff("SAM", "Dante", in: night.there))
        XCTAssertFalse(night.canComeOff("sam", "Insa", in: night.there))
    }

    func testBeforeTheNightIsSaved() {
        let missing: [Set<String>] = [["sam"], [], ["sam"]]
        XCTAssertEqual((0..<3).map { PlacePeople.isAt($0, "Sam", missing: missing) }, [false, true, false])
        // The one place they were at is taken off: they're on the night still, so at all of it.
        XCTAssertTrue(PlacePeople.isAt(0, "sam", missing: [["sam"], ["sam"]]))
    }

    func testWhoWouldGoWithAPlace() {
        let was: [String: Set<String>] = ["Dante": ["sam", "ava"], "Smalls": ["ava"]]
        XCTAssertEqual(PlacePeople.stranded(was: was, left: ["Smalls"]), ["sam"])
        XCTAssertEqual(PlacePeople.stranded(was: was, left: ["Dante"]), [])
    }

    // MARK: With friends' nights in it

    /// Your Dante and Smalls, and Employees Only, which only Jo has. Jo logged Dante too; Sam is on your night,
    /// and Ava only on Jo's, who has her at Smalls.
    private let shown = OverlapNight(
        nightId: "n", title: "", date: "2026-12-19", ownerId: "me",
        people: [OverlapPerson(id: "me", name: "Me", isMe: true), OverlapPerson(id: "jo", name: "Jo Park"),
                 OverlapPerson(id: "sam", name: "Sam", hasOwnNight: false), OverlapPerson(id: "ava", name: "Ava", hasOwnNight: false)],
        stops: [OverlapStop(id: "a", name: "Dante", peopleIds: ["me", "jo", "sam"], isOnMyNight: true, myStopId: "Dante"),
                OverlapStop(id: "b", name: "Smalls", peopleIds: ["me", "jo", "sam", "ava"], isOnMyNight: true, myStopId: "Smalls"),
                OverlapStop(id: "c", name: "Employees Only", peopleIds: ["jo"])]).display(for: "me")
    private let said = [PlaceSaid(stopId: "Dante", who: "JO", night: "jo"), PlaceSaid(stopId: "Smalls", who: "ava", night: "jo"),
                        PlaceSaid(stopId: "Smalls", who: "jo", night: "jo")]

    private func linked(_ tags: [NightTag], said: [PlaceSaid]?) -> NightPlaces {
        NightPlaces(places: ["Dante", "Smalls"].map { .init(id: $0, name: $0) }, tags: tags, linked: shown, said: said)
    }
    private func person(_ id: String, _ n: NightPlaces) throws -> SBFriend { try XCTUnwrap(n.people.first { $0.id.lowercased() == id }) }

    func testWhatAnotherNightSaysStays() throws {
        let n = linked([NightTag(friend: sam, stopId: nil)], said: said)
        XCTAssertEqual(n.people.map { $0.id.lowercased() }, ["sam", "jo", "ava"])
        XCTAssertEqual(n.there, ["Dante": ["sam", "jo"], "Smalls": ["sam", "jo", "ava"]])
        XCTAssertEqual(n.stays(try person("jo", n), at: n.places[0])?.why, "Jo has Dante on their own night.")
        XCTAssertEqual(n.stays(try person("ava", n), at: n.places[1])?.why, "Ava is at Smalls on Jo's night.")
        XCTAssertEqual(n.stays(try person("ava", n), at: n.places[1])?.short, "Jo's night")
        XCTAssertNil(n.stays(try person("sam", n), at: n.places[0]), "yours to say")
        XCTAssertNil(n.stays(try person("ava", n), at: n.places[0]), "not there, so a tap puts her there")
    }

    /// Nobody is tagged for what another night says: that would put them on yours and tell them so.
    func testOnlyYourOwnChangesAreSent() {
        let n = linked([NightTag(friend: sam, stopId: nil)], said: said)
        XCTAssertEqual(n.toSave(n.there), [:])
        var now = n.there
        now["Smalls"]?.remove("sam")
        XCTAssertEqual(n.toSave(now), ["Smalls": []])
        now["Dante"]?.insert("ava")
        XCTAssertEqual(n.toSave(now), ["Dante": ["sam", "ava"], "Smalls": []])
    }

    /// You tagged Jo as well. She's still sent as there, or she'd lose that tag.
    func testSomeoneOnBothNightsKeepsYourTag() {
        let jo = SBFriend(id: "jo", username: "jo", displayName: "Jo Park", avatarUrl: nil)
        let n = linked([NightTag(friend: sam, stopId: nil), NightTag(friend: jo, stopId: nil)], said: said)
        var now = n.there
        now["Dante"]?.remove("sam")
        XCTAssertEqual(n.toSave(now), ["Dante": ["jo"]])
    }

    func testComingOffCountsYourNightAlone() {
        // Sam's only tag is Dante. At Smalls he's there by Jo's word, which doesn't keep him on yours.
        let n = linked([NightTag(friend: sam, stopId: "Dante")], said: said + [PlaceSaid(stopId: "Smalls", who: "sam", night: "jo")])
        XCTAssertEqual(n.there["Smalls"]?.contains("sam"), true)
        XCTAssertFalse(n.canComeOff("sam", "Dante", in: n.there))
        XCTAssertTrue(n.canComeOff("ava", "Dante", in: n.there), "only on Jo's night: put here and taken off again")
    }

    /// What they say couldn't be read: whoever could be there by another night stays.
    func testUnreadMeansItStays() throws {
        let n = linked([NightTag(friend: sam, stopId: nil)], said: nil)
        XCTAssertEqual(n.there, ["Dante": ["sam", "jo"], "Smalls": ["sam", "jo", "ava"]])
        XCTAssertNotNil(n.stays(try person("jo", n), at: n.places[0]))
        XCTAssertNotNil(n.stays(try person("ava", n), at: n.places[1]))
        XCTAssertNil(n.stays(try person("sam", n), at: n.places[0]))
    }

    func testTheRouteAgreesWithTheSheetAtOnce() {
        let n = linked([NightTag(friend: sam, stopId: "Dante")], said: said)
        let now = n.route(shown)
        XCTAssertEqual(now.stops.map { Set($0.peopleIds) }, [["me", "jo", "sam"], ["me", "jo", "ava"], ["jo"]])
        XCTAssertNotEqual(now.story(at: 1), shown.story(at: 1), "the grey lines are worked out again")
        XCTAssertEqual(linked([NightTag(friend: sam, stopId: nil)], said: said).route(shown), shown)
        // Someone added since the server was asked.
        let leo = SBFriend(id: "LEO", username: "leo", displayName: "Leo", avatarUrl: nil)
        let more = linked([NightTag(friend: sam, stopId: nil), NightTag(friend: leo, stopId: "Smalls")], said: said).route(shown)
        XCTAssertEqual(more.people(at: more.stops[1]).map(\.name).last, "Leo")
        XCTAssertFalse(more.stops[0].peopleIds.contains("leo"))
    }

    /// Put on the night as a whole while lists of who was where still wait: at every one of them.
    func testSomeoneAddedJoinsTheListsStillWaiting() {
        var night = OutboxNight(ownerId: "me", evening: Evening(id: "n", title: "", person: "", date: "2026-12-19", stopIds: ["Dante", "Smalls"]),
                                stops: ["Dante", "Smalls"].map { Venue(id: $0, name: $0, category: .drinks, eveningId: "n", bucket: .loved) },
                                createdAt: Date(timeIntervalSince1970: 1))
        night.setStopPeople([OutboxStopPeople(stopId: "Dante", userIds: ["sam"]), OutboxStopPeople(stopId: "Smalls", userIds: [])])
        night.joinStopPeople(["ava", "SAM"])
        XCTAssertEqual(night.stopPeople.map { Set($0.userIds.map { $0.lowercased() }) }, [["sam", "ava"], ["sam", "ava"]])
        XCTAssertEqual(night.stopPeople[0].userIds.count, 2, "once each")
    }

    func testWords() {
        XCTAssertEqual(PlacePeople.wholeNight(["Leo"]), "Leo isn’t on Lore yet, so they’re on the whole night.")
        XCTAssertEqual(PlacePeople.wholeNight(["Leo", "Mia"]), "Leo and Mia aren’t on Lore yet, so they’re on the whole night.")
        XCTAssertNil(PlacePeople.wholeNight([]))
        XCTAssertEqual(PlacePeople.spoken("Dante", names: ["Sam", "Ava"]), "At Dante: Sam and Ava")
        XCTAssertEqual(PlacePeople.spoken("Dante", names: []), "At Dante: just you")
    }

    /// A draft kept before this has nobody missing, and one with someone missing keeps it.
    func testADraftKeepsWhoWasntThere() throws {
        let stop = LogDraftStop(tmpId: "1", name: "Dante", category: .drinks, timeMinutes: 1200, notHere: ["sam"])
        XCTAssertEqual(try JSONDecoder().decode(LogDraftStop.self, from: JSONEncoder().encode(stop)).notHere, ["sam"])
        let old = LogDraftStop(tmpId: "1", name: "Dante", category: .drinks, timeMinutes: 1200)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(old), encoding: .utf8))
        XCTAssertFalse(json.contains("notHere"))
    }
}
