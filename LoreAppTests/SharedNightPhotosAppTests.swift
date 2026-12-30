import XCTest
import LoreCore
@testable import LoreApp

/// "Add your side" saves a second night, which usually has no photos: every screen shows the others'
/// photos of the same shared night after its own, and nothing can change them there.
@MainActor
final class SharedNightPhotosAppTests: XCTestCase {
    private var session: TestSession!
    private let api = SupabaseAPI.shared
    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let sam = "52525252-5252-4252-8252-525252525252"
    private let ava = "53535353-5353-4353-8353-535353535353"
    private let original = "61616161-6161-4161-8161-616161616161"
    private let copy = "62626262-6262-4262-8262-626262626262"

    override func setUp() async throws {
        session = .signedIn(uid)
        api.clearSignedURLCache()
    }

    override func tearDown() async throws {
        session.end()
        StubNetwork.stop()
        api.clearSignedURLCache()
    }

    // MARK: Helpers

    private func row(_ id: String, by owner: String, from source: String? = nil, onlyMe: Bool = false,
                     photos: [String] = []) -> [String: Any] {
        ["id": id, "user_id": owner, "title": "WV Holiday Bar Crawl", "person": "", "date": "2026-12-12",
         "score": 8.0, "created_at": "2026-12-13T02:00:00Z", "visibility": onlyMe ? "private" : "public",
         "tagged_from_night_id": source.map { $0 as Any } ?? NSNull(), "stops": [Any](),
         "night_photos": photos.map { ["url": "\(owner)/\(id)/\($0).jpg"] }]
    }

    private func signed(_ owner: String, _ night: String, _ photo: String, token: String = "t") -> String {
        "\(base)/storage/v1/object/sign/night-photos/\(owner)/\(night)/\(photo).jpg?token=\(token)"
    }

