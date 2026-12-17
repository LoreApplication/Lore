import CryptoKit
import Foundation

/// PKCE (RFC 7636): the app makes a random verifier and sends only its SHA-256 hash with the
/// request. The code that comes back in the reset link is worth nothing without the verifier, so
/// a link another app catches, or one somebody else asked for, can't be used on this phone.
public enum PKCE {
    /// 32 random bytes as base64url: 43 characters, the length the RFC recommends.
    public static func makeVerifier() -> String {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    /// The S256 challenge for a verifier.
    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// The code verifier of the last password reset asked for on this phone, until its link is opened.
/// One at a time (a new request replaces it), used once, and forgotten after `lifetime`.
public final class ResetVerifierStore {
    public struct Pending: Codable, Equatable {
        public let verifier: String
        public let requestedAt: Date
        public init(verifier: String, requestedAt: Date) {
            self.verifier = verifier
            self.requestedAt = requestedAt
        }
    }

    public static let key = "passwordReset"
    /// Supabase's reset links last an hour by default. A little longer here, so a link opened in
    /// its last minute isn't refused by the phone first.
    public static let lifetime: TimeInterval = 65 * 60

    private let store: SecretStore
    private let now: () -> Date
    private let lock = NSLock()
    /// The same value as the store, for when the store can't be written.
    private var memory: Pending?

    public init(store: SecretStore, now: @escaping () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    /// Makes a verifier for a new request and keeps it.
    public func begin() -> Pending {
        let pending = Pending(verifier: PKCE.makeVerifier(), requestedAt: now())
        lock.withLock { set(pending) }
        return pending
    }

    /// The request still waiting for its link, if it hasn't expired.
    public var pending: Pending? { lock.withLock { current() } }

    /// Hands over the verifier and forgets it, so it is never used twice.
    public func take() -> Pending? {
        lock.withLock {
            let pending = current()
            set(nil)
            return pending
        }
    }

    /// Puts back a verifier whose exchange never reached an answer. Does nothing when a newer
    /// request has replaced it.
    public func putBack(_ pending: Pending) {
        lock.withLock { if current() == nil { set(pending) } }
    }

    /// Takes back a new request that sent no email, so the one before it counts again: its link
    /// still works. Does nothing when an even newer request has replaced it.
    public func undo(_ request: Pending, restoring previous: Pending?) {
        lock.withLock { if current()?.verifier == request.verifier { set(previous) } }
    }

    public func clear() {
        lock.withLock { set(nil) }
    }

    // MARK: With the lock held

    private func current() -> Pending? {
        guard let pending = memory ?? stored() else { return nil }
        // `abs`, so turning the clock back doesn't keep one alive.
        guard abs(now().timeIntervalSince(pending.requestedAt)) < Self.lifetime else {
            set(nil)
            return nil
        }
        return pending
    }

    private func stored() -> Pending? {
        guard let data = try? store.read(Self.key) else { return nil }
        return try? JSONDecoder().decode(Pending.self, from: data)
    }

    private func set(_ pending: Pending?) {
        memory = pending
        if let pending, let data = try? JSONEncoder().encode(pending) {
            try? store.write(data, for: Self.key)
        } else {
            try? store.delete(Self.key)
        }
    }
}
