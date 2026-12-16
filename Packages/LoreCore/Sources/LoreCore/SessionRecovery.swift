import Foundation

// Sign-in session decisions `SupabaseAPI` makes around a token refresh. Pure, so they are
// unit-tested here; the app does the requests and the storage.

/// How a refresh of the sign-in session failed, as `SupabaseAPI` reads the reply.
public enum SessionRefreshFailure: Equatable, Sendable {
    /// No answer reached the phone (the connection dropped, or it timed out). The server may
    /// still have swapped the token, so the next try should go at once: inside Supabase's reuse
    /// window (about 10 s) the same token gets the session the lost reply carried.
    case replyLost
    /// `refresh_token_already_used`. Usually an earlier refresh worked but its reply was lost,
    /// and the reuse window has passed.
    case alreadyUsed
    /// Any other refusal of the refresh token (not found, revoked, banned).
    case refused
    /// Offline, rate limited, server trouble, an unreadable reply: try again later.
    case temporary
}

/// What to do after a refresh failed.
public enum SessionRefreshStep: Equatable, Sendable {
    /// A newer session for the same account is already stored: use it.
    case useStoredSession
    /// Try the refresh once more, right away, with the newest stored token.
    case retryNow
    /// Keep the stored session. The next request or refresh tries again.
    case keepSession
    /// Nothing can be recovered: the person has to sign in again.
    case signOut
    /// The stored session is gone or belongs to another account (log out, account switch):
    /// this result is dropped.
    case sessionGone
}

public enum SessionRefreshRecovery {
    /// The step after a refresh sent with `sentRefresh` for `sentUser` failed, given what is
    /// stored now. `storedAccessExpiry` is the stored access token's `exp` (nil when unreadable).
    ///
    /// A refresh token already used signs out only when there is nothing else to go on: no newer
    /// stored session, and an access token that no longer works.
    public static func step(after failure: SessionRefreshFailure,
                            sentRefresh: String, sentUser: String,
                            storedRefresh: String?, storedUser: String?,
                            storedAccessExpiry: Date?, alreadyRetried: Bool,
                            now: Date = Date()) -> SessionRefreshStep {
        guard let storedRefresh, !storedRefresh.isEmpty, let storedUser,
              storedUser.caseInsensitiveCompare(sentUser) == .orderedSame else { return .sessionGone }
        // Someone else stored a newer session for this account while this refresh was out.
        if storedRefresh != sentRefresh { return .useStoredSession }
        switch failure {
        case .temporary:
            return .keepSession
        case .replyLost:
            return alreadyRetried ? .keepSession : .retryNow
        case .refused:
            return .signOut
        case .alreadyUsed:
            // The access token still works until its own expiry: no reason to sign out yet.
            if let exp = storedAccessExpiry, exp > now { return .keepSession }
            return .signOut
        }
    }
}

/// What a request does after it waited for an early renewal of its access token.
public enum EarlyRenewalStep: Equatable, Sendable {
    /// Send it with this access token (the newest stored one).
    case send(bearer: String)
    /// Don't send it: the request was cancelled, or the person signed out (or another account
    /// signed in) while it waited.
    case stop
}

public enum EarlyRenewal {
    /// The same checks the 401 refresh-and-retry path makes before it sends again: not cancelled,
    /// and still the same signed-in account.
    public static func step(isCancelled: Bool, sentUser: String?,
                            storedToken: String?, storedUser: String?) -> EarlyRenewalStep {
        guard !isCancelled, let storedToken, !storedToken.isEmpty else { return .stop }
        guard sentUser?.lowercased() == storedUser?.lowercased() else { return .stop }
        return .send(bearer: storedToken)
    }
}
