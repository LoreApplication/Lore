import XCTest
import LoreCore
@testable import LoreApp

/// Regressions from merging main (#252, nights kept on disk until they reach the server) into #205
/// (overlapping nights):
/// - A night logged offline and sent again after a relaunch was never linked (`link_my_night`):
///   the "link once saved" list lived only in memory, and the resend after the launch load didn't
///   add to it.
/// - "New group from here" on a night whose first save had failed sent `set_stop_people` at once,
///   for stops the server didn't have yet. It now waits for the try that saves the night, as
///   Who was there does.
///
/// The flag is on (Dec 16). These still set `AppModel.overlapLinkingOn` themselves (on, or off for
/// the flag-off case) and pass a `FakeOverlapService`.
@MainActor
final class OverlapUnsentNightTests: XCTestCase {

    /// A `nights` table that can go offline: just enough for a new night's first save.
    private final class OfflineServer: EditNightServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _offline = false
        private var _saved: [String] = []
        var offline: Bool {
            get { lock.withLock { _offline } }
            set { lock.withLock { _offline = newValue } }
        }
        var saved: [String] { lock.withLock { _saved } }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            if offline { throw URLError(.notConnectedToInternet) }
            lock.withLock { _saved.append(id) }
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            if offline { throw URLError(.notConnectedToInternet) }
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private var keys: [String] {
        ["sb.access", "sb.refresh", "sb.uid", "sb.username", autoLinkNightsStorageKey, autoLinkNightsKey(for: account)]
    }
    private var savedDefaults: [String: Any] = [:]
    private let account = "77777777-7777-4777-8777-7777777777a5"
    private let night = "33333333-3333-4333-8333-3333333333a5"
    private let stop1 = "44444444-4444-4444-8444-4444444444a5"
    private let stop2 = "44444444-4444-4444-8444-4444444444b5"
    private var folder: URL!
    private var store: UnsentNightStore!

    override func setUp() async throws {
        for k in keys { savedDefaults[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(account, forKey: "sb.uid")
        UserDefaults.standard.set("riley", forKey: "sb.username")
        // "Link my nights with friends automatically" on for this account, as this phone knows it
        // (with nothing known, the save path would ask the server first: #292 N2).
        UserDefaults.standard.removeObject(forKey: autoLinkNightsStorageKey)
        UserDefaults.standard.set(true, forKey: autoLinkNightsKey(for: account))
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OverlapUnsentNightTests-\(UUID().uuidString)", isDirectory: true)
        store = UnsentNightStore(folder: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: night)
        try? FileManager.default.removeItem(at: folder)
        for k in keys {
            if let v = savedDefaults[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// A launch with overlapping nights on: a new model on the same folder, library loaded.
    private func launch(_ server: OfflineServer, service: FakeOverlapService) -> AppModel {
        let m = AppModel(unsentStore: store)
        m.editNightServer = server
        m.overlapService = service
        m.overlapLinkingOn = true
        m.finishLoad(MyLibrary(db: emptyDatabase(), rankingColumnsAvailable: true), editsAtStart: 0)
        return m
    }

    /// WV Holiday Bar Crawl: two bars, logged now.
    private func logNight(_ m: AppModel) {
        var db = m.db
        db.items[stop1] = Venue(id: stop1, name: "Mountaineer Tap Room", category: .drinks, eveningId: night,
                                bucket: .loved, timeMinutes: 20 * 60 + 30)
        db.items[stop2] = Venue(id: stop2, name: "Back Porch Bar", category: .drinks, eveningId: night,
                                bucket: .loved, timeMinutes: 23 * 60 + 45)
        db.catRanks[.drinks, default: []] += [stop1, stop2]
        db.evenings[night] = Evening(id: night, title: "WV Holiday Bar Crawl", person: "",
                                     date: "2026-12-12", stopIds: [stop1, stop2])
        db.eveningRank.insert(night, at: 0)
        db.eveningBucket[night] = .loved
        m.commit(db, addedId: night)
    }

    func testANightKeptOnDiskIsLinkedWhenItSavesAfterARelaunch() async {
        let server = OfflineServer()
        server.offline = true
        let firstService = FakeOverlapService()
        let first = launch(server, service: firstService)
        logNight(first)
        await waitUntil { first.unsavedNights.contains(night) }
        XCTAssertTrue(first.willLink(night), "waiting to link once it saves")
        XCTAssertTrue(firstService.linked.isEmpty, "nothing to link while it isn't on the server")

        // The app is closed. Next launch, back online: the kept night is sent again.
        server.offline = false
        let service = FakeOverlapService()
        let second = launch(server, service: service)
        await second.serverWritesDone()
        await waitUntil { second.unsavedNights.isEmpty && !service.linked.isEmpty }
        XCTAssertEqual(server.saved, [night])
        XCTAssertEqual(service.linked, [night], "linked once, after the save that landed")
        XCTAssertFalse(second.willLink(night))
    }

    func testFlagOffAKeptNightIsNeverLinkedAfterARelaunch() async {
        let server = OfflineServer()
        server.offline = true
        let first = launch(server, service: FakeOverlapService())
        logNight(first)
        await waitUntil { first.unsavedNights.contains(night) }

        server.offline = false
        let service = FakeOverlapService()
        let second = AppModel(unsentStore: store)
        second.editNightServer = server
        second.overlapService = service
        XCTAssertTrue(second.overlapLinkingOn, "follows LaunchFlags.overlappingNights, on")
        second.overlapLinkingOn = false
        second.finishLoad(MyLibrary(db: emptyDatabase(), rankingColumnsAvailable: true), editsAtStart: 0)
        await second.serverWritesDone()
        await waitUntil { second.unsavedNights.isEmpty }
        XCTAssertEqual(server.saved, [night])
        XCTAssertFalse(second.willLink(night))
        XCTAssertTrue(service.linked.isEmpty, "flag off: no link_my_night")
    }

    func testStopPeopleForANightThatDidntSaveWaitForTryAgain() async {
        let server = OfflineServer()
        server.offline = true
        let service = FakeOverlapService()
        let m = launch(server, service: service)
        logNight(m)
        await waitUntil { m.unsavedNights.contains(night) }

        // "New group from here" before the second bar, saved while the night isn't on the server.
        let writes = [StopPeopleWrite(sortOrder: 0, userIds: [OverlapDemo.sam]),
                      StopPeopleWrite(sortOrder: 1, userIds: [OverlapDemo.maya])]
        m.setStopPeople(nightId: night, writes: writes, service: service)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(service.stopPeople[night], "no stops on the server to write to yet")

        server.offline = false
        m.retryUnsavedNights()
        await waitUntil { m.unsavedNights.isEmpty && service.stopPeople[night] != nil }
        XCTAssertEqual(server.saved, [night])
        XCTAssertEqual(service.stopPeople[night], writes, "written once the night is there")
    }
}
