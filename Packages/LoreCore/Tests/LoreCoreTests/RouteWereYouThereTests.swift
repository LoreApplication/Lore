import XCTest
@testable import LoreCore

/// "I was there" on a shared night's route: which rows offer it, where the stop lands on your night,
/// and the route once it has.
final class RouteWereYouThereTests: XCTestCase {
    private let me = "u-me", sam = "u-sam", ben = "u-ben"

    private func venue(_ id: String, _ name: String, _ time: Int?, lat: Double? = nil, lng: Double? = nil,
                       subtype: String? = nil, bucket: Bucket? = .loved) -> Venue {
        Venue(id: id, name: name, category: .drinks, eveningId: "n", bucket: bucket, subtype: subtype,
              timeMinutes: time, latitude: lat, longitude: lng)
    }

    private func stop(_ id: String, _ name: String, _ time: Int?, _ people: [String], mine: String? = nil,
                      hidden: Bool = false) -> OverlapStop {
        OverlapStop(id: id, name: name, category: .drinks, timeMinutes: time, peopleIds: people,
                    addedBy: people.first, isPrivatePlace: hidden, isOnMyNight: mine != nil, myStopId: mine)
    }

    /// Noah's night: you at the first two, Sam on to Von Bar and a private place.
    private var night: OverlapNight {
        OverlapNight(nightId: "n", title: "Friday", date: "2026-12-18", ownerId: me,
                     people: [OverlapPerson(id: me, name: "Noah", isMe: true),
                              OverlapPerson(id: sam, name: "Sam", nightId: "sams-night")],
                     stops: [stop("r1", "The Spaniard", 20 * 60 + 15, [me, sam], mine: "v1"),
                             stop("r2", "Bayard's Ale House", 21 * 60 + 50, [me, sam], mine: "v2"),
                             stop("r3", "Von Bar", 23 * 60, [sam]),
                             stop("r4", "Kemi's place", 23 * 60 + 15, [sam], hidden: true)])
    }
    private var display: SharedNightDisplay { night.display(for: me) }
    private var mine: [Venue] {
        [venue("v1", "The Spaniard", 20 * 60 + 15), venue("v2", "Bayard's Ale House", 21 * 60 + 50)]
    }

    private func library(_ stops: [Venue]) -> AppDatabase {
        var db = emptyDatabase()
        for v in stops {
            db.items[v.id] = v
            db.catRanks[v.category, default: []].append(v.id)
        }
        db.evenings["n"] = Evening(id: "n", title: "Friday", person: "Sam", date: "2026-12-18", stopIds: stops.map(\.id))
        return db
    }

    private func lines(_ d: SharedNightDisplay, _ i: Int) -> [String] {
        d.story(at: i).map { $0.text(names: d.names($0)) }
    }

    // MARK: When the button shows

    func testOnlyAFriendsStopYouWereNotAtOffersIt() {
        let d = display
        XCTAssertEqual(d.stops.map { RouteWereYouThere.offers($0, on: d, mine: mine, canSave: true) },
                       [false, false, true, false], "yours no, Von Bar yes, a private place never")
        XCTAssertFalse(d.stops.contains { RouteWereYouThere.offers($0, on: d, mine: mine, canSave: false) })
    }

    func testAPlaceAlreadyOnYourNightIsNotOfferedWhateverTheTime() {
        let von = display.stops[2]
        XCTAssertFalse(RouteWereYouThere.offers(von, on: display, mine: mine + [venue("v3", "von bar", 20 * 60)], canSave: true))
        XCTAssertTrue(RouteWereYouThere.offers(von, on: display, mine: mine + [venue("v3", "Smalls", 23 * 60)], canSave: true))
    }

    func testSomeonesPlaceIsNeverOffered() {
        var place = display.stops[2]
        place.subtype = PrivatePlace.subtype
        XCTAssertFalse(RouteWereYouThere.offers(place, on: display, mine: mine, canSave: true))
    }

