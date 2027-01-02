import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Security audit H1: night photos and share cards are shown only through signed links, rows
/// store object paths, share cards get random names and replace the old card, and a private
/// night never gets a card upload. Every request goes to `StubNetwork`; nothing leaves the Mac.
@MainActor
final class SignedStorageTests: XCTestCase {

    private var session: TestSession!
    /// The app's project URL: requests are built against it, then answered by `StubNetwork`.
    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let nightId = "22222222-2222-4222-8222-222222222222"
    private let stopA = "33333333-3333-4333-8333-333333333333"
    private let stopB = "44444444-4444-4444-8444-444444444444"

    override func setUp() async throws {
        session = .signedIn(uid, access: "access-1", refresh: "refresh-1", username: "tester")
        SupabaseAPI.shared.clearSignedURLCache()
    }

    override func tearDown() async throws {
        // The test login goes first, so nothing queued under it (error reports) can be sent
        // once the stub is gone.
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

    /// Storage's batch sign reply for the paths in the request, one entry per path in order.
    /// Paths in `refuse` come back with no link, as Storage does for a missing file.
    nonisolated private static func signReply(_ rq: URLRequest, bucket: String,
                                              refuse: Set<String> = []) -> String {
        let body = (try? JSONSerialization.jsonObject(with: rq.httpBody ?? Data())) as? [String: Any]
        let paths = body?["paths"] as? [String] ?? []
        let rows: [[String: Any]] = paths.map { p in
            refuse.contains(p)
                ? ["path": p, "signedURL": NSNull(), "error": "Object not found"]
                : ["path": p, "signedURL": "/object/sign/\(bucket)/\(p)?token=t", "error": NSNull()]
        }
        return String(data: try! JSONSerialization.data(withJSONObject: rows), encoding: .utf8)!
    }

    private func signedURL(_ bucket: String, _ path: String) -> String {
        "\(base)/storage/v1/object/sign/\(bucket)/\(path)?token=t"
    }

    private func publicURL(_ bucket: String, _ path: String) -> String {
        "\(base)/storage/v1/object/public/\(bucket)/\(path)"
    }

    /// What a photo that couldn't be signed is known by. Never requested.
    private func unsignedURL(_ bucket: String, _ path: String) -> String {
        "\(base)/storage/v1/object/authenticated/\(bucket)/\(path)"
    }

    private func requests(_ method: String, _ prefix: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.method == method && $0.path.hasPrefix(prefix) }
    }

    /// One night on this phone with two stops, "Bar A" and "Club B".
    private func phoneNight() -> (Evening, AppDatabase) {
        var db = AppDatabase()
        db.items["v1"] = Venue(id: "v1", name: "Bar A", category: .drinks, eveningId: nightId)
        db.items["v2"] = Venue(id: "v2", name: "Club B", category: .club, eveningId: nightId)
        let ev = Evening(id: nightId, title: "Out", person: "", date: "2026-12-01", stopIds: ["v1", "v2"])
        db.evenings[nightId] = ev
        return (ev, db)
    }

    // MARK: Night photos: photoIndex

