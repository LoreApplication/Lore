import XCTest
import SwiftUI
import LinkPresentation
import LoreCore
@testable import LoreApp

/// "Try this night" in the app: the route from a feed night and from one of your nights, when a
/// card offers it, what goes to the share sheet (the text, then the link with its route card),
/// your nights' visibility (`OwnNightVisibility`), and Want to try's Save controls drawing
/// nothing. Offline: nothing here reaches Supabase.
@MainActor
final class TryThisNightAppTests: XCTestCase {
    private let me = "7a7a7a7a-0000-4000-8000-0000000000aa"
    private let friend = "7a7a7a7a-0000-4000-8000-0000000000bb"
    private let nightId = "7a7a7a7a-0000-4000-8000-000000000001"

    private func post(owner: String, nightId: String? = nil, stops: [FeedStop]? = nil) -> FeedPost {
        FeedPost(id: nightId ?? self.nightId, who: "sam", initials: "S", when: "2h", title: "Dumplings, then dancing",
                 person: "", score: 8.4,
                 stops: stops ?? [
                    FeedStop(name: "Dumpling House", category: .dinner, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 19 * 60, latitude: 40.7155, longitude: -73.9975),
                    FeedStop(name: "Disco Basement", category: .activity, subtype: nil, highlight: true,
                             repeatCount: 1, timeMinutes: 23 * 60 + 30, latitude: 40.7265, longitude: -73.9840),
                 ],
                 rankContext: "", comments: 0, ownerId: owner, nightId: nightId ?? self.nightId)
    }

    // MARK: Route

    func testRouteFromAFeedNight() throws {
        let route = try XCTUnwrap(post(owner: friend).tryRoute)
        XCTAssertEqual(route.nightId, nightId)
        XCTAssertEqual(route.title, "Dumplings, then dancing")
        XCTAssertEqual(route.stops.map(\.name), ["Dumpling House", "Disco Basement"])
        XCTAssertEqual(route.stops.map(\.time), ["7 PM", "11:30 PM"])
        XCTAssertNotNil(route.stops[0].point)
    }

    /// The message names every stop, so it never names a friend's home.
    func testTheRouteLeavesOutSomeonesPlace() throws {
        let home = FeedStop(name: "Sam's place", category: .drinks, subtype: PrivatePlace.subtype, highlight: false,
                            repeatCount: 1, timeMinutes: 21 * 60)
        let bar = FeedStop(name: "Disco Basement", category: .activity, subtype: nil, highlight: false,
                           repeatCount: 1, timeMinutes: 23 * 60)
        XCTAssertEqual(try XCTUnwrap(post(owner: friend, stops: [home, bar]).tryRoute).stops.map(\.name), ["Disco Basement"])
        XCTAssertFalse(post(owner: friend, stops: [home]).offersTryThisNight(me: me, ownPrivate: nil),
                       "a night at someone's place only is no route")

        var db = emptyDatabase()
        db.evenings[nightId] = Evening(id: nightId, title: "x", person: "", date: "2026-12-06", stopIds: ["home", "bar"])
        db.items["home"] = Venue(id: "home", name: "Sam's place", category: .drinks, eveningId: nightId,
                                 subtype: PrivatePlace.subtype, timeMinutes: 21 * 60)
        db.items["bar"] = Venue(id: "bar", name: "Wine Bar", category: .drinks, eveningId: nightId, timeMinutes: 23 * 60)
        let own = try XCTUnwrap(tryRoute(evening: try XCTUnwrap(db.evenings[nightId]), db: db))
        XCTAssertEqual(own.stops.map(\.name), ["Wine Bar"])
    }

    func testNoRouteForANightThatIsNotOnTheServer() {
        XCTAssertNil(post(owner: friend, nightId: "sample-1").tryRoute)
    }