    func testAHiddenPlaceCarriesNothingAboutWhereItIs() throws {
        var n = night
        n.stops[3].latitude = 40.7
        n.stops[3].longitude = -74
        n.stops[3].subtype = "House party"
        let hidden = try XCTUnwrap(n.display(for: me).stops.last)
        XCTAssertEqual(hidden.name, "A private place")
        XCTAssertNil(hidden.latitude)
        XCTAssertNil(hidden.longitude)
        XCTAssertNil(hidden.subtype)
    }

    func testTheButtonIsActivitysOwn() {
        XCTAssertEqual(RouteWereYouThere.button, "I was there")
        XCTAssertEqual(RouteWereYouThere.spoken(RouteWereYouThere.button, place: "Von Bar"), "I was there, Von Bar")
    }

    // MARK: Where it lands

    func testTheStopKeepsItsPlaceKindAndTime() {
        var von = display.stops[2]
        von.area = "NoHo"
        von.subtype = "Wine bar"
        von.latitude = 40.7255
        von.longitude = -73.9926
        let made = RouteWereYouThere.stop(from: von, id: "new")
        XCTAssertEqual(made, UnsavedStop(id: "new", name: "Von Bar", category: .drinks, subtype: "Wine bar", area: "NoHo",
                                         timeMinutes: 23 * 60, latitude: 40.7255, longitude: -73.9926))
    }

    func testElevenComesAfterNineFiftyAndHalfPastMidnightAfterEleven() throws {
        let von = RouteWereYouThere.stop(from: display.stops[2], id: "von")
        let one = try XCTUnwrap(RouteWereYouThere.adding(von, to: "n", in: library(mine)))
        XCTAssertEqual(one.evenings["n"]?.stopIds, ["v1", "v2", "von"])
        let late = UnsavedStop(id: "late", name: "Smalls", category: .drinks, timeMinutes: 30)
        let two = try XCTUnwrap(RouteWereYouThere.adding(late, to: "n", in: one))
        XCTAssertEqual(two.evenings["n"]?.stopIds, ["v1", "v2", "von", "late"], "12:30 AM is after 11 PM")
        let between = UnsavedStop(id: "mid", name: "Dante", category: .drinks, timeMinutes: 21 * 60)
        let three = try XCTUnwrap(RouteWereYouThere.adding(between, to: "n", in: two))
        XCTAssertEqual(three.evenings["n"]?.stopIds, ["v1", "mid", "v2", "von", "late"])
        let noTime = UnsavedStop(id: "x", name: "Attaboy", category: .drinks)
        XCTAssertEqual(RouteWereYouThere.adding(noTime, to: "n", in: three)?.evenings["n"]?.stopIds.last, "x")
    }

    func testItIsNotRankedAndMovesNoOtherRank() throws {
        let before = library(mine)
        let von = RouteWereYouThere.stop(from: display.stops[2], id: "von")
        let after = try XCTUnwrap(RouteWereYouThere.adding(von, to: "n", in: before))
        XCTAssertNil(after.items["von"]?.bucket)
        XCTAssertEqual(after.catRanks[.drinks], ["v1", "v2", "von"])
        XCTAssertEqual(rankedStopCount(after), rankedStopCount(before))
        XCTAssertEqual(venueScoresFor(after), venueScoresFor(before))
        XCTAssertNil(RouteWereYouThere.adding(von, to: "n", in: after), "once")
        XCTAssertNil(RouteWereYouThere.adding(von, to: "elsewhere", in: before))

        let back = RouteWereYouThere.removing("von", from: "n", in: after)
        XCTAssertEqual(back.evenings["n"]?.stopIds, ["v1", "v2"])
        XCTAssertEqual(back.catRanks[.drinks], ["v1", "v2"])
        XCTAssertNil(back.items["von"])
    }

