import XCTest
import LoreCore
@testable import LoreApp

/// Log out keeps this account's unsent nights, and their photos, on the phone until the same
/// account logs back in. Nobody else who signs in here sees or sends them, and deleting the
/// account still deletes them.
///
/// Runs the real `AuthModel`, `AppModel`, `StopPhotoUploads` and `SupabaseAPI`, on the files the
/// app really uses. Every request is answered by `RecordingNetwork`, from `FakeBackend`: nothing
/// goes over the network. Made-up accounts.
@MainActor
final class KeptNightsLogOutTests: XCTestCase {
    private let a = "aaaaaaaa-1111-4111-8111-111111111111"
    private let b = "bbbbbbbb-2222-4222-8222-222222222222"
    private let night1 = "cccccccc-0001-4001-8001-000000000001"
    private let night2 = "cccccccc-0002-4002-8002-000000000002"
    private let stop1 = "dddddddd-0001-4001-8001-000000000001"
    private let stop2 = "dddddddd-0002-4002-8002-000000000002"
    private let friendsNight = "eeeeeeee-0001-4001-8001-000000000001"
    private let dir = PendingWriteStore.defaultDirectory()

    private var savedDefaults: [String: Any] = [:]
    private var realVisits: VisitMonitoring!
    private var backend: FakeBackend!
    private var retryWaitsOver = false

    override func setUp() async throws {
        // Delete account clears every preference, so keep them all and put them back.
        savedDefaults = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        UserDefaults.standard.removeObject(forKey: "push.deviceToken")
        UserDefaults.standard.removeObject(forKey: "lore.rankedCopies")
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
        StopPhotoUploads.shared.removeAll()
        // Anything a run that was stopped partway left behind.
        for id in [a, b] { PendingWriteStore.removeAll(directory: dir, ownerId: id) }
        let backend = FakeBackend()
        self.backend = backend
        RecordingNetwork.start { backend.reply(to: $0) }
    }

    override func tearDown() async throws {
        for id in [a, b] { PendingWriteStore.removeAll(directory: dir, ownerId: id) }
        for night in [night1, night2] { StopPhotoUploads.shared.discard(nightId: night) }
        StopPhotoUploads.shared.removeAll()
        RecordingNetwork.stop()
        LocationManager.shared.visits = realVisits
        UserDefaults.standard.setPersistentDomain(savedDefaults, forName: domain)
    }

    private var domain: String { Bundle.main.bundleIdentifier ?? "" }

    // MARK: Log out, another account, log back in

