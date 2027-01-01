import XCTest
@testable import LoreApp
import LoreCore

/// The web's high-water mark on the phone (`WebTierStore`, WebMomentViews.swift): the local copy
/// is the fallback while `users.web_tier_seen` isn't on the server, it never steps back down, and
/// the import moment shows once. Offline: fake fetches, a throwaway UserDefaults suite.
@MainActor
final class WebTierStoreTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "WebTierStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private final class Saved: @unchecked Sendable { var values: [Int] = [] }

    private func store(server: Int?, thresholds: WebTierThresholds = .standard, saved: Saved = Saved()) -> WebTierStore {
        WebTierStore(defaults: defaults, fetchThresholds: { thresholds }, fetchSeen: { server },
                     saveSeen: { saved.values.append($0); return server != nil })
    }

    func testTheLocalCopyIsTheFallbackWithoutTheColumn() async {
        defaults.set(3, forKey: WebTierStore.seenKey("me"))
        let s = store(server: nil)
        await s.load(userId: "me")
        XCTAssertEqual(s.seen, 3)
    }

    func testTheServerCanOnlyRaiseIt() async {
        defaults.set(2, forKey: WebTierStore.seenKey("me"))
        let s = store(server: 4)
        await s.load(userId: "ME")
        XCTAssertEqual(s.seen, 4)
        XCTAssertEqual(s.localSeen("me"), 4, "the phone keeps the higher one")

        defaults.set(4, forKey: WebTierStore.seenKey("you"))
        let saved = Saved()
        let other = store(server: 1, saved: saved)
        await other.load(userId: "you")
        XCTAssertEqual(other.seen, 4)
        await other.sending?.value
        XCTAssertEqual(saved.values, [4], "a higher phone copy is sent up")
    }

    /// On dead Wi-Fi a save has iOS's whole minute, and Profile waited for it.
    func testLoadingDoesntWaitForTheMarkToGoUp() async {
        defaults.set(4, forKey: WebTierStore.seenKey("me"))
        let started = expectation(description: "the save is on its way")
        let saved = Saved()
        let s = WebTierStore(defaults: defaults, fetchThresholds: { .standard }, fetchSeen: { nil }, saveSeen: {
            started.fulfill()
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            saved.values.append($0)
            return false
        })
        await s.load(userId: "me")
        XCTAssertEqual(s.seen, 4)
        XCTAssertTrue(saved.values.isEmpty, "loaded with the save still out")
        await fulfillment(of: [started], timeout: 5)
        s.sending?.cancel()
    }

    func testKeepNeverStepsBackDown() {
        let s = store(server: nil)
        s.keep(.orbit, userId: "me")
        XCTAssertEqual(s.localSeen("me"), 3)
        s.keep(.table, userId: "me")
        XCTAssertEqual(s.localSeen("me"), 3)
        XCTAssertEqual(s.seen, 3)
        s.keep(.sky, userId: "me")
        XCTAssertEqual(s.seen, 4)
    }

    func testTierLinesLoad() async {
        let s = store(server: nil, thresholds: WebTierThresholds(table: 3, orbit: 6, sky: 20))
        await s.load(userId: "me")
        XCTAssertEqual(s.thresholds.tier(count: 5), .table)
    }

    func testTheImportMomentShowsOnce() {
        let s = store(server: nil)
        XCTAssertFalse(s.importMomentShown(userId: "me"))
        s.markImportMomentShown(userId: "me")
        XCTAssertTrue(s.importMomentShown(userId: "ME"))
        XCTAssertTrue(s.importMomentShown(userId: nil), "signed out: never")
    }
}
