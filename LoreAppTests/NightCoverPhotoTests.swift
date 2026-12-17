import XCTest
import LoreCore
@testable import LoreApp

/// The night's cover photo in the app: friends' nights pick it up from the feed, "Set as cover"
/// shows at once and rolls back on a failed save, only your own night offers it, and nights still
/// load before the cover migration is applied. Offline: the API tests answer every request from
/// `CoverStub`, nothing reaches Supabase.
@MainActor
final class NightCoverPhotoTests: XCTestCase {

    private let owner = "c0c0c0c0-0000-4000-8000-000000000001"
    private let nightId = "c0c0c0c0-0000-4000-8000-0000000000a1"
    private let stopA = "c0c0c0c0-0000-4000-8000-0000000000b1"
    private let stopB = "c0c0c0c0-0000-4000-8000-0000000000b2"
    private let photo1 = "c0c0c0c0-0000-4000-8000-0000000000d1"
    private let photo2 = "c0c0c0c0-0000-4000-8000-0000000000d2"
    private let photo3 = "c0c0c0c0-0000-4000-8000-0000000000d3"

    private func url(_ name: String) -> String {
        "https://example.invalid/storage/v1/object/public/night-photos/\(owner)/\(name).jpg"
    }

    /// A friend's night as the feed sends it: stop A then stop B (B starred), photo 1 on A,
    /// photos 2 and 3 on B, oldest first.
    private func nightJSON(starB: Bool = true) -> [String: Any] {
        [
            "id": nightId, "user_id": owner, "title": "WV Holiday Bar Crawl", "person": "Sam",
            "date": "2026-12-06", "score": 9.1, "created_at": "2026-12-07T02:00:00Z",
            "stops": [
                ["id": stopA, "name": "Los Tacos No. 1", "category": "Dinner", "highlight": false, "sort_order": 0],
                ["id": stopB, "name": "Dante", "category": "Drinks", "highlight": starB, "sort_order": 1],
            ],
            "night_photos": [
                ["id": photo1, "url": url("one"), "stop_id": stopA],
                ["id": photo2, "url": url("two"), "stop_id": stopB],
                ["id": photo3, "url": url("three"), "stop_id": stopB],
            ],
        ]
    }

    private func night(starB: Bool = true, cover: String? = nil) throws -> SBNight {
        let data = try JSONSerialization.data(withJSONObject: nightJSON(starB: starB))
        var night = try JSONDecoder().decode(SBNight.self, from: data)
        night.coverPhotoId = cover
        return night
    }

    // MARK: Friends' nights (feed, friend profile)

    func testFeedPostDefaultsToTheStarredStopsFirstPhoto() throws {
        let post = try night().toFeedPost()
        XCTAssertEqual(post.coverURL, url("two"))
        XCTAssertEqual(post.photosCoverFirst, [url("two"), url("one"), url("three")])
    }

    func testFeedPostWithNoStarredStopKeepsTheFirstPhoto() throws {
        let post = try night(starB: false).toFeedPost()
        XCTAssertEqual(post.coverURL, url("one"))
        XCTAssertEqual(post.photosCoverFirst, [url("one"), url("two"), url("three")], "today's order")
    }

    func testFeedPostUsesTheChosenCover() throws {
        let post = try night(cover: photo3).toFeedPost()
        XCTAssertEqual(post.coverURL, url("three"))
        XCTAssertEqual(post.photosCoverFirst.first, url("three"))
        XCTAssertEqual(NightCover.leading(post.coverURL, in: post.stops[1].photoURLs), [url("three"), url("two")],
                       "the cover leads its stop's strip on the feed card")
    }

    func testADeletedChosenCoverFallsBack() throws {
        let gone = "c0c0c0c0-0000-4000-8000-0000000000ff"
        XCTAssertEqual(try night(cover: gone).toFeedPost().coverURL, url("two"))
    }

    func testFriendHeroShowsTheCover() throws {
        let post = try night(cover: photo3).toFeedPost()
        let hero = NightHeroContent.friend(post, scoresVisible: true, total: 4)
        XCTAssertEqual(hero.photoURLs.first, url("three"), "the hero's big photo")
    }

    // MARK: Who sees the controls

    private func control(viewer: String?) -> NightCoverControl {
        NightCoverControl(nightId: nightId, viewerId: viewer, ownerId: owner,
                          photos: [NightPhotoRef(id: photo1, url: url("one"), stopId: stopA),
                                   NightPhotoRef(id: photo2, url: url("two"), stopId: stopB)],
                          starredStopIds: [stopB])
    }

    func testOnlyTheOwnerGetsSetAsCover() {
        XCTAssertTrue(control(viewer: owner.uppercased()).isOwner)
        XCTAssertFalse(control(viewer: "c0c0c0c0-0000-4000-8000-000000000999").isOwner)
        XCTAssertFalse(control(viewer: nil).isOwner)
    }

