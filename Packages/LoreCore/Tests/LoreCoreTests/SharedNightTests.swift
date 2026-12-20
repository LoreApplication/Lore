import XCTest
@testable import LoreCore

/// Overlapping nights: decoding `shared_night`, the per-stop people rule, the top-5 rank rule
/// and the lanes layout (SharedNightPayload.swift).
final class SharedNightTests: XCTestCase {

    // The mockup night from Rae's side: Sam was at four stops, Ben at two, Rae at three of
    // her own plus Pacha with Maya, and one private copy.
    private let json = #"""
    {"night_id":"n-rae","date":"2026-12-12","owner_id":"rae","title":"Mom, then Pacha","partial":false,
     "people":[
       {"user_id":"rae","username":"rae","name":"Rae","avatar_url":null,"is_me":true,"night_id":"n-rae","rank_position":2,"ranked":true,"ranked_count":24,"is_private":false},
       {"user_id":"sam","username":"sam","name":"Sam","avatar_url":"https://x/s.jpg","is_me":false,"night_id":"n-sam","rank_position":1,"ranked":true,"is_private":false},
       {"user_id":"ben","username":"ben","name":null,"avatar_url":null,"is_me":false,"night_id":"n-ben","rank_position":null,"ranked":true,"is_private":false},
       {"user_id":"maya","username":"maya","name":"Maya","avatar_url":null,"is_me":false,"night_id":null,"rank_position":null,"ranked":false,"is_private":false},
       {"user_id":null,"username":null,"name":null,"avatar_url":null,"is_me":false,"night_id":null,"rank_position":null,"ranked":false,"is_private":true}],
     "stops":[
       {"id":"g-dante","stop_id":"s1","name":"Dante","area":"West Village","category":"Drinks","subtype":null,"time_minutes":1230,"latitude":40.73,"longitude":-74.0,"place_kind":"venue","people":["sam","ben"],"mine":false,"add_source_stop_id":null,"added_by":"sam"},
       {"id":"g-pis","stop_id":"s2","name":"Bar Pisellino","area":"West Village","category":"Drinks","subtype":null,"time_minutes":1360,"latitude":40.73,"longitude":-74.0,"place_kind":"venue","people":["rae","sam","ben"],"mine":true,"add_source_stop_id":null,"added_by":"sam"},
       {"id":"g-kemi","stop_id":"s3","name":null,"area":"Bed-Stuy","category":"Other","subtype":null,"time_minutes":1400,"latitude":null,"longitude":null,"place_kind":"private","people":["rae","sam"],"mine":false,"add_source_stop_id":"s3","added_by":"sam"},
       {"id":"g-pacha","stop_id":"s4","name":"Pacha","area":null,"category":"Club","subtype":null,"time_minutes":75,"latitude":40.77,"longitude":-73.99,"place_kind":"venue","people":["rae","maya"],"mine":true,"add_source_stop_id":null,"added_by":"rae"}],
     "lanes":[
       {"user_id":"rae","stops":["g-pis","g-kemi","g-pacha"]},
       {"user_id":"sam","stops":["g-dante","g-pis","g-kemi"]},
       {"user_id":"ben","stops":["g-dante","g-pis"]},
       {"user_id":"maya","stops":["g-pacha"]}],
     "more_people":0,"more_stops":0}
    """#

    private func night() throws -> SharedNightPayload {
        try JSONDecoder().decode(SharedNightPayload.self, from: Data(json.utf8))
    }

    // MARK: Decoding

    func testDecodesTheServerShape() throws {
        let n = try night()
        XCTAssertEqual(n.nightId, "n-rae")
        XCTAssertEqual(n.title, "Mom, then Pacha")
        XCTAssertFalse(n.partial)
        XCTAssertEqual(n.people.count, 5)
        XCTAssertEqual(n.namedPeople.map(\.shownName), ["Rae", "Sam", "ben", "Maya"], "no name falls back to username")
        XCTAssertEqual(n.anonymousCount, 1)
        XCTAssertEqual(n.people.last?.shownName, compareAnonymousName)
        XCTAssertEqual(n.people[0].rankedCount, 24)
        XCTAssertTrue(n.people[0].hasOwnNight)
        XCTAssertFalse(n.people[3].hasOwnNight, "no night_id and no has_own_night: false")
        XCTAssertTrue(n.people[0].isMe)
        XCTAssertEqual(n.stops.map(\.id), ["g-dante", "g-pis", "g-kemi", "g-pacha"])
        XCTAssertEqual(n.stops[0].addedBy, "sam")
        XCTAssertEqual(n.stops[1].people, ["rae", "sam", "ben"])
        XCTAssertTrue(n.stops[1].mine)
        XCTAssertEqual(n.stops[2].addSourceStopId, "s3")
        XCTAssertEqual(n.lanes.first?.stops, ["g-pis", "g-kemi", "g-pacha"])
    }

    func testMissingOptionalKeysDecodeToDefaults() throws {
        let n = try JSONDecoder().decode(SharedNightPayload.self, from: Data(#"{"night_id":"x"}"#.utf8))
        XCTAssertEqual(n, SharedNightPayload(nightId: "x", people: [], stops: [], lanes: []))
    }

    func testAddedToMyNightDecodes() throws {
        let rows = try JSONDecoder().decode(AddedToMyNight.self, from: Data(
            #"{"night_id":"n1","stop_id":"s1","date":"2026-12-12","night_created":true,"stop_created":false}"#.utf8))
        XCTAssertEqual(rows, AddedToMyNight(nightId: "n1", stopId: "s1", date: "2026-12-12",
                                            nightCreated: true, stopCreated: false))
    }

    // MARK: Private places

    func testPrivatePlaceLabel() throws {
        let n = try night()
        XCTAssertTrue(n.stops[2].isPrivatePlace)
        XCTAssertEqual(n.stops[2].placeLabel, "A private place in Bed-Stuy")
        XCTAssertEqual(n.stops[1].placeLabel, "Bar Pisellino")
        XCTAssertEqual(privatePlaceLabel(area: nil), "A private place")
        XCTAssertEqual(privatePlaceLabel(area: "  "), "A private place")
    }

    // MARK: People per stop

    func testWholeNightTagMeansEveryStop() {
        let tags = [StopTag(userId: "ben", stopId: nil)]
        XCTAssertEqual(peopleAtStop(tags: tags, stopId: "s1"), ["ben"])
        XCTAssertEqual(peopleAtStop(tags: tags, stopId: "s2"), ["ben"])
    }

    func testAnyPerStopTagLimitsThePersonToThoseStops() {
        let tags = [StopTag(userId: "ben", stopId: nil), StopTag(userId: "ben", stopId: "s2"),
                    StopTag(userId: "maya", stopId: nil)]
        XCTAssertEqual(peopleAtStop(tags: tags, stopId: "s1"), ["maya"], "Ben has a per-stop tag elsewhere")
        XCTAssertEqual(peopleAtStop(tags: tags, stopId: "s2"), ["ben", "maya"])
    }

    func testPeopleAtStopIgnoresCaseAndDuplicates() {
        let tags = [StopTag(userId: "BEN", stopId: "S1"), StopTag(userId: "ben", stopId: "s1")]
        XCTAssertEqual(peopleAtStop(tags: tags, stopId: "s1"), ["BEN"])
        XCTAssertEqual(peopleAtStop(tags: [], stopId: "s1"), [])
    }

    // MARK: Top-10 rule (Noah, Dec 19 2026; was top 5)

    func testTopTenRuleFromRankIndex() {
        XCTAssertEqual(SharedRank(rankIndex: 0, isMe: false), .position(1))
        XCTAssertEqual(SharedRank(rankIndex: 4, isMe: false), .position(5))
        XCTAssertEqual(SharedRank(rankIndex: 5, isMe: false), .position(6), "6th: inside the top 10 now")
        XCTAssertEqual(SharedRank(rankIndex: 9, isMe: false), .position(10), "10th: the last one shown")
        XCTAssertEqual(SharedRank(rankIndex: 10, isMe: false), .ranked, "11th: outside the top 10")
        XCTAssertEqual(SharedRank(rankIndex: 23, isMe: true), .position(24), "your own place always shows")
        XCTAssertEqual(SharedRank(rankIndex: nil, bucket: "fine", isMe: false), .ranked)
        XCTAssertEqual(SharedRank(rankIndex: nil, isMe: false), .notRanked)
    }

    func testTopTenRuleFromServerRows() throws {
        let n = try night()
        XCTAssertEqual(n.people.map { SharedRank(person: $0).label },
                       ["#2", "#1", "Ranked", nil, nil])
        // A position outside the top 10 for someone else is never shown, whatever the server sent.
        XCTAssertEqual(SharedRank(person: SharedNightPayloadPerson(userId: "x", rankPosition: 11, ranked: true)), .ranked)
        XCTAssertEqual(SharedRank(person: SharedNightPayloadPerson(userId: "x", rankPosition: 9, ranked: true)), .position(9))
    }

    // MARK: Lanes

    func testPathsDifferShowsLanes() throws {
        let n = try night()
        XCTAssertTrue(sharedNightPathsDiffer(n))
        guard case .lanes(let lanes, let more) = sharedNightLayout(n) else { return XCTFail("expected lanes") }
        XCTAssertEqual(lanes.map(\.userId), ["rae", "sam", "ben", "maya"],
                       "you first, then most stops shared with you (Sam 2, Ben 1, Maya 1 in server order)")
        XCTAssertEqual(more, 1, "the anonymous person counts in +N more")
    }

    func testSamePathsIsAPlainRoute() {
        let stops = [SharedNightPayloadStop(id: "a", stopId: "a", name: "A", people: ["me", "sam"]),
                     SharedNightPayloadStop(id: "b", stopId: "b", name: "B", people: ["me", "sam"])]
        let n = SharedNightPayload(nightId: "n",
                            people: [SharedNightPayloadPerson(userId: "me", isMe: true), SharedNightPayloadPerson(userId: "sam")],
                            stops: stops,
                            lanes: [SharedNightPayloadLane(userId: "me", stops: ["a", "b"]),
                                    SharedNightPayloadLane(userId: "sam", stops: ["b", "a"])])
        XCTAssertFalse(sharedNightPathsDiffer(n), "same stops in any order: same path")
        XCTAssertEqual(sharedNightLayout(n), .route)
    }

    func testOnePersonIsAPlainRoute() {
        let n = SharedNightPayload(nightId: "n", people: [SharedNightPayloadPerson(userId: "me", isMe: true)],
                            stops: [SharedNightPayloadStop(id: "a", stopId: "a", name: "A", people: ["me"])],
                            lanes: [SharedNightPayloadLane(userId: "me", stops: ["a"])])
        XCTAssertEqual(sharedNightLayout(n), .route)
    }

    func testAtMostFiveLanesPlusMore() {
        let ids = ["me", "p1", "p2", "p3", "p4", "p5", "p6", "p7"]
        let stops = [SharedNightPayloadStop(id: "a", stopId: "a", name: "A", people: ids),
                     SharedNightPayloadStop(id: "b", stopId: "b", name: "B", people: ["me", "p7"])]
        let people = ids.map { SharedNightPayloadPerson(userId: $0, isMe: $0 == "me") }
        let n = SharedNightPayload(nightId: "n", people: people, stops: stops,
                            lanes: ids.map { SharedNightPayloadLane(userId: $0, stops: $0 == "me" || $0 == "p7" ? ["a", "b"] : ["a"]) },
                            morePeople: 2)
        guard case .lanes(let lanes, let more) = sharedNightLayout(n) else { return XCTFail("expected lanes") }
        XCTAssertEqual(lanes.count, 5)
        XCTAssertEqual(lanes.map(\.userId), ["me", "p7", "p1", "p2", "p3"], "p7 shares two stops with you")
        XCTAssertEqual(more, 3 + 2, "three left out here, two past the server's cap")
    }

    func testLanesFallBackToStopPeopleWhenLanesAreMissing() {
        let n = SharedNightPayload(nightId: "n",
                            people: [SharedNightPayloadPerson(userId: "me", isMe: true), SharedNightPayloadPerson(userId: "sam")],
                            stops: [SharedNightPayloadStop(id: "a", stopId: "a", name: "A", people: ["me", "sam"]),
                                    SharedNightPayloadStop(id: "b", stopId: "b", name: "B", people: ["sam"])],
                            lanes: [])
        guard case .lanes(let lanes, _) = sharedNightLayout(n) else { return XCTFail("expected lanes") }
        XCTAssertEqual(lanes, [SharedNightPayloadLane(userId: "me", stops: ["a"]), SharedNightPayloadLane(userId: "sam", stops: ["a", "b"])])
    }

    func testLaneStopsFollowRowOrder() {
        let n = SharedNightPayload(nightId: "n",
                            people: [SharedNightPayloadPerson(userId: "me", isMe: true), SharedNightPayloadPerson(userId: "sam")],
                            stops: [SharedNightPayloadStop(id: "a", stopId: "a", name: "A"),
                                    SharedNightPayloadStop(id: "b", stopId: "b", name: "B")],
                            lanes: [SharedNightPayloadLane(userId: "me", stops: ["b", "a", "zz"]),
                                    SharedNightPayloadLane(userId: "sam", stops: ["b"])])
        guard case .lanes(let lanes, _) = sharedNightLayout(n) else { return XCTFail("expected lanes") }
        XCTAssertEqual(lanes.first?.stops, ["a", "b"], "time order, unknown keys dropped")
    }
}
