import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Someone tagged on a friend's night adds their photos to it: what is sent, whose they are on every
/// screen, and what happens when one doesn't make it. Offline.
@MainActor
final class FriendNightPhotosTests: XCTestCase {
    private var session: TestSession!
    private let api = SupabaseAPI.shared
    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let me = "11111111-1111-4111-8111-111111111111"
    private let sam = "52525252-5252-4252-8252-525252525252"
    private let night = "61616161-6161-4161-8161-616161616161"
    private let photoId = "71717171-7171-4171-8171-717171717171"
    private let rowId = "81818181-8181-4181-8181-818181818181"

    override func setUp() async throws {
        session = .signedIn(me)
        api.clearSignedURLCache()
    }

    override func tearDown() async throws {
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
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(store.landed[night]?.count, 2)
        store.taken(night)
        XCTAssertNil(store.landed[night])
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
        await settle(store) { store.items.allSatisfy { $0.problem != nil } }
        XCTAssertEqual(store.items.map(\.problem), [.offline, .offline])
        XCTAssertEqual(sent.count, 1)
        offline = false
        store.retry(night)
        await settle(store) { store.items.isEmpty }
        XCTAssertEqual(sent.dropFirst().map(\.isRetry), [true, true])
        XCTAssertEqual(sent[0].id, sent[1].id)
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

    // MARK: The ones on the phone

    private struct Library: ImportPhotoReading {
        var access: ImportAccess
        var found: [ImportPhoto] = []
        func requestAccess() async -> ImportAccess { XCTFail("never asked for here"); return access }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
            XCTAssertEqual(access, .allowed, "read only with the whole library")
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
            XCTAssertEqual(model.found, [], "\(access)")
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
