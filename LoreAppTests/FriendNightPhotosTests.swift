import XCTest
import ImageIO
import SwiftUI
import LoreCore
@testable import LoreApp

/// Someone tagged on a friend's night adds their photos to it: what is sent, whose they are on every
/// screen, and what happens when one doesn't make it. Offline.
@MainActor
final class FriendNightPhotosTests: XCTestCase {
    private var session: TestSession!
    private var folder: URL!
    private let api = SupabaseAPI.shared
    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let me = "11111111-1111-4111-8111-111111111111"
    private let sam = "52525252-5252-4252-8252-525252525252"
    private let night = "61616161-6161-4161-8161-616161616161"
    private let photoId = "71717171-7171-4171-8171-717171717171"
    private let rowId = "81818181-8181-4181-8181-818181818181"

    override func setUp() async throws {
        session = .signedIn(me)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FriendNightPhotos-\(UUID().uuidString)")
        OfflineCopies.store = SavedCopies(root: folder)
        api.clearSignedURLCache()
    }

    override func tearDown() async throws {
        OfflineCopies.clear()
        OfflineCopies.store = nil
        try? FileManager.default.removeItem(at: folder)
        session.end()
        StubNetwork.stop()
        api.clearSignedURLCache()
    }

    nonisolated private static func json(_ value: Any) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed), encoding: .utf8)!
    }

    private func signed(_ owner: String, _ photo: String) -> String {
        "\(base)/storage/v1/object/sign/night-photos/\(owner)/\(night)/\(photo).jpg?token=t"
    }

    /// Signs every photo; the rest is `answer`'s, or an empty list.
    private func serve(_ answer: @escaping (URLRequest) -> (Int, String)?) {
        StubNetwork.start { rq in
            if rq.url?.path == "/storage/v1/object/sign/night-photos" {
                let body = (try? JSONSerialization.jsonObject(with: rq.httpBody ?? Data())) as? [String: Any]
                return (200, Self.json((body?["paths"] as? [String] ?? []).map {
                    ["path": $0, "signedURL": "/object/sign/night-photos/\($0)?token=t", "error": NSNull()] as [String: Any]
                }))
            }
            return answer(rq) ?? (200, "[]")
        }
    }

    private func picture() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
    }

    // MARK: What is sent

    /// The file goes in your own folder under the night, and the server gets its full address: the only
    /// shape `contributed_photo_url_ok` takes. Never a row written straight to the table.
    func testAPhotoGoesInYourFolderThenOntoTheNight() async throws {
        let row = rowId
        serve { $0.url?.path == "/rest/v1/rpc/add_shared_night_photo" ? (200, Self.json(row)) : (200, "{}") }
        let link = try await api.addPhotoToFriendsNight(Data([1]), nightId: night.uppercased(), photoId: photoId, isRetry: false)
        XCTAssertEqual(link, signed(me, photoId))
        let sent = StubNetwork.requests.filter { $0.method == "POST" && !$0.path.contains("/sign/") }
        XCTAssertEqual(sent.map(\.path), ["/storage/v1/object/night-photos/\(me)/\(night)/\(photoId).jpg",
                                          "/rest/v1/rpc/add_shared_night_photo"])
        let body = sent.last?.json as? [String: String]
        XCTAssertEqual(body, ["p_night_id": night,
                              "p_url": "\(base)/storage/v1/object/public/night-photos/\(me)/\(night)/\(photoId).jpg"])
    }

    func testTryingAgainNeverAddsItTwice() async throws {
        let path = "\(me)/\(night)/\(photoId).jpg"
        serve { $0.url?.path == "/rest/v1/night_photos" ? (200, Self.json([["url": path]])) : nil }
        _ = try await api.addPhotoToFriendsNight(Data([1]), nightId: night, photoId: photoId, isRetry: true)
        XCTAssertFalse(StubNetwork.requests.contains { $0.path.contains("/rpc/") || $0.path.hasPrefix("/storage/v1/object/night-photos/") })
    }

    func testYouCanTakeYoursOffAndNobodyElses() async throws {
        let row = rowId
        serve { rq in
            switch rq.url?.path {
            case "/rest/v1/night_photos": return (200, StubNetwork.query(rq)["user_id"] == nil ? "[]" : Self.json([["id": row]]))
            case "/rest/v1/rpc/remove_shared_night_contribution": return (200, "true")
            default: return nil
            }
        }
        try await api.removePhotoFromFriendsNight(signed(me, photoId), nightId: night)
        let call = try XCTUnwrap(StubNetwork.requests.first { $0.path.contains("/rpc/") })
        XCTAssertEqual(call.json as? [String: String], ["p_kind": "photo", "p_id": rowId])
        XCTAssertTrue(StubNetwork.requests.contains { $0.method == "DELETE" && $0.path == "/storage/v1/object/night-photos" })

        serve { _ in nil }
        do {
            try await api.removePhotoFromFriendsNight(signed(sam, "a"), nightId: night)
            XCTFail("Sam's isn't yours to remove")
        } catch {}
        XCTAssertEqual(StubNetwork.requests.count, 0)
    }

    /// Your own night: a friend's photo can come off. Not yours this way, nor one on their own copy.
    func testYouCanTakeAFriendsPhotoOffYourNight() async throws {
        let row = rowId
        var removes = true
        serve { rq in
            switch rq.url?.path {
            case "/rest/v1/night_photos": return (200, Self.json([["id": row]]))
            case "/rest/v1/rpc/remove_shared_night_contribution": return (200, removes ? "true" : "false")
            default: return nil
            }
        }
        try await api.removeFriendsPhoto(signed(sam, "off"), fromMyNight: night)
        let asked = try XCTUnwrap(StubNetwork.requests.first { $0.path == "/rest/v1/night_photos" })
        XCTAssertEqual(asked.query["night_id"], "eq.\(night)")
        let call = try XCTUnwrap(StubNetwork.requests.first { $0.path.contains("/rpc/") })
        XCTAssertEqual(call.json as? [String: String], ["p_kind": "photo", "p_id": rowId])
        XCTAssertFalse(StubNetwork.requests.contains { $0.method == "DELETE" }, "the file is Sam's")

        removes = false
        do {
            try await api.removeFriendsPhoto(signed(sam, "kept"), fromMyNight: night)
            XCTFail("the server didn't remove it")
        } catch {}
        XCTAssertFalse(PhotoLoader.isDeleted(signed(sam, "kept")))
        XCTAssertTrue(PhotoLoader.isDeleted(signed(sam, "off")))
    }

    func testOnlyAFriendsPhotoOnThisNightHasRemove() {
        let ava = SBFriend(id: sam, username: "ava", displayName: "Ava Lee", avatarUrl: nil)
        let control = FriendsPhotosControl(nightId: night, me: me, tagged: [ava], failed: false, remove: { _ in })
        XCTAssertTrue(control.canRemove(signed(sam, "a")))
        XCTAssertEqual(control.friend(signed(sam, "a"))?.username, "ava")
        XCTAssertFalse(control.canRemove(signed(me, "a")))
        XCTAssertFalse(control.canRemove("\(sam)/\(photoId)/a.jpg"), "on her own copy of the night")
        XCTAssertFalse(control.canRemove("file:///a.png"))
        // Reporting whoever added it is the same report as from their profile.
        XCTAssertTrue(ReportTarget.user(id: sam, name: "ava").isActionable)
    }

    func testWhyOneCouldNotBeAdded() {
        func problem(_ code: String) -> NightAddPhotos.Problem {
            SupabaseAPI.addPhotoProblem(SupabaseAPI.Err.http(status: 400, code: code, message: ""))
        }
        XCTAssertEqual(problem("42501"), .refused)
        XCTAssertEqual(problem("54000"), .full)
        XCTAssertEqual(problem("22023"), .failed)
        XCTAssertEqual(SupabaseAPI.addPhotoProblem(URLError(.notConnectedToInternet)), .offline)
    }

    // MARK: Whose they are

    /// Mine is on Sam's night first: still his cover, his own photos and his share card without it.
    func testAFriendsPhotoIsNeverTheOwners() async throws {
        let mine = "\(me)/\(night)/\(photoId).jpg", his = "\(sam)/\(night)/a.jpg"
        let row: [String: Any] = ["id": night, "user_id": sam, "title": "WV Holiday Bar Crawl", "person": "", "date": "2026-12-12",
                                  "score": 8.0, "created_at": "2026-12-13T16:00:00Z", "visibility": "public", "stops": [Any](),
                                  "night_photos": [["id": rowId, "url": mine], ["id": photoId, "url": his]]]
        serve { $0.url?.path == "/rest/v1/nights" && (StubNetwork.query($0)["select"] ?? "").contains("night_photos")
            ? (200, Self.json([row])) : nil }
        let found = try await api.fetchFeedNight(id: night)
        let post = try XCTUnwrap(found).toFeedPost()
        XCTAssertEqual(post.ownPhotosCoverFirst, [signed(sam, "a")])
        XCTAssertEqual(post.coverURL, signed(sam, "a"))
        XCTAssertEqual(post.friendPhotoURLs, [signed(me, photoId)])
        XCTAssertEqual(post.topPhotos, [signed(sam, "a"), signed(me, photoId)], "it takes its turn on the card")
        XCTAssertEqual(FeedPostCard.shareData(for: post, showScore: true).photoURLs, [signed(sam, "a")])
        XCTAssertNotNil(post.postedAt)
    }

    /// On your own night: a friend's photo is with the others', and "Set as cover" never has it.
    func testYourOwnPageKeepsFriendsPhotosApart() async {
        let mine = "\(me)/\(night)/a.jpg", avas = "\(sam)/\(night)/b.jpg"
        let row: [String: Any] = ["id": night, "user_id": me, "visibility": "private", "tagged_from_night_id": NSNull(),
                                  "night_photos": [["url": avas], ["url": mine]]]
        let night = night
        serve { rq in
            switch rq.url?.path {
            case "/rest/v1/nights": return (200, Self.json([row]))
            case "/rest/v1/night_photos":
                return (200, Self.json([["id": "p2", "night_id": night, "url": avas], ["id": "p1", "night_id": night, "url": mine]]))
            default: return nil
            }
        }
        let others = await api.fetchFriendPhotos(nightId: night, originalId: nil)
        XCTAssertEqual(others, [signed(sam, "b")])
        let ev = Evening(id: night, title: "Out", person: "", date: "2026-12-12", stopIds: [])
        let index = await api.photoIndex(for: [ev], db: AppDatabase(), perStop: true, covers: true)
        XCTAssertEqual(index.refsByNight[night]?.map(\.id), ["p1"])
        XCTAssertEqual(index.byNight[night], [signed(me, "a")])
        let own = try? await api.fetchNightPhotos(nightId: night)
        XCTAssertEqual(own, [signed(me, "a")])
    }

    func testAPhotoJustAddedShowsOnce() {
        var post = FeedPost(id: night, who: "sam", initials: "S", when: "2h", title: "Out", person: "", score: 8, stops: [],
                            photoURLs: [signed(sam, "a")], rankContext: "", comments: 0)
        XCTAssertEqual(post.photos(with: [signed(me, "m")]), [signed(sam, "a"), signed(me, "m")])
        post.friendPhotoURLs = [signed(me, "m") + "2"]
        XCTAssertEqual(post.photos(with: [signed(me, "m")]).count, 2, "the same photo, signed again")
    }

    // MARK: On their way

    private func settle(_ store: FriendNightPhotos, until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testTheyLandOneByOne() async {
        let store = FriendNightPhotos(send: { _, _, id, _ in "https://x/\(id)" }, undo: { _, _ in })
        store.add(picture(), to: night.uppercased())
        store.add(picture(), to: night)
        XCTAssertEqual(store.items(on: night).count, 2, "there at once")
        let ids = store.items.map(\.id)
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(store.landed[night], ids.map { "https://x/\($0)" })
        store.taken(night)
        XCTAssertNil(store.landed[night])
    }

    /// Taken off on your own copy before the friend's page was opened: it came back there, broken.
    func testOneTakenOffAfterItLandedStaysOff() async {
        let store = FriendNightPhotos(send: { [me, base] _, night, id, _ in
            "\(base)/storage/v1/object/sign/night-photos/\(me)/\(night)/\(id).jpg?token=t"
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        store.add(picture(), to: night)
        let ids = store.items.map(\.id)
        await settle(store) { store.items.isEmpty }
        store.removed(signed(me, ids[0]) + "2")
        XCTAssertEqual(store.landed[night], [signed(me, ids[1])], "signed again, it's still the same photo")
        store.removed(signed(me, ids[1]))
        XCTAssertNil(store.landed[night])
    }

    /// Two friends' nights at once: the first to finish took the news of both, and the other never said so.
    func testTwoNightsAtOnceEachSayTheyLanded() async {
        let other = "61616161-6161-4161-8161-616161616162"
        var held: [String: CheckedContinuation<Void, Never>] = [:]
        var tries: [String: Int] = [:]
        let store = FriendNightPhotos(send: { _, night, id, _ in
            tries[night, default: 0] += 1
            // `other`'s first is up at once, and its second is still on its way when `night` finishes.
            if night != other || tries[night] == 2 { await withCheckedContinuation { held[night] = $0 } }
            if tries[other] == 2, night == other { throw URLError(.notConnectedToInternet) }
            return "https://x/\(id)"
        }, undo: { _, _ in })
        var said = 0
        let token = NotificationCenter.default.addObserver(forName: FriendNightPhotos.didLand, object: nil, queue: nil) { _ in said += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        store.add(picture(), to: night)
        store.add(picture(), to: other)
        store.add(picture(), to: other)
        await settle(store) { held.count == 2 }
        XCTAssertEqual(store.landed[other]?.count, 1)
        held[night]?.resume()
        await settle(store) { said == 1 }
        XCTAssertEqual(said, 1)
        held[other]?.resume()
        await settle(store) { said == 2 }
        XCTAssertEqual(said, 2, "the other night's page has one to load too")
    }

    /// On your copy, each left the page as it landed, until all of them were up.
    func testOnYourCopyOnesThatLandedStayOnThePage() {
        let own = [signed(me, "a")]
        XCTAssertEqual(NightRecapView.withLanded(own, landed: [signed(me, "b")]), own + [signed(me, "b")])
        XCTAssertEqual(NightRecapView.withLanded(own, landed: [signed(me, "a") + "2"]), own, "loaded since, signed again")
    }

    /// Holds a photo's write to the phone until it's let go.
    @MainActor
    private final class SlowKeep {
        var held: Set<String> = []
        private(set) var written: Set<String> = []

        func keep(_ photo: SavedFriendPhoto, _ owner: String, _ turn: Int) async {
            for _ in 0..<500 where held.contains(photo.id) { try? await Task.sleep(for: .milliseconds(10)) }
            photo.keep(owner: owner, turn: turn)
            written.insert(photo.id)
        }
    }

    /// The night shows them in the order they went up, so that is the order they were added in, however
    /// long each takes to be kept on the phone first. Another night's don't wait for them.
    func testTheyGoUpInTheOrderTheyWereAdded() async {
        let slow = SlowKeep()
        var sent: [String] = []
        let store = FriendNightPhotos(send: { _, _, id, _ in
            sent.append(id)
            return "https://x/\(id)"
        }, undo: { _, _ in }, keep: { await slow.keep($0, $1, $2) })
        for _ in 0..<3 { store.add(picture(), to: night) }
        store.add(picture(), to: photoId)
        let ids = store.items(on: night).map(\.id), other = store.items(on: photoId).map(\.id)
        slow.held = [ids[0]]
        await settle(store) { slow.written.count == 3 && sent == other }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(sent, other, "the night's first isn't ready, so its others wait")
        slow.held = []
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(sent, other + ids)
        XCTAssertEqual(store.landed[night], ids.map { "https://x/\($0)" })
        XCTAssertTrue(kept.isEmpty)
    }

    /// One that can't be made ready, or written to the phone, never holds up the ones after it.
    func testOneThatCannotBeSavedDoesNotHoldUpTheOthers() async throws {
        // A file where the folder should be: nothing can be written.
        try Data().write(to: folder)
        var sent: [String] = []
        let store = FriendNightPhotos(send: { _, _, id, _ in
            sent.append(id)
            return "https://x/\(id)"
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        store.add(UIImage(), to: night)
        store.add(picture(), to: night)
        let ids = store.items.map(\.id)
        await settle(store) { sent.count == 2 && store.items.count == 1 }
        XCTAssertTrue(kept.isEmpty, "none could be written")
        XCTAssertEqual(sent, [ids[0], ids[2]], "sent all the same, in order")
        XCTAssertEqual(store.items.map(\.id), [ids[1]])
        XCTAssertEqual(store.items.map(\.problem), [.failed], "there's no photo in it to send, and it says so")
        store.drop(night)
        XCTAssertTrue(store.items.isEmpty)
    }

    /// Signed out while the first is being written: the next account's on the same night don't wait for it.
    func testSignedOutWhileOneIsBeingKeptTheNextAccountsStillGo() async {
        let slow = SlowKeep()
        var sent: [String] = []
        let store = FriendNightPhotos(send: { _, _, id, _ in
            sent.append(id)
            return "https://x/\(id)"
        }, undo: { _, _ in }, keep: { await slow.keep($0, $1, $2) })
        store.add(picture(), to: night)
        let first = store.items[0].id
        slow.held = [first]
        store.removeAll()
        OfflineCopies.clear()
        session.signIn(sam)
        store.add(picture(), to: night)
        let theirs = store.items.map(\.id)
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(sent, theirs)
        slow.held = []
        await settle(store) { slow.written.contains(first) }
        XCTAssertTrue(slow.written.contains(first))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(sent, theirs)
        XCTAssertTrue(kept.isEmpty, "nothing of the last account's is left")
    }

    /// More added while the first ones wait for a connection: the first ones still go first.
    func testMoreAddedAfterBeingOfflineGoAfterTheFirstOnes() async {
        var offline = true
        var sent: [String] = []
        let store = FriendNightPhotos(send: { _, _, id, _ in
            if offline { throw URLError(.notConnectedToInternet) }
            sent.append(id)
            return "https://x/\(id)"
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        store.add(picture(), to: night)
        await settle(store) { store.items.allSatisfy { $0.problem == .offline } }
        offline = false
        store.add(picture(), to: night)
        let ids = store.items.map(\.id)
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(sent, ids)
    }

    /// Left out while it was still being written to the phone: it isn't there for the next run to send.
    func testLeftOutWhileItIsBeingKeptItIsNotSentLater() async {
        let slow = SlowKeep()
        let store = FriendNightPhotos(send: { _, _, _, _ in throw URLError(.notConnectedToInternet) }, undo: { _, _ in },
                                      keep: { await slow.keep($0, $1, $2) })
        store.add(picture(), to: night)
        store.add(picture(), to: night)
        let second = store.items[1].id
        slow.held = [second]
        await settle(store) { store.items.allSatisfy { $0.problem == .offline } }
        XCTAssertEqual(store.items.map(\.problem), [.offline, .offline])
        store.drop(night)
        XCTAssertTrue(store.items.isEmpty)
        slow.held = []
        await settle(store) { slow.written.contains(second) && self.kept.isEmpty }
        XCTAssertTrue(slow.written.contains(second))
        XCTAssertTrue(kept.isEmpty)
        let next = FriendNightPhotos(send: { _, _, _, _ in XCTFail("it was left out"); return "" }, undo: { _, _ in })
        await next.resume()
        XCTAssertTrue(next.items.isEmpty)
    }

    /// Offline: the rest aren't each tried in turn, and trying again sends the same photos.
    func testOfflineTheyWaitForYouToTryAgain() async {
        var offline = true
        var sent: [(id: String, isRetry: Bool)] = []
        let store = FriendNightPhotos(send: { _, _, id, isRetry in
            sent.append((id, isRetry))
            if offline { throw URLError(.notConnectedToInternet) }
            return "https://x/\(id)"
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        store.add(picture(), to: night)
        let ids = store.items.map(\.id)
        await settle(store) { store.items.allSatisfy { $0.problem != nil } }
        XCTAssertEqual(store.items.map(\.problem), [.offline, .offline])
        XCTAssertEqual(sent.map(\.id), [ids[0]])
        offline = false
        store.retry(night)
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(sent.dropFirst().map(\.isRetry), [true, true])
        XCTAssertEqual(sent.dropFirst().map(\.id), ids, "the same photos, in the order they were added")
    }

    /// Left out after a try whose answer never came: it may be on the night, so it's taken off.
    func testLeavingOneOutTakesItBack() async {
        var undone: [String] = []
        let store = FriendNightPhotos(send: { _, _, _, _ in throw URLError(.timedOut) }, undo: { undone.append("\($0)/\($1)") })
        store.add(picture(), to: night)
        let id = store.items[0].id
        await settle(store) { store.items[0].problem != nil }
        store.drop(night)
        XCTAssertTrue(store.items.isEmpty)
        await settle(store) { !undone.isEmpty }
        XCTAssertEqual(undone, ["\(night)/\(id)"])
    }

    // MARK: Lore closed, or offline

    private var kept: [SavedFriendPhoto] { SavedFriendPhoto.waiting(for: me, except: []) }

    /// One that was on its way when Lore was closed: its answer never comes.
    private func closedMidWay(_ count: Int) async -> [String] {
        let store = FriendNightPhotos(send: { _, _, _, _ in try await Task.sleep(for: .seconds(600)); return "" }, undo: { _, _ in })
        for _ in 0..<count { store.add(picture(), to: night) }
        await settle(store) { self.kept.count == count }
        XCTAssertEqual(store.items.count, count)
        XCTAssertEqual(kept.map(\.id), store.items.map(\.id), "in the order they were added")
        store.removeAll()
        return kept.map(\.id)
    }

    /// Closed mid-way: the next run sends what's left under the same names, and nothing after that.
    func testClosedMidWayTheyGoOnWhenLoreOpens() async {
        let ids = await closedMidWay(3)
        XCTAssertEqual(ids.count, 3)
        var sent: [(id: String, night: String, isRetry: Bool, bytes: Int)] = []
        let next = FriendNightPhotos(send: { jpeg, night, id, isRetry in
            sent.append((id, night, isRetry, jpeg.count))
            return "https://x/\(id)"
        }, undo: { _, _ in XCTFail("nothing to take back") })
        await next.resume()
        await settle(next) { next.items.isEmpty && !sent.isEmpty }
        XCTAssertEqual(sent.map(\.id), ids)
        XCTAssertEqual(Set(sent.map(\.night)), [night])
        XCTAssertTrue(sent.allSatisfy { $0.isRetry && $0.bytes > 0 }, "each may be on the night already")
        XCTAssertTrue(kept.isEmpty)
        await next.resume()
        await FriendNightPhotos(send: { _, _, _, _ in XCTFail("sent twice"); return "" }, undo: { _, _ in }).resume()
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(next.landed[night]?.count, 3)
    }

    /// One added while the last run's are still being read from the phone goes after them, and they keep
    /// their order even though the phone's clock was ahead when they were added.
    func testOneAddedAsLoreOpensGoesAfterTheLastRunsOnes() async throws {
        let turn = try XCTUnwrap(OfflineCopies.store).turn
        let jpeg = try XCTUnwrap(picture().uploadJPEG())
        let ahead = Date().addingTimeInterval(3600)
        // Named so that the order they're listed in isn't the order they were added in.
        let ids = ["c", "a", "b"].map { "\($0)1717171-7171-4171-8171-717171717171" }
        for (i, id) in ids.enumerated() {
            SavedFriendPhoto(id: id, nightId: night, addedAt: ahead.addingTimeInterval(Double(i)), jpeg: jpeg)
                .keep(owner: me, turn: turn)
        }
        var sent: [String] = [], offline = true
        let next = FriendNightPhotos(send: { _, _, id, _ in
            if offline { throw URLError(.notConnectedToInternet) }
            sent.append(id)
            return "https://x/\(id)"
        }, undo: { _, _ in })
        let reading = Task { await next.resume() }
        await Task.yield()
        next.add(picture(), to: night)
        let new = next.items.last?.id
        await reading.value
        next.add(picture(), to: night)
        let last = next.items.last?.id
        let all = ids + [new, last].compactMap { $0 }
        XCTAssertEqual(next.items.map(\.id), all)
        await settle(next) { self.kept.count == 5 && next.items.allSatisfy { $0.problem == .offline } }
        // `new` was added before the clock was known to be ahead, so only `last` is sure to sort after.
        XCTAssertEqual(kept.last?.id, last)
        offline = false
        next.retry(night)
        await settle(next) { next.items.isEmpty }
        XCTAssertEqual(sent, all)
        XCTAssertTrue(kept.isEmpty)
    }

    /// It's on the phone before its upload starts, as it's sent and with nothing about where it was taken.
    func testItIsKeptBeforeItIsSent() async throws {
        var keptWhenSent: [SavedFriendPhoto] = []
        let store = FriendNightPhotos(send: { [me] jpeg, _, id, _ in
            keptWhenSent = SavedFriendPhoto.waiting(for: me, except: []).filter { $0.jpeg == jpeg }
            return "https://x/\(id)"
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        let id = store.items[0].id
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(keptWhenSent.map(\.id), [id])
        let source = try XCTUnwrap(CGImageSourceCreateWithData(XCTUnwrap(keptWhenSent.first).jpeg as CFData, nil))
        let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertNil(about?[kCGImagePropertyGPSDictionary])
        XCTAssertTrue(kept.isEmpty)
    }

    /// It landed and Lore was closed before the answer came: the next run finds it there and adds nothing.
    func testAnAnswerThatWasLostAddsNothingTwice() async {
        let ids = await closedMidWay(1)
        let path = "\(me)/\(night)/\(ids[0]).jpg"
        serve { $0.url?.path == "/rest/v1/night_photos" ? (200, Self.json([["url": path]])) : nil }
        let next = FriendNightPhotos()
        await next.resume()
        await settle(next) { next.items.isEmpty }
        XCTAssertEqual(next.landed[night], [signed(me, ids[0])])
        XCTAssertFalse(StubNetwork.requests.contains { $0.path.contains("/rpc/") || $0.path.hasPrefix("/storage/v1/object/night-photos/") })
        XCTAssertTrue(kept.isEmpty)
    }

    /// Signed out, then someone else signs in: theirs are never sent, and none are left on the phone.
    func testAnotherAccountNeverSendsThem() async {
        let store = FriendNightPhotos(send: { _, _, _, _ in throw URLError(.notConnectedToInternet) }, undo: { _, _ in })
        store.add(picture(), to: night)
        await settle(store) { store.items.first?.problem != nil }
        XCTAssertEqual(kept.count, 1)

        // Even with the copy still there.
        session.signIn(sam)
        let theirs = FriendNightPhotos(send: { _, _, _, _ in XCTFail("not theirs to send"); return "" }, undo: { _, _ in })
        await theirs.resume()
        XCTAssertTrue(theirs.items.isEmpty)
        await store.resume()
        store.retry(night)
        await settle(store) { store.items.isEmpty }
        XCTAssertTrue(store.items.isEmpty)

        store.removeAll()
        OfflineCopies.clear()
        session.signIn(me)
        XCTAssertTrue(kept.isEmpty)
        await theirs.resume()
        XCTAssertTrue(theirs.items.isEmpty)
    }

    /// Regression: photos still waiting for a friend's night were deleted by a log out, or a refused session.
    func testTheyWaitForTheirAccountToSignInAgain() async {
        let ids = await closedMidWay(2)
        OfflineCopies.clear()
        session.signIn(sam)
        XCTAssertFalse(SavedFriendPhoto.bringBack(owner: sam))
        XCTAssertFalse(SavedFriendPhoto.bringBack(owner: me), "not while someone else is signed in")
        XCTAssertTrue(SavedFriendPhoto.waiting(for: sam, except: []).isEmpty)
        OfflineCopies.clear()

        session.signIn(me)
        XCTAssertTrue(kept.isEmpty, "set aside")
        XCTAssertTrue(SavedFriendPhoto.bringBack(owner: me))
        XCTAssertEqual(kept.map(\.id), ids)
        var sent: [String] = []
        let next = FriendNightPhotos(send: { _, _, id, _ in sent.append(id); return "https://x/\(id)" }, undo: { _, _ in })
        await next.resume()
        await settle(next) { next.items.isEmpty && !sent.isEmpty }
        XCTAssertEqual(sent, ids)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertFalse(SavedFriendPhoto.bringBack(owner: me), "once")
    }

    /// Those set aside earlier and those still on their way.
    func testDeletingTheAccountDeletesThem() async {
        _ = await closedMidWay(1)
        OfflineCopies.clear()
        _ = await closedMidWay(1)
        OfflineCopies.clear(deleted: true, owner: me)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertFalse(SavedFriendPhoto.bringBack(owner: me))
    }

    /// The account changes between the file and the row: the row isn't asked for with the next one's session.
    func testAnAccountSwitchMidUploadStopsIt() async {
        let session = session!, sam = sam
        serve { rq in
            if rq.url?.path.hasPrefix("/storage/v1/object/night-photos/") == true { session.signIn(sam) }
            return (200, "{}")
        }
        do {
            _ = try await api.addPhotoToFriendsNight(Data([1]), nightId: night, photoId: photoId, isRetry: false)
            XCTFail("it was the last account's")
        } catch {}
        XCTAssertFalse(StubNetwork.requests.contains { $0.path.contains("/rpc/") })
    }

    /// One added as someone logs out isn't written after their copies were cleared.
    func testLogOutAsOneIsKeptLeavesNothing() async {
        let store = FriendNightPhotos(send: { _, _, _, _ in XCTFail("signed out"); return "" }, undo: { _, _ in })
        store.add(picture(), to: night)
        store.removeAll()
        OfflineCopies.clear()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(kept.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
    }

    /// The night is gone, or you're off it: tried once, said once, and nothing is left on the phone.
    func testANightThatIsGoneIsGivenUpOn() async {
        let ids = await closedMidWay(2)
        var lines: [String] = [], tries = 0, undone: Set<String> = []
        let said = NotificationCenter.default.addObserver(forName: FriendNightPhotos.gaveUp, object: nil, queue: nil) {
            lines.append($0.object as? String ?? "")
        }
        defer { NotificationCenter.default.removeObserver(said) }
        let next = FriendNightPhotos(send: { _, _, _, _ in
            tries += 1
            throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "not_on_this_night")
        }, undo: { undone.insert($1) })
        await next.resume()
        await settle(next) { next.items.isEmpty && undone.count == 2 }
        XCTAssertEqual(tries, 1)
        XCTAssertEqual(lines, [NightAddPhotos.gaveUp(2, .refused)])
        XCTAssertEqual(undone, Set(ids), "a file that did go up comes down")
        XCTAssertTrue(kept.isEmpty)
        await next.resume()
        XCTAssertEqual(tries, 1)
    }

    /// From a tap just now it's said on the page, and isn't kept for later either.
    func testRefusedOnThePageIsSaidThere() async {
        let store = FriendNightPhotos(send: { _, _, _, _ in
            throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "not_on_this_night")
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        await settle(store) { store.items.first?.problem != nil }
        XCTAssertEqual(store.items.map(\.problem), [.refused])
        XCTAssertTrue(kept.isEmpty)
    }

    /// Offline they wait on the phone, and go by themselves when it's back: once, however often that's said.
    func testTheyGoWhenTheConnectionIsBack() async {
        var offline = true, tries = 0
        let store = FriendNightPhotos(send: { _, _, id, _ in
            tries += 1
            if offline { throw URLError(.notConnectedToInternet) }
            return "https://x/\(id)"
        }, undo: { _, _ in }, gap: 0.5)
        store.add(picture(), to: night)
        store.add(picture(), to: night)
        await settle(store) { store.items.allSatisfy { $0.problem == .offline } && self.kept.count == 2 }
        XCTAssertEqual(kept.count, 2)
        // It only seemed to be back. Said again at once, it waits its turn.
        store.connectionCameBack()
        await settle(store) { tries == 2 && store.items.allSatisfy { $0.problem != nil } }
        store.connectionCameBack()
        store.connectionCameBack()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(tries, 2)
        offline = false
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(tries, 4)
        XCTAssertEqual(store.landed[night]?.count, 2)
        XCTAssertTrue(kept.isEmpty)
    }

    /// Cut off while Lore was away: it was back before the failure was known.
    func testOneCutOffWhileAwayIsTriedAgain() async {
        var answer: CheckedContinuation<Void, Never>?
        var tries: [Bool] = []
        let store = FriendNightPhotos(send: { _, _, id, isRetry in
            tries.append(isRetry)
            if tries.count > 1 { return "https://x/\(id)" }
            await withCheckedContinuation { answer = $0 }
            throw URLError(.networkConnectionLost)
        }, undo: { _, _ in })
        store.add(picture(), to: night)
        await settle(store) { answer != nil }
        await store.resume()
        answer?.resume()
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(tries, [false, true])
    }

    /// Left out, or taken off the night, it's off the phone too.
    func testLeftOutOrTakenOffItIsNotSentLater() async {
        let store = FriendNightPhotos(send: { _, _, _, _ in throw URLError(.timedOut) }, undo: { _, _ in })
        store.add(picture(), to: night)
        store.add(picture(), to: night)
        await settle(store) { self.kept.count == 2 && store.items.allSatisfy { $0.problem != nil } }
        store.removed(signed(me, store.items[0].id))
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(kept.map(\.id), store.items.map(\.id))
        store.drop(night)
        XCTAssertTrue(kept.isEmpty)
        await store.resume()
        XCTAssertTrue(store.items.isEmpty)
    }

    // MARK: The ones on the phone

    private struct Library: ImportPhotoReading {
        var access: ImportAccess
        var found: [ImportPhoto] = []
        func requestAccess() async -> ImportAccess { XCTFail("never asked for here"); return access }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
            XCTAssertTrue(access.canRead, "never read without access")
            return found
        }
    }

    private struct Pictures: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { nil }
        func image(_ id: String) async -> UIImage? {
            id == "gone" ? nil : UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        }
    }

    private func post() -> FeedPost {
        FeedPost(id: night, who: "sam", initials: "S", when: "2h", title: "Out", person: "", score: 8, stops: [], rankContext: "",
                 comments: 0, ownerId: sam, nightDate: "2026-12-12", nightId: night)
    }

    private func taken(_ ids: [String]) throws -> [ImportPhoto] {
        let window = try XCTUnwrap(NightDraftRules.window(nightDate: "2026-12-12", calendar: .current))
        return ids.enumerated().map { i, id in
            ImportPhoto(id: id, takenAt: window.start.addingTimeInterval(Double(i + 1) * 600), latitude: 0, longitude: 0)
        }
    }

    func testNothingIsOfferedWithoutTheWholeLibrary() async throws {
        for access in [ImportAccess.notAsked, .limited, .denied] {
            let model = NightAddModel(library: Library(access: access, found: try taken(["a"])), images: Pictures(), visits: { [] })
            await model.look(for: post())
            XCTAssertFalse(model.offersOnPage, "\(access)")
        }
    }

    /// Nothing is sent until Add, one left out stays, and one that can't be read is said.
    func testOnlyThePickedOnesGo() async throws {
        let store = FriendNightPhotos(send: { _, _, id, _ in "https://x/\(id)" }, undo: { _, _ in })
        let model = NightAddModel(library: Library(access: .allowed, found: try taken(["a", "b", "gone"])), images: Pictures(),
                                  visits: { [] }, uploads: store)
        await model.look(for: post())
        XCTAssertEqual(model.found, ["a", "b", "gone"])
        XCTAssertTrue(store.items.isEmpty)
        model.toggle("b")
        XCTAssertEqual(model.picked(room: 30), ["a", "gone"])
        XCTAssertEqual(model.offered(room: 2).count, 2)
        await model.add(to: night, room: 30)
        XCTAssertEqual(model.missed, 1)
        XCTAssertEqual(model.found, [])
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(store.landed[night]?.count, 1)
    }

    func testANightWithNoPhotosHasOneRow() throws {
        let view = NightAddYours(nightId: night, room: 30, underTakes: false, offers: true, showsRow: true,
                                 model: NightAddModel(library: Library(access: .denied), images: Pictures(), visits: { [] }),
                                 uploads: FriendNightPhotos(send: { _, _, _, _ in "" }, undo: { _, _ in }), onPick: {})
        try ScreenElements.read(view) { elements in
            XCTAssertNotNil(ScreenElements.button("Add your photos", in: elements))
        }
        try ScreenElements.read(NightPhotosGrid(urls: [], includesOthers: false, onOpen: { _ in })) { elements in
            XCTAssertFalse(ScreenElements.labels(elements).contains("0"))
        }
    }
}