    func testAnUnrankedStopIsNotCountedAsAZeroOrGivenAPlace() throws {
        let von = RouteWereYouThere.stop(from: display.stops[2], id: "von")
        let after = try XCTUnwrap(RouteWereYouThere.adding(von, to: "n", in: library(mine)))
        let ev = try XCTUnwrap(after.evenings["n"])
        XCTAssertEqual(stopAverage(ev, scores: ["v1": 8, "v2": 6], highlights: []), 7, accuracy: 0.001)
        XCTAssertEqual(ListsShelves.shelf(.bars, db: after, scores: [:]).spots.map(\.venueId), ["v1", "v2"])
    }

    // MARK: The route afterwards

    func testTheRowBecomesYoursAndYouHeadHomeLater() {
        let before = display
        XCTAssertEqual(lines(before, 2), ["You headed home", "Sam kept going"])
        let after = before.following(mine + [venue("von", "Von Bar", 23 * 60, bucket: nil)], added: ["von": "r3"])
        XCTAssertEqual(after.stops.map(\.id), ["r1", "r2", "r3", "r4"], "the same rows")
        XCTAssertTrue(after.isMine(after.stops[2]))
        XCTAssertEqual(after.stops[2].myStopId, "von")
        XCTAssertEqual(after.stops[2].peopleIds, [sam, me])
        XCTAssertEqual(lines(after, 2), [])
        XCTAssertEqual(lines(after, 3), ["You headed home"], "nothing about Sam: he may be at the private place")
    }

    func testNobodyHeadsHomeOnceEveryoneWasEverywhere() {
        var n = night
        n.stops.removeLast()
        let after = n.display(for: me).following(mine + [venue("von", "Von Bar", 23 * 60)], added: ["von": "r3"])
        XCTAssertFalse(after.pathsDiffer)
        XCTAssertEqual(after.stops.indices.flatMap { after.story(at: $0) }, [])
    }

    func testTakenOffAgainItIsAFriendsStop() {
        let after = display.following(mine, seen: ["v1", "v2", "von"], added: [:])
        XCTAssertEqual(after, display.following(mine))
        XCTAssertFalse(after.isMine(after.stops[2]))
        XCTAssertTrue(RouteWereYouThere.offers(after.stops[2], on: after, mine: mine, canSave: true))
    }

    func testRemovedMovedAndAddedOnEditNightShow() {
        // The Spaniard taken off, Bayard's an hour later, Smalls added after midnight.
        let after = display.following([venue("v2", "Bayard's Ale House", 22 * 60 + 50), venue("v9", "Smalls", 40)],
                                      seen: ["V1", "v2"])
        XCTAssertEqual(after.stops.map(\.name),
                       ["The Spaniard", "Bayard's Ale House", "Von Bar", "A private place", "Smalls"])
        XCTAssertFalse(after.isMine(after.stops[0]))
        XCTAssertEqual(after.stops[1].timeMinutes, 22 * 60 + 50)
        XCTAssertTrue(after.isMine(after.stops[4]))
    }

    func testAStopFromAnotherPhoneStays() {
        let after = display.following([mine[0]], seen: ["v1"])
        XCTAssertTrue(after.isMine(after.stops[1]), "v2 was never on this phone, so nobody took it off here")
        XCTAssertEqual(display.following([]), display, "your nights aren't loaded yet")
    }

    /// The server sends your new stop and Sam's as two rows until it links them.
    func testTheSameStopIsOneRow() {
        var n = night
        n.stops.append(stop("mine-von", "Von Bar", 23 * 60 + 20, [me], mine: "von"))
        let after = n.display(for: me).following(mine + [venue("von", "Von Bar", 23 * 60 + 20)])
        XCTAssertEqual(after.stops.filter { $0.name == "Von Bar" }.count, 1)
        XCTAssertEqual(after.stops.first { $0.name == "Von Bar" }.map { Set($0.peopleIds) }, [me, sam])
        // Hours apart, they're two visits.
        n.stops[4].timeMinutes = 2 * 60
        let apart = n.display(for: me).following(mine + [venue("von", "Von Bar", 2 * 60)])
        XCTAssertEqual(apart.stops.filter { $0.name == "Von Bar" }.count, 2)
    }

