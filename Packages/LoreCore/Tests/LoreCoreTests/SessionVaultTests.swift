import XCTest
@testable import LoreCore

/// The Keychain, in memory, with the ways it can fail.
final class MemorySecrets: SecretStore {
    var items: [String: Data] = [:]
    var failsReads = false
    var failsWrites = false
    var failsDeletes = false
    /// Accepts writes but keeps something else, so the read-back check has something to catch.
    var garblesWrites = false
    private(set) var writes = 0

    private let locked = SecretStoreError(status: -25308)

    func read(_ key: String) throws -> Data? {
        if failsReads { throw locked }
        return items[key]
    }
    func write(_ data: Data, for key: String) throws {
        if failsWrites { throw locked }
        writes += 1
        items[key] = garblesWrites ? Data("garbled".utf8) : data
    }
    func delete(_ key: String) throws {
        if failsDeletes { throw locked }
        items[key] = nil
    }
}

/// M4: tokens live in the Keychain, and an update must not sign anyone out.
final class SessionVaultTests: XCTestCase {

    private let suite = "SessionVaultTests"
    private var defaults: UserDefaults!
    private var store: MemorySecrets!
    private let anna = "11111111-1111-4111-8111-111111111111"
    private let ben = "22222222-2222-4222-8222-222222222222"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        store = MemorySecrets()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// A vault as the next app launch would make it: same storage, nothing in memory.
    private func launch() -> SessionVault { SessionVault(store: store, defaults: defaults) }

    private func tokens(_ n: Int, _ user: String) -> SessionVault.Tokens {
        .init(access: "access-\(n)", refresh: "refresh-\(n)", userId: user)
    }

    /// What the build before this one left in UserDefaults.
    private func storeOldSession() {
        defaults.set("access-1", forKey: "sb.access")
        defaults.set("refresh-1", forKey: "sb.refresh")
        defaults.set(anna, forKey: "sb.uid")
    }

    private func assertNoTokensInDefaults(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(defaults.object(forKey: "sb.access"), file: file, line: line)
        XCTAssertNil(defaults.object(forKey: "sb.refresh"), file: file, line: line)
    }

    // MARK: Moving out of UserDefaults

    func testUpdateMovesTheSessionAndKeepsItSignedIn() {
        storeOldSession()

        XCTAssertEqual(launch().tokens, tokens(1, anna))

        assertNoTokensInDefaults()
        XCTAssertNotNil(store.items[SessionVault.tokensKey])
        XCTAssertEqual(defaults.string(forKey: "sb.uid"), anna)
    }

    func testSecondLaunchMovesNothingAndIsStillSignedIn() {
        storeOldSession()
        _ = launch().tokens
        let writes = store.writes

        XCTAssertEqual(launch().tokens, tokens(1, anna))

        XCTAssertEqual(store.writes, writes)
        assertNoTokensInDefaults()
    }

