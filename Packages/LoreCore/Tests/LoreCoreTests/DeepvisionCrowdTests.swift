import XCTest
@testable import LoreCore

/// Deepvision's crowd and friends hints (DeepvisionCrowd.swift): what's asked, what comes back,
/// who's offered as a tag, and how the crowd and the friends' venue count in a guess. Made-up people.
final class DeepvisionCrowdTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: Same stop

    func testOverlapIsCloseByAtAboutTheSameTime() {
        func overlaps(_ meters: Double, _ theirs: Int) -> Bool {
            ColocationRules.overlaps(meters: meters, theirs: theirs, from: 22 * 60, to: 23 * 60 + 30)
        }
        XCTAssertTrue(overlaps(10, 22 * 60 + 10))
        XCTAssertTrue(overlaps(50, 21 * 60), "they got there an hour before")
        XCTAssertTrue(overlaps(0, 30), "half past midnight, an hour after you left")
        XCTAssertFalse(overlaps(51, 22 * 60 + 10), "next door but one")
        XCTAssertFalse(overlaps(10, 20 * 60 + 59))
        XCTAssertFalse(overlaps(10, 31))
        XCTAssertTrue(ColocationRules.overlaps(meters: 5, theirs: 15, from: 23 * 60 + 30, to: 60), "across midnight")
    }

    // MARK: The venue they agree on

    private func vote(_ who: String, _ venue: String, own: Bool = true, photo: Bool = false, ranked: Bool = false,
                      picked: Bool? = nil, accuracy: Double? = nil) -> FriendStopVote {
        FriendStopVote(userId: who, venue: venue, ownNight: own, hasPhoto: photo, ranked: ranked, pickedByHand: picked,
                       fixAccuracy: accuracy)
    }

    func testTheConfidentVenueWins() {
        XCTAssertNil(ColocationRules.consensus([]))
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy")]),
                       VenueConsensus(name: "Attaboy", people: 1, confident: false, weight: 2))
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy", ranked: true), vote("kai", "Corner Tap", own: false)]),
                       VenueConsensus(name: "Attaboy", people: 1, confident: false, weight: 3), "a copied night weighs less")
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy"), vote("kai", "attaboy "), vote("lee", "Corner Tap", ranked: true)]),
                       VenueConsensus(name: "Attaboy", people: 2, confident: true, weight: 2), "two friends, spelled differently")
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy", photo: true)])?.confident, true, "one, with a photo there")
    }

    func testAHandPickedPlaceOrAClearFixOutweighsAGuess() {
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy", picked: true), vote("kai", "Corner Tap")])?.name, "Attaboy")
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy", accuracy: 90), vote("kai", "Corner Tap", accuracy: 8)])?.name,
                       "Corner Tap", "outdoors, with a clear fix")
        XCTAssertNil(ColocationRules.consensus([vote("mia", "Attaboy", accuracy: -1), vote("kai", "Corner Tap")]),
                     "an invalid accuracy is no accuracy")
    }

    func testATieSaysNothingAndNobodyVotesTwice() {
        XCTAssertNil(ColocationRules.consensus([vote("mia", "Attaboy"), vote("kai", "Corner Tap")]))
        XCTAssertEqual(ColocationRules.consensus([vote("mia", "Attaboy"), vote("mia", "Attaboy")])?.people, 1)
        XCTAssertNil(ColocationRules.consensus([vote("mia", "  ")]))
    }

    /// The group shares its surest member: one friend's clean match rides along as the best vote.
    func testTheGroupCarriesItsStrongestVote() throws {
        let pooled = try XCTUnwrap(ColocationRules.consensus([vote("mia", "Attaboy"),
                                                              vote("kai", "Attaboy", photo: true, ranked: true)]))
        XCTAssertEqual(pooled.weight, 4)
        XCTAssertTrue(pooled.strongVote)
        XCTAssertFalse(VenueConsensus(name: "Attaboy", people: 2, confident: true, weight: 2).strongVote)
        XCTAssertGreaterThan(pooled.boost, VenueConsensus(name: "Attaboy", people: 2, confident: true, weight: 2).boost)
        XCTAssertGreaterThan(VenueConsensus(name: "Attaboy", people: 2, confident: true).boost, VenueConsensus(name: "Attaboy").boost)
        XCTAssertLessThan(pooled.boost, PlaceGuess.correctionBoost, "your own correction still wins")
    }

    // MARK: Asking and answering

    func testTheQuestionIsRoundedBatchedAndInLocalTime() throws {
        let stop = try XCTUnwrap(DeepvisionCrowdQuery.Stop(key: "s1", latitude: 40.719123, longitude: -73.991077,
                                                           arrival: at(6, 0, 30), departure: at(6, 1, 45), calendar: cal))
        XCTAssertEqual(stop.latitude, 40.7191)
        XCTAssertEqual(stop.longitude, -73.9911)
        XCTAssertEqual(stop.nightDate, "2026-12-05", "half past midnight is still Saturday night")
        XCTAssertEqual([stop.fromMinutes, stop.toMinutes], [30, 105])
        XCTAssertNil(DeepvisionCrowdQuery.Stop(key: "x", latitude: 0, longitude: 0, arrival: at(5, 22), calendar: cal),
                     "0,0 is no place")
        XCTAssertEqual(DeepvisionCrowdQuery.Stop(key: "x", latitude: 40, longitude: -73, arrival: at(5, 22), calendar: cal)?.toMinutes,
                       22 * 60)

        let query = DeepvisionCrowdQuery([stop])
        let sent = try JSONSerialization.data(withJSONObject: query.body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(Array(json.keys), ["p_stops"], "one argument: the whole night in one call")
        let first = try XCTUnwrap((json["p_stops"] as? [[String: Any]])?.first)
        XCTAssertEqual(first.keys.sorted(), ["date", "from_minutes", "key", "lat", "lng", "to_minutes"])
        XCTAssertEqual(first["key"] as? String, "s1")

        let many = (0..<20).compactMap {
            DeepvisionCrowdQuery.Stop(key: "s\($0)", latitude: 40.7, longitude: -74, arrival: at(5, 22), calendar: cal)
        }
        XCTAssertEqual(DeepvisionCrowdQuery(many).stops.count, DeepvisionCrowdQuery.maxStops)
    }

    func testTheAnswerDecodesByStopAndAnythingElseIsNothing() {
        let json = """
        [{"key": "s1",
          "crowd": [{"name": "Attaboy", "category": "Drinks", "latitude": 40.719, "longitude": -73.991, "strength": 2, "friends": 1}],
          "friends": [{"user_id": "u1", "username": "mia", "display_name": "Mia", "avatar_url": null, "at_venue": true}],
          "venue": {"name": "Attaboy", "category": "Drinks", "people": 1, "confident": false, "weight": 4}},
         {"key": "s2", "crowd": [], "friends": [], "venue": null}]
        """
        let found = DeepvisionCrowd.decodingBatch(Data(json.utf8))
        XCTAssertEqual(found.keys.sorted(), ["s1", "s2"])
        XCTAssertEqual(found["s1"], DeepvisionCrowd(
            venues: [CrowdVenue(name: "Attaboy", category: "Drinks", latitude: 40.719, longitude: -73.991, strength: 2, friends: 1)],
            friends: [ColocatedFriend(userId: "u1", username: "mia", displayName: "Mia")],
            consensus: VenueConsensus(name: "Attaboy", weight: 4)))
        XCTAssertEqual(found["s2"], DeepvisionCrowd.none)
        XCTAssertTrue(found["s2"]?.isEmpty ?? false)
        XCTAssertEqual(DeepvisionCrowd.decodingBatch(Data(#"{"code": "PGRST202", "message": "not found"}"#.utf8)), [:],
                       "before the migration is applied")
        XCTAssertEqual(DeepvisionCrowd.decodingBatch(Data()), [:])
        XCTAssertEqual(DeepvisionCrowd.decodingBatch(Data(#"[{"key": "s1"}]"#.utf8)), ["s1": .none], "a stop with nothing known")
    }

    // MARK: Tags to offer

    func testSuggestedTagsFollowTheStopsPlace() {
        let mia = ColocatedFriend(userId: "u1", username: "mia"), kai = ColocatedFriend(userId: "u2", username: "kai", atVenue: false)
        let found = DeepvisionCrowd(friends: [mia, kai, mia], consensus: VenueConsensus(name: "Attaboy"))
        XCTAssertEqual(found.suggestedTags(place: "Attaboy"), [mia, kai], "each once")
        XCTAssertEqual(found.suggestedTags(place: "Attaboy", alreadyTagged: ["u1"]), [kai])
        XCTAssertEqual(found.suggestedTags(place: "Corner Tap"), [kai], "Mia was next door at Attaboy")
        XCTAssertEqual(found.suggestedTags(place: nil), [mia, kai], "no place yet")
        XCTAssertEqual(DeepvisionCrowd(friends: [mia, kai]).suggestedTags(place: "Corner Tap"), [mia, kai])
        XCTAssertEqual(DeepvisionCrowd.none.suggestedTags(place: "Attaboy"), [])
    }

    /// Faces in the photos back the friends Lore found: the same faces in two photos, and a friend
    /// who logged this venue, is a likely tag. Anyone else is a maybe.
    func testFacesInThePhotosMakeAFriendAtTheVenueALikelyTag() {
        let mia = ColocatedFriend(userId: "u1", username: "mia"), kai = ColocatedFriend(userId: "u2", username: "kai", atVenue: false)
        let crowd = DeepvisionCrowd(friends: [mia, kai], consensus: VenueConsensus(name: "Attaboy"))
        let alone = Deepvision.tagSuggestions(DeepvisionSignals(crowd: crowd), place: "Attaboy")
        XCTAssertEqual(alone.map(\.friend), [mia, kai])
        XCTAssertEqual(alone.map(\.isLikely), [false, false], "no faces in the photos: maybes")
        let together = Deepvision.tagSuggestions(DeepvisionSignals(crowd: crowd, companions: 2), place: "Attaboy")
        XCTAssertEqual(together.map(\.isLikely), [true, false], "Kai logged somewhere else")
        XCTAssertEqual(Deepvision.tagSuggestions(DeepvisionSignals(companions: 2), place: "Attaboy"), [], "nobody found: nobody offered")
    }

    // MARK: The guess

    private let spot = (lat: 40.7191, lon: -73.9910)
    private func place(_ name: String, east: Double) -> ImportPlace {
        ImportPlace(name: name, category: .drinks, latitude: spot.lat,
                    longitude: spot.lon + east / (111_320 * cos(spot.lat * .pi / 180)))
    }
    private func first(_ candidates: [ImportPlace], _ crowd: DeepvisionCrowd?) -> String? {
        PlaceGuess.rank(candidates, at: StopFix(latitude: spot.lat, longitude: spot.lon, accuracy: 20), hour: 22,
                        clues: StopClues(crowd: crowd), radius: 120, allowsOther: false).first?.place.name
    }

    func testTheFriendsVenueIsPreferredAndNobodyChangesNothing() {
        let near = place("Corner Tap", east: 5), theirs = place("Attaboy", east: 35)
        func friends(_ venue: VenueConsensus?) -> DeepvisionCrowd { DeepvisionCrowd(consensus: venue) }
        XCTAssertEqual(first([near, theirs], nil), "Corner Tap", "no answer: the guess as it was")
        XCTAssertEqual(first([near, theirs], DeepvisionCrowd.none), "Corner Tap")
        XCTAssertEqual(first([near, theirs], friends(VenueConsensus(name: "Attaboy"))), "Attaboy")
        XCTAssertEqual(first([near, theirs], friends(VenueConsensus(name: "Somewhere Else", people: 3, confident: true))), "Corner Tap",
                       "a name with no place on the map is never added")
    }

    /// Dense block: two bars the same distance away. The one Lore's crowd goes to wins, and more
    /// so when your friends have logged it.
    func testTheCrowdBreaksATieOnADenseBlock() {
        let a = place("Corner Tap", east: 18), b = place("Attaboy", east: -18)
        func crowd(strength: Int, friends: Int = 0) -> DeepvisionCrowd {
            DeepvisionCrowd(venues: [CrowdVenue(name: "attaboy", category: "Drinks", latitude: 40.719, longitude: -73.991,
                                                strength: strength, friends: friends)])
        }
        XCTAssertEqual(first([a, b], crowd(strength: 1)), "Attaboy", "the rounded pin still finds its place by name")
        XCTAssertGreaterThan(CrowdVenue(name: "x", latitude: 0, longitude: 0, strength: 3).boost,
                             CrowdVenue(name: "x", latitude: 0, longitude: 0, strength: 1).boost)
        XCTAssertGreaterThan(CrowdVenue(name: "x", latitude: 0, longitude: 0, strength: 1, friends: 2).boost,
                             CrowdVenue(name: "x", latitude: 0, longitude: 0, strength: 1).boost)
        XCTAssertEqual(CrowdVenue(name: "x", latitude: 0, longitude: 0, strength: 0, friends: 0).boost, 0)
        XCTAssertEqual(CrowdVenue(name: "x", latitude: 0, longitude: 0, strength: 9, friends: 9).boost,
                       Deepvision.crowdBoost[2] + Deepvision.friendsBeenBoost[1], "buckets top out")
        // Popularity is a nudge, not a verdict: it never beats being clearly at the other place.
        let here = place("Corner Tap", east: 2), far = place("Attaboy", east: 60)
        XCTAssertEqual(first([here, far], crowd(strength: 3)), "Corner Tap")
    }

    /// A place the crowd logged joins the candidates, so the scorer can pick somewhere Apple Maps
    /// didn't return. Its pin is rounded, so it counts as vaguer.
    func testACrowdPlaceJoinsTheCandidates() {
        let near = place("Corner Tap", east: 40)
        let crowd = DeepvisionCrowd(venues: [CrowdVenue(name: "Attaboy", category: "Drinks", latitude: 40.719, longitude: -73.991,
                                                        strength: 3, friends: 2)])
        let ranked = PlaceGuess.rank([near], at: StopFix(latitude: spot.lat, longitude: spot.lon, accuracy: 20), hour: 22,
                                     clues: StopClues(crowd: crowd), radius: 120, allowsOther: false)
        XCTAssertEqual(Set(ranked.map(\.place.name)), ["Corner Tap", "Attaboy"])
        XCTAssertEqual(ranked.first { $0.place.name == "Attaboy" }?.place.category, .drinks)
        let far = DeepvisionCrowd(venues: [CrowdVenue(name: "Uptown", category: "Drinks", latitude: 40.75, longitude: -73.98, strength: 3)])
        XCTAssertEqual(first([near], far), "Corner Tap", "a crowd place blocks away isn't a candidate")
    }
}