    func testUnsentNightsWaitForTheirOwnAccountThenSyncOnceWithTheirPhotos() async throws {
        // A logs two nights the server doesn't take: one with a photo of its stop and one of the
        // whole night.
        logIn(a, token: "a-first")
        backend.refusesNights = true
        let first = makeModel()
        first.loadFromServer()
        await waitUntil { first.historyState.isLoaded }
        let stopJPEG = Data([0xFF, 0xD8, 0x01, 0xFF, 0xD9])
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: stop1, stopName: "Noodle Bar", sortOrder: 0,
                                                      jpegs: [stopJPEG])], nightId: night1)
        commit(night1, stop: stop1, "Noodle Bar", to: first, photos: [photo()], rankedFrom: friendsNight)
        commit(night2, stop: stop2, "Sky Lounge", to: first)
        await waitUntil { first.pendingStore.nights.map(\.attempts) == [1, 1] }
        XCTAssertEqual(AuthModel().nightsOnlyOnThisPhone, 2)

        // Log out: kept, but not where the next account could reach them.
        let wholeNightJPEG = try XCTUnwrap(first.pendingStore.photos.first.flatMap { first.pendingStore.photoData(id: $0.id) })
        AuthModel().logOut()
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty, "the shared upload queue is empty")
        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertTrue(first.pendingStore.isClosed)

        // Signed out, the server is fine again and A's last retry comes due: nothing is sent.
        backend.refusesNights = false
        backend.forgetRequests()
        retryWaitsOver = true
        first.retryNow()
        await first.syncIdle()
        XCTAssertEqual(backend.writes, [], "sent while logged out")

        // B signs in: sees nothing, sends nothing, and its own log out and deletion touch nothing of A's.
        logIn(b, token: "b-token")
        XCTAssertEqual(AuthModel().nightsOnlyOnThisPhone, 0)
        let other = makeModel()
        other.loadFromServer()
        await other.syncIdle()
        XCTAssertTrue(other.historyState.isLoaded)
        XCTAssertTrue(other.db.evenings.isEmpty)
        XCTAssertTrue(other.loggedEvenings.isEmpty)
        XCTAssertFalse(other.pendingStore.hasUnsent)
        first.retryNow()
        await first.syncIdle()
        XCTAssertEqual(backend.writes, [], "sent under another account")
        AuthModel().logOut()
        logIn(b, token: "b-token")
        let problem = await AuthModel().deleteAccount()
        XCTAssertNil(problem)

        // A logs back in: both nights are there at once, then sent, with their photos.
        logIn(a, token: "a-second")
        XCTAssertEqual(AuthModel().nightsOnlyOnThisPhone, 2)
        backend.forgetRequests()
        let back = makeModel()
        back.loadFromServer()
        XCTAssertEqual(RankedCopies.copy(of: friendsNight), night1, "Rank it too doesn't offer a second copy")
        XCTAssertEqual(StopPhotoUploads.shared.pending(for: night1).count, 1)
        await back.syncIdle()
        await waitUntil { StopPhotoUploads.shared.items.isEmpty && StopPhotoUploads.shared.busyNights.isEmpty }

        XCTAssertEqual(Set(back.db.evenings.keys), [night1, night2])
        XCTAssertEqual(backend.nights, [night1, night2])
        XCTAssertEqual(backend.stops.map(\.id), [stop1, stop2])
        XCTAssertEqual(backend.photoRows.count, 2)
        XCTAssertEqual(backend.photoRows.filter { $0.stopId == stop1 }.map(\.nightId), [night1])
        XCTAssertEqual(backend.photoRows.filter { $0.stopId == nil }.map(\.nightId), [night1])
        XCTAssertEqual(Set(backend.objects.values), [stopJPEG, wholeNightJPEG], "the same photos, byte for byte")
        XCTAssertEqual(backend.writeTokens, ["a-second"], "all under A's new session")
        XCTAssertEqual(RankedCopies.copy(of: friendsNight), night1)

        // Sent once: nothing is left on the phone, and the next session sends nothing.
        XCTAssertEqual(AuthModel().nightsOnlyOnThisPhone, 0)
        XCTAssertFalse(PendingWriteStore(directory: dir, ownerId: a).hasUnsent)
        XCTAssertEqual(photoFiles(of: a), [])
        backend.forgetRequests()
        let later = makeModel()
        later.loadFromServer()
        await later.syncIdle()
        XCTAssertEqual(backend.writes, [])
    }

    /// A night held to be ranked waits with its photos too, and opens as the log screen's draft
    /// for the same account only. The unfinished draft on New night out still goes.
    func testAHeldNightWaitsForItsAccount() throws {
        logIn(a, token: "a")
        let store = PendingWriteStore(directory: dir, ownerId: a)
        store.hold(HeldNight(id: night1, ownerId: a, title: "Held", person: "", date: "2026-12-09",
                             stops: [HeldStop(tmpId: "t1", name: "Noodle Bar", category: .dinner, timeMinutes: 1200)],
                             createdAt: Date()),
                   photos: ["t1": [try XCTUnwrap(photo().jpegData(compressionQuality: 0.8))]])
        AuthModel().logOut()

        logIn(b, token: "b")
        XCTAssertTrue(makeModel().heldNights.isEmpty)
        AuthModel().logOut()

        logIn(a, token: "a")
        let back = makeModel()
        let held = try XCTUnwrap(back.heldNights.first)
        let flow = back.flowForHeld(held)
        XCTAssertEqual(flow.title, "Held")
        XCTAssertEqual(flow.stops.first?.photos.count, 1)
    }

    // MARK: Delete account

    func testDeletingTheAccountDeletesItsUnsentNightsAndPhotos() async throws {
        PendingWriteStore(directory: dir, ownerId: b).save(plainNight(night2, owner: b))
        logIn(a, token: "a")
        let store = PendingWriteStore(directory: dir, ownerId: a)
        store.save(plainNight(night1, owner: a), photos: [(PendingPhoto(id: "p1", nightId: night1), Data([1]))])
        store.hold(HeldNight(id: "kept-held", ownerId: a, title: "H", person: "", date: "2026-12-09",
                             stops: [HeldStop(tmpId: "t1", name: "Bar", category: .drinks, timeMinutes: 1200)],
                             createdAt: Date()), photos: ["t1": [Data([2])]])
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: stop1, stopName: "Bar", sortOrder: 0,
                                                      jpegs: [Data([3])])], nightId: night1)
        XCTAssertEqual(photoFiles(of: a).count, 1)

        let problem = await AuthModel().deleteAccount()
        XCTAssertNil(problem)

        XCTAssertFalse(FileManager.default.fileExists(atPath: PendingWriteStore.fileURL(directory: dir, ownerId: a).path))
        XCTAssertEqual(photoFiles(of: a), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("held-photos/kept-held").path))
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)
        let reopened = PendingWriteStore(directory: dir, ownerId: a)
        XCTAssertTrue(reopened.nights.isEmpty && reopened.held.isEmpty && reopened.photos.isEmpty)
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: b).nights.map(\.id), [night2],
                       "another account's unsent nights aren't this one's to delete")
    }

    // MARK: The upload queue

    /// Only photos of nights that haven't reached the server are kept at log out.
    func testOnlyUnsentNightsPhotosAreKept() {
        logIn(a, token: "a")
        PendingWriteStore(directory: dir, ownerId: a).save(plainNight(night1, owner: a))
        for night in [night1, night2] {
            StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: stop1, stopName: "Bar", sortOrder: 2,
                                                          stopId: stop2, jpegs: [Data([7])])], nightId: night)
        }
        let staged = StopPhotoUploads.shared.pending(for: night1)
        AuthModel().logOut()

        let kept = PendingWriteStore(directory: dir, ownerId: a).photos
        XCTAssertEqual(kept, [PendingPhoto(id: staged[0].id, nightId: night1, stopId: stop1, stopName: "Bar",
                                           sortOrder: 2, serverStopId: stop2)])
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)
    }

    /// An upload pass still running at log out checks whether its photo is queued before each
    /// request. Put back too soon, it would carry on beside the new session's pass, so a night's
    /// photos wait until that pass has ended. Putting them back twice queues them once.
    func testPhotosComeBackOnlyOnceTheOldPassHasEnded() {
        let uploads = StopPhotoUploads.shared
        uploads.stage([StopPhotoGroup(localStopId: stop1, stopName: "Bar", sortOrder: 0, jpegs: [Data([7])])],
                      nightId: night1)
        XCTAssertEqual(uploads.claim(nightId: night1).count, 1)
        let kept = uploads.photosToKeep(forNights: [night1])
        uploads.removeAll()

        XCTAssertEqual(uploads.restore(kept), [])
        XCTAssertTrue(uploads.items.isEmpty)
        uploads.release(nightId: night1)   // the old pass ends
        XCTAssertEqual(uploads.restore(kept), [kept[0].photo.id])
        XCTAssertEqual(uploads.restore(kept), [kept[0].photo.id])
        XCTAssertEqual(uploads.items.map(\.id), [kept[0].photo.id])
        XCTAssertEqual(uploads.jpeg(for: kept[0].photo.id), Data([7]))
        XCTAssertFalse(uploads.isBusy(night1))
    }

    /// The queue can't be written (a full phone), so the photos stay with their night. They must
    /// not be on the queue too: uploaded from there, they would be put back from the kept copy and
    /// added to the night a second time.
    func testPhotosThatCantBeQueuedOnDiskStayOnlyWithTheirNight() throws {
        let uploads = StopPhotoUploads.shared
        uploads.stage([StopPhotoGroup(localStopId: stop1, stopName: "Bar", sortOrder: 0, jpegs: [Data([7])])],
                      nightId: night1)
        let kept = uploads.photosToKeep(forNights: [night1])
        uploads.removeAll()

        // A folder where the queue's file goes: writing the file fails.
        let support = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        let queueFile = support.appendingPathComponent("StopPhotoUploads/queue.json")
        try FileManager.default.createDirectory(at: queueFile, withIntermediateDirectories: true)
        XCTAssertEqual(uploads.restore(kept), [])
        XCTAssertTrue(uploads.items.isEmpty, "kept in one place, not two")

        try FileManager.default.removeItem(at: queueFile)
        XCTAssertEqual(uploads.restore(kept), [kept[0].photo.id])
        XCTAssertEqual(uploads.items.map(\.id), [kept[0].photo.id])
    }

    // MARK: Helpers

    private func logIn(_ id: String, token: String) {
        let ud = UserDefaults.standard
        ud.set(token, forKey: "sb.access")
        ud.set("refresh", forKey: "sb.refresh")
        ud.set(id, forKey: "sb.uid")
        ud.set("tester", forKey: "sb.username")
        backend.signedIn = (id, token)
    }

    /// What `RootView` makes for whoever is signed in. Waits between retries last until a kick, or
    /// until `retryWaitsOver`.
    private func makeModel() -> AppModel {
        AppModel(sleep: { [self] _ in
            while !retryWaitsOver { try await Task.sleep(nanoseconds: 1_000_000) }
        })
    }

    private func plainNight(_ id: String, owner: String) -> PendingNight {
        PendingNight(id: id, ownerId: owner, title: "T", person: "", date: "2026-12-09", createdAt: Date())
    }

    private func commit(_ id: String, stop: String, _ place: String, to model: AppModel, photos: [UIImage] = [],
                        rankedFrom: String? = nil) {
        var db = model.db
        db.evenings[id] = Evening(id: id, title: place, person: "", date: "2026-12-09", stopIds: [stop])
        db.items[stop] = Venue(id: stop, name: place, category: .dinner, eveningId: id, bucket: .loved, timeMinutes: 1200)
        db.catRanks[.dinner, default: []].append(stop)
        db.eveningRank.append(id)
        db.eveningBucket[id] = .loved
        model.commit(db, addedId: id, pendingPhotos: photos, taggedFromNightId: rankedFrom)
    }

    private func photo() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func photoFiles(of owner: String) -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(
            atPath: dir.appendingPathComponent("pending-photos/\(owner)").path)) ?? []).filter { $0.hasSuffix(".jpg") }
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("condition never became true", file: file, line: line)
    }
}