    func testNothingStoredMovesNothing() {
        XCTAssertNil(launch().tokens)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.writes, 0)
    }

    func testAFailedMoveKeepsTheOldCopyAndTheNextLaunchFinishesIt() {
        storeOldSession()
        store.failsWrites = true

        XCTAssertEqual(launch().tokens, tokens(1, anna), "still signed in")
        XCTAssertEqual(defaults.string(forKey: "sb.access"), "access-1")
        XCTAssertEqual(defaults.string(forKey: "sb.refresh"), "refresh-1")

        store.failsWrites = false
        XCTAssertEqual(launch().tokens, tokens(1, anna))
        assertNoTokensInDefaults()
    }

    func testTheOldCopyStaysWhenTheReadBackDiffers() {
        storeOldSession()
        store.garblesWrites = true

        XCTAssertEqual(launch().tokens, tokens(1, anna))
        XCTAssertEqual(defaults.string(forKey: "sb.access"), "access-1")
    }

    /// Refresh tokens are single use. If the Keychain still refuses when one is swapped, the copy
    /// the next launch reads must be the new one.
    func testARefreshDuringAFailedMoveKeepsTheOldCopyCurrent() {
        storeOldSession()
        store.failsWrites = true
        let vault = launch()
        XCTAssertTrue(vault.replace(refreshToken: "refresh-1", with: tokens(2, anna)))

        XCTAssertEqual(launch().tokens, tokens(2, anna))
        store.failsWrites = false
        XCTAssertEqual(launch().tokens, tokens(2, anna))
        assertNoTokensInDefaults()
    }

    /// Someone who went back to the old build for a while has newer tokens in UserDefaults.
    func testTokensFromAnOlderBuildWinOverStaleKeychainOnes() {
        launch().save(tokens(0, anna))
        storeOldSession()
        XCTAssertEqual(launch().tokens, tokens(1, anna))
    }

    /// A new sign-in never goes to UserDefaults, even when the Keychain refuses.
    func testANewSignInIsNeverWrittenToDefaults() {
        store.failsWrites = true
        let vault = launch()
        vault.save(tokens(1, anna))
        XCTAssertEqual(vault.tokens, tokens(1, anna), "works until the app quits")
        assertNoTokensInDefaults()
    }

    // MARK: A locked phone

    /// Before the first unlock the Keychain can't be read. That isn't a log out, and nothing may
    /// be deleted or remembered because of it.
    func testUnreadableStoreIsNotASignOut() {
        launch().save(tokens(1, anna))
        let vault = launch()
        store.failsReads = true
        XCTAssertNil(vault.tokens)
        XCTAssertFalse(vault.isReadable)

        store.failsReads = false
        XCTAssertTrue(vault.isReadable)
        XCTAssertEqual(vault.tokens, tokens(1, anna), "the same vault, once unlocked")
    }

    func testTokensAlreadyReadKeepWorkingWhenTheStoreCannotBeRead() {
        let vault = launch()
        vault.save(tokens(1, anna))
        store.failsReads = true
        XCTAssertEqual(vault.tokens, tokens(1, anna))
    }

    func testAFailedWriteIsRetried() {
        launch().save(tokens(1, anna))
        let vault = launch()
        _ = vault.tokens
        store.failsWrites = true
        vault.replace(refreshToken: "refresh-1", with: tokens(2, anna))
        XCTAssertEqual(vault.tokens, tokens(2, anna))

        store.failsWrites = false
        vault.retryFailedWrite()
        XCTAssertEqual(launch().tokens, tokens(2, anna))
    }

    // MARK: Log out

    func testClearRemovesTokensEverywhere() {
        storeOldSession()
        let vault = launch()
        _ = vault.tokens
        vault.clear()

        XCTAssertNil(vault.tokens)
        XCTAssertNil(vault.userId)
        XCTAssertTrue(store.items.isEmpty)
        assertNoTokensInDefaults()
        XCTAssertNil(launch().tokens)
    }

    func testClearBeforeTheMoveAlsoRemovesTheOldCopy() {
        storeOldSession()
        launch().clear()
        assertNoTokensInDefaults()
        XCTAssertNil(launch().tokens)
    }

    func testAFailedDeleteStillSignsOutAndIsRetried() {
        let vault = launch()
        vault.save(tokens(1, anna))
        store.failsDeletes = true
        vault.clear()
        XCTAssertNil(vault.tokens)
        XCTAssertNil(launch().tokens, "left-over tokens are not a session")

        store.failsDeletes = false
        vault.retryFailedWrite()
        XCTAssertTrue(store.items.isEmpty)
    }

    /// A refresh that was out when the person logged out must not sign them back in.
    func testARefreshThatEndsAfterLogOutIsDropped() {
        let vault = launch()
        vault.save(tokens(1, anna))
        vault.clear()
        XCTAssertFalse(vault.replace(refreshToken: "refresh-1", with: tokens(2, anna)))
        XCTAssertNil(vault.tokens)
        XCTAssertTrue(store.items.isEmpty)
    }

    // MARK: One account's tokens never serve another

    func testARefreshForTheLastAccountIsDroppedAfterASwitch() {
        let vault = launch()
        vault.save(tokens(1, anna))
        vault.save(tokens(5, ben))
        XCTAssertFalse(vault.replace(refreshToken: "refresh-1", with: tokens(2, anna)))
        XCTAssertEqual(vault.tokens, tokens(5, ben))
    }

    func testARefreshAnsweredForAnotherAccountIsDropped() {
        let vault = launch()
        vault.save(tokens(1, anna))
        XCTAssertFalse(vault.replace(refreshToken: "refresh-1", with: tokens(2, ben)))
        XCTAssertEqual(vault.tokens, tokens(1, anna))
    }

    func testTokensOfAnotherAccountAreNotUsed() {
        launch().save(tokens(1, anna))
        defaults.set(ben, forKey: "sb.uid")
        XCTAssertNil(launch().tokens)
    }

    func testUserIdCaseDoesNotMatter() {
        launch().save(tokens(1, anna.uppercased()))
        defaults.set(anna, forKey: "sb.uid")
        XCTAssertNotNil(launch().tokens)
    }

    // MARK: Reinstall

    /// The Keychain survives deleting the app; UserDefaults doesn't.
    func testTokensFromADeletedInstallAreNotASessionAndAreDiscarded() {
        launch().save(tokens(1, anna))
        defaults.removePersistentDomain(forName: suite)
        let vault = launch()
        XCTAssertNil(vault.tokens)
        vault.discardLeftovers()
        XCTAssertTrue(store.items.isEmpty)
    }

    func testDiscardLeftoversKeepsASignedInSession() {
        launch().save(tokens(1, anna))
        let vault = launch()
        vault.discardLeftovers()
        XCTAssertEqual(vault.tokens, tokens(1, anna))

        storeOldSession()
        let updated = launch()
        updated.discardLeftovers()
        XCTAssertEqual(updated.tokens, tokens(1, anna), "also before the move out of UserDefaults")
    }

    /// Someone waiting for a reset email is signed out. Opening Lore again must not drop it.
    func testDiscardLeftoversKeepsAPendingReset() {
        let pending = ResetVerifierStore(store: store).begin()
        launch().discardLeftovers()
        XCTAssertEqual(ResetVerifierStore(store: store).pending, pending)
    }

    /// Everyone watching the defaults runs inside the write, and a screen can be reading the tokens on
    /// the main thread just then. If that read waited for the write, and the write for the main
    /// thread, the app would be stuck for good.
    func testTheTokensCanBeReadWhileUserDefaultsIsBeingWritten() throws {
        let watched = try XCTUnwrap(WatchedDefaults(suiteName: suite))
        let vault = SessionVault(store: store, defaults: watched)
        var writes = 0, stuck = 0
        watched.onWrite = {
            writes += 1
            let read = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { _ = vault.tokens; read.signal() }
            if read.wait(timeout: .now() + 2) == .timedOut { stuck += 1 }
        }
        vault.save(tokens(1, anna))
        XCTAssertGreaterThan(writes, 0)
        // Tokens an older build kept in UserDefaults go with the next refresh.
        watched.set("old", forKey: SessionVault.legacyAccessKey)
        XCTAssertTrue(vault.replace(refreshToken: "refresh-1", with: tokens(2, anna)))
        XCTAssertNil(watched.string(forKey: SessionVault.legacyAccessKey))
        vault.clear()
        XCTAssertNil(vault.tokens)
        XCTAssertEqual(stuck, 0, "a read waited for a write to UserDefaults")
    }

    /// A refresh runs off the main thread every hour, and before an account is deleted.
    func testAPlainRefreshWritesNothingToUserDefaults() throws {
        let watched = try XCTUnwrap(WatchedDefaults(suiteName: suite))
        let vault = SessionVault(store: store, defaults: watched)
        vault.save(tokens(1, anna))
        var writes = 0
        watched.onWrite = { writes += 1 }
        XCTAssertTrue(vault.replace(refreshToken: "refresh-1", with: tokens(2, anna)))
        XCTAssertEqual(writes, 0)
    }
}

/// UserDefaults that says when it is written, from inside the write, as its real observers hear it.
private final class WatchedDefaults: UserDefaults {
    var onWrite: (() -> Void)?
    override func set(_ value: Any?, forKey defaultName: String) {
        super.set(value, forKey: defaultName)
        onWrite?()
    }
    override func removeObject(forKey defaultName: String) {
        super.removeObject(forKey: defaultName)
        onWrite?()
    }
}