    func testRouteFromYourNightFollowsTheTimeline() throws {
        var db = emptyDatabase()
        db.evenings[nightId] = Evening(id: nightId, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-06",
                                       stopIds: ["late", "early"])
        db.items["late"] = Venue(id: "late", name: "Wine Bar", category: .drinks, eveningId: nightId,
                                 timeMinutes: 24 * 60 + 30)
        db.items["early"] = Venue(id: "early", name: "Taco Spot", category: .dinner, eveningId: nightId,
                                  timeMinutes: 19 * 60 + 30)
        let route = try XCTUnwrap(tryRoute(evening: try XCTUnwrap(db.evenings[nightId]), db: db))
        XCTAssertEqual(route.stops.map(\.name), ["Taco Spot", "Wine Bar"])
        XCTAssertEqual(route.stops.map(\.time), ["7:30 PM", "12:30 AM"])
        // A night still saving (no server id) has no link to share.
        let local = Evening(id: "id1001", title: "x", person: "", date: "2026-12-06", stopIds: ["early"])
        XCTAssertNil(tryRoute(evening: local, db: db))
    }

    // MARK: When the ••• offers it

    func testFriendsNightOffersIt() {
        XCTAssertTrue(post(owner: friend).offersTryThisNight(me: me, ownPrivate: nil))
    }

    func testYourNightOnlyOnceKnownPublic() {
        let mine = post(owner: me.uppercased())
        XCTAssertTrue(mine.offersTryThisNight(me: me, ownPrivate: false))
        XCTAssertFalse(mine.offersTryThisNight(me: me, ownPrivate: true), "hidden on your private night")
        XCTAssertFalse(mine.offersTryThisNight(me: me, ownPrivate: nil), "hidden until its visibility is known")
    }

    func testNoStopsNoItem() {
        XCTAssertFalse(post(owner: friend, stops: []).offersTryThisNight(me: me, ownPrivate: nil))
    }

    // MARK: Share sheet

    private var friday9pm: (Date, Calendar) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return (calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 21))!, calendar)
    }

    /// The text names the night and its stops, then says "We should do this" (Explore v2 is on at
    /// launch: `TryThisNight.shouldDoMessage`; with it off, `TryThisNight.message`'s "This, tonight?").
    private let sharedText = "Dumplings, then dancing: Dumpling House → Disco Basement. We should do this 🙌"

    func testExploreV2ShareTextIsOnAtLaunch() {
        XCTAssertTrue(LaunchFlags.exploreV2)
    }

    func testShareIsTheTextAloneForNow() throws {
        // Until Ben's NightLink (ben/night-screen) is wired in, no link goes with it, even live.
        let route = try XCTUnwrap(post(owner: friend).tryRoute)
        let (now, calendar) = friday9pm
        let items = TryThisNightSharer.items(for: route, now: now, calendar: calendar,
                                             isPublic: true, nightPageIsLive: true)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first as? String, sharedText)
        XCTAssertFalse(sharedText.contains("http"))
    }

    /// A link from Ben's builder (a stand-in here) goes after the text, with the route card.
    private let builtLink = "https://loreapplication.github.io/Lore/invite.html?night=7a7a7a7a-0000-4000-8000-000000000001#title=Dumplings"

    func testAGivenLinkGoesAfterTheTextWithTheRouteCard() throws {
        let route = try XCTUnwrap(post(owner: friend).tryRoute)
        let (now, calendar) = friday9pm
        let items = TryThisNightSharer.items(for: route, now: now, calendar: calendar, nightLink: builtLink,
                                             isPublic: true, nightPageIsLive: true)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first as? String, sharedText)
        let link = try XCTUnwrap(items.last as? TryThisNightLinkSource)
        XCTAssertEqual(link.url.absoluteString, builtLink)
        let metadata = link.linkMetadata
        XCTAssertEqual(metadata.title, "Dumplings, then dancing")
        XCTAssertEqual(metadata.url, link.url)
        XCTAssertNotNil(metadata.imageProvider, "the link preview carries the route card")
    }

    func testTextOnlyUntilTheNightPageIsLive() throws {
        let route = try XCTUnwrap(post(owner: friend).tryRoute)
        let (now, calendar) = friday9pm
        let items = TryThisNightSharer.items(for: route, now: now, calendar: calendar, nightLink: builtLink,
                                             isPublic: true, nightPageIsLive: false)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first as? String, sharedText)
    }

    func testAPrivateNightSharesNoLink() throws {
        let route = try XCTUnwrap(post(owner: me).tryRoute)
        let (now, calendar) = friday9pm
        OwnNightVisibility.shared.setForTesting([nightId: true])
        defer { OwnNightVisibility.shared.setForTesting([:]) }
        // Known private: no link, even with a link and the page live.
        let items = TryThisNightSharer.items(for: route, now: now, calendar: calendar, nightLink: builtLink,
                                             nightPageIsLive: true)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first as? String, sharedText)
        // A night not known to be private (a friend's) gets it.
        OwnNightVisibility.shared.setForTesting([:])
        XCTAssertEqual(TryThisNightSharer.items(for: route, now: now, calendar: calendar, nightLink: builtLink,
                                                nightPageIsLive: true).count, 2)
    }

    func testRouteCardDrawsAtTwiceItsSize() throws {
        let route = try XCTUnwrap(post(owner: friend).tryRoute)
        let image = try XCTUnwrap(TryThisNightSharer.previewImage(for: route))
        XCTAssertEqual(image.size.width * image.scale, RoutePreviewCard.size.width * 2, accuracy: 1)
        XCTAssertEqual(image.size.height * image.scale, RoutePreviewCard.size.height * 2, accuracy: 1)
    }

    // MARK: Your nights' visibility

    func testVisibilityMergesWhatLoadedAndKeepsItWhenALoadFails() async {
        final class Asked { var ids: [[String]] = [] }
        let visibility = OwnNightVisibility()
        let asked = Asked()
        visibility.fetch = { ids in
            asked.ids.append(ids)
            return [ids[0].lowercased(): true]
        }
        await visibility.load([nightId.uppercased(), "sample-1"])
        XCTAssertEqual(asked.ids, [[nightId.uppercased()]], "only server ids are asked for")
        XCTAssertEqual(visibility.isPrivate(nightId), true)
        visibility.fetch = { _ in nil }
        await visibility.load([nightId])
        XCTAssertEqual(visibility.isPrivate(nightId), true, "a failed load keeps what was known")
        XCTAssertNil(visibility.isPrivate("7a7a7a7a-0000-4000-8000-000000000099"))
    }

    // MARK: Want to try has no way in

    func testWantToTrySaveControlsDrawNothing() {
        XCTAssertFalse(WantToTryFlags.showsEntryPoints)
        let host = UIHostingController(rootView: SaveToListButton(draft: WantToTryDraft(placeName: "Dante")))
        let size = host.sizeThatFits(in: CGSize(width: 300, height: 300))
        XCTAssertEqual(size.width, 0, accuracy: 0.5)
        XCTAssertEqual(size.height, 0, accuracy: 0.5)
    }
}

