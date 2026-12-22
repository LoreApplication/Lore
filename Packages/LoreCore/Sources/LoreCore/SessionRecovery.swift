import Foundation

// Sign-in session decisions `SupabaseAPI` makes around a token refresh. Pure, so they are
// unit-tested here; the app does the requests and the storage.

/// How a refresh of the sign-in session failed, as `SupabaseAPI` reads the reply.
public enum SessionRefreshFailure: Equatable, Sendable {
    /// No answer reached the phone (the connection dropped, or it timed out). The server may
    /// still have swapped the token, so the next try goes after a short pause
    /// (`SessionRefreshRecovery.retryPause`): inside Supabase's reuse window (about 10 s) the same
    /// token gets the session the lost reply carried.
    case replyLost
    /// `refresh_token_already_used`: the token was used again after the reuse window. Supabase
    /// Auth takes that as possible theft and revokes the whole session, so nothing can renew it,
    /// and its access token must not be used any more either.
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
    /// Try the refresh once more, after `SessionRefreshRecovery.retryPause`, with the newest
    /// stored token.
    case retryNow
    /// Keep the stored session. The next request or refresh tries again.
    case keepSession
    /// The server refused or revoked the session: take it off the phone at once, so no request
    /// goes out with it again, and the person has to sign in again.
    case signOut
    /// The stored session is gone or belongs to another account (log out, account switch):
    /// this result is dropped.
    case sessionGone
}

public enum SessionRefreshRecovery {
    /// How many times a lost reply is tried again.
    public static let maxLostReplyRetries = 2
    /// Supabase Auth gives the same new session back to a just-used refresh token for about this
    /// long. A retry later than this can only get `refresh_token_already_used`.
    public static let reuseWindow: TimeInterval = 10
    /// The wait before each retry of a lost reply, so a network handover can settle.
    public static let retryPause: TimeInterval = 1
    /// The shortest time a retry is given to answer, however little of the reuse window is left.
    public static let minRetryTimeout: TimeInterval = 1
    /// How long the first try waits for its answer. Under the ~30 s iOS gives the background hold
    /// around a refresh, so a reply isn't still on its way when the app is suspended; URLSession's
    /// default is 60 s.
    public static let firstTryTimeout: TimeInterval = 25

    /// The step after a refresh sent with `sentRefresh` for `sentUser` failed, given what is
    /// stored now. `retries` is how many times this refresh was already tried again, and
    /// `sinceFirstTry` how long ago its first try went out (read from a clock that setting the
    /// phone's time doesn't move).
    ///
    /// A refused or already-used refresh token signs out at once, unless a newer session for the
    /// same account is already stored. The access token's own expiry isn't consulted: the server
    /// has revoked the session, and the phone's clock can be wrong.
    public static func step(after failure: SessionRefreshFailure,
                            sentRefresh: String, sentUser: String,
                            storedRefresh: String?, storedUser: String?,
                            retries: Int, sinceFirstTry: TimeInterval) -> SessionRefreshStep {
        guard let storedRefresh, !storedRefresh.isEmpty, let storedUser,
              storedUser.caseInsensitiveCompare(sentUser) == .orderedSame else { return .sessionGone }
        // Someone else stored a newer session for this account while this refresh was out.
        if storedRefresh != sentRefresh { return .useStoredSession }
        switch failure {
        case .temporary:
            return .keepSession
        case .replyLost:
            // Only while a retry can still land inside the reuse window (a 60 s timeout can't),
            // so the requests waiting on this refresh aren't held long.
            let next = max(0, sinceFirstTry) + retryPause
            return retries < maxLostReplyRetries && next < reuseWindow ? .retryNow : .keepSession
        case .refused, .alreadyUsed:
            return .signOut
        }
    }

    /// How long a retry of a lost reply may wait for its answer: what is left of the reuse window,
    /// and at least `minRetryTimeout`. `sinceFirstTry` is read when the retry goes out, after its
    /// pause, so the pause is already counted. A retry that hangs past the window could only be
    /// told "already used" anyway.
    public static func retryTimeout(sinceFirstTry: TimeInterval) -> TimeInterval {
        max(minRetryTimeout, reuseWindow - max(0, sinceFirstTry))
    }

    /// Whether an action that runs as the signed-in account (deleting the account) may go ahead
    /// after the refresh it starts with. Never on a session the server just refused (it has
    /// revoked it, though its access token may not have expired yet), and never once the stored
    /// session is gone or belongs to another account.
    public static func mayGoAhead(refreshRefused: Bool, startedUser: String,
                                  storedRefresh: String?, storedUser: String?) -> Bool {
        guard !refreshRefused, let storedRefresh, !storedRefresh.isEmpty, let storedUser else { return false }
        return storedUser.caseInsensitiveCompare(startedUser) == .orderedSame
    }
}

/// What a request does after it waited for an early renewal of its access token.
public enum EarlyRenewalStep: Equatable, Sendable {
    /// Send it with this access token (the newest stored one).
    case send(bearer: String)
    /// Don't send it: the request was cancelled, or the person signed out (or another account
    /// signed in, or the server refused the session) while it waited.
    case stop
}

public enum EarlyRenewal {
    /// Checks before a request that waited for an early renewal goes out: not cancelled, and
    /// still the same signed-in account. A refused renewal takes the session off the phone, so it
    /// stops here too instead of going out with the revoked token.
    public static func step(isCancelled: Bool, sentUser: String?,
                            storedToken: String?, storedUser: String?) -> EarlyRenewalStep {
        guard !isCancelled, let storedToken, !storedToken.isEmpty else { return .stop }
        guard sentUser?.lowercased() == storedUser?.lowercased() else { return .stop }
        return .send(bearer: storedToken)
    }
}

/// What a request does when the server says its access token has run out (a 401).
public enum ExpiredReplyStep: Equatable, Sendable {
    /// Hand the caller the expired reply: nothing newer to send it with.
    case giveUp
    /// Another request already renewed the session while this one was out: send it again with the
    /// new token. No refresh is spent.
    case resend(bearer: String)
    /// Its token is still the stored one: refresh (shared), then ask again.
    case refresh
    /// Its account signed out or another one signed in: it must not go out as someone else.
    case stop
}

public enum ExpiredReply {
    /// Several requests go out with one token and it runs out. The first 401 renews the session;
    /// the others' 401s can come back after that is finished, when the stored token is already the
    /// new one. They are sent again with it, as if they had waited for the refresh themselves.
    ///
    /// `sentToken` and `sentUser` are the request's own, taken before it went out. `mayRefresh` is
    /// false once this request has had its one refresh try.
    public static func step(sentToken: String, sentUser: String?, storedToken: String?, storedUser: String?,
                            mayRefresh: Bool) -> ExpiredReplyStep {
        // Signed out: nothing to renew. The caller gets the reply it got.
        guard let storedToken, !storedToken.isEmpty else { return .giveUp }
        guard sentUser?.lowercased() == storedUser?.lowercased() else { return .stop }
        if storedToken != sentToken { return .resend(bearer: storedToken) }
        return mayRefresh ? .refresh : .giveUp
    }
}
