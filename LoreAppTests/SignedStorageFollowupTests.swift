import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// PR #159 follow-ups (Ben, Dec 16):
/// 1. Photos on an open screen are signed again soon after signing failed, and when a photo on
///    screen didn't load, not only on the 20-minute timer. The Last night sheet re-signs too.
/// 2. Making a night private removes its saved share card (the link and the file).
/// 3. Security audit L4: a stored photo value outside our own Storage is never loaded, and the
///    app never writes one.
/// Every request goes to `StubNetwork`; nothing leaves the Mac.
@MainActor
final class SignedStorageFollowupTests: XCTestCase {

    private var session: TestSession!
    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let otherUid = "99999999-9999-4999-8999-999999999999"
    private let nightId = "22222222-2222-4222-8222-222222222222"
    private let stopA = "33333333-3333-4333-8333-333333333333"

    override func setUp() async throws {
        session = .signedIn(uid, access: "access-1", refresh: "refresh-1", username: "tester")
        SupabaseAPI.shared.clearSignedURLCache()
    }

    override func tearDown() async throws {
        session.end()
        StubNetwork.stop()
        StopPhotoUploads.shared.discard(nightId: nightId)
        SupabaseAPI.shared.clearSignedURLCache()
        SupabaseAPI.shared.signedURLNow = { Date() }
    }

    // MARK: Helpers