// MARK: - Your people from the server's tags

@MainActor
final class YourPeopleServerTagsTests: XCTestCase {
    private let jess = SBFriend(id: "7a7a7a7a-0000-4000-8000-0000000000cc", username: "jessk",
                                displayName: "Jess Kim", avatarUrl: "https://example.invalid/jess.jpg")

    func testServerTagsCountAsPeople() {
        var db = emptyDatabase()
        let id1 = "7a7a7a7a-0000-4000-8000-000000000011"
        let id2 = "7a7a7a7a-0000-4000-8000-000000000012"
        db.evenings[id1] = Evening(id: id1, title: "One", person: "", date: "2026-12-06", stopIds: [])
        db.evenings[id2] = Evening(id: id2, title: "Two", person: "Jess", date: "2026-11-21", stopIds: [])
        // Nothing tagged on this phone: without the server's tags, Jess is just a name on one night.
        XCTAssertEqual(profilePeople(profilePeopleNights(db)).map(\.id), ["n:jess"])
        // The server tagged Jess (an account) on the first night; "Jess" on the second is her too.
        let tags = NightTagFetch.loaded([id1: [NightTag(friend: jess, stopId: nil)]])
        let people = profilePeople(profilePeopleNights(db, tags: tags))
        XCTAssertEqual(people.map(\.id), ["u:\(jess.id)"])
        XCTAssertEqual(people.first?.nights, 2)
        XCTAssertEqual(people.first?.name, "Jess")
        XCTAssertEqual(profilePeopleAvatars(db, tags: tags)["u:\(jess.id)"], "https://example.invalid/jess.jpg")
    }

