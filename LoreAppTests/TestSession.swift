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