    private func json(_ value: Any) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
    }

    /// Storage's batch sign reply, one link per requested path, each with `token`.
    nonisolated private static func signReply(_ rq: URLRequest, bucket: String, token: String = "t") -> String {
        let body = (try? JSONSerialization.jsonObject(with: rq.httpBody ?? Data())) as? [String: Any]
        let paths = body?["paths"] as? [String] ?? []
        let rows: [[String: Any]] = paths.map {
            ["path": $0, "signedURL": "/object/sign/\(bucket)/\($0)?token=\(token)", "error": NSNull()]
        }
        return String(data: try! JSONSerialization.data(withJSONObject: rows), encoding: .utf8)!
    }

    private func signedURL(_ path: String, token: String = "t") -> String {
        "\(base)/storage/v1/object/sign/night-photos/\(path)?token=\(token)"
    }

    private func requests(_ method: String, _ prefix: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path.hasPrefix(prefix) }
    }

    private func signedPaths() -> [String] {
        requests("POST", "/storage/v1/object/sign/night-photos")
            .flatMap { (($0.json as? [String: Any])?["paths"] as? [String]) ?? [] }
    }

    private func deletedCards() -> [[String]] {
        requests("DELETE", "/storage/v1/object/night-cards")
            .map { (($0.json as? [String: Any])?["prefixes"] as? [String]) ?? [] }
    }

    @MainActor private final class Counter { var n = 0 }

    /// Puts `view` on screen in a window for as long as `during` runs.
    private func onScreen<V: View>(_ view: V, during: () async throws -> Void) async rethrows {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        try await during()
    }

    // MARK: 1. Re-signing on failure

    /// A photo that didn't load from its link gets a new link on the next load, instead of the
    /// cached one handed back for another 35 minutes.
    func testAPhotoThatDidNotLoadIsSignedAgainNotReused() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        var calls = 0
        StubNetwork.start { rq in
            guard rq.url?.path == "/storage/v1/object/sign/night-photos" else { return (404, "{}") }
            calls += 1
            return (200, Self.signReply(rq, bucket: "night-photos", token: "t\(calls)"))
        }
        let first = await SupabaseAPI.shared.resolveNightPhotoURLs([p])[p]
        let again = await SupabaseAPI.shared.resolveNightPhotoURLs([p])[p]
        XCTAssertEqual(first, signedURL(p, token: "t1"))
        XCTAssertEqual(again, first, "A link with time left is reused.")

        XCTAssertTrue(SupabaseAPI.shared.signedImageFailed(first ?? ""))
        let fresh = await SupabaseAPI.shared.resolveNightPhotoURLs([p])[p]
        XCTAssertEqual(fresh, signedURL(p, token: "t2"), "The link that didn't load is signed again.")
        XCTAssertEqual(signedPaths(), [p, p])
    }

    func testOnlyOurNightPhotoAndCardLinksCountAsFailedPhotos() {
        let api = SupabaseAPI.shared
        XCTAssertTrue(api.signedImageFailed(signedURL("\(uid)/\(nightId)/a.jpg")))
        XCTAssertTrue(api.signedImageFailed("\(base)/storage/v1/object/public/night-photos/\(uid)/\(nightId)/a.jpg"))
        XCTAssertTrue(api.signedImageFailed("\(base)/storage/v1/object/sign/night-cards/\(uid)/\(nightId)/card_a.jpg?token=t"))
        XCTAssertFalse(api.signedImageFailed("\(base)/storage/v1/object/public/avatars/\(uid)/avatar_1.jpg"))
        XCTAssertFalse(api.signedImageFailed("https://example.invalid/a.jpg"))
    }

    func testAFailedSignCallIsCounted() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        StubNetwork.start { rq in
            rq.url?.path == "/storage/v1/object/sign/night-photos" ? (200, Self.signReply(rq, bucket: "night-photos"))
                                                                   : (404, "{}")
        }
        let before = SupabaseAPI.shared.signFailureCount
        _ = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
        XCTAssertEqual(SupabaseAPI.shared.signFailureCount, before, "A sign call that worked isn't a failure.")

        SupabaseAPI.shared.clearSignedURLCache()
        StubNetwork.start { _ in (503, #"{"message":"storage down"}"#) }
        _ = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
        XCTAssertEqual(SupabaseAPI.shared.signFailureCount, before + 1)
    }

    /// Signing failed (offline): the screen tries again after `retry`, not after 20 minutes.
    func testAnOpenScreenTriesAgainSoonAfterSigningFailed() async throws {
        let p = "\(uid)/\(nightId)/a.jpg"
        StubNetwork.start { _ in (503, #"{"message":"storage down"}"#) }
        let failing = Counter()
        try await onScreen(Color.clear.signedPhotoReload(id: 0, every: 600, retry: 0.05, inFront: { true }) {
            failing.n += 1
            _ = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
        }) {
            await Until.eventually { failing.n > 1 }
        }
        XCTAssertGreaterThan(failing.n, 1, "Signing failed, so the screen tried again within the second.")

        StubNetwork.start { rq in
            rq.url?.path == "/storage/v1/object/sign/night-photos" ? (200, Self.signReply(rq, bucket: "night-photos"))
                                                                   : (404, "{}")
        }
        SupabaseAPI.shared.clearSignedURLCache()
        let working = Counter()
        var signed = false
        try await onScreen(Color.clear.signedPhotoReload(id: 0, every: 600, retry: 0.05, inFront: { true }) {
            working.n += 1
            _ = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
            signed = true
        }) {
            await Until.eventually { signed }
            // Long past `retry`: a second load would have come.
            try await Task.sleep(for: .milliseconds(700))
        }
        XCTAssertEqual(working.n, 1, "Signing worked, so the next load waits for the timer.")
    }

    /// Regression (flaky `testAnOpenScreenTriesAgainSoonAfterSigningFailed`): the screen read the
    /// app-wide failure count, so another screen's sign call failing while this one loaded (the
    /// first half's screen closing with a request in flight, or a screen of the app itself) made
    /// it retry as if its own signing had failed.
    func testAnotherScreensFailedSignCallDoesNotBringTheReloadForward() async throws {
        let p = "\(uid)/\(nightId)/a.jpg"
        let card = "\(uid)/\(nightId)/card_a.jpg"
        StubNetwork.start { rq in
            switch rq.url?.path {
            case "/storage/v1/object/sign/night-photos": return (200, Self.signReply(rq, bucket: "night-photos"))
            case "/storage/v1/object/sign/night-cards": return (503, #"{"message":"storage down"}"#)
            default: return (404, "{}")
            }
        }
        let loads = Counter()
        var loaded = false
        try await onScreen(Color.clear.signedPhotoReload(id: 0, every: 600, retry: 0.05, inFront: { true }) {
            loads.n += 1
            _ = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
            // Another screen's load (its own task, not this one's) fails to sign while this load
            // is still running.
            await Task.detached { _ = await SupabaseAPI.shared.resolveNightCardURLs([card]) }.value
            loaded = true
        }) {
            await Until.eventually { loaded }
            // Long past `retry`: a second load would have come.
            try await Task.sleep(for: .milliseconds(700))
        }
        XCTAssertEqual(requests("POST", "/storage/v1/object/sign/night-cards").count, loads.n,
                       "The other screen's sign call did fail during each load.")
        XCTAssertEqual(loads.n, 1, "This screen's own signing worked, so it waits for the timer.")
    }

    /// A photo on screen that didn't load (`SignedPhotoFailure`) reloads the screen's links at
    /// once, but not again within the gap, and only for our own photo links.
    func testAPhotoThatDidNotLoadReloadsTheOpenScreen() async throws {
        StubNetwork.start { _ in (404, "{}") }
        let link = signedURL("\(uid)/\(nightId)/a.jpg")

        let reloads = Counter()
        try await onScreen(Color.clear.signedPhotoReload(id: 0, every: 600, imageFailureGap: 0, inFront: { true }) {
            reloads.n += 1
        }) {
            await Until.eventually { reloads.n == 1 }
            try await Task.sleep(for: .milliseconds(200))
            SignedPhotoFailure.report(link)
            await Until.eventually { reloads.n > 1 }
            // And no third.
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTAssertEqual(reloads.n, 2, "The first load, then one reload for the photo that didn't load.")

        let other = Counter()
        try await onScreen(Color.clear.signedPhotoReload(id: 0, every: 600, imageFailureGap: 0, inFront: { true }) {
            other.n += 1
        }) {
            await Until.eventually { other.n == 1 }
            try await Task.sleep(for: .milliseconds(200))
            SignedPhotoFailure.report("https://example.invalid/a.jpg")
            SignedPhotoFailure.report(nil)
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTAssertEqual(other.n, 1, "Someone else's image isn't ours to sign again.")

        let soon = Counter()
        try await onScreen(Color.clear.signedPhotoReload(id: 0, every: 600, imageFailureGap: 60, inFront: { true }) {
            soon.n += 1
        }) {
            await Until.eventually { soon.n == 1 }
            try await Task.sleep(for: .milliseconds(200))
            SignedPhotoFailure.report(link)
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTAssertEqual(soon.n, 1, "Not again within a minute of the last load, so a photo that never loads can't loop.")
    }

    /// The Last night sheet holds its own copy of the feed's cards, so the feed's re-signing never
    /// reached it. It now signs its cards' photos itself.
    func testTheLastNightSheetSignsItsCardsPhotos() async throws {
        let p = "\(uid)/\(nightId)/\(stopA)/a.jpg"
        StubNetwork.start { rq in
            rq.url?.path == "/storage/v1/object/sign/night-photos" ? (200, Self.signReply(rq, bucket: "night-photos"))
                                                                   : (404, "[]")
        }
        let post = FeedPost(id: nightId, who: "riley", initials: "R", when: "2h", title: "Out", person: "",
                            score: 8,
                            stops: [FeedStop(name: "Bar A", category: .drinks, subtype: nil, highlight: false,
                                             repeatCount: 1, photoURLs: [signedURL(p, token: "old")])],
                            photoURLs: [], rankContext: "", comments: 0)
        try await onScreen(LastNightSheet(nightDate: "2026-12-11", posts: [post], showScores: true, onClose: {})) {
            await Until.eventually { !signedPaths().isEmpty }
            // Once, not again and again.
            try await Task.sleep(for: .milliseconds(600))
        }
        XCTAssertEqual(signedPaths(), [p], "The sheet asked for a new link for its card's photo.")
    }

    // MARK: Photos Storage won't sign, and screens left open (private night photos)

    /// Storage's reply with no link for the paths in `refuse`, as for a night that went private.
    nonisolated private static func signReply(_ rq: URLRequest, token: String, refuse: Set<String>) -> String {
        let body = (try? JSONSerialization.jsonObject(with: rq.httpBody ?? Data())) as? [String: Any]
        let rows: [[String: Any]] = (body?["paths"] as? [String] ?? []).map { p in
            refuse.contains(p)
                ? ["path": p, "signedURL": NSNull(), "error": "Either the object does not exist or you do not have access to it"]
                : ["path": p, "signedURL": "/object/sign/night-photos/\(p)?token=\(token)", "error": NSNull()]
        }
        return String(data: try! JSONSerialization.data(withJSONObject: rows), encoding: .utf8)!
    }

    private func feedPost(stopPhotos: [String], photos: [String], cover: String?) -> FeedPost {
        var post = FeedPost(id: nightId, who: "riley", initials: "R", when: "2h", title: "WV Holiday Bar Crawl",
                            person: "", score: 8,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false,
                                             repeatCount: 1, photoURLs: stopPhotos)],
                            photoURLs: photos, rankContext: "", comments: 0)
        post.nightId = nightId
        post.coverURL = cover
        return post
    }

    /// Re-signing left the cover on its old link, so it was no longer found among the photos and
    /// the card (and Share) went to another photo.
    func testTheChosenCoverStaysTheCoverAfterItsLinkIsSignedAgain() async {
        let a = "\(uid)/\(nightId)/\(stopA)/a.jpg", b = "\(uid)/\(nightId)/b.jpg"
        StubNetwork.start { rq in (200, Self.signReply(rq, token: "new", refuse: [])) }
        var posts = [feedPost(stopPhotos: [signedURL(a, token: "old")], photos: [signedURL(b, token: "old")],
                              cover: signedURL(b, token: "old"))]
        let links = await SupabaseAPI.shared.refreshedPhotoLinks(posts.allPhotoURLs)
        posts.replacePhotoURLs(links)
        XCTAssertEqual(posts[0].coverURL, signedURL(b, token: "new"))
        XCTAssertEqual(posts[0].photosCoverFirst, [signedURL(b, token: "new"), signedURL(a, token: "new")])
    }

    /// A night that went private, or a block: the photo comes off an open card at its next
    /// signing, instead of staying on the old link until it runs out.
    func testAPhotoStorageNoLongerSignsComesOffAnOpenCard() async {
        let a = "\(uid)/\(nightId)/\(stopA)/a.jpg", b = "\(uid)/\(nightId)/b.jpg"
        StubNetwork.start { rq in (200, Self.signReply(rq, token: "new", refuse: [b])) }
        var posts = [feedPost(stopPhotos: [signedURL(a, token: "old")], photos: [signedURL(b, token: "old")],
                              cover: signedURL(b, token: "old"))]
        let links = await SupabaseAPI.shared.refreshedPhotoLinks(posts.allPhotoURLs)
        posts.replacePhotoURLs(links)
        XCTAssertEqual(posts.allPhotoURLs, [signedURL(a, token: "new")])
        XCTAssertNil(posts[0].coverURL)
    }

    /// Being offline is not a refusal: the card keeps its photos.
    func testAFailedSignCallTakesNoPhotoOff() async {
        let b = "\(uid)/\(nightId)/b.jpg"
        StubNetwork.start { _ in (503, "{}") }
        var posts = [feedPost(stopPhotos: [], photos: [signedURL(b, token: "old")], cover: signedURL(b, token: "old"))]
        let links = await SupabaseAPI.shared.refreshedPhotoLinks(posts.allPhotoURLs)
        posts.replacePhotoURLs(links)
        XCTAssertEqual(posts[0].photosCoverFirst, [signedURL(b, token: "old")])
    }

    /// The feed isn't built while Explore is on screen, so Explore signs its own cards' photos.
    func testExploreSignsItsCardsAndPlacesPhotosAgain() async {
        let a = "\(uid)/\(nightId)/\(stopA)/a.jpg", b = "\(uid)/\(nightId)/b.jpg"
        let explore = ExplorePhotoIndex(), week = WeekNightIndex()
        let post = feedPost(stopPhotos: [signedURL(a, token: "old")], photos: [signedURL(b, token: "old")],
                            cover: signedURL(b, token: "old"))
        explore.record([post])
        week.record([post], me: nil)
        let place = WeekPlace.key("Dante")
        XCTAssertEqual(week.placePhotos[place], signedURL(a, token: "old"))

        StubNetwork.start { rq in (200, Self.signReply(rq, token: "new", refuse: [])) }
        await explore.resignPhotos(week: week)
        XCTAssertEqual(explore.photos[nightId], [signedURL(b, token: "new"), signedURL(a, token: "new")])
        XCTAssertEqual(week.placePhotos[place], signedURL(a, token: "new"))

        // The night went private: its photos leave Explore.
        SupabaseAPI.shared.clearSignedURLCache()
        StubNetwork.start { rq in (200, Self.signReply(rq, token: "new", refuse: [a, b])) }
        await explore.resignPhotos(week: week)
        XCTAssertNil(explore.cover(nightId: nightId))
        XCTAssertNil(week.placePhotos[place])
    }

    // MARK: 3. L4: only our own Storage

    func testAPhotoRowOutsideOurStorageIsNeverShownOrSigned() async {
        let mine = "\(uid)/\(nightId)/a.jpg"
        let evilHost = "https://evil.example/storage/v1/object/public/night-photos/\(uid)/\(nightId)/b.jpg"
        let tracker = "https://tracker.example/pixel.gif"
        let rows = json([["night_id": nightId, "url": mine],
                         ["night_id": nightId, "url": evilHost],
                         ["night_id": nightId, "url": tracker]])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/storage/v1/object/sign/night-photos" { return (200, Self.signReply(rq, bucket: "night-photos")) }
            return (404, "{}")
        }
        var db = AppDatabase()
        let ev = Evening(id: nightId, title: "Out", person: "", date: "2026-12-01", stopIds: [])
        db.evenings[nightId] = ev

        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false, covers: true)
        XCTAssertEqual(index.byNight[nightId], [signedURL(mine)])
        XCTAssertEqual(index.refsByNight[nightId]?.map(\.url), [signedURL(mine)])
        XCTAssertEqual(signedPaths(), [mine], "Nothing from another host is even signed.")

        let page = try? await SupabaseAPI.shared.fetchNightPhotos(nightId: nightId)
        XCTAssertEqual(page, [signedURL(mine)])

        let resolved = await SupabaseAPI.shared.resolveNightPhotoURLs([mine, evilHost, tracker])
        XCTAssertEqual(Set(resolved.keys), [mine])
    }

    func testAFeedPhotoOutsideOurStorageIsDropped() async throws {
        let owner = "c0c0c0c0-0000-4000-8000-000000000002"
        let mine = "\(owner)/\(nightId)/a.jpg"
        let night: [String: Any] = [
            "id": nightId, "user_id": owner, "title": "Night", "person": "", "date": "2026-12-06",
            "score": 8.0, "created_at": "2026-12-07T02:00:00Z", "stops": [],
            "night_photos": [["url": mine], ["url": "https://tracker.example/pixel.gif"]],
        ]
        let page = json([night])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/storage/v1/object/sign/night-photos" { return (200, Self.signReply(rq, bucket: "night-photos")) }
            if path == "/rest/v1/nights", (StubNetwork.query(rq)["select"] ?? "").contains("night_photos") {
                return (200, page)
            }
            return (200, "[]")
        }
        let nights = try await SupabaseAPI.shared.fetchFeed(followedIds: [owner], offset: 0)
        XCTAssertEqual(nights.first?.nightPhotos?.map(\.url), [signedURL(mine)])
    }

    /// A queued stop photo whose saved value isn't one the database accepts for this night is
    /// uploaded again from the phone, and only its path is written.
    func testAQueuedPhotoWithAForeignValueIsUploadedAgain() async throws {
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "v1", stopName: "Bar A",
                                                      sortOrder: 0, stopId: stopA,
                                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])],
                                      nightId: nightId)
        var item = try XCTUnwrap(StopPhotoUploads.shared.pending(for: nightId).first)
        item.url = "https://evil.example/a.jpg"
        StopPhotoUploads.shared.update(item)
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/storage/v1/object/night-photos/") { return (200, #"{"Key":"ok"}"#) }
            if path == "/rest/v1/night_photos" { return rq.httpMethod == "GET" ? (200, "[]") : (201, "") }
            return (404, "{}")
        }

        await SupabaseAPI.shared.uploadPendingStopPhotos([item], nightId: nightId)

        let expected = "\(uid)/\(nightId)/\(stopA)/\(item.id).jpg"
        XCTAssertEqual(requests("POST", "/storage/v1/object/night-photos/").map(\.path),
                       ["/storage/v1/object/night-photos/\(expected)"])
        let insert = try XCTUnwrap(requests("POST", "/rest/v1/night_photos").first?.json as? [String: Any])
        XCTAssertEqual(insert["url"] as? String, expected)
        XCTAssertTrue(requests("GET", "/rest/v1/night_photos").isEmpty, "The foreign value is never looked up.")
    }

    // MARK: 2. Private nights' share cards

    private let missingFunction = (404, #"{"code":"PGRST202","message":"Could not find the function public.my_private_night_card_files"}"#)

    /// Answers making a night private. `card` is the night's card_url before; `listed` is what
    /// `my_private_night_card_files` returns (nil: the migration isn't applied).
    private func startPrivacyServer(card: String?, listed: [String]?, after: String = "private") {
        let state = json([["visibility": "public", "card_url": card.map { $0 as Any } ?? NSNull()]])
        let flipped = json([["visibility": after]])
        let rpc = listed.map { names in json(names.map { ["name": $0] }) }
        let missing = missingFunction
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            switch (rq.httpMethod ?? "GET", path) {
            case ("GET", "/rest/v1/nights"): return (200, state)
            case ("PATCH", "/rest/v1/nights"):
                let body = (try? JSONSerialization.jsonObject(with: rq.httpBody ?? Data())) as? [String: Any]
                return body?["visibility"] != nil ? (200, flipped) : (204, "")
            case ("POST", "/rest/v1/rpc/my_private_night_card_files"): return rpc.map { (200, $0) } ?? missing
            case ("DELETE", "/storage/v1/object/night-cards"): return (200, "[]")
            default: return (404, "{}")
            }
        }
    }

    func testMakingANightPrivateDeletesItsCardAndItsLink() async throws {
        let old = "\(uid)/\(nightId)/card_old.jpg"
        startPrivacyServer(card: "\(base)/storage/v1/object/public/night-cards/\(old)", listed: nil)

        try await SupabaseAPI.shared.setNightPrivate(nightId: nightId, true)

        XCTAssertEqual(deletedCards(), [[old]])
        let patches = requests("PATCH", "/rest/v1/nights")
        XCTAssertEqual(patches.count, 2)
        let clear = try XCTUnwrap(patches.last)
        XCTAssertTrue((clear.json as? [String: Any])?["card_url"] is NSNull, "The row no longer names the card.")
        XCTAssertEqual(clear.query["id"], "eq.\(nightId)")
        // The card is read before the night goes private (the server clears it then), and the
        // file goes only after the switch worked.
        let order = StubNetwork.requests.map { "\($0.method) \($0.path)" }
        let read = try XCTUnwrap(order.firstIndex(of: "GET /rest/v1/nights"))
        let flip = try XCTUnwrap(order.firstIndex(of: "PATCH /rest/v1/nights"))
        let del = try XCTUnwrap(order.firstIndex(of: "DELETE /storage/v1/object/night-cards"))
        XCTAssertLessThan(read, flip)
        XCTAssertLessThan(flip, del)
    }

    func testTheServersListAddsCardsOfNightsMadePrivateElsewhereOnlyFromYourFolder() async throws {
        let old = "\(uid)/\(nightId)/card_old.jpg"
        let elsewhere = "\(uid)/44444444-4444-4444-8444-444444444444/card_e.jpg"
        startPrivacyServer(card: old, listed: [elsewhere, old,
                                               "\(otherUid)/\(nightId)/card_x.jpg",
                                               "\(uid)/../card_y.jpg"])

        try await SupabaseAPI.shared.setNightPrivate(nightId: nightId, true)

        XCTAssertEqual(deletedCards().flatMap { $0 }.sorted(), [elsewhere, old].sorted(),
                       "Each of your files once; never someone else's, never an odd path.")
    }

    func testTheLaunchSweepDeletesPrivateNightsCards() async {
        let a = "\(uid)/\(nightId)/card_a.jpg"
        startPrivacyServer(card: nil, listed: [a])
        await SupabaseAPI.shared.removePrivateNightCards()
        XCTAssertEqual(deletedCards(), [[a]])

        // Before the migration: nothing to list, nothing deleted, no error.
        startPrivacyServer(card: nil, listed: nil)
        await SupabaseAPI.shared.removePrivateNightCards()
        XCTAssertTrue(deletedCards().isEmpty)
    }

    func testMakingANightPublicDeletesNothing() async throws {
        startPrivacyServer(card: "\(uid)/\(nightId)/card_old.jpg", listed: [], after: "public")
        try await SupabaseAPI.shared.setNightPrivate(nightId: nightId, false)
        XCTAssertTrue(deletedCards().isEmpty)
        XCTAssertTrue(requests("GET", "/rest/v1/nights").isEmpty, "No card to read for a night going public.")
        XCTAssertEqual(requests("PATCH", "/rest/v1/nights").count, 1)
    }

    func testAKnownCardInSomeoneElsesFolderIsNotDeleted() async throws {
        startPrivacyServer(card: "\(otherUid)/\(nightId)/card_x.jpg", listed: nil)
        try await SupabaseAPI.shared.setNightPrivate(nightId: nightId, true)
        XCTAssertTrue(deletedCards().isEmpty)
    }

    /// A card saved before the night went private (elsewhere, or by an older build) goes when a
    /// save finds the night private. Nothing new is uploaded.
    func testSavingACardOnAPrivateNightDeletesTheOldCard() async throws {
        let old = "\(uid)/\(nightId)/card_old.jpg"
        let state = json([["visibility": "private", "card_url": old]])
        let missing = missingFunction
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            switch (rq.httpMethod ?? "GET", path) {
            case ("GET", "/rest/v1/nights"): return (200, state)
            case ("POST", "/rest/v1/rpc/my_private_night_card_files"): return missing
            case ("DELETE", "/storage/v1/object/night-cards"): return (200, "[]")
            default: return (404, "{}")
            }
        }

        let result = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)

        XCTAssertEqual(result, .skippedPrivate)
        XCTAssertEqual(deletedCards(), [[old]])
        XCTAssertTrue(requests("POST", "/storage/v1/object/night-cards/").isEmpty, "Nothing is uploaded.")
    }
}