    func testPhotoIndexSignsEveryRowInOneCallAndLeavesOutARefusedPhoto() async {
        let newPath = "\(uid)/\(nightId)/\(stopA)/new.jpg"
        let oldPath = "\(uid)/\(nightId)/1700000000_1234.jpg"
        let missing = "\(uid)/\(nightId)/gone.jpg"
        let rows = json([
            ["night_id": nightId, "url": newPath],
            ["night_id": nightId, "url": publicURL("night-photos", oldPath)],   // an older row
            ["night_id": nightId, "url": missing],
        ])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/storage/v1/object/sign/night-photos" {
                return (200, Self.signReply(rq, bucket: "night-photos", refuse: [missing]))
            }
            return (404, "{}")
        }
        let (ev, db) = phoneNight()

        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)

        XCTAssertTrue(index.photosLoaded)
        XCTAssertEqual(index.byNight[nightId], [
            signedURL("night-photos", newPath),
            signedURL("night-photos", oldPath),
        ], "Storage won't sign the third (gone, or not yours to see), so it isn't shown at all.")
        let signs = requests("POST", "/storage/v1/object/sign/night-photos")
        XCTAssertEqual(signs.count, 1, "One batched sign call per load.")
        let asked = (signs.first?.json as? [String: Any])?["paths"] as? [String] ?? []
        XCTAssertEqual(Set(asked), [newPath, oldPath, missing])
        XCTAssertEqual((signs.first?.json as? [String: Any])?["expiresIn"] as? Int, 3600)
    }

    /// The cover rule (Profile's covers, the night page) reads `refsByNight`. Its URLs are the
    /// same signed ones as `byNight`, with each photo's id and stop kept, so a cover never loads by
    /// public URL or by a bare object path.
    func testCoverRefsUseTheSameSignedURLsAsTheStrips() async {
        let photoA = "55555555-5555-4555-8555-555555555555"
        let photoB = "66666666-6666-4666-8666-666666666666"
        let newPath = "\(uid)/\(nightId)/\(stopA)/new.jpg"
        let oldPath = "\(uid)/\(nightId)/1700000000_1234.jpg"
        let rows = json([
            ["id": photoA, "night_id": nightId, "url": newPath, "stop_id": stopA],
            ["id": photoB, "night_id": nightId, "url": publicURL("night-photos", oldPath), "stop_id": NSNull()],
        ])
        let stops = json([
            ["id": stopA, "night_id": nightId, "name": "Bar A", "sort_order": 0, "highlight": true],
            ["id": stopB, "night_id": nightId, "name": "Club B", "sort_order": 1, "highlight": false],
        ])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/rest/v1/stops" { return (200, stops) }
            if path == "/storage/v1/object/sign/night-photos" {
                return (200, Self.signReply(rq, bucket: "night-photos"))
            }
            return (404, "{}")
        }
        let (ev, db) = phoneNight()

        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false, covers: true)

        let refs = index.refsByNight[nightId] ?? []
        XCTAssertEqual(refs.map(\.url), [signedURL("night-photos", newPath), signedURL("night-photos", oldPath)])
        XCTAssertEqual(refs.map(\.url), index.byNight[nightId])
        XCTAssertEqual(refs.map(\.id), [photoA, photoB])
        XCTAssertEqual(refs.first?.stopId, stopA)
        XCTAssertEqual(requests("POST", "/storage/v1/object/sign/night-photos").count, 1,
                       "Covers are signed in the same batch as the strips.")
    }

    /// The bucket is private, so a public link only ever got a 400 (six from the App Store app).
    func testPhotoIndexNeverFallsBackToPublicURLsWhenSigningFails() async {
        let p = "\(uid)/\(nightId)/a.jpg", old = "\(uid)/\(nightId)/1700000000_1234.jpg"
        let rows = json([["night_id": nightId, "url": p],
                         ["night_id": nightId, "url": publicURL("night-photos", old)]])
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/night_photos" { return (200, rows) }
            return (500, #"{"message":"storage down"}"#)
        }
        let (ev, db) = phoneNight()
        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertEqual(index.byNight[nightId], [unsignedURL("night-photos", p), unsignedURL("night-photos", old)],
                       "Both stay on screen, by a link that is never requested.")
    }

    func testFailedPhotoLoadIsMarkedSoScreensKeepTheirPhotos() async {
        StubNetwork.start { _ in (500, #"{"message":"down"}"#) }
        let (ev, db) = phoneNight()
        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertFalse(index.photosLoaded)
        XCTAssertTrue(index.byNight.isEmpty)
    }

    func testSignedLinksAreReusedOnReloadSoURLsStayTheSame() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        let rows = json([["night_id": nightId, "url": p]])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/storage/v1/object/sign/night-photos" { return (200, Self.signReply(rq, bucket: "night-photos")) }
            return (404, "{}")
        }
        let (ev, db) = phoneNight()
        let first = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        let second = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertEqual(first.byNight, second.byNight)
        XCTAssertEqual(requests("POST", "/storage/v1/object/sign/night-photos").count, 1,
                       "A link with plenty of time left is reused, not signed again.")

        // Signing out forgets them.
        SupabaseAPI.shared.clearSignedURLCache()
        _ = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertEqual(requests("POST", "/storage/v1/object/sign/night-photos").count, 2)
    }

    func testFailedSignKeepsAStillWorkingLink() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        let rows = json([["night_id": nightId, "url": p]])
        var signWorks = true
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/storage/v1/object/sign/night-photos" {
                return signWorks ? (200, Self.signReply(rq, bucket: "night-photos"))
                                 : (503, #"{"message":"storage down"}"#)
            }
            return (404, "{}")
        }
        var clock = Date()
        SupabaseAPI.shared.signedURLNow = { clock }
        let (ev, db) = phoneNight()
        let first = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertEqual(first.byNight[nightId], [signedURL("night-photos", p)])

        // 40 minutes on, the link is due to be signed again, and signing fails.
        signWorks = false
        clock = clock.addingTimeInterval(40 * 60)
        let reload = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertEqual(requests("POST", "/storage/v1/object/sign/night-photos").count, 2,
                       "The link was due, so it was asked for again.")
        XCTAssertEqual(reload.byNight[nightId], [signedURL("night-photos", p)],
                       "The old link still works for 20 minutes.")

        // Once the old link has run out, there is none: not the public one either.
        clock = clock.addingTimeInterval(21 * 60)
        let late = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertEqual(late.byNight[nightId], [unsignedURL("night-photos", p)])
    }

    func testAPathStorageNoLongerSignsDoesNotGetItsOldLinkBack() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        let rows = json([["night_id": nightId, "url": p]])
        var refuse: Set<String> = []
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/storage/v1/object/sign/night-photos" {
                return (200, Self.signReply(rq, bucket: "night-photos", refuse: refuse))
            }
            return (404, "{}")
        }
        var clock = Date()
        SupabaseAPI.shared.signedURLNow = { clock }
        let (ev, db) = phoneNight()
        _ = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)

        // Storage answers, but with no link for this file (deleted, or no longer yours to see).
        refuse = [p]
        clock = clock.addingTimeInterval(40 * 60)
        let reload = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: false)
        XCTAssertTrue(reload.photosLoaded)
        XCTAssertNil(reload.byNight[nightId], "Neither the old link nor the public one.")
    }

    func testARefusedPathsOldLinkDoesNotComeBackWhenALaterSignFails() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        var refuse: Set<String> = []
        var signWorks = true
        StubNetwork.start { rq in
            guard rq.url?.path == "/storage/v1/object/sign/night-photos" else { return (404, "{}") }
            return signWorks ? (200, Self.signReply(rq, bucket: "night-photos", refuse: refuse))
                             : (503, #"{"message":"storage down"}"#)
        }
        var clock = Date()
        SupabaseAPI.shared.signedURLNow = { clock }
        let first = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
        XCTAssertEqual(first[p], signedURL("night-photos", p))

        // Storage refuses the path while its old link still has 20 minutes left...
        refuse = [p]
        clock = clock.addingTimeInterval(40 * 60)
        let refused = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
        XCTAssertNil(refused[p])

        // ...and then signing fails outright. Its old link stays gone.
        signWorks = false
        clock = clock.addingTimeInterval(5 * 60)
        let later = await SupabaseAPI.shared.resolveNightPhotoURLs([p])
        XCTAssertEqual(later[p], unsignedURL("night-photos", p))
    }

    // MARK: Reloading links on an open screen

    @MainActor private final class LoadCounter { var loads = 0 }

    /// Shows a view using `signedPhotoReload` with a very short interval, and counts its loads: until there have
    /// been `expected`, and then for `after`, in which more may come.
    private func loadsWhileOpen(inFront: Bool, expected: Int, after: Duration) async throws -> Int {
        let counter = LoadCounter()
        let view = Color.clear.signedPhotoReload(id: 0, every: 0.05, inFront: { inFront }) {
            counter.loads += 1
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        await Until.eventually { counter.loads >= expected }
        try await Task.sleep(for: after)
        return counter.loads
    }

    /// A location visit can wake the app in the background. A reload there can be cut off, and it
    /// restarted the 20 minutes, so coming back to the app then skipped the reload it needed.
    func testLinksReloadOnTheTimerOnlyWhileTheAppIsInFront() async throws {
        let front = try await loadsWhileOpen(inFront: true, expected: 2, after: .zero)
        XCTAssertGreaterThan(front, 1, "An open screen reloads on the timer.")
        let background = try await loadsWhileOpen(inFront: false, expected: 1, after: .milliseconds(600))
        XCTAssertEqual(background, 1, "In the background only the first load runs.")
    }

    /// Feed cards hold links that are already signed. A card left on screen (the feed, a friend's
    /// profile) gets new ones for the same photos, and everything else about it stays.
    func testOpenFeedCardsGetNewlySignedLinks() async throws {
        let stopPhoto = "\(uid)/\(nightId)/\(stopA)/a.jpg"
        let loose = "\(uid)/\(nightId)/loose.jpg"
        var token = "t1"
        StubNetwork.start { rq in
            guard rq.url?.path == "/storage/v1/object/sign/night-photos" else { return (404, "{}") }
            return (200, Self.signReply(rq, bucket: "night-photos").replacingOccurrences(of: "token=t", with: "token=\(token)"))
        }
        var clock = Date()
        SupabaseAPI.shared.signedURLNow = { clock }
        func link(_ path: String, _ token: String) -> String {
            signedURL("night-photos", path).replacingOccurrences(of: "token=t", with: "token=\(token)")
        }
        let first = await SupabaseAPI.shared.resolveNightPhotoURLs([stopPhoto, loose])
        var post = FeedPost(id: nightId, who: "riley", initials: "R", when: "2h", title: "Out", person: "",
                            score: 8,
                            stops: [FeedStop(name: "Bar A", category: .drinks, subtype: nil, highlight: false,
                                             repeatCount: 1, photoURLs: [try XCTUnwrap(first[stopPhoto])])],
                            photoURLs: [try XCTUnwrap(first[loose])], rankContext: "", comments: 3)
        post.likes = 2
        let model = FriendProfileModel(ref: FriendRef(id: stopB, username: "riley"))
        model.posts = [post]

        token = "t2"
        clock = clock.addingTimeInterval(40 * 60)
        await model.resignPhotos()

        let shown = try XCTUnwrap(model.posts.first)
        XCTAssertEqual(shown.stops.first?.photoURLs, [link(stopPhoto, "t2")])
        XCTAssertEqual(shown.photoURLs, [link(loose, "t2")])
        XCTAssertEqual(shown.likes, 2)
        XCTAssertEqual(shown.comments, 3)

        // Signing fails once those links have run out too: the cards keep what they have.
        StubNetwork.start { _ in (503, "{}") }
        clock = clock.addingTimeInterval(61 * 60)
        await model.resignPhotos()
        XCTAssertEqual(model.posts.first?.photoURLs, [link(loose, "t2")])
    }

    func testNoServerNightsCountsAsFullyLoaded() async {
        StubNetwork.start { _ in (500, "{}") }
        var db = AppDatabase()
        let ev = Evening(id: "id1001", title: "Local", person: "", date: "2026-12-01", stopIds: [])
        db.evenings[ev.id] = ev
        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: true)
        XCTAssertTrue(index.photosLoaded)
        XCTAssertTrue(index.stopsLoaded)
        XCTAssertTrue(requests("GET", "/rest/v1/").isEmpty, "Nothing to ask the server for.")
    }

    func testAReloadWhoseStopsFetchFailedDoesNotReplaceTheShownPhotos() async {
        let a = "\(uid)/\(nightId)/\(stopA)/a.jpg"
        let rows = json([["night_id": nightId, "url": a, "stop_id": stopA]])
        let stops = json([["id": stopA, "night_id": nightId, "name": "Bar A", "sort_order": 0]])
        var stopsWork = true
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/rest/v1/stops" { return stopsWork ? (200, stops) : (503, #"{"message":"down"}"#) }
            if path == "/storage/v1/object/sign/night-photos" { return (200, Self.signReply(rq, bucket: "night-photos")) }
            return (404, "{}")
        }
        let (ev, db) = phoneNight()
        let good = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: true)
        XCTAssertEqual(good.byStop["v1"], [signedURL("night-photos", a)])

        stopsWork = false
        let partial = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: true)
        XCTAssertTrue(partial.photosLoaded)
        XCTAssertFalse(partial.stopsLoaded)
        XCTAssertNil(partial.byStop["v1"], "Without stops every photo lands in unattached.")
        XCTAssertFalse(partial.shouldReplace(good), "So it must not replace the index on screen.")
        XCTAssertTrue(good.shouldReplace(partial))
        XCTAssertTrue(good.shouldReplace(NightPhotoIndex()), "A good load replaces a failed one.")
        XCTAssertFalse(NightPhotoIndex().shouldReplace(good), "A failed load keeps the good one.")
    }

    func testPerStopIndexAndShareCardUseTheSameSignedURLs() async {
        let a = "\(uid)/\(nightId)/\(stopA)/a.jpg"
        let b = "\(uid)/\(nightId)/\(stopB)/b.jpg"
        let loose = "\(uid)/\(nightId)/loose.jpg"
        let rows = json([
            ["night_id": nightId, "url": a, "stop_id": stopA],
            ["night_id": nightId, "url": publicURL("night-photos", b), "stop_id": stopB],
            ["night_id": nightId, "url": loose, "stop_id": NSNull()],
            ["night_id": nightId, "url": a, "stop_id": stopA],      // the same photo twice
        ])
        let stops = json([
            ["id": stopA, "night_id": nightId, "name": "Bar A", "sort_order": 0],
            ["id": stopB, "night_id": nightId, "name": "Club B", "sort_order": 1],
        ])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/rest/v1/stops" { return (200, stops) }
            if path == "/storage/v1/object/sign/night-photos" { return (200, Self.signReply(rq, bucket: "night-photos")) }
            return (404, "{}")
        }
        let (ev, db) = phoneNight()

        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: db, perStop: true)

        let sa = signedURL("night-photos", a), sb = signedURL("night-photos", b)
        let sl = signedURL("night-photos", loose)
        XCTAssertEqual(index.byStop["v1"], [sa, sa])
        XCTAssertEqual(index.byStop["v2"], [sb])
        XCTAssertEqual(index.unattached[nightId], [sl])
        XCTAssertEqual(index.serverStopIds["v1"], stopA)

        let card = NightsView.shareCardData(for: ev, db: db, score: nil, index: index)
        XCTAssertEqual(card.photoURLs, [sa, sb, sl], "Each photo once, stop photos first.")
        XCTAssertEqual(card.photoStops, [sa: 0, sb: 1], "Keyed by the same signed URLs the card shows.")
        XCTAssertFalse(card.photoURLs.contains { $0.contains("/object/public/") },
                       "Nothing on the card loads by public URL.")
        XCTAssertEqual(card.dateLabel, formatShareCardDate(ev.date))
        XCTAssertTrue(card.dateLabel.contains("2026"), "A shared card says which year.")
    }

    func testFetchNightPhotosIsSigned() async {
        let p = "\(uid)/\(nightId)/a.jpg"
        let rows = json([["url": p]])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/night_photos" { return (200, rows) }
            if path == "/storage/v1/object/sign/night-photos" { return (200, Self.signReply(rq, bucket: "night-photos")) }
            return (404, "{}")
        }
        let urls = try? await SupabaseAPI.shared.fetchNightPhotos(nightId: nightId)
        XCTAssertEqual(urls, [signedURL("night-photos", p)])
    }

    // MARK: Night photos: rows store paths

    private func stageOnePhoto() -> PendingStopPhoto? {
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "v1", stopName: "Bar A",
                                                      sortOrder: 0, stopId: stopA,
                                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])],
                                      nightId: nightId)
        return StopPhotoUploads.shared.pending(for: nightId).first
    }

    func testNewStopPhotoRowStoresThePathNotAURL() async throws {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path.hasPrefix("/storage/v1/object/night-photos/") { return (200, #"{"Key":"ok"}"#) }
            if path == "/rest/v1/night_photos" { return (201, "") }
            return (404, "{}")
        }
        let item = try XCTUnwrap(stageOnePhoto())

        await SupabaseAPI.shared.uploadPendingStopPhotos([item], nightId: nightId)

        let expected = "\(uid)/\(nightId)/\(stopA)/\(item.id).jpg"
        XCTAssertEqual(requests("POST", "/storage/v1/object/night-photos/").map(\.path),
                       ["/storage/v1/object/night-photos/\(expected)"])
        let insert = try XCTUnwrap(requests("POST", "/rest/v1/night_photos").first?.json as? [String: Any])
        XCTAssertEqual(insert["url"] as? String, expected)
        XCTAssertTrue(StopPhotoUploads.shared.pending(for: nightId).isEmpty)
    }

    func testRetryOfAnOlderQueuedPhotoChecksBothFormsAndStoresThePath() async throws {
        var item = try XCTUnwrap(stageOnePhoto())
        let path = "\(uid)/\(nightId)/\(stopA)/\(item.id).jpg"
        // An older build queued the photo with its full public URL after the upload worked.
        item.url = publicURL("night-photos", path)
        StopPhotoUploads.shared.update(item)
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/night_photos" {
                return rq.httpMethod == "GET" ? (200, "[]") : (201, "")
            }
            return (404, "{}")
        }

        await SupabaseAPI.shared.uploadPendingStopPhotos([item], nightId: nightId)

        let lookup = try XCTUnwrap(requests("GET", "/rest/v1/night_photos").first)
        XCTAssertEqual(lookup.query["url"], #"in.("\#(path)","\#(publicURL("night-photos", path))")"#)
        XCTAssertTrue(requests("POST", "/storage/v1/object/night-photos/").isEmpty, "No second upload.")
        let insert = try XCTUnwrap(requests("POST", "/rest/v1/night_photos").first?.json as? [String: Any])
        XCTAssertEqual(insert["url"] as? String, path)
    }

    func testRetryFindsARowStoredEitherWayAndAddsNoDuplicate() async throws {
        var item = try XCTUnwrap(stageOnePhoto())
        let path = "\(uid)/\(nightId)/\(stopA)/\(item.id).jpg"
        item.url = path
        StopPhotoUploads.shared.update(item)
        let oldRow = json([["url": publicURL("night-photos", path)]])
        StubNetwork.start { rq in
            if rq.url?.path == "/rest/v1/night_photos" {
                return rq.httpMethod == "GET" ? (200, oldRow) : (201, "")
            }
            return (404, "{}")
        }

        await SupabaseAPI.shared.uploadPendingStopPhotos([item], nightId: nightId)

        XCTAssertTrue(requests("POST", "/rest/v1/night_photos").isEmpty, "The row is already there.")
        XCTAssertTrue(StopPhotoUploads.shared.pending(for: nightId).isEmpty)
    }

    func testPhotoRowFilterQuotesBothForms() {
        let path = "\(uid)/\(nightId)/x.jpg"
        let full = publicURL("night-photos", path)
        let both = #"in.("\#(path)","\#(full)")"#
        XCTAssertEqual(SupabaseAPI.photoRowURLFilter(path, base: base), both)
        XCTAssertEqual(SupabaseAPI.photoRowURLFilter(full, base: base), both)
        // Something that isn't a night-photos object is matched only as itself.
        XCTAssertEqual(SupabaseAPI.photoRowURLFilter("https://elsewhere.example/a.jpg", base: base),
                       #"in.("https://elsewhere.example/a.jpg")"#)
    }

    // MARK: Share cards

    /// Answers a card save. `night` is the nights row the app reads first.
    private func startCardServer(night: String, patch: (Int, String)? = nil,
                                 delete: (Int, String) = (200, "[]")) {
        let patched = patch ?? (200, json([["id": nightId]]))
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            switch (rq.httpMethod ?? "GET", path) {
            case ("GET", "/rest/v1/nights"): return (200, night)
            case ("PATCH", "/rest/v1/nights"): return patched
            case ("DELETE", "/storage/v1/object/night-cards"): return delete
            case ("POST", _) where path.hasPrefix("/storage/v1/object/night-cards/"):
                return (200, #"{"Key":"ok"}"#)
            default: return (404, "{}")
            }
        }
    }

    private var cardUploads: [StubNetwork.Seen] { requests("POST", "/storage/v1/object/night-cards/") }
    private var cardDeletes: [StubNetwork.Seen] { requests("DELETE", "/storage/v1/object/night-cards") }

    private func deletedNames(_ seen: StubNetwork.Seen) -> [String] {
        (seen.json as? [String: Any])?["prefixes"] as? [String] ?? []
    }

    func testCardGetsAUUIDNameStoresItsPathAndDeletesTheOldCardAfterward() async throws {
        let oldPath = "\(uid)/\(nightId)/card_1700000000.jpg"
        startCardServer(night: json([["visibility": "public", "card_url": publicURL("night-cards", oldPath)]]))

        let result = try await SupabaseAPI.shared.saveNightCard(Data([1, 2, 3]), nightId: nightId)

        guard case .saved(let path) = result else { return XCTFail("Expected a save, got \(result)") }
        XCTAssertTrue(path.hasPrefix("\(uid)/\(nightId)/card_") && path.hasSuffix(".jpg"))
        let name = path.dropFirst("\(uid)/\(nightId)/card_".count).dropLast(".jpg".count)
        XCTAssertNotNil(UUID(uuidString: String(name)), "\(name) should be a random UUID")
        XCTAssertEqual(cardUploads.map(\.path), ["/storage/v1/object/night-cards/\(path)"])

        let patch = try XCTUnwrap(requests("PATCH", "/rest/v1/nights").first)
        XCTAssertEqual((patch.json as? [String: Any])?["card_url"] as? String, path,
                       "card_url holds the object path, not a public URL.")
        XCTAssertEqual(patch.query["id"], "eq.\(nightId)")

        XCTAssertEqual(cardDeletes.map(deletedNames), [[oldPath]], "Only the previous card is deleted.")
        // The delete comes after the upload and the row update.
        let order = StubNetwork.requests.map { "\($0.method) \($0.path)" }
        let up = try XCTUnwrap(order.firstIndex { $0.hasPrefix("POST /storage/v1/object/night-cards/") })
        let row = try XCTUnwrap(order.firstIndex(of: "PATCH /rest/v1/nights"))
        let del = try XCTUnwrap(order.firstIndex(of: "DELETE /storage/v1/object/night-cards"))
        XCTAssertLessThan(up, row)
        XCTAssertLessThan(row, del)
    }

    func testTwoSavesNeverReuseAName() async throws {
        startCardServer(night: json([["visibility": "public", "card_url": NSNull()]]))
        let one = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
        let two = try await SupabaseAPI.shared.saveNightCard(Data([2]), nightId: nightId)
        XCTAssertNotEqual(one, two)
        XCTAssertTrue(cardDeletes.isEmpty, "No old card, nothing to delete.")
    }

    func testAFailedDeleteDoesNotFailTheSave() async throws {
        startCardServer(night: json([["visibility": "public", "card_url": "\(uid)/\(nightId)/card_old.jpg"]]),
                        delete: (500, #"{"message":"storage down"}"#))

        let result = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)

        guard case .saved = result else { return XCTFail("The save should still succeed") }
        XCTAssertEqual(cardDeletes.count, 1)
    }

    func testPrivateNightGetsNoCardUpload() async throws {
        startCardServer(night: json([["visibility": "private", "card_url": NSNull()]]))

        let result = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)

        XCTAssertEqual(result, .skippedPrivate)
        XCTAssertTrue(cardUploads.isEmpty, "Nothing goes to the night-cards bucket.")
        XCTAssertTrue(requests("PATCH", "/rest/v1/nights").isEmpty)
        XCTAssertTrue(cardDeletes.isEmpty)
    }

    func testAnyVisibilityOtherThanPublicCountsAsPrivate() async throws {
        startCardServer(night: json([["visibility": "followers", "card_url": NSNull()]]))
        let result = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
        XCTAssertEqual(result, .skippedPrivate)
        XCTAssertTrue(cardUploads.isEmpty)
    }

    func testBeforeThePrivateNightsMigrationTheCardStillSaves() async throws {
        let cardOnly = json([["card_url": NSNull()]])
        let updated = json([["id": nightId]])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            switch (rq.httpMethod ?? "GET", path) {
            case ("GET", "/rest/v1/nights"):
                let select = StubNetwork.query(rq)["select"] ?? ""
                return select.contains("visibility")
                    ? (400, #"{"code":"42703","message":"column nights.visibility does not exist"}"#)
                    : (200, cardOnly)
            case ("PATCH", "/rest/v1/nights"): return (200, updated)
            case ("POST", _) where path.hasPrefix("/storage/v1/object/night-cards/"): return (200, "{}")
            default: return (404, "{}")
            }
        }
        let result = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
        guard case .saved = result else { return XCTFail("Expected a save, got \(result)") }
        XCTAssertEqual(cardUploads.count, 1)
    }

    func testNoRowUpdatedKeepsTheOldCardAndDropsTheNewFile() async throws {
        let oldPath = "\(uid)/\(nightId)/card_old.jpg"
        startCardServer(night: json([["visibility": "public", "card_url": oldPath]]), patch: (200, "[]"))

        do {
            _ = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
            XCTFail("Expected the save to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, SupabaseAPI.cardNotSavedMessage)
        }
        let uploaded = try XCTUnwrap(cardUploads.first?.path)
            .replacingOccurrences(of: "/storage/v1/object/night-cards/", with: "")
        XCTAssertEqual(cardDeletes.map(deletedNames), [[uploaded]], "Only the new, unlinked file goes.")
    }

    func testARefusedRowUpdateDropsTheNewFileButNotTheOldCard() async throws {
        let oldPath = "\(uid)/\(nightId)/card_old.jpg"
        startCardServer(night: json([["visibility": "public", "card_url": oldPath]]),
                        patch: (403, #"{"code":"42501","message":"permission denied"}"#))
        do {
            _ = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
            XCTFail("Expected the save to fail")
        } catch {}
        let names = cardDeletes.flatMap(deletedNames)
        XCTAssertEqual(names.count, 1)
        XCTAssertFalse(names.contains(oldPath))
    }

    func testAnUnclearRowUpdateDeletesNothing() async throws {
        let oldPath = "\(uid)/\(nightId)/card_old.jpg"
        startCardServer(night: json([["visibility": "public", "card_url": oldPath]]),
                        patch: (502, #"{"message":"bad gateway"}"#))
        do {
            _ = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
            XCTFail("Expected the save to fail")
        } catch {}
        XCTAssertTrue(cardDeletes.isEmpty, "The update may have landed, so neither file is deleted.")
    }

    func testAnotherFoldersCardIsNeverDeleted() async throws {
        let someoneElse = "99999999-9999-4999-8999-999999999999/\(nightId)/card_x.jpg"
        startCardServer(night: json([["visibility": "public", "card_url": someoneElse]]))
        let result = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
        guard case .saved = result else { return XCTFail("Expected a save") }
        XCTAssertTrue(cardDeletes.isEmpty)
    }

    func testANightThatIsntOnTheServerGetsNoUpload() async {
        startCardServer(night: "[]")
        do {
            _ = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: nightId)
            XCTFail("Expected the save to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, SupabaseAPI.cardNotSavedMessage)
        }
        // A phone-only night can't reach the server later, so it isn't told to try again.
        do {
            _ = try await SupabaseAPI.shared.saveNightCard(Data([1]), nightId: "id1001")
            XCTFail("Expected the save to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, SupabaseAPI.cardNightNotOnServer)
        }
        XCTAssertTrue(cardUploads.isEmpty)
    }

    // MARK: Reading cards

    func testCardURLsAreSignedForOldAndNewRows() async {
        let newPath = "\(uid)/\(nightId)/card_abc.jpg"
        let oldPath = "\(uid)/\(nightId)/card_1700000000.jpg"
        StubNetwork.start { rq in
            if rq.url?.path == "/storage/v1/object/sign/night-cards" {
                return (200, Self.signReply(rq, bucket: "night-cards"))
            }
            return (404, "{}")
        }
        let old = publicURL("night-cards", oldPath)
        let resolved = await SupabaseAPI.shared.resolveNightCardURLs([newPath, old])
        XCTAssertEqual(resolved[newPath], signedURL("night-cards", newPath))
        XCTAssertEqual(resolved[old], signedURL("night-cards", oldPath))
        XCTAssertEqual(requests("POST", "/storage/v1/object/sign/night-cards").count, 1)
        XCTAssertTrue(requests("POST", "/storage/v1/object/sign/night-photos").isEmpty)
    }

    func testNightCardURLReadsTheRowAndSignsIt() async throws {
        let p = "\(uid)/\(nightId)/card_abc.jpg"
        let row = json([["card_url": p]])
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/rest/v1/nights" { return (200, row) }
            if path == "/storage/v1/object/sign/night-cards" { return (200, Self.signReply(rq, bucket: "night-cards")) }
            return (404, "{}")
        }
        let url = try await SupabaseAPI.shared.nightCardURL(nightId: nightId)
        XCTAssertEqual(url, signedURL("night-cards", p))
    }

    func testNightWithNoCardHasNoCardURL() async throws {
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/nights" ? (200, #"[{"card_url":null}]"#) : (404, "{}")
        }
        let url = try await SupabaseAPI.shared.nightCardURL(nightId: nightId)
        XCTAssertNil(url)
        XCTAssertTrue(requests("POST", "/storage/v1/object/sign/night-cards").isEmpty)
    }
}