    func testControlKnowsEachPhotosIdAndTheCover() {
        let c = control(viewer: owner)
        XCTAssertEqual(c.photoId(for: url("two")), photo2)
        XCTAssertNil(c.photoId(for: url("nope")))
        XCTAssertTrue(c.isCover(url("two"), chosen: nil), "starred stop's first photo by default")
        XCTAssertTrue(c.isCover(url("one"), chosen: photo1))
        XCTAssertFalse(c.isCover(url("two"), chosen: photo1))
    }

    // MARK: Store (optimistic)

    private final class Box: @unchecked Sendable {
        weak var store: NightCoverStore?
        var seenDuringSave: String?
        var saves: [(String, String)] = []
    }

    func testSetCoverShowsAtOnceAndStaysWhenSaved() async {
        let box = Box()
        let store = NightCoverStore(
            save: { night, photo in
                box.saves.append((night, photo))
                box.seenDuringSave = await box.store?.chosen(for: night)
            },
            fetch: { _ in [:] }, columnMissing: { false })
        box.store = store
        let saved = await store.setCover(nightId: nightId, photoId: photo3)
        XCTAssertTrue(saved)
        XCTAssertEqual(box.seenDuringSave, photo3, "shown before the server answered")
        XCTAssertEqual(store.chosen(for: nightId), photo3)
        XCTAssertNil(store.notice)
        XCTAssertEqual(box.saves.count, 1)
    }

    func testAFailedSaveRollsBackWithAShortNotice() async {
        struct Boom: Error {}
        let loaded = [nightId: photo1]
        let store = NightCoverStore(save: { _, _ in throw Boom() },
                                    fetch: { _ in loaded }, columnMissing: { false })
        await store.load(nightIds: [nightId])
        XCTAssertEqual(store.chosen(for: nightId), photo1)
        let saved = await store.setCover(nightId: nightId, photoId: photo3)
        XCTAssertFalse(saved)
        XCTAssertEqual(store.chosen(for: nightId), photo1, "back to the cover it had")
        XCTAssertEqual(store.notice?.text, SupabaseAPI.coverNotSaved)
        if let notice = store.notice { store.dismiss(notice) }
        XCTAssertNil(store.notice)
    }

    func testBeforeTheMigrationTheControlsHide() async {
        let store = NightCoverStore(save: { _, _ in }, fetch: { _ in nil }, columnMissing: { true })
        await store.load(nightIds: [nightId])
        XCTAssertFalse(store.available)
        XCTAssertNil(store.chosen(for: nightId), "every night keeps the default cover")
    }

    func testLogOutForgetsCovers() async {
        let loaded = [nightId: photo2]
        let store = NightCoverStore(save: { _, _ in }, fetch: { _ in loaded }, columnMissing: { false })
        await store.load(nightIds: [nightId, "e1"])
        XCTAssertEqual(store.chosen(for: nightId), photo2)
        store.removeAll()
        XCTAssertNil(store.chosen(for: nightId))
        XCTAssertTrue(store.available)
    }
}

// MARK: - Through SupabaseAPI, before and after the migration

