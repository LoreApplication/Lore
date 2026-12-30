import XCTest
import LoreCore
@testable import LoreApp

/// The night first, for someone a friend's night brought.
@MainActor
final class FirstRunNightStartTests: XCTestCase {
    private let suite = "FirstRunNightStartTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    private func began(_ id: String? = "u1") -> FirstRunBegan { FirstRunBegan(defaults: defaults, userId: { id }) }

    /// Closed at the night or halfway through the steps: the next launch goes on with the steps.
    func testTheNightIsFirstOnce() {
        XCTAssertFalse(began().hasBegun)
        began().begin(night: "2026-12-31")
        began().begin()
        XCTAssertTrue(began().hasBegun)
        XCTAssertEqual(began().seenNight, "2026-12-31", "the steps starting doesn't forget it")
        XCTAssertFalse(began("u2").hasBegun, "another account's first run is its own")
        began("u2").begin()
        XCTAssertTrue(began("u2").hasBegun)
        XCTAssertNil(began("u2").seenNight)
        began(nil).begin()
        XCTAssertFalse(began(nil).hasBegun)
    }

    /// Deleted, Only me, a private account's that hasn't said yes: the server sends nothing for all of them.
    func testANightTheServerHasNothingForIsGone() async {
        let look = await FirstRunNightLook.at("n1") { _ in nil }
        XCTAssertEqual(look, .gone)
    }

    func testNoAnswerIsNotGone() async {
        let offline = await FirstRunNightLook.at("n1") { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offline, .couldNotAsk)
        let slow = await FirstRunNightLook.at("n1", wait: 50_000_000) { _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return nil
        }
        XCTAssertEqual(slow, .couldNotAsk)
    }

    /// An invite's night waits for the account that signs up, never the next one.
    func testAnInviteWaitsForItsOwnAccount() {
        let store = PendingClaimStore(defaults: defaults)
        XCTAssertFalse(store.waits(for: "u1"))
        store.save("0123456789abcdef0123456789abcdef", openedBy: nil)
        XCTAssertTrue(store.waits(for: "u1"))
        _ = store.claimable(by: "u1")
        XCTAssertTrue(store.waits(for: "U1"))
        XCTAssertFalse(store.waits(for: "u2"))
    }
}
