import XCTest
import CoreLocation
import LoreCore
@testable import LoreApp

/// Stands in for CLLocationManager, so these tests never touch Core Location.
final class FakeVisitMonitor: VisitMonitoring {
    var authorizationStatus: CLAuthorizationStatus = .authorizedAlways
    private(set) var monitoring = false
    private(set) var stops = 0
    /// Times the app asked for When In Use location.
    private(set) var permissionRequests = 0
    func requestWhenInUseAuthorization() { permissionRequests += 1 }
    /// Times the app asked iOS to upgrade to Always (BB-25).
    private(set) var alwaysRequests = 0
    func requestAlwaysAuthorization() { alwaysRequests += 1 }
    func startMonitoringVisits() { monitoring = true }
    func stopMonitoringVisits() { monitoring = false; stops += 1 }
}

/// BB-7, BB-8: log out used to leave the last account's pending visit (the next account's morning
/// debrief named that place), visit detection running, unsent stop photos on disk and the
/// Compare with friends cache, all for whoever signed in next on the phone.
@MainActor
final class LogOutCleanupTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"]
    private var saved: [String: Any] = [:]
    private var realVisits: VisitMonitoring!
    private var fake: FakeVisitMonitor!
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let nightId = "55555555-5555-4555-8555-555555555555"
    private let stopId = "66666666-6666-4666-8666-666666666666"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        // No push token: log out then has nothing to delete on the server.
        UserDefaults.standard.removeObject(forKey: "push.deviceToken")
        // Anything that still tried the network gets a stub, never a real server.
        StubNetwork.start { _ in (500, "") }
        realVisits = LocationManager.shared.visits
        fake = FakeVisitMonitor()
        LocationManager.shared.visits = fake
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        LocationManager.shared.visits = realVisits
        StopPhotoUploads.shared.discard(nightId: nightId)
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func stagePhotos(_ count: Int = 2) -> [PendingStopPhoto] {
        let jpegs = (0..<count).map { _ in Data([0xFF, 0xD8, 0xFF, 0xD9]) }
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "local-1", stopName: "Bar", sortOrder: 0,
                                                      stopId: stopId, jpegs: jpegs)],
                                      nightId: nightId)
        return StopPhotoUploads.shared.pending(for: nightId)
    }

    func testLogOutClearsThePendingVisit() {
        LocationManager.shared.savePending(PendingVisit(placeName: "Last account's bar", area: nil,
                                                        arrivalISO: "2026-12-09", arrivedAt: Date()))
        XCTAssertNotNil(LocationManager.shared.pendingVisit)

        AuthModel().logOut()

        XCTAssertNil(LocationManager.shared.pendingVisit)
        XCTAssertNil(UserDefaults.standard.data(forKey: "lore.pendingVisit"),
                     "The saved visit must not come back on the next launch either.")
    }

    func testLogOutStopsVisitMonitoring() {
        LocationManager.shared.startMonitoring()
        XCTAssertTrue(fake.monitoring)

        AuthModel().logOut()

        XCTAssertFalse(fake.monitoring)
        XCTAssertEqual(fake.stops, 1)
    }

    func testLogOutDropsUnsentPhotosEvenWhileUploading() {
        let staged = stagePhotos()
        XCTAssertEqual(staged.count, 2)
        // A pass has these photos: log out doesn't wait for it, unlike delete account.
        XCTAssertEqual(StopPhotoUploads.shared.claim(nightId: nightId).count, 2)
        XCTAssertTrue(StopPhotoUploads.shared.isBusy(nightId))

        let auth = AuthModel()
        auth.logOut()
        // The pass finds its photos gone and ends.
        addTeardownBlock { @MainActor [nightId] in StopPhotoUploads.shared.release(nightId: nightId) }

        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)
        XCTAssertTrue(StopPhotoUploads.shared.busyNights.isEmpty)
        for photo in staged { XCTAssertNil(StopPhotoUploads.shared.jpeg(for: photo.id), "file left on disk") }
        XCTAssertFalse(auth.isLoggedIn)
    }

    func testLogOutClearsRankedCopies() {
        RankedCopies.record(source: "source-1", copy: "copy-1")
        XCTAssertFalse(RankedCopies.all.isEmpty)

        AuthModel().logOut()

        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertNil(RankedCopies.copy(of: "source-1"))
    }

    /// New night out's draft (a half-logged night, with its photos) is this account's too.
    func testLogOutDeletesTheNewNightDraft() {
        var flow = FlowState()
        flow.title = "Last account's half-logged night"
        XCTAssertTrue(LogDraftStore.shared.save(flow))
        addTeardownBlock { @MainActor in LogDraftStore.shared.clear() }
        XCTAssertTrue(LogDraftStore.shared.hasDraft)

        AuthModel().logOut()

        XCTAssertFalse(LogDraftStore.shared.hasDraft)
    }

    /// Ranked nights still waiting for the server, and nights held until the history loads (with
    /// their photos), stay on the phone for this account. What was open on them when it logged out
    /// is shut, and another account's file isn't touched. `KeptNightsLogOutTests` has the rest.
    func testLogOutKeepsPendingAndHeldNightsForThisAccount() throws {
        let dir = PendingWriteStore.defaultDirectory()
        let other = "22222222-2222-4222-8222-222222222222"
        addTeardownBlock { [uid] in
            for id in [uid, other] { PendingWriteStore.removeAll(directory: dir, ownerId: id) }
        }
        func night(_ id: String, _ owner: String) -> PendingNight {
            PendingNight(id: id, ownerId: owner, title: "T", person: "", date: "2026-12-09", createdAt: Date())
        }
        PendingWriteStore(directory: dir, ownerId: other).save(night("theirs", other))
        let open = PendingWriteStore(directory: dir, ownerId: uid)
        open.save(night("waiting", uid))
        open.hold(HeldNight(id: "held", ownerId: uid, title: "H", person: "", date: "2026-12-09",
                            stops: [HeldStop(tmpId: "t1", name: "Bar", category: .drinks, timeMinutes: 1200)],
                            createdAt: Date()),
                  photos: ["t1": [Data([1])]])
        let photos = dir.appendingPathComponent("held-photos/held")
        XCTAssertTrue(FileManager.default.fileExists(atPath: photos.path))
        XCTAssertEqual(AuthModel().nightsOnlyOnThisPhone, 2, "what the Log out dialog warns about")

        AuthModel().logOut()

        XCTAssertEqual(AuthModel().nightsOnlyOnThisPhone, 0, "nobody is signed in")
        XCTAssertNil(open.pendingNight(id: "waiting"), "a send still running finds nothing to send")
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: other).nights.map(\.id), ["theirs"])

        let next = PendingWriteStore(directory: dir, ownerId: uid)
        XCTAssertEqual(next.nights.map(\.id), ["waiting"])
        XCTAssertEqual(next.held.map(\.id), ["held"])
        XCTAssertEqual(next.heldPhotos(nightId: "held", tmpId: "t1"), [Data([1])])

        next.save(night("after", uid))
        XCTAssertEqual(PendingWriteStore(directory: dir, ownerId: uid).nights.map(\.id), ["waiting", "after"])
    }

    /// An upload pass that was already past its sign-in check when the queue was cleared sends
    /// nothing more: no photo row for the last account, possibly with the next account's session.
    func testRunningPassSendsNothingAfterTheQueueIsCleared() async {
        var photo = stagePhotos(1)[0]
        // Its JPEG is already in Storage; only the night_photos row is left.
        photo.url = "https://example.supabase.co/storage/v1/object/public/night-photos/\(photo.id).jpg"
        StopPhotoUploads.shared.update(photo)
        let batch = StopPhotoUploads.shared.pending(for: nightId)
        XCTAssertNotNil(batch.first?.url)

        StopPhotoUploads.shared.removeAll()
        await SupabaseAPI.shared.uploadPendingStopPhotos(batch, nightId: nightId)

        XCTAssertTrue(StubNetwork.requests.filter { $0.path.hasPrefix("/rest/v1/night_photos") }.isEmpty,
                      "A photo dropped from the queue must not be sent.")
        XCTAssertTrue(StubNetwork.requests.filter { $0.path.hasPrefix("/storage/") }.isEmpty)
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty, "Nothing came back into the queue.")
    }
}
