import Foundation
import LoreCore
@testable import LoreApp

/// The Keychain, in memory. `failing` makes every call throw, as the real one does before the
/// phone's first unlock.
final class FakeKeychain: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var isFailing = false

    var failing: Bool {
        get { lock.withLock { isFailing } }
        set { lock.withLock { isFailing = newValue } }
    }
    var isEmpty: Bool { lock.withLock { items.isEmpty } }

    private func checked<T>(_ body: () -> T) throws -> T {
        try lock.withLock {
            if isFailing { throw SecretStoreError(status: -25308) }  // errSecInteractionNotAllowed
            return body()
        }
    }
    func read(_ key: String) throws -> Data? { try checked { items[key] } }
    func write(_ data: Data, for key: String) throws { try checked { items[key] = data } }
    func delete(_ key: String) throws { try checked { items[key] = nil } }
}

/// The signed-in session for a test. `begin` gives the app an empty in-memory Keychain and no
/// session; `end` puts back what the simulator had.
final class TestSession {
    static let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked"]

    let keychain = FakeKeychain()
    private let touched: [String]
    private var saved: [String: Any] = [:]

    /// `also` are other UserDefaults keys the test changes: cleared now, put back by `end`.
    private init(also: [String]) {
        NoNetwork.on
        touched = Self.keys + also
        for k in touched {
            saved[k] = UserDefaults.standard.object(forKey: k)
            UserDefaults.standard.removeObject(forKey: k)
        }
        SupabaseAPI.shared.useSecretStore(keychain)
    }

    static func begin(also: [String] = []) -> TestSession { TestSession(also: also) }

    /// Signed in as `uid`, with no network.
    static func signedIn(_ uid: String, access: String = "test-access", refresh: String = "test-refresh",
                         username: String? = "tester", also: [String] = []) -> TestSession {
        let session = TestSession(also: also)
        session.signIn(uid, access: access, refresh: refresh, username: username)
        return session
    }

    func signIn(_ uid: String, access: String = "test-access", refresh: String = "test-refresh",
                username: String? = "tester") {
        SupabaseAPI.shared.vault.save(.init(access: access, refresh: refresh, userId: uid))
        UserDefaults.standard.set(username, forKey: "sb.username")
    }

    var refreshToken: String? { SupabaseAPI.shared.vault.tokens?.refresh }

    func end() {
        for k in touched {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
        // Still a fake: whatever runs between tests stays away from the real Keychain too.
        SupabaseAPI.shared.useSecretStore(FakeKeychain())
    }
}

/// For tests written when each part of the session was its own UserDefaults key (`sb.access`,
/// `sb.refresh`, `sb.uid`), which set those parts one at a time: #298's tests put the refresh
/// token and account in `setUp`, and the access token in each test. Use it inside a `TestSession`.
///
/// The vault holds the session whenever there is an access token and an account id, which is
/// also what `isLoggedIn` needed before. An account id alone is kept as `sb.uid`, as it was then.
/// A part set while the others are missing is remembered until they come. Reads go to what the
/// app has stored, so they see a refresh it stored, or a log out that cleared it: what a relaunch
/// would read.
@MainActor
final class RawSession {
    private struct Parts: Equatable {
        var access: String? = nil
        var refresh: String? = nil
        var uid: String? = nil
    }

    /// Every part set so far, stored or not.
    private var parts = Parts()
    /// What the last change left stored, to tell when the app has changed the session since.
    private var written: Parts?

    private var vault: SessionVault { SupabaseAPI.shared.vault }

    private var stored: Parts {
        guard let tokens = vault.tokens else { return Parts(uid: vault.userId) }
        return Parts(access: tokens.access, refresh: tokens.refresh.isEmpty ? nil : tokens.refresh,
                     uid: tokens.userId)
    }

    /// The stored access token. Setting it to nil signs out, as removing `sb.access` did.
    var access: String? {
        get { stored.access }
        set { change { $0.access = newValue } }
    }

    /// The stored refresh token.
    var refresh: String? {
        get { stored.refresh }
        set { change { $0.refresh = newValue } }
    }

    /// The signed-in account's id (`sb.uid`).
    var uid: String? {
        get { stored.uid }
        set { change { $0.uid = newValue } }
    }

    private func change(_ edit: (inout Parts) -> Void) {
        // Parts set earlier still count, unless the app changed the session since (a refresh
        // stored a new one, or a log out cleared it): then it starts from what the app left.
        var next = stored == written ? parts : stored
        edit(&next)
        parts = next
        if let access = next.access, let uid = next.uid {
            vault.save(SessionVault.Tokens(access: access, refresh: next.refresh ?? "", userId: uid))
        } else {
            vault.clear()
            if let uid = next.uid { UserDefaults.standard.set(uid, forKey: SessionVault.userIdKey) }
        }
        written = stored
    }
}