    func testAFailedOrMissingTagFetchFallsBackToLocalTags() {
        var db = emptyDatabase()
        let id1 = "7a7a7a7a-0000-4000-8000-000000000011"
        db.evenings[id1] = Evening(id: id1, title: "One", person: "", date: "2026-12-06", stopIds: [])
        db.nightTags[id1] = [NightTag(friend: jess, stopId: nil)]
        for fetch in [NightTagFetch.idle, .tableMissing] {
            XCTAssertEqual(profilePeople(profilePeopleNights(db, tags: fetch)).map(\.id), ["u:\(jess.id)"])
        }
        // The same tag from the server and this phone counts once.
        let both = NightTagFetch.loaded([id1: [NightTag(friend: jess, stopId: nil)]])
        XCTAssertEqual(profilePeople(profilePeopleNights(db, tags: both)).first?.nights, 1)
    }
}

// MARK: - fetchNightVisibility through SupabaseAPI (stubbed)

@MainActor
final class NightVisibilityAPITests: XCTestCase {
    private var session: TestSession!
    private let uid = "7a7a7a7a-0000-4000-8000-0000000000aa"
    private let a = "7a7a7a7a-0000-4000-8000-0000000000a1"
    private let b = "7a7a7a7a-0000-4000-8000-0000000000a2"

    override func setUp() async throws {
        session = .signedIn(uid)
        VisibilityStub.start()
    }

    override func tearDown() async throws {
        VisibilityStub.stop()
        session.end()
    }

    func testReadsVisibilityWithOneReadOnlySelect() async throws {
        let body = #"[{"id":"\#(a.uppercased())","visibility":"private"},{"id":"\#(b)","visibility":"public"}]"#
        VisibilityStub.reply = { _ in (200, body) }
        let fetched = await SupabaseAPI.shared.fetchNightVisibility(nightIds: [a, b, "sample-1", a])
        let result = try XCTUnwrap(fetched)
        XCTAssertEqual(result, [a: true, b: false])
        let requests = visibilitySelects()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.method, "GET")
        XCTAssertEqual(requests.first?.path, "/rest/v1/nights")
        XCTAssertEqual(requests.first?.query["select"], "id,visibility")
        XCTAssertEqual(requests.first?.query["id"], "in.(\(a),\(b))")
    }

    func testBeforeTheVisibilityColumnEveryNightIsPublic() async throws {
        VisibilityStub.reply = { _ in (400, #"{"code":"42703","message":"column nights.visibility does not exist"}"#) }
        let fetched = await SupabaseAPI.shared.fetchNightVisibility(nightIds: [a, b])
        let result = try XCTUnwrap(fetched)
        XCTAssertEqual(result, [a: false, b: false])
    }

    func testAnyOtherErrorIsUnknown() async {
        VisibilityStub.reply = { _ in (400, #"{"code":"22P02","message":"invalid input"}"#) }
        let result = await SupabaseAPI.shared.fetchNightVisibility(nightIds: [a])
        XCTAssertNil(result)
    }

    func testNoServerNightsAsksNothing() async {
        let result = await SupabaseAPI.shared.fetchNightVisibility(nightIds: ["sample-1"])
        XCTAssertEqual(result, [:])
        XCTAssertTrue(visibilitySelects().isEmpty)
    }

    private func visibilitySelects() -> [VisibilityStub.Seen] {
        VisibilityStub.requests.filter { $0.path == "/rest/v1/nights" && $0.query["select"] == "id,visibility" }
    }
}

/// Offline stand-in for PostgREST. Every request is recorded and answered by `reply`.
final class VisibilityStub: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let query: [String: String]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [Seen] = []
    nonisolated(unsafe) private static var handler: (Seen) -> (Int, String) = { _ in (200, "[]") }

    static var reply: (Seen) -> (Int, String) {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    static func start() {
        lock.withLock { seen = []; handler = { _ in (200, "[]") } }
        NoNetwork.on
        URLProtocol.registerClass(VisibilityStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(VisibilityStub.self)
        lock.withLock { seen = [] }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var query: [String: String] = [:]
        for item in URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        let s = Seen(method: request.httpMethod ?? "GET", path: request.url?.path ?? "", query: query)
        let reply = Self.lock.withLock { () -> (Int, String) in
            Self.seen.append(s)
            return Self.handler(s)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.0,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