@MainActor
final class NightCoverAPITests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]
    private let uid = "c0c0c0c0-0000-4000-8000-000000000001"
    private let nightId = "c0c0c0c0-0000-4000-8000-0000000000a1"
    private let photoId = "c0c0c0c0-0000-4000-8000-0000000000d3"
    private let api = SupabaseAPI.shared

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        api.coverColumnMissing = false
        CoverStub.start()
    }

    override func tearDown() async throws {
        CoverStub.stop()
        api.coverColumnMissing = false
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }


    private func coverSelects() -> [CoverStub.Seen] {
        CoverStub.requests.filter { $0.path == "/rest/v1/nights" && $0.query["select"] == "id,cover_photo_id" }
    }

    func testBeforeTheMigrationCoversAreUnknownAndNotAskedAgain() async {
        CoverStub.reply = { _ in coverMissingColumnReply }
        let first = await api.fetchCoverPhotoIds(nightIds: [nightId])
        XCTAssertNil(first)
        XCTAssertTrue(api.coverColumnMissing)
        let second = await api.fetchCoverPhotoIds(nightIds: [nightId])
        XCTAssertNil(second)
        XCTAssertEqual(coverSelects().count, 1, "remembers the column is missing for this run")
    }

    func testAfterTheMigrationChosenCoversLoad() async {
        let row = #"[{"id":"\#(nightId.uppercased())","cover_photo_id":"\#(photoId)"}]"#
        CoverStub.reply = { _ in (200, row) }
        let covers = await api.fetchCoverPhotoIds(nightIds: [nightId, "e1"])
        XCTAssertEqual(covers, [nightId: photoId])
        let seen = coverSelects()
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.query["id"], "in.(\(nightId))", "only server ids are asked for")
        XCTAssertEqual(seen.first?.query["cover_photo_id"], "not.is.null")
    }

    func testSetCoverPatchesOnlyTheCoverColumnOfThatNight() async throws {
        let row = #"[{"id":"\#(nightId)"}]"#
        CoverStub.reply = { s in s.method == "PATCH" ? (200, row) : (200, "[]") }
        try await api.setCoverPhoto(nightId: nightId, photoId: photoId)
        let patch = try XCTUnwrap(CoverStub.requests.first { $0.method == "PATCH" })
        XCTAssertEqual(patch.path, "/rest/v1/nights")
        XCTAssertEqual(patch.query["id"], "eq.\(nightId)")
        XCTAssertEqual(patch.body as? [String: String], ["cover_photo_id": photoId])
    }

    func testSetCoverThrowsWhenNoRowChanged() async {
        // Not your night (row level security) or gone: PostgREST changes nothing and returns [].
        CoverStub.reply = { _ in (200, "[]") }
        do {
            try await api.setCoverPhoto(nightId: nightId, photoId: photoId)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, SupabaseAPI.coverNotSaved)
        }
    }

    func testSetCoverBeforeTheMigrationSaysSo() async {
        CoverStub.reply = { _ in coverMissingColumnReply }
        do {
            try await api.setCoverPhoto(nightId: nightId, photoId: photoId)
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, SupabaseAPI.coverUnavailable)
            XCTAssertTrue(api.coverColumnMissing)
        }
    }

    /// The feed's nights select never names `cover_photo_id`, so a database without the column
    /// still serves the feed; the cover comes from its own request, and while that fails every
    /// night shows the default cover.
    func testTheFeedStillLoadsBeforeTheMigration() async throws {
        let stopB = "c0c0c0c0-0000-4000-8000-0000000000b2"
        let owner = "c0c0c0c0-0000-4000-8000-000000000002"
        let night: [String: Any] = [
            "id": nightId, "user_id": owner, "title": "Night",
            "person": "", "date": "2026-12-06", "score": 8.0, "created_at": "2026-12-07T02:00:00Z",
            "stops": [["id": stopB, "name": "Dante", "category": "Drinks", "highlight": true, "sort_order": 0]],
            // Object paths in the owner's folder, as rows hold them. (This fixture used to name
            // https://example.invalid/... links; since security audit L4 a row that doesn't point
            // into our own Storage isn't shown at all.)
            "night_photos": [["id": "c0c0c0c0-0000-4000-8000-0000000000d1", "url": "\(owner)/\(nightId)/a.jpg"],
                             ["id": photoId, "url": "\(owner)/\(nightId)/\(stopB)/b.jpg", "stop_id": stopB]],
        ]
        let page = String(data: try JSONSerialization.data(withJSONObject: [night]), encoding: .utf8) ?? "[]"
        CoverStub.reply = { s in
            guard s.path == "/rest/v1/nights" else { return (200, "[]") }
            if s.query["select"] == "id,cover_photo_id" { return coverMissingColumnReply }
            if (s.query["select"] ?? "").contains("cover_photo_id") { return coverMissingColumnReply }
            return (200, page)
        }
        let nights = try await api.fetchFeed(followedIds: ["c0c0c0c0-0000-4000-8000-000000000002"], offset: 0)
        XCTAssertEqual(nights.count, 1)
        XCTAssertNil(nights.first?.coverPhotoId)
        XCTAssertEqual(nights.first?.nightPhotos?.compactMap(\.id).count, 2, "photo ids come with the embed")
        // The stub signs nothing, so the photo falls back to its public link in our project.
        XCTAssertEqual(nights.first?.toFeedPost().coverURL,
                       "https://uuvmkntzriiwnrqbjdtg.supabase.co/storage/v1/object/public/night-photos/\(owner)/\(nightId)/\(stopB)/b.jpg",
                       "the starred stop's photo, by the default rule")
        let nightSelects = CoverStub.requests.filter { $0.path == "/rest/v1/nights" }.compactMap { $0.query["select"] }
        XCTAssertTrue(nightSelects.contains { $0.contains("night_photos(id,url,stop_id)") })
        XCTAssertFalse(nightSelects.contains { $0.contains("night_photos") && $0.contains("cover_photo_id") })
    }
}

/// What PostgREST answers for a column that isn't there (before the cover migration).
private let coverMissingColumnReply = (400, #"{"code":"42703","message":"column nights.cover_photo_id does not exist"}"#)

/// Offline stand-in for PostgREST and Storage. Every request is recorded and answered by `reply`.
final class CoverStub: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let query: [String: String]
        let body: Any?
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
        URLProtocol.registerClass(CoverStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(CoverStub.self)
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
        let body = Self.bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let s = Seen(method: request.httpMethod ?? "GET", path: request.url?.path ?? "", query: query, body: body)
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

    private static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}