    nonisolated private static func json(_ value: Any) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
    }

    /// `page` answers the feed's read, `sides` the one for a shared night (nil: that read fails).
    private func serve(page: [[String: Any]], sides: [[String: Any]]?) {
        let pageJSON = Self.json(page), sidesJSON = sides.map(Self.json)
        StubNetwork.start { rq in
            let path = rq.url?.path ?? "", query = StubNetwork.query(rq)
            if path == "/storage/v1/object/sign/night-photos" {
                let body = (try? JSONSerialization.jsonObject(with: rq.httpBody ?? Data())) as? [String: Any]
                return (200, Self.json((body?["paths"] as? [String] ?? []).map {
                    ["path": $0, "signedURL": "/object/sign/night-photos/\($0)?token=t", "error": NSNull()] as [String: Any]
                }))
            }
            guard path == "/rest/v1/nights" else { return (200, "[]") }
            if query["or"] != nil { return sidesJSON.map { (200, $0) } ?? (500, "{}") }
            return (query["select"] ?? "").contains("night_photos") ? (200, pageJSON) : (200, "[]")
        }
    }

    private var sideReads: [StubNetwork.Seen] { StubNetwork.requests.filter { $0.query["or"] != nil } }

    // MARK: The feed

    func testACopyWithNoPhotosShowsTheOriginals() async throws {
        let mine = row(copy, by: ava, from: original)
        serve(page: [mine], sides: [row(original, by: sam, photos: ["a", "b"]), mine])
        let nights = try await api.fetchFeed(followedIds: [ava], offset: 0)
        let post = try XCTUnwrap(nights.first).toFeedPost()

        let photos = [signed(sam, original, "a"), signed(sam, original, "b")]
        XCTAssertEqual(post.photosCoverFirst, photos)
        XCTAssertEqual(sideReads.count, 1, "one request for the page")
        XCTAssertEqual(sideReads.first?.query["or"], "(id.in.(\(original)),tagged_from_night_id.in.(\(original)))")

        // Still Sam's: not among the copy's own, its cover, or what goes out on its share card.
        XCTAssertEqual(nights.first?.nightPhotos?.count, 0)
        XCTAssertEqual(post.ownPhotosCoverFirst, [])
        XCTAssertNil(post.coverURL)
        XCTAssertEqual(FeedPostCard.shareData(for: post, showScore: true).photoURLs, [])

        let explore = ExplorePhotoIndex()
        explore.record([post])
        XCTAssertEqual(explore.photos[copy], photos, "and on Explore's card")
    }

    func testANightsOwnPhotosComeFirstAndNothingMoreIsAskedFor() async throws {
        serve(page: [row(copy, by: ava, from: original, photos: ["mine"]), row(original, by: sam, photos: ["a"])], sides: nil)
        let posts = try await api.fetchFeed(followedIds: [ava, sam], offset: 0).map { $0.toFeedPost() }
        XCTAssertEqual(posts.map(\.photosCoverFirst),
                       [[signed(ava, copy, "mine"), signed(sam, original, "a")],
                        [signed(sam, original, "a"), signed(ava, copy, "mine")]])
        XCTAssertEqual(posts.map(\.coverURL), [signed(ava, copy, "mine"), signed(sam, original, "a")])
        XCTAssertEqual(sideReads.count, 0)
    }

    /// Most pages: one read of the nights, and the photos signed once.
    func testAPageWithNoSharedNightAsksForNothingMore() async throws {
        serve(page: [row(original, by: sam, photos: ["a"])], sides: nil)
        let nights = try await api.fetchFeed(followedIds: [sam], offset: 0)
        XCTAssertEqual(nights.first?.friendPhotoURLs, [])
        XCTAssertEqual(sideReads.count, 0)
        XCTAssertEqual(StubNetwork.requests.filter { $0.path.contains("/object/sign/") }.count, 1)
    }

    func testTheOriginalNotComingBackLeavesTheCopyItsOwn() async throws {
        let mine = row(copy, by: ava, from: original)
        let jo = row("63636363-6363-4363-8363-636363636363", by: "54545454-5454-4454-8454-545454545454",
                     from: original, photos: ["j"])
        serve(page: [mine], sides: [mine, jo])
        let hidden = try await api.fetchFeed(followedIds: [ava], offset: 0)
        XCTAssertEqual(hidden.first?.toFeedPost().photosCoverFirst, [])
    }

    func testYourOwnOnlyMeNightStaysOffAFriendsCard() async throws {
        let friends = row(copy, by: ava, from: original)
        serve(page: [friends], sides: [row(original, by: uid, onlyMe: true, photos: ["a"]), friends])
        let nights = try await api.fetchFeed(followedIds: [ava], offset: 0)
        XCTAssertEqual(nights.first?.toFeedPost().photosCoverFirst, [])
    }

    func testABlockedPersonsPhotosNeverShow() async throws {
        UserDefaults.standard.set([sam], forKey: "sb.blocked")
        let friends = row(copy, by: ava, from: original)
        serve(page: [friends], sides: [row(original, by: sam, photos: ["a"]), friends])
        let nights = try await api.fetchFeed(followedIds: [ava], offset: 0)
        XCTAssertEqual(nights.first?.toFeedPost().photosCoverFirst, [])
    }

    func testAFailedReadLeavesTheFeedAsItWas() async throws {
        serve(page: [row(copy, by: ava, from: original)], sides: nil)
        let nights = try await api.fetchFeed(followedIds: [ava], offset: 0)
        XCTAssertEqual(nights.map(\.id), [copy])
        XCTAssertEqual(nights.first?.toFeedPost().photosCoverFirst, [])
    }

    func testFriendsLinksAreSignedAgainWithTheRest() {
        let old = signed(sam, original, "a", token: "old"), gone = signed(sam, original, "b", token: "old")
        let new = signed(sam, original, "a", token: "new")
        var post = FeedPost(id: copy, who: "ava", initials: "A", when: "2h", title: "Out", person: "", score: 8,
                            stops: [], rankContext: "", comments: 0)
        post.friendPhotoURLs = [old, gone]
        var posts = [post]
        XCTAssertEqual(posts.allPhotoURLs, [old, gone])
        posts.replacePhotoURLs(SignedPhotoLinks(asked: [old, gone], fresh: [old: new], base: base))
        XCTAssertEqual(posts[0].photosCoverFirst, [new], "one Storage won't sign any more comes off")
    }

    /// Blocked with the feed open: their photos leave a friend's card at once, not at the next load.
    func testBlockingSomeoneTakesTheirPhotosOffOpenCards() {
        var post = FeedPost(id: copy, who: "ava", initials: "A", when: "2h", title: "Out", person: "", score: 8,
                            stops: [], photoURLs: [signed(ava, copy, "mine")], rankContext: "", comments: 0)
        post.friendPhotoURLs = [signed(sam, original, "a"), signed(uid, original, "b")]
        var posts = [post]
        posts.removeFriendPhotos(addedBy: [sam])
        XCTAssertEqual(posts[0].photosCoverFirst, [signed(ava, copy, "mine"), signed(uid, original, "b")])
    }

    /// Explore keeps photos of nights the feed no longer has: a blocked person's go from there too.
    func testBlockingSomeoneTakesTheirPhotosOffExplore() {
        var post = FeedPost(id: copy, who: "ava", initials: "A", when: "2h", title: "Out", person: "", score: 8,
                            stops: [], rankContext: "", comments: 0)
        post.friendPhotoURLs = [signed(sam, original, "a")]
        let explore = ExplorePhotoIndex()
        explore.record([post])
        XCTAssertNotNil(explore.cover(nightId: copy))
        explore.removePhotos(addedBy: [ava])
        XCTAssertNotNil(explore.cover(nightId: copy))
        explore.removePhotos(addedBy: [sam])
        XCTAssertNil(explore.cover(nightId: copy))
    }

    /// The pack takes each side's photos from that side's own night, where it knows which places are
    /// private.
    func testThePackReadsOnlyANightsOwnPhotos() async throws {
        serve(page: [row(copy, by: ava, from: original, photos: ["mine"]), row(original, by: sam, photos: ["a"])], sides: nil)
        let nights = try await api.fetchFeedNights(ids: [copy, original])
        XCTAssertEqual(nights.map(NYEPackLoader.photos(of:)), [[signed(ava, copy, "mine")], [signed(sam, original, "a")]])
    }

    // MARK: Explore reads what the feed didn't bring

    private func route(_ id: String, _ kind: ExploreRouteKind = .friend) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, nightId: id, title: "WV Holiday Bar Crawl", stops: [])
    }

    private var nightReads: Int { StubNetwork.requests.filter { $0.path == "/rest/v1/nights" }.count }

    func testExploreLoadsANightTheFeedNeverDid() async {
        let night = row(original, by: sam, photos: ["a"])
        serve(page: [night], sides: [night])
        let explore = ExplorePhotoIndex()
        await explore.load([route(original)])
        XCTAssertEqual(explore.photos[original], [signed(sam, original, "a")])
    }

    /// Joined without adding any: the others' photos. The same for an original with none of its own,
    /// which the feed's empty card must not take away again.
    func testExploreShowsTheOthersPhotosOnANightWithNoneOfItsOwn() async {
        let joined = row(copy, by: ava, from: original)
        serve(page: [joined], sides: [row(original, by: sam, photos: ["a"]), joined])
        let explore = ExplorePhotoIndex()
        await explore.load([route(copy)])
        XCTAssertEqual(explore.photos[copy], [signed(sam, original, "a")])

        let empty = FeedPost(id: copy, who: "ava", initials: "A", when: "2h", title: "Out", person: "", score: 8,
                             stops: [], rankContext: "", comments: 0)
        explore.record([empty])
        XCTAssertEqual(explore.photos[copy], [signed(sam, original, "a")])
        explore.removePhotos(addedBy: [sam])
        XCTAssertNil(explore.cover(nightId: copy))
    }

    func testExploreNeverShowsABlockedPhotographers() async {
        UserDefaults.standard.set([sam], forKey: "sb.blocked")
        let joined = row(copy, by: ava, from: original)
        serve(page: [joined], sides: [row(original, by: sam, photos: ["a"]), joined])
        let explore = ExplorePhotoIndex()
        await explore.load([route(copy)])
        XCTAssertNil(explore.cover(nightId: copy))
    }

    /// With photos or without, a night is asked about once until you sign out. Lore's own picks never.
    func testExploreAsksOncePerNight() async {
        let night = row(original, by: sam)
        serve(page: [night], sides: [night])
        let explore = ExplorePhotoIndex()
        await explore.load([route(original), route(original), route(copy, .pick)])
        let reads = nightReads
        XCTAssertNil(explore.cover(nightId: original))
        await explore.load([route(original)])
        XCTAssertEqual(nightReads, reads)
        explore.clear()
        await explore.load([route(original)])
        XCTAssertGreaterThan(nightReads, reads)
    }

    func testAFailedReadKeepsExploresLookAndIsTriedNextTime() async {
        StubNetwork.start { _ in (500, "{}") }
        let explore = ExplorePhotoIndex()
        await explore.load([route(original)])
        XCTAssertTrue(explore.photos.isEmpty)
        XCTAssertEqual(nightReads, 1, "not again on its own")

        let night = row(original, by: sam, photos: ["a"])
        serve(page: [night], sides: [night])
        await explore.load([route(original)])
        XCTAssertEqual(explore.photos[original], [signed(sam, original, "a")])
    }

    // MARK: A night's own page

    /// Your original has photos, or none: opened on its own page, it shows its copies' too.
    func testAnOpenedNightAsksForEverySide() async throws {
        let night = row(original, by: sam, photos: ["a"])
        serve(page: [night], sides: [night, row(copy, by: ava, from: original, photos: ["x"])])
        let opened = try await api.fetchFeedNight(id: original)
        XCTAssertEqual(opened?.toFeedPost().photosCoverFirst, [signed(sam, original, "a"), signed(ava, copy, "x")])
    }

    func testYourOwnNightsPageGetsTheOthersPhotosOnly() async {
        let mine = row(copy, by: uid, from: original, photos: ["mine"])
        serve(page: [], sides: [row(original, by: sam, photos: ["a"]), mine])
        let photos = await api.fetchFriendPhotos(nightId: copy, originalId: original)
        XCTAssertEqual(photos, [signed(sam, original, "a")])

        // "Set as cover" and "Delete photo" go by the photo's row: one of Sam's has none here.
        let cover = NightCoverControl.own(nightId: copy, photos: [NightPhotoRef(id: "p1", url: signed(uid, copy, "mine"))],
                                          starredStopIds: [])
        XCTAssertNil(cover.photoId(for: signed(sam, original, "a")))

        serve(page: [], sides: nil)
        let failed = await api.fetchFriendPhotos(nightId: copy, originalId: original)
        XCTAssertNil(failed, "a failed read keeps what the page shows")
    }
}
