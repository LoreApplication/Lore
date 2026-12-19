import XCTest
import LoreCore
@testable import LoreApp

/// Profile v2's "Hide from my profile" on your #1 night: `TopNightVisibilityStore` reads and saves
/// `users.show_top_night` through stand-in closures (offline), keeps a copy per account on the
/// phone, and puts the old value back when a save fails.
@MainActor
final class TopNightVisibilityStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "TopNightVisibilityStoreTests"
    private let noah = "0de00000-0000-4000-8000-0000000000a1"
    private let ben = "0de00000-0000-4000-8000-0000000000a2"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private struct Offline: Error {}

    private func store(user: String?, server: Bool?, saves: @escaping (Bool) throws -> Bool = { _ in true }) -> TopNightVisibilityStore {
        let store = TopNightVisibilityStore(defaults: defaults)
        store.currentUser = { user }
        store.fetch = { server }
        store.write = { try saves($0) }
        return store
    }

    func testShownByDefault() async {
        let s = store(user: noah, server: nil)
        XCTAssertTrue(s.shown)
        await s.load()
        XCTAssertTrue(s.shown, "no server column yet and nothing saved: shown")
    }

    func testLoadTakesTheServersAnswerAndRemembersIt() async {
        let s = store(user: noah, server: false)
        await s.load()
        XCTAssertFalse(s.shown)
        // A cold start offline still shows the last answer.
        let offline = store(user: noah, server: nil)
        offline.fetch = { throw Offline() }
        await offline.load()
        XCTAssertFalse(offline.shown)
    }

    func testHideSavesAndShowItBringsItBack() async {
        var saved: [Bool] = []
        let s = store(user: noah, server: true, saves: { saved.append($0); return true })
        await s.load()
        let hide = await s.set(false)
        XCTAssertNil(hide)
        XCTAssertFalse(s.shown)
        let show = await s.set(true)
        XCTAssertNil(show)
        XCTAssertTrue(s.shown)
        XCTAssertEqual(saved, [false, true])
        // The same value again doesn't save again.
        await s.set(true)
        XCTAssertEqual(saved, [false, true])
    }

    func testAFailedSavePutsItBackAndSaysSo() async {
        let s = store(user: noah, server: true, saves: { _ in throw Offline() })
        await s.load()
        let problem = await s.set(false)
        XCTAssertEqual(problem, ProfileShelf.saveFailed)
        XCTAssertTrue(s.shown, "still shown: the hide didn't reach the server")
        // `load` kept the server's answer (shown); the failed hide must not replace it.
        XCTAssertEqual(defaults.object(forKey: TopNightVisibilityStore.cacheKey(noah)) as? Bool, true,
                       "the phone still has the server's answer, not the hide that failed")
    }

    func testWithoutTheServerColumnTheHideStaysOnThisPhone() async {
        // `write` answers false while 20261217160000_profile_shelf.sql isn't applied.
        let s = store(user: noah, server: nil, saves: { _ in false })
        await s.load()
        let problem = await s.set(false)
        XCTAssertNil(problem)
        XCTAssertFalse(s.shown)
        let again = store(user: noah, server: nil)
        await again.load()
        XCTAssertFalse(again.shown)
    }

    func testEachAccountHasItsOwnChoice() async {
        var user = noah
        let s = store(user: noah, server: nil, saves: { _ in true })
        s.currentUser = { user }
        await s.load()
        await s.set(false)
        XCTAssertFalse(s.shown)
        user = ben
        await s.load()
        XCTAssertTrue(s.shown, "Ben's profile isn't hidden because Noah hid his")
        user = noah
        await s.load()
        XCTAssertFalse(s.shown)
    }

    func testSignedOutCanNotSave() async {
        let s = store(user: nil, server: nil)
        let problem = await s.set(false)
        XCTAssertEqual(problem, ProfileShelf.saveFailed)
        XCTAssertTrue(s.shown)
    }

    /// Launch bug bash: a Profile load that was already out when "Hide from my profile" was tapped
    /// came back with the old "shown" and put the card back.
    func testALoadInFlightDoesNotUndoAHide() async {
        let s = store(user: noah, server: true)
        var release: CheckedContinuation<Void, Never>?
        var asked = false
        s.fetch = {
            asked = true
            await withCheckedContinuation { release = $0 }
            return true
        }
        let loading = Task { await s.load() }
        while !asked || release == nil { await Task.yield() }
        let hide = await s.set(false)
        XCTAssertNil(hide)
        release?.resume()
        await loading.value
        XCTAssertFalse(s.shown, "the hide stays")
        XCTAssertEqual(defaults.object(forKey: TopNightVisibilityStore.cacheKey(noah)) as? Bool, false)
    }
}