    func testAFriendGoingHomeBeforeAPrivatePlaceIsNotGuessed() {
        var n = night
        n.people.append(OverlapPerson(id: ben, name: "Ben"))
        n.stops[1].peopleIds = [me, sam, ben]
        XCTAssertEqual(lines(n.display(for: me), 2), ["You headed home", "Sam kept going"])
        n.stops.removeLast()
        XCTAssertEqual(lines(n.display(for: me), 2), ["You and Ben headed home", "Sam kept going"])
    }

    func testThePayloadSaysWhichStopAndNightAreWhose() {
        let payload = SharedNightPayload(
            nightId: "n", people: [SharedNightPayloadPerson(userId: me, isMe: true, nightId: "n"),
                                   SharedNightPayloadPerson(userId: sam, name: "Sam", nightId: "s-night")],
            stops: [SharedNightPayloadStop(id: "g1", stopId: "v1", name: "Dante", people: [me, sam], mine: true),
                    SharedNightPayloadStop(id: "g2", stopId: "s2", name: "Von Bar", subtype: "Wine bar", latitude: 40.7,
                                           longitude: -74, people: [sam])], lanes: [])
        let d = OverlapNight(payload: payload, me: me).display(for: me)
        XCTAssertEqual(d.stops.map(\.myStopId), ["v1", nil])
        XCTAssertEqual(d.stops[1].subtype, "Wine bar")
        XCTAssertEqual(d.stops[1].latitude, 40.7)
        XCTAssertEqual(d.person(sam)?.nightId, "s-night")
    }

    func testUndoIsForAStopNothingWasAddedTo() {
        XCTAssertTrue(RouteWereYouThere.canUndo(venue("v3", "Von Bar", 23 * 60, bucket: nil), hasPhotos: false))
        XCTAssertFalse(RouteWereYouThere.canUndo(venue("v3", "Von Bar", 23 * 60), hasPhotos: false), "ranked")
        XCTAssertFalse(RouteWereYouThere.canUndo(venue("v3", "Von Bar", 23 * 60, bucket: nil), hasPhotos: true))
        XCTAssertFalse(RouteWereYouThere.canUndo(nil, hasPhotos: false))
    }

    // MARK: Kept on the phone

    /// Added offline, then Lore was closed: the night came back with the stop, but the stop was in no
    /// list, so search and Lists didn't have the place.
    func testAStopKeptOnThePhoneComesBackIntoItsList() throws {
        let before = library(mine)
        let added = try XCTUnwrap(RouteWereYouThere.adding(RouteWereYouThere.stop(from: display.stops[2], id: "new"),
                                                           to: "n", in: before))
        let kept = try XCTUnwrap(OutboxNight.forEdit(nightId: "n", in: added, ownerId: me, now: Date()))
        var loaded = before
        kept.replace(in: &loaded)
        XCTAssertEqual(loaded.evenings["n"]?.stopIds, ["v1", "v2", "new"])
        XCTAssertEqual(loaded.catRanks[.drinks], ["v1", "v2", "new"], "last, as when it was added")
        kept.replace(in: &loaded)
        XCTAssertEqual(loaded.catRanks[.drinks], ["v1", "v2", "new"], "once")
    }

    // MARK: A private place, said once

    func testAHiddenPlaceSaysItIsPrivateOnce() throws {
        var n = night
        n.stops[3].privateKind = "Private place"
        XCTAssertEqual(n.stops[3].kindLine, "Private place", "under its own name, for someone who was there")
        let hidden = try XCTUnwrap(n.display(for: me).stops.last)
        XCTAssertEqual(hidden.name, "A private place")
        XCTAssertNil(hidden.kindLine)
        n.stops[3].area = "Bed-Stuy"
        let there = try XCTUnwrap(n.display(for: me).stops.last)
        XCTAssertEqual(there.name, "A private place in Bed-Stuy")
        XCTAssertNil(there.kindLine)
        XCTAssertEqual(display.stops[2].kindLine, Category.drinks.label)
    }
}
