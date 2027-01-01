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
                       "nobody comes on the night here")
    }

    func testThePlaceCanBeJustYouButNobodyLosesTheirLastOne() {
        var tags = PlacePeople.setting([], at: "Dante", of: stops, in: [NightTag(friend: sam, stopId: nil)])
        XCTAssertEqual(at(tags)["Dante"], [])
        tags = PlacePeople.setting([], at: "Smalls", of: stops, in: tags)
        XCTAssertTrue(PlacePeople.isElsewhere("SAM", than: "Dante", in: at(tags)))
        XCTAssertFalse(PlacePeople.isElsewhere("sam", than: "Insa", in: at(tags)))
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

    private func night(people: [OverlapPerson], at places: [[String]]) -> OverlapNight {
        OverlapNight(nightId: "n", title: "", date: "2026-12-19", ownerId: "me", people: people, stops: places.enumerated().map {
            OverlapStop(id: "row\($0)", name: stops[$0], peopleIds: $1, myStopId: stops[$0])
        })
    }

    /// Jo logged Dante herself and isn't tagged: what's sent for Dante has to name her, or the nights come apart.
    func testAFriendThereFromTheirOwnNightIsKept() {
        let n = night(people: [OverlapPerson(id: "me", name: "Me", isMe: true), OverlapPerson(id: "jo", name: "Jo"),
                               OverlapPerson(id: "sam", name: "Sam"), OverlapPerson(id: "x", name: "", isPrivateCopy: true)],
                      at: [["me", "jo", "sam", "x"], ["me", "sam"]])
        XCTAssertEqual(PlacePeople.linkedOnly(n, tagged: ["SAM"]), ["dante": ["jo"]])
    }

    func testTheRouteShowsAChangeAtOnce() {
        let shown = night(people: [OverlapPerson(id: "me", name: "Me", isMe: true), OverlapPerson(id: "jo", name: "Jo"),
                                   OverlapPerson(id: "sam", name: "Sam", hasOwnNight: false)],
                          at: [["me", "jo", "sam"], ["me", "sam"]]).display(for: "me")
        let now = shown.setting(places: ["Dante": [], "Smalls": ["sam"]], tagged: ["Sam"])
        XCTAssertEqual(now.stops.map { Set($0.peopleIds) }, [["me", "jo"], ["me", "sam"]])
        XCTAssertEqual(shown.setting(places: ["Dante": ["sam"], "Smalls": ["sam"]], tagged: ["sam"]).stops.map { Set($0.peopleIds) },
                       shown.stops.map { Set($0.peopleIds) })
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
