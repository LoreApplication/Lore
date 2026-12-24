import Foundation

/// The signed-in session. The access and refresh tokens live in the secret store (the Keychain),
/// as one item, so they can't get out of step with each other. The account's id stays in
/// UserDefaults: it is not a secret, and it is what says somebody is signed in on this install.
///
/// The stored tokens name the account they belong to, and are only handed out while that is the
/// signed-in account. So tokens that outlived their session (the Keychain survives deleting the
/// app; UserDefaults doesn't) are never used.
///
/// Builds before this one kept the tokens in UserDefaults. The first read after the update moves
/// them: write to the store, read back, and only then delete the old copy. If the store can't
/// take them, the old copy stays, the person stays signed in, and the next launch tries again.
public final class SessionVault {
    public struct Tokens: Codable, Equatable {
        public let access: String
        public let refresh: String
        public let userId: String
        public init(access: String, refresh: String, userId: String) {
            self.access = access
            self.refresh = refresh
            self.userId = userId
        }
    }

    public static let tokensKey = "tokens"
    public static let userIdKey = "sb.uid"
    /// Where older builds kept the tokens, in UserDefaults.
    public static let legacyAccessKey = "sb.access"
    public static let legacyRefreshKey = "sb.refresh"

    private let store: SecretStore
    private let defaults: UserDefaults
    /// One change at a time. Held while UserDefaults is written, so reads don't wait on it (only the one
    /// that moves an older build's tokens does).
    private let changes = NSLock()
    /// Guards `cached`, `storeIsBehind` and the store. Never held while UserDefaults is written: a
    /// write there runs everyone watching the defaults (every `@AppStorage`) before it returns, and one
    /// of them waiting for the main thread, while the main thread waited here for the tokens, would
    /// lock the app for good.
    private let lock = NSLock()
    /// The tokens once read or saved, so requests don't each ask the Keychain. "None" is not
    /// remembered: it may only mean the phone hasn't been unlocked yet.
    private var cached: Tokens?
    /// The store couldn't be brought in line with `cached` (a write or delete failed).
    private var storeIsBehind = false

    public init(store: SecretStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
    }

    public var userId: String? { defaults.string(forKey: Self.userIdKey) }

    /// The signed-in account's tokens, or nil when nobody is signed in or they can't be read now.
    public var tokens: Tokens? {
        guard hasLegacyToMove else { return lock.withLock { currentTokens() } }
        return changes.withLock {
            moveLegacy()
            return lock.withLock { currentTokens() }
        }
    }

    /// False when the store can't be read at the moment (before the first unlock after a
    /// restart), so "no tokens" doesn't mean "signed out".
    public var isReadable: Bool {
        do { _ = try store.read(Self.tokensKey); return true } catch { return false }
    }

    /// Stores a new sign-in. It replaces whatever was there, whichever account it was for.
    public func save(_ tokens: Tokens) {
        changes.withLock {
            keep(tokens)
            defaults.set(tokens.userId, forKey: Self.userIdKey)
        }
    }

    /// Stores the result of a token refresh, but only if the session is still the one that was
    /// refreshed. A refresh that comes back after a log out, or after someone else signed in,
    /// must not bring the old session back. Returns whether it was stored.
    @discardableResult
    public func replace(refreshToken spent: String, with tokens: Tokens) -> Bool {
        changes.withLock {
            moveLegacy()
            guard let now = lock.withLock({ currentTokens() }), now.refresh == spent,
                  Self.sameUser(now.userId, tokens.userId) else { return false }
            keep(tokens)
            return true
        }
    }

    /// Log out, account deletion, or a sign-in that failed partway.
    public func clear() {
        changes.withLock {
            // First: with no id nobody is signed in, so nothing below can be read half done.
            defaults.removeObject(forKey: Self.userIdKey)
            lock.withLock {
                cached = nil
                storeIsBehind = !deleteStored()
            }
            removeLegacy()
        }
    }

    /// Tries again when an earlier write or delete failed. Called when the app comes forward.
    public func retryFailedWrite() {
        guard lock.withLock({ storeIsBehind }) else { return }
        changes.withLock {
            let waiting = lock.withLock { () -> Tokens? in
                guard storeIsBehind else { return nil }
                if cached == nil { storeIsBehind = !deleteStored() }
                return cached
            }
            if let waiting { keep(waiting) }
        }
    }

    /// Deletes tokens left by an install that was removed without logging out. They are never
    /// used, this just doesn't leave them lying around. Call it only when UserDefaults is known to
    /// be readable (the phone is unlocked), or a missing user id would mean nothing.
    public func discardLeftovers() {
        changes.withLock {
            guard userId == nil, lock.withLock({ cached == nil }) else { return }
            removeLegacy()
            lock.withLock { _ = deleteStored() }
        }
    }

    // MARK: With `changes` held (`lock` not held: these write UserDefaults)

    /// Read without a lock: once moved, the old copy never comes back.
    private var hasLegacyToMove: Bool {
        guard defaults.object(forKey: Self.legacyAccessKey) != nil, userId != nil else { return false }
        return lock.withLock { cached == nil }
    }

    /// The tokens an older build left in UserDefaults, into the store. A copy there is always the
    /// newest one: every successful write removes it.
    private func moveLegacy() {
        guard hasLegacyToMove, let uid = userId,
              let access = defaults.string(forKey: Self.legacyAccessKey) else { return }
        keep(Tokens(access: access, refresh: defaults.string(forKey: Self.legacyRefreshKey) ?? "", userId: uid))
    }

    /// Remembers the tokens and writes them to the store. The UserDefaults copy goes only once
    /// the store has read the same bytes back.
    private func keep(_ tokens: Tokens) {
        let stored = lock.withLock { () -> Bool in
            cached = tokens
            var stored = false
            if let data = try? JSONEncoder().encode(tokens),
               (try? store.write(data, for: Self.tokensKey)) != nil,
               (try? store.read(Self.tokensKey)) == data { stored = true }
            storeIsBehind = !stored
            return stored
        }
        if stored { return removeLegacy() }
        // The move out of UserDefaults hasn't worked yet on this phone. Refresh tokens are single
        // use, so keep that copy current or the next launch would be signed out. Never start one.
        if defaults.object(forKey: Self.legacyAccessKey) != nil {
            defaults.set(tokens.access, forKey: Self.legacyAccessKey)
            defaults.set(tokens.refresh, forKey: Self.legacyRefreshKey)
        }
    }

    /// Only when there is something to remove, so a plain refresh writes nothing to UserDefaults.
    private func removeLegacy() {
        guard defaults.object(forKey: Self.legacyAccessKey) != nil
                || defaults.object(forKey: Self.legacyRefreshKey) != nil else { return }
        defaults.removeObject(forKey: Self.legacyAccessKey)
        defaults.removeObject(forKey: Self.legacyRefreshKey)
    }

    // MARK: With `lock` held

    private func currentTokens() -> Tokens? {
        guard let uid = userId else { return nil }
        if let cached { return Self.sameUser(cached.userId, uid) ? cached : nil }
        guard let data = try? store.read(Self.tokensKey),
              let stored = try? JSONDecoder().decode(Tokens.self, from: data),
              Self.sameUser(stored.userId, uid) else { return nil }
        cached = stored
        return stored
    }

    private func deleteStored() -> Bool { (try? store.delete(Self.tokensKey)) != nil }

    private static func sameUser(_ a: String, _ b: String) -> Bool {
        a.caseInsensitiveCompare(b) == .orderedSame
    }
}