/// A tiny Supabase in memory: keeps the nights, stops, photo objects and photo rows it is sent,
/// and refuses a second copy of any of them, as the real one does.
private final class FakeBackend: @unchecked Sendable {
    private let lock = NSLock()
    private var _nights: [String] = []
    private var _stops: [(id: String, nightId: String, name: String)] = []
    private var _photoRows: [(url: String, nightId: String, stopId: String?)] = []
    private var _objects: [String: Data] = [:]
    private var _writes: [String] = []
    private var _tokens: Set<String> = []
    private var _refusesNights = false
    private var _signedIn: (id: String, token: String) = ("", "")

    var nights: [String] { lock.withLock { _nights } }
    var stops: [(id: String, nightId: String, name: String)] { lock.withLock { _stops } }
    var photoRows: [(url: String, nightId: String, stopId: String?)] { lock.withLock { _photoRows } }
    var objects: [String: Data] { lock.withLock { _objects } }
    /// Every write of a night, a stop, a photo or a place in the rankings since `forgetRequests`.
    var writes: [String] { lock.withLock { _writes } }
    /// The logins those writes used.
    var writeTokens: Set<String> { lock.withLock { _tokens } }
    /// While true, saving a night fails like server trouble does.
    var refusesNights: Bool {
        get { lock.withLock { _refusesNights } }
        set { lock.withLock { _refusesNights = newValue } }
    }
    var signedIn: (id: String, token: String) {
        get { lock.withLock { _signedIn } }
        set { lock.withLock { _signedIn = newValue } }
    }

