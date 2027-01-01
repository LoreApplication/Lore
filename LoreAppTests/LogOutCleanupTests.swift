import XCTest
import CoreLocation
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

    private var session: TestSession!
    private var realVisits: VisitMonitoring!
    private var fake: FakeVisitMonitor!
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let nightId = "55555555-5555-4555-8555-555555555555"
    private let other = "99999999-9999-4999-8999-9999999999f1"
    private let stopId = "66666666-6666-4666-8666-666666666666"

    override func setUp() async throws {
        // No push token (cleared here): log out then has nothing to delete on the server.
        session = .signedIn(uid, access: "old-access", refresh: "refresh-1",
                            also: ["push.deviceToken", "lore.rankedCopies", "lore.pendingVisit",
                                   SupabaseAPI.signOutUnfinishedKey, SupabaseAPI.signOutUnfinishedUserKey,
                                   AuthModel.accountDeleteUnfinishedKey])
        // Anything that still tried the network gets a stub, never a real server.
        StubNetwork.start { _ in (500, "") }
        realVisits = LocationManager.shared.visits
        fake = FakeVisitMonitor()
        LocationManager.shared.visits = fake
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        LocationManager.shared.visits = realVisits
        StopPhotoUploads.shared.removeAll()
        for id in [uid, other] { StopPhotoUploads.shared.forgetKept(ownerId: id) }
        session.end()
    }

    private func stagePhotos(_ count: Int = 2) -> [PendingStopPhoto] {
        let jpegs = (0..<count).map { _ in Data([0xFF, 0xD8, 0xFF, 0xD9]) }
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "local-1", stopName: "Bar", sortOrder: 0,
                                                      stopId: stopId, jpegs: jpegs)],
                                      nightId: nightId)
        return StopPhotoUploads.shared.pending(for: nightId)
    }

    func testLogOutClearsThePendingVisit() async {
        LocationManager.shared.savePending(PendingVisit(placeName: "Last account's bar", area: nil,
                                                        arrivalISO: "2026-12-09", arrivedAt: Date()))
        XCTAssertNotNil(LocationManager.shared.pendingVisit)

        await AuthModel().logOut()

        XCTAssertNil(LocationManager.shared.pendingVisit)
        XCTAssertNil(UserDefaults.standard.data(forKey: "lore.pendingVisit"),
                     "The saved visit must not come back on the next launch either.")
    }

    func testLogOutStopsVisitMonitoring() async {
        LocationManager.shared.startMonitoring()
        XCTAssertTrue(fake.monitoring)

        await AuthModel().logOut()

        XCTAssertFalse(fake.monitoring)
        XCTAssertEqual(fake.stops, 1)
    }

    func testLogOutEmptiesTheQueueEvenWhileUploading() async {
        let staged = stagePhotos()
        XCTAssertEqual(staged.count, 2)
        // A pass has these photos: log out doesn't wait for it, unlike delete account.
        XCTAssertEqual(StopPhotoUploads.shared.claim(nightId: nightId).count, 2)
        XCTAssertTrue(StopPhotoUploads.shared.isBusy(nightId))

        let auth = AuthModel()
        await auth.logOut()

        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)
        XCTAssertTrue(StopPhotoUploads.shared.busyNights.isEmpty)
        for photo in staged { XCTAssertNil(StopPhotoUploads.shared.jpeg(for: photo.id), "file left on disk") }
        XCTAssertFalse(auth.isLoggedIn)
    }

    /// Signed out (often by the server, mid-upload), the photos were gone for good.
    func testUnsentPhotosWaitForTheirOwnAccount() async {
        let staged = stagePhotos()
        await AuthModel().logOut()
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)

        session.signIn(other)
        XCTAssertFalse(StopPhotoUploads.shared.bringBack(ownerId: other), "never another account's")
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)

        session.signIn(uid)
        XCTAssertTrue(StopPhotoUploads.shared.bringBack(ownerId: uid))
        XCTAssertEqual(StopPhotoUploads.shared.pending(for: nightId).map(\.id), staged.map(\.id))
        XCTAssertEqual(StopPhotoUploads.shared.pending(for: nightId).map(\.stopId), [stopId, stopId])
        for photo in staged { XCTAssertNotNil(StopPhotoUploads.shared.jpeg(for: photo.id)) }
        XCTAssertFalse(StopPhotoUploads.shared.bringBack(ownerId: uid), "once")
    }

    func testAPhotoIsNeverSentByAnotherAccount() async {
        let batch = stagePhotos(1)
        session.signIn(other)
        await SupabaseAPI.shared.uploadPendingStopPhotos(batch, nightId: nightId)
        XCTAssertTrue(StubNetwork.requests.filter { $0.path.hasPrefix("/storage/") || $0.path.hasSuffix("/night_photos") }.isEmpty)
    }

    func testDeletingTheAccountDeletesItsWaitingPhotos() {
        _ = stagePhotos()
        StopPhotoUploads.shared.setAside(fallbackOwner: uid)
        StopPhotoUploads.shared.forgetKept(ownerId: uid)
        XCTAssertFalse(StopPhotoUploads.shared.bringBack(ownerId: uid))
    }

    /// Regression: a kill mid-delete left `signOutUnfinished` set, and the next launch finished
    /// like a sign-out, so this account's stop photos were set aside instead of erased.
    func testInterruptedAccountDeletionErasesStopPhotosOnNextLaunch() {
        // Another account signed out earlier: its kept photos must stay.
        session.signIn(other)
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "local-2", stopName: "Club", sortOrder: 0,
                                                      stopId: stopId, jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])],
                                      nightId: nightId)
        let otherStaged = StopPhotoUploads.shared.pending(for: nightId)
        XCTAssertEqual(otherStaged.count, 1)
        StopPhotoUploads.shared.setAside(fallbackOwner: other)
        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)

        // This account still has photos in the upload queue, and some kept from an earlier
        // sign-out that have not been brought back yet.
        session.signIn(uid)
        let keptThenQueued = stagePhotos(1)
        StopPhotoUploads.shared.setAside(fallbackOwner: uid)
        let queued = stagePhotos(2)
        XCTAssertEqual(queued.count, 2)

        // The server delete succeeded and the session came off the phone. The kill hit before
        // local cleanup.
        SupabaseAPI.shared.clearSession()
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        UserDefaults.standard.set(uid, forKey: SupabaseAPI.signOutUnfinishedUserKey)
        UserDefaults.standard.set(true, forKey: AuthModel.accountDeleteUnfinishedKey)

        AuthModel().finishInterruptedSignOut()

        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)
        for photo in queued + keptThenQueued {
            XCTAssertNil(StopPhotoUploads.shared.jpeg(for: photo.id), "deleted account photo left")
        }
        XCTAssertFalse(StopPhotoUploads.shared.bringBack(ownerId: uid),
                       "the deleted account's photos must not wait for a sign-in")
        XCTAssertTrue(StopPhotoUploads.shared.bringBack(ownerId: other),
                      "another account's kept photos stay")
        XCTAssertEqual(StopPhotoUploads.shared.pending(for: nightId).map(\.id), otherStaged.map(\.id))
        XCTAssertNil(UserDefaults.standard.object(forKey: AuthModel.accountDeleteUnfinishedKey))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey))
    }

    /// The same finish, from a delete that never wrote the user key (builds before this fix).
    func testInterruptedAccountDeletionWithoutAUserKeyStillErasesStopPhotos() {
        let staged = stagePhotos()
        SupabaseAPI.shared.clearSession()
        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)

        AuthModel().finishInterruptedSignOut()

        XCTAssertTrue(StopPhotoUploads.shared.items.isEmpty)
        for photo in staged { XCTAssertNil(StopPhotoUploads.shared.jpeg(for: photo.id)) }
        XCTAssertFalse(StopPhotoUploads.shared.bringBack(ownerId: uid))
    }

    /// A find-by-number choice the server hasn't answered: log out keeps it for this account, and delete
    /// account (finished at the next launch) forgets it.
    func testAWaitingFindByNumberChoiceOutlivesLogOutButNotTheAccount() async {
        let uid = uid
        let saver = FindableByNumberSaver(save: { _ in throw URLError(.notConnectedToInternet) },
                                          userId: { uid }, sleep: { _ in throw CancellationError() })
        defer { FindableByNumberSaver.forget(userId: uid) }
        await saver.choose(false)

        await AuthModel().logOut()
        XCTAssertEqual(saver.waiting, false)

        UserDefaults.standard.set(true, forKey: SupabaseAPI.signOutUnfinishedKey)
        UserDefaults.standard.set(uid, forKey: SupabaseAPI.signOutUnfinishedUserKey)
        UserDefaults.standard.set(true, forKey: AuthModel.accountDeleteUnfinishedKey)
        AuthModel().finishInterruptedSignOut()
        XCTAssertNil(saver.waiting)
    }

    func testLogOutClearsRankedCopies() async {
        RankedCopies.record(source: "source-1", copy: "copy-1")
        XCTAssertFalse(RankedCopies.all.isEmpty)

        await AuthModel().logOut()

        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertNil(RankedCopies.copy(of: "source-1"))
    }

    /// The friends' nights this account left ("Rejoin").
    func testLogOutForgetsTheNightsYouLeft() async {
        LeftNightsStore.shared.left("night-1", copy: nil)
        XCTAssertFalse(LeftNightsStore.shared.nights.isEmpty)

        await AuthModel().logOut()

        XCTAssertTrue(LeftNightsStore.shared.nights.isEmpty)
    }

    /// The nights this account has seen, and what was on them.
    func testLogOutForgetsTheNightsYouSaw() async {
        WeekSeenStore.shared.markSeen("night-1")
        SeenAgainStore.shared.save()
        XCTAssertNotNil(UserDefaults.standard.data(forKey: SeenAgainStore.key))

        await AuthModel().logOut()

        XCTAssertTrue(WeekSeenStore.shared.seen.isEmpty)
        XCTAssertNil(UserDefaults.standard.data(forKey: SeenAgainStore.key))
    }

    /// New night out's draft (a half-logged night, with its photos) is this account's too.
    func testLogOutDeletesTheNewNightDraft() async {
        var flow = FlowState()
        flow.title = "Last account's half-logged night"
        XCTAssertTrue(LogDraftStore.shared.save(flow))
        addTeardownBlock { @MainActor in LogDraftStore.shared.clear() }
        XCTAssertTrue(LogDraftStore.shared.hasDraft)

        await AuthModel().logOut()

        XCTAssertFalse(LogDraftStore.shared.hasDraft)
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
