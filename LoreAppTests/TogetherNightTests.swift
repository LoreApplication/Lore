import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// The night's favorite, the night drawing itself and Year in review's friends, in the app. The rules
/// are LoreCore's (NightFavoriteTests, NightReplayTests, FriendAwardsTests). Offline: `StubNetwork`
/// answers every request.
@MainActor
final class TogetherNightTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let sam = "0de00000-0000-4000-8000-0000000000b1"
    private let night = "0de00000-0000-4000-8000-00000000e0a4"
    private let samsCopy = "0de00000-0000-4000-8000-00000000e0b4"
    private var session: TestSession!

    override func setUp() async throws { session = .signedIn(me) }
    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    // MARK: The favorite

    private func row(_ user: String?, _ night: String?, status: String) -> [String: Any] {
        ["user_id": user as Any? ?? NSNull(), "night_id": night as Any? ?? NSNull(), "is_owner": status == "owner", "status": status]
    }
    private func stop(_ night: String, _ name: String, star: Bool = false, kind: String = "venue") -> [String: Any] {
        ["night_id": night, "name": name, "highlight": star, "place_kind": kind]
    }
    private func json(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    /// `takes` nil: `night_takes` isn't on the server.
    private func serve(people: [[String: Any]], stops: [[String: Any]], takes: [[String: Any]]? = nil) {
        let peopleBody = json(people), stopsBody = json(stops), takesBody = takes.map { json($0) }
        StubNetwork.start { rq in
            switch rq.url?.path {
            case "/rest/v1/rpc/compare_night": return (200, peopleBody)
            case "/rest/v1/stops": return (200, stopsBody)
            case "/rest/v1/rpc/night_takes":
                return takesBody.map { (200, $0) } ?? (404, #"{"code":"PGRST202","message":"no function"}"#)
            default: return (200, "[]")
            }
        }
    }
    private func favorite(withText: String? = "Sam") async -> String? {
        await SupabaseAPI.shared.fetchNightFavorite(nightId: night, withText: withText)?.line
    }

    func testTwoStarsOnTheSameStopAreEveryonesFavorite() async {
        serve(people: [row(me, night, status: "owner"), row(sam, samsCopy, status: "ranked")],
              stops: [stop(night, "Dante"), stop(night, "Smalls", star: true), stop(samsCopy, "Smalls", star: true)])
        let line = await favorite()
        XCTAssertEqual(line, "Everyone's favorite: Smalls")
        let withJo = await favorite(withText: "Sam and Jo")
        XCTAssertEqual(withJo, "The night's favorite: Smalls", "Jo isn't on Lore, so nobody speaks for Jo")
    }

    func testATakesFavoriteCountsForSomeoneWhoHasntRankedIt() async {
        serve(people: [row(me, night, status: "owner"), row(sam, nil, status: "not_ranked")],
              stops: [stop(night, "Dante", star: true), stop(night, "Smalls")],
              takes: [["user_id": sam, "name": "Sam", "favorite_stop": "Smalls"]])
        let line = await favorite()
        XCTAssertEqual(line, "Split between Dante and Smalls")
    }

    /// Row security leaves out a copy you can't open, and a private one has no id at all.
    func testWhatYouCantReadIsNeverPartOfIt() async {
        serve(people: [row(me, night, status: "owner"), row(nil, nil, status: "private")],
              stops: [stop(night, "Dante"), stop(night, "Smalls", star: true)])
        let hidden = await favorite()
        XCTAssertNil(hidden)
        serve(people: [row(me, night, status: "owner"), row(sam, samsCopy, status: "ranked")],
              stops: [stop(night, "Dante"), stop(night, "Sam's place", star: true, kind: "private"),
                      stop(samsCopy, "Sam's place", star: true, kind: "private")])
        let someonesPlace = await favorite()
        XCTAssertNil(someonesPlace)
    }

    func testSomeoneNotOnTheNightAsksForNothingMore() async {
        serve(people: [], stops: [])
        let line = await favorite()
        XCTAssertNil(line)
        XCTAssertFalse(StubNetwork.requests.contains { $0.path == "/rest/v1/stops" })
    }

    // MARK: The night draws itself

    func testItWaitsUntilTheMapIsOnScreen() {
        let screen = CGSize(width: 393, height: 852)
        XCTAssertTrue(NightRouteMapCard.isSeen(CGRect(x: 16, y: 300, width: 361, height: 176), screen: screen))
        XCTAssertFalse(NightRouteMapCard.isSeen(CGRect(x: 16, y: 780, width: 361, height: 176), screen: screen))
        XCTAssertFalse(NightRouteMapCard.isSeen(CGRect(x: 16, y: -120, width: 361, height: 176), screen: screen))
        XCTAssertFalse(NightRouteMapCard.isSeen(CGRect(x: 400, y: 300, width: 361, height: 176), screen: screen),
                       "a page still sliding in")
        XCTAssertFalse(NightRouteMapCard.isSeen(.zero, screen: screen))
    }

    func testAPinComesToItsOwnSize() {
        XCTAssertEqual(NightMapPin.settlingScale(1), 1, accuracy: 0.0001)
        XCTAssertGreaterThan(NightMapPin.settlingScale(0), 1)
    }

    func testDrawnNightsAreKeptAndClearedAtLogOut() throws {
        let name = "together-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        DrawnNightsStore(defaults: defaults).add(night)
        let next = DrawnNightsStore(defaults: defaults)
        XCTAssertTrue(next.contains(night.uppercased()))
        next.clear()
        XCTAssertFalse(DrawnNightsStore(defaults: defaults).contains(night))
    }

    // MARK: Year in review

    private func friend(_ id: String, _ name: String) -> SBFriend {
        SBFriend(id: id, username: name.lowercased(), displayName: "\(name) Park", avatarUrl: nil)
    }

    func testOnlyPeopleYouFollowAreInTheAwards() {
        let jo = "0de00000-0000-4000-8000-0000000000b9"
        let stops = [StatStop(name: "Smalls", category: .drinks, subtype: nil, area: nil, highlight: false, score: nil,
                              id: "s1", timeMinutes: 80),
                     StatStop(name: "Sam's place", category: .other, subtype: PrivatePlace.subtype, area: nil,
                              highlight: false, score: nil, id: "s2")]
        let mine = StatNight(id: "server:n1", nightId: "N1", title: "A night", person: "", date: "2026-05-01",
                             day: nil, score: 9, stops: stops)
        let people = YearPeople(tags: ["n1": [NightTag(friend: friend(sam, "Sam"), stopId: "s1"),
                                              NightTag(friend: friend(jo, "Jo"), stopId: nil)]], following: [sam])
        let found = people.awardNights([mine], local: [:], hidesSharing: { _ in false })
        XCTAssertEqual(found.first?.people, [AwardPerson(id: sam, name: "Sam", stopIds: ["s1"])])
        XCTAssertEqual(found.first?.stops.map(\.isPrivate), [false, true])
        XCTAssertEqual(found.first?.isOnlyMe, false)
        XCTAssertEqual(people.awardNights([mine], local: [:], hidesSharing: { $0 == "N1" }).first?.isOnlyMe, true)
        XCTAssertTrue(YearPeople().awardNights([mine], local: [:], hidesSharing: { _ in false }).isEmpty)
    }

    func testTheAwardsAndTheirPictureDraw() {
        for few in [false, true] {
            let nights = YearAwardsShot.nights(few: few)
            XCTAssertEqual(FriendAwards.awards(nights).count, few ? 1 : 3)
            for scheme in [ColorScheme.light, .dark] {
                XCTAssertNotNil(YearAwardsSection.shareImage(year: 2026, awards: FriendAwards.shareable(nights),
                                                             colorScheme: scheme, scale: 1))
            }
        }
    }
}

/// A stop picked in a night's list, shown on its map. Offline.
@MainActor
final class NightStopOnMapTests: XCTestCase {
    private func venue(_ id: String, _ latitude: Double?, _ longitude: Double?, subtype: String? = nil) -> Venue {
        Venue(id: id, name: id, category: .drinks, eveningId: "n", subtype: subtype, latitude: latitude, longitude: longitude)
    }

    func testAPickedStopIsZoomedToAndNoneIsTheWholeRoute() {
        let placed = NightRouteMapCard.placed([venue("Dante", 40.7290, -74.0006), venue("Smalls", 40.7344, -74.0027)])
        let whole = NightRouteMapCard.shownRegion(placed, selected: nil)
        XCTAssertEqual(whole.span.latitudeDelta, NightRouteMapCard.region(placed.map(\.at)).span.latitudeDelta)
        let smalls = NightRouteMapCard.shownRegion(placed, selected: "Smalls")
        XCTAssertEqual(smalls.center.latitude, 40.7344)
        XCTAssertLessThan(smalls.span.latitudeDelta, whole.span.latitudeDelta)
        XCTAssertEqual(NightRouteMapCard.shownRegion(placed, selected: "gone").center.latitude, whole.center.latitude)
    }

    /// Even if a spot for one ever got this far.
    func testSomeonesPlaceIsNeverShown() {
        XCTAssertTrue(NightRouteMapCard.shows(venue("Dante", 40.7290, -74.0006)))
        XCTAssertFalse(NightRouteMapCard.shows(venue("Dante", nil, nil)))
        XCTAssertFalse(NightRouteMapCard.shows(venue("Sam's place", 40.7, -73.9, subtype: PrivatePlace.subtype)))
    }

    func testTheListSaysWhatATapDoesAndKeepsTheWayToMaps() throws {
        let rows = NightSkyV4Stops.rows(places: [
            (name: "Dante", minutes: 1200, highlight: false, area: nil, subtype: nil),
            (name: "Sam's place", minutes: 1300, highlight: false, area: nil, subtype: PrivatePlace.subtype),
            (name: "Smalls", minutes: 80, highlight: false, area: nil, subtype: nil),
        ])
        func read(_ picked: String?, _ check: ([NSObject]) throws -> Void) throws {
            try ScreenElements.read(FeedNightSkyStops(rows: rows, onMap: ["0", "2"], picked: .constant(picked)), check)
        }
        try read(nil) { elements in
            let dante = try XCTUnwrap(ScreenElements.button(rows[0].spoken, in: elements))
            XCTAssertEqual(dante.accessibilityHint, "Shows it on the map")
            XCTAssertTrue((dante.accessibilityCustomActions ?? []).contains { $0.name == NightStopTap.link })
            XCTAssertNil(ScreenElements.button(rows[1].spoken, in: elements), "someone's place has nothing to open")
            XCTAssertFalse(ScreenElements.labels(elements).contains(NightStopTap.link))
        }
        try read("0") { elements in
            let dante = try XCTUnwrap(ScreenElements.button(rows[0].spoken, in: elements))
            XCTAssertTrue(dante.accessibilityTraits.contains(.selected))
            XCTAssertEqual(ScreenElements.labels(elements).filter { $0 == NightStopTap.link }.count, 1)
        }
    }
}