    func forgetRequests() { lock.withLock { _writes = []; _tokens = [] } }

    func reply(to rq: URLRequest) -> (Int, String) {
        let method = rq.httpMethod ?? "GET"
        let path = rq.url?.path ?? ""
        let data = RecordingNetwork.bodyData(rq)
        let row = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let duplicate = (409, #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#)
        return lock.withLock {
            if method != "GET", ["/rest/v1/nights", "/rest/v1/stops", "/rest/v1/rpc/add_stop_with_rank",
                                 "/rest/v1/night_photos", "/rest/v1/night_tags"].contains(path)
                || path.hasPrefix("/storage/") {
                _writes.append("\(method) \(path)")
                let bearer = rq.value(forHTTPHeaderField: "Authorization") ?? ""
                _tokens.insert(bearer.replacingOccurrences(of: "Bearer ", with: ""))
            }
            switch (method, path) {
            case ("POST", "/auth/v1/token"):   // delete account refreshes the login first
                return (200, #"{"access_token":"\#(_signedIn.token)","refresh_token":"r","user":{"id":"\#(_signedIn.id)"}}"#)
            case ("POST", "/rest/v1/nights"):
                guard !_refusesNights, let id = row?["id"] as? String else { return (503, "") }
                if _nights.contains(id) { return duplicate }
                _nights.append(id)
                return (201, "")
            case ("POST", "/rest/v1/rpc/add_stop_with_rank"):
                guard let id = row?["p_stop_id"] as? String, let night = row?["p_night_id"] as? String else { return (400, "") }
                if _stops.contains(where: { $0.id == id }) { return duplicate }
                let order = _stops.filter { $0.nightId == night }.count
                _stops.append((id, night, row?["p_name"] as? String ?? ""))
                return (200, #"[{"id":"\#(id)","night_id":"\#(night)","bucket":"loved","category_rank":0,"sort_order":\#(order)}]"#)
            case ("GET", "/rest/v1/stops"):
                let rows = _stops.map { #"{"id":"\#($0.id)","night_id":"\#($0.nightId)","name":"\#($0.name)","sort_order":0}"# }
                return (200, "[\(rows.joined(separator: ","))]")
            case ("POST", let p) where p.hasPrefix("/storage/v1/object/night-photos/"):
                if _objects[p] != nil { return (409, "") }
                _objects[p] = data
                return (200, "{}")
            case ("POST", "/rest/v1/night_photos"):
                guard let url = row?["url"] as? String, let night = row?["night_id"] as? String else { return (400, "") }
                // Row level security: only on a night that is there.
                guard _nights.contains(night) else { return (403, "") }
                _photoRows.append((url, night, row?["stop_id"] as? String))
                return (201, "")
            case ("GET", _), ("POST", "/rest/v1/rpc/list_my_account_files"):
                return (200, "[]")
            default:
                return (200, "")
            }
        }
    }
}
