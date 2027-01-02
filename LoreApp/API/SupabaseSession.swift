import Foundation
import UIKit
import LoreCore

/// Who is signed in on this phone, and their session.
protocol SessionAPI: AnyObject {
    var base: String { get }
    var accessToken: String? { get }
    var userId: String? { get }
    var storedUsername: String? { get }
    var isLoggedIn: Bool { get }
    func ownNightsRead(now: Date, calendar: Calendar) -> OwnNightsRead
    func importClipHandoff(now: Date, from folder: URL?)
    func clearSession()
    func takeRefusedSession() -> SupabaseAPI.EndingSession?
    func takeSessionForLogOut() -> SupabaseAPI.EndingSession?
    func endServerSession(_ session: SupabaseAPI.EndingSession) async
    var usesApple: Bool { get }
    func refreshSessionIfExpiring() async
    func releaseRefusalHold() async
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension SessionAPI {
    func ownNightsRead() -> OwnNightsRead {
        ownNightsRead(now: Date(), calendar: .current)
    }
    func ownNightsRead(now: Date) -> OwnNightsRead {
        ownNightsRead(now: now, calendar: .current)
    }
    func importClipHandoff() {
        importClipHandoff(now: Date(),
                          from: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ClipHandoff.appGroup))
    }
}

extension SupabaseAPI: SessionAPI {}

extension Notification.Name {
    /// The server refused this phone's refresh token. `AuthModel` signs out and shows sign-in.
    static let loreSessionRejected = Notification.Name("lore.sessionRejected")
    /// The signed-in account's username is a new one: changed here, or on another phone.
    static let loreUsernameChanged = Notification.Name("lore.usernameChanged")
}

/// One `beginBackgroundTask` hold: iOS keeps the app running (about 30 s at most) until `end`,
/// or until its time runs out, whichever comes first. `SupabaseAPI.holdAppAwake` uses it so a
/// session refresh gets its reply even if the app goes to the background meanwhile.
@MainActor
final class BackgroundHold {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS calls this on the main thread when the time is up.
            MainActor.assumeIsolated { () -> Void in self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

extension SupabaseAPI {
    func save(_ auth: SBAuthResponse, username: String) {
        let ud = UserDefaults.standard
        // Another account's invite code and block list, when it wasn't logged out first (a reset
        // link for another account, or a phone restored from a backup without its tokens).
        if let last = userId, last.caseInsensitiveCompare(auth.user.id) != .orderedSame {
            ud.removeObject(forKey: kInviteCode)
            ud.removeObject(forKey: SupabaseAPI.kBlocked)
            ud.removeObject(forKey: SupabaseAPI.kCommentSendIds)
            rankRecordLock.withLock { rankRecord.clear() }
        }
        ud.set(username, forKey: kUsername)
        vault.save(Self.tokens(auth))
        // A session is stored again: a refused one held for log out no longer applies.
        refusedSessionLock.withLock { refusedSession = nil }
    }

    /// The App Clip's session (docs/app-clip.md): someone who added their take in the clip and then
    /// installed Lore is signed in already. Only called at launch with no session of its own.
    func adoptClipSession(accessToken: String, refreshToken: String, userId: String, username: String) {
        guard !isLoggedIn else { return }
        save(SBAuthResponse(accessToken: accessToken, refreshToken: refreshToken, user: SBUser(id: userId)),
             username: username)
    }

    /// The App Clip's hand-off (`ClipHandoff`): read once from the App Group container the clip and
    /// the app share, then deleted, used or not. Without the App Group capability there's no
    /// container and nothing happens.
    func importClipHandoff(now: Date = Date(), from folder: URL? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: ClipHandoff.appGroup)) {
        guard !isLoggedIn, let folder else { return }
        let file = folder.appendingPathComponent(ClipHandoff.fileName)
        guard let data = try? Data(contentsOf: file) else { return }
        try? FileManager.default.removeItem(at: file)
        guard let handoff = ClipHandoff.decode(data, now: now) else { return }
        // First run ends on the night their take is on (`AuthModel.restoreHeldNight`, `firstRunFinished`).
        if let night = handoff.nightId, Self.isUUID(night) {
            HeldNight().keep(night)
            if handoff.saidThere == true { SaidThereStore().save(night: night, gut: handoff.gut) }
        }
        adoptClipSession(accessToken: handoff.accessToken, refreshToken: handoff.refreshToken,
                         userId: handoff.userId, username: handoff.username)
    }

    static func tokens(_ auth: SBAuthResponse) -> SessionVault.Tokens {
        SessionVault.Tokens(access: auth.accessToken, refresh: auth.refreshToken, userId: auth.user.id)
    }

    func clearSession() {
        // "Link my nights with friends automatically", as this phone kept it for this account.
        // Before `vault.clear()`: `userId` reads the vault.
        AutoLinkNightsModel.forget(userId: userId)
        forgetWeekendNames(userId: userId)
        vault.clear()
        [kUsername, kInviteCode, SupabaseAPI.kBlocked, SupabaseAPI.kCommentSendIds]
            .forEach { UserDefaults.standard.removeObject(forKey: $0) }
        clearSignedURLCache()
        contactMatchLock.withLock { contactMatchMemo.clear() }
        rankRecordLock.withLock { rankRecord.clear() }
    }

    /// The session log out has taken off this phone, held in memory only for the push-token
    /// delete and the server log out. A refresh while it ends updates it here, never in storage.
    final class EndingSession: @unchecked Sendable {
        let userId: String?
        /// The app's own refresh that was in flight when log out took the session. Its reply
        /// isn't stored (the session is gone), so log out uses it rather than refresh again.
        let inFlightRefresh: Task<RefreshOutcome, Never>?
        private let lock = NSLock()
        private var access: String
        private var refresh: String?

        init(accessToken: String, refreshToken: String?, userId: String? = nil,
             inFlightRefresh: Task<RefreshOutcome, Never>? = nil) {
            access = accessToken
            refresh = refreshToken
            self.userId = userId
            self.inFlightRefresh = inFlightRefresh
        }

        /// The newest access token: the one taken off the phone, or a refreshed one.
        var accessToken: String { lock.withLock { access } }
        var refreshToken: String? { lock.withLock { refresh } }

        func renewed(_ auth: SBAuthResponse) {
            lock.withLock { access = auth.accessToken; refresh = auth.refreshToken }
        }
    }

    /// The refused session `endRefusedSession` held, handed over once. Nil if there is none.
    func takeRefusedSession() -> EndingSession? {
        refusedSessionLock.withLock {
            defer { refusedSession = nil }
            return refusedSession
        }
    }

    /// Log out's first step, before anything goes over the network: clears the stored session
    /// and writes that through at once, so the app killed at any point after this opens signed
    /// out. Returns what was stored, for the push-token delete. Nil when nobody was signed in.
    func takeSessionForLogOut() -> EndingSession? {
        // One read of the vault, so the access and refresh tokens are from the same session.
        let stored = vault.tokens
        let access = stored?.access
        // Empty when an older build stored no refresh token: then there is none to renew with.
        let refresh = stored?.refresh.isEmpty == false ? stored?.refresh : nil
        let uid = userId
        let inFlight = refreshLock.withLock { refreshTask }
        clearSession()
        // Not left for UserDefaults to write later: a force-quit right after must find no session
        // (the Keychain copy is deleted at once by `vault.clear()`).
        UserDefaults.standard.synchronize()
        return access.map { EndingSession(accessToken: $0, refreshToken: refresh, userId: uid,
                                          inFlightRefresh: inFlight) }
    }

    /// Swaps the ending session's refresh token once and returns the new access token, storing
    /// nothing. If the app's own refresh was in flight when log out took the session, this waits
    /// for it and uses its reply (which log out kept from being stored) instead of spending the
    /// single-use token a second time (#298 review, finding 13).
    func renewEndingSession(_ session: EndingSession) async -> String? {
        guard let refresh = session.refreshToken else { return nil }
        if let running = session.inFlightRefresh {
            _ = await running.value
            if let last = refreshLock.withLock({ lastRefreshReply }), last.sent == refresh {
                session.renewed(last.auth)
                return last.auth.accessToken
            }
        }
        guard let data = try? await call("/auth/v1/token?grant_type=refresh_token", method: "POST",
                                         body: ["refresh_token": refresh], authd: false),
              let auth = try? decode(SBAuthResponse.self, data) else { return nil }
        session.renewed(auth)
        return auth.accessToken
    }

    /// Best effort, after log out has cleared this phone: ends the session on the server too
    /// (`scope=local`, so the account's other phones stay signed in; #298 review, finding 14).
    /// An access token that has run out is renewed first (in memory only), or the server would
    /// refuse the log out.
    func endServerSession(_ session: EndingSession) async {
        var access = session.accessToken
        if let exp = Self.tokenExpiry(access), exp <= Date().addingTimeInterval(30),
           let fresh = await renewEndingSession(session) {
            access = fresh
        }
        guard !Task.isCancelled else { return }
        await revokeSession(access)
    }

    /// When an access token (a JWT) stops working, read from its `exp` claim. Nil if it can't be read.
    static func tokenExpiry(_ jwt: String) -> Date? {
        (tokenClaims(jwt)?["exp"] as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    /// What a token says, unverified: only for what the phone itself decides. Nil when it can't be read.
    private static func tokenClaims(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// How this session's account signs in: Supabase lists an account's providers in its access token.
    static func providers(_ jwt: String) -> [String] {
        let account = tokenClaims(jwt)?["app_metadata"] as? [String: Any]
        return account?["providers"] as? [String] ?? []
    }

    /// Whether it signs in with Apple (on its own, or besides an email and password).
    static func usesApple(_ jwt: String) -> Bool { providers(jwt).contains("apple") }

    var usesApple: Bool { accessToken.map(Self.usesApple) ?? false }

    /// True when the token has expired or will within `leeway` seconds. An unreadable token is
    /// not treated as expiring: the 401 refresh-and-retry still covers it.
    static func isExpiringSoon(_ jwt: String, now: Date = Date(), leeway: TimeInterval = 300) -> Bool {
        guard let exp = tokenExpiry(jwt) else { return false }
        return exp.timeIntervalSince(now) <= leeway
    }

    /// Renews the session in the background when the access token is close to expiring. Called
    /// when the app comes to the front. Quiet on failure: the next request's 401 path retries.
    func refreshSessionIfExpiring() async {
        guard isLoggedIn, let token = accessToken, Self.isExpiringSoon(token) else { return }
        _ = await refreshSessionShared(replacing: token)
    }

    /// True when a reply means the access token was rejected as expired or invalid. PostgREST
    /// answers 401 (PGRST301/PGRST303); Storage answers 400/403 with "jwt expired" in the body.
    static func isExpiredSession(_ result: (Data, URLResponse)) -> Bool {
        guard let h = result.1 as? HTTPURLResponse, h.statusCode >= 400 else { return false }
        if h.statusCode == 401 { return true }
        let body = (String(data: result.0, encoding: .utf8) ?? "").lowercased()
        return body.contains("jwt expired") || body.contains("pgrst301") || body.contains("pgrst303")
            // Storage's message is `"exp" claim timestamp check failed`, JSON-escaped in the body
            // (\"exp\"), so match the part after the quotes.
            || body.contains("claim timestamp check failed")
    }

    #if DEBUG
    /// Tests only: waits for a refresh an earlier test left out and forgets it, so a test's first
    /// refresh is its own and never joins (and reads the outcome of) another test's.
    func settleRefreshForTesting() async {
        let running = refreshLock.withLock { refreshTask }
        _ = await running?.value
        refreshLock.withLock {
            if refreshTask == running { refreshTask = nil }
        }
    }
    #endif

    /// Asks iOS to keep the app running while a refresh is out, and returns the call that lets
    /// it go. A refresh started just before the app went to the background otherwise lost its
    /// reply when iOS suspended the app; the next try came after Auth's reuse window and got
    /// `refresh_token_already_used`, which signs out (#298 review, finding 3). Tests swap it.
    static var holdAppAwake: (String) async -> (() async -> Void) = { name in
        let hold = await MainActor.run { BackgroundHold(name: name) }
        return { await MainActor.run { hold.end() } }
    }

    /// `stale` is the token the caller found expired or expiring. If the stored token has already
    /// changed by the time this runs, someone else renewed it, so there is nothing to do and no
    /// second refresh is spent (`.renewed`).
    func refreshSessionShared(replacing stale: String? = nil) async -> RefreshOutcome {
        var alreadyRenewed = false
        let started: Task<RefreshOutcome, Never>? = refreshLock.withLock {
            if let running = refreshTask { return running }
            if let stale, let current = accessToken, current != stale {
                alreadyRenewed = true
                return nil
            }
            // Only this refresh's own reply may be read after it (`renewEndingSession`).
            lastRefreshReply = nil
            let new = Task { [weak self] () -> RefreshOutcome in
                guard let self else { return .unavailable }
                let release = await SupabaseAPI.holdAppAwake("Lore session refresh")
                // `.renewed` only when this refresh's own result was stored (or the same
                // account's newer session is), not "is there a different token now": that could
                // be another account's, signed in while the refresh was out, and `send` would
                // repeat this account's request as them.
                let outcome = await self.refreshSession()
                // The server refused the refresh token, and it was still this phone's session
                // (now taken off it): the person has to sign in again. Posted once, however many
                // requests waited. The hold stays until that sign-out has cleared this account's
                // data and push token (`releaseRefusalHold`; #298 re-review, N1).
                if outcome == .rejected {
                    self.keepHoldForSignOut(release)
                    NotificationCenter.default.post(name: .loreSessionRejected, object: nil)
                } else {
                    await release()
                }
                return outcome
            }
            refreshTask = new
            return new
        }
        guard let task = started else { return alreadyRenewed ? .renewed : .unavailable }
        let outcome = await task.value
        refreshLock.withLock {
            if refreshTask == task { refreshTask = nil }
        }
        return outcome
    }

    /// How a refresh attempt ended.
    enum RefreshOutcome: Equatable {
        /// A new session was stored.
        case renewed
        /// The server refused the refresh token (revoked, unknown, or already used, which means
        /// Auth revoked the session: see `SessionRefreshRecovery`). The session has already been
        /// taken off the phone; signing in again is the only way forward.
        case rejected
        /// No answer, or trouble that may pass (offline, timeout, 429, 5xx, an unreadable reply).
        /// The stored session is kept: being offline never signs anyone out.
        case unavailable
        /// The session changed while the refresh was running (log out, or another account signed
        /// in), so the result was dropped.
        case superseded
    }

    /// The Auth reasons that mean the refresh token itself is dead. Read from the reply's
    /// `error_code` (or the OAuth-style `error`).
    static let refusedRefreshCodes: Set<String> = [
        "refresh_token_not_found", "refresh_token_already_used", "session_not_found",
        "session_expired", "user_banned", "invalid_grant",
    ]

    /// Tells a refused refresh token from a network or server problem. Only a 400, 401 or 403
    /// whose body names one of `refusedRefreshCodes` is a verdict on the token. Everything else
    /// is temporary and keeps the session: a 409 (concurrent refresh, retried later), a 402, a
    /// 404 or any 4xx from a gateway or a misconfigured key, 408, 429, 5xx, and no answer at all.
    static func refreshOutcome(forFailure error: Error) -> RefreshOutcome {
        guard case let Err.http(status, code, _) = error,
              [400, 401, 403].contains(status),
              let code, refusedRefreshCodes.contains(code) else { return .unavailable }
        return .rejected
    }

    /// True while the stored session is still the one a refresh started with: the same refresh
    /// token and the same account.
    static func isSameSession(startedRefresh: String, startedUser: String,
                              currentRefresh: String?, currentUser: String?) -> Bool {
        currentRefresh == startedRefresh
            && currentUser?.caseInsensitiveCompare(startedUser) == .orderedSame
    }

    /// Swaps the stored refresh token for a new session, if it can. `send` calls this (through
    /// `refreshSessionShared`) whenever the server rejects an expired token; account deletion also
    /// calls it up front. If the swap fails for a passing reason, the stored token is left alone
    /// and the caller sees the original expired-session error. A reply that arrives after the
    /// person logged out or switched accounts is dropped, never saved. Tokens that can't be read
    /// right now (the Keychain before the first unlock) count as `.unavailable`: nobody is signed
    /// out for that.
    ///
    /// What a failure does is `SessionRefreshRecovery`'s call: a lost reply is retried (twice at
    /// most, `lostReplyRetryPause` apart) while still inside the server's reuse window; a newer
    /// stored session is used. A refused token, `refresh_token_already_used` included (Auth has
    /// revoked the whole session), takes the session off the phone right here, before any waiting
    /// request can go out with its access token (`endRefusedSession`).
    private func refreshSession() async -> RefreshOutcome {
        var retries = 0
        // Uptime, not the wall clock: setting the phone's time mustn't stretch or shrink the window.
        let firstTry = ProcessInfo.processInfo.systemUptime
        func sinceFirstTry() -> TimeInterval { ProcessInfo.processInfo.systemUptime - firstTry }
        while true {
            guard let token = vault.tokens?.refresh, !token.isEmpty, let uid = userId else {
                // Gone during a retry's pause (log out): the same answer as a session gone mid-try.
                return retries > 0 ? .superseded : .unavailable
            }
            let data: Data
            do {
                // A retry only waits for what is left of the reuse window (#298 review, finding 12);
                // the first try finishes inside the background hold (re-review, N3).
                let timeout = retries > 0
                    ? SessionRefreshRecovery.retryTimeout(sinceFirstTry: sinceFirstTry())
                    : SessionRefreshRecovery.firstTryTimeout
                data = try await call("/auth/v1/token?grant_type=refresh_token", method: "POST",
                                      body: ["refresh_token": token], authd: false, timeout: timeout)
            } catch {
                let step = SessionRefreshRecovery.step(
                    after: Self.refreshFailure(error), sentRefresh: token, sentUser: uid,
                    storedRefresh: vault.tokens?.refresh, storedUser: userId,
                    retries: retries, sinceFirstTry: sinceFirstTry())
                switch step {
                case .useStoredSession: return .renewed
                case .retryNow:
                    retries += 1
                    try? await Task.sleep(nanoseconds: UInt64(max(0, Self.lostReplyRetryPause) * 1_000_000_000))
                    continue
                case .keepSession: return .unavailable
                case .signOut:
                    // Not announced if the session changed in between: that would sign out the
                    // new one.
                    return endRefusedSession(refresh: token) ? .rejected : .superseded
                case .sessionGone: return .superseded
                }
            }
            guard let auth = try? decode(SBAuthResponse.self, data) else { return .unavailable }
            // Kept, stored or not, so log out's own refresh of this token can use it rather than
            // spend the token a second time (`renewEndingSession`).
            refreshLock.withLock { lastRefreshReply = (token, auth) }
            guard auth.user.id.caseInsensitiveCompare(uid) == .orderedSame else { return .unavailable }
            // Stored only while the same session is still signed in (checked and written under the
            // vault's lock): the person may have logged out, or someone else logged in, while the
            // request was out, and this late reply must not bring that session back.
            return vault.replace(refreshToken: token, with: Self.tokens(auth)) ? .renewed : .superseded
        }
    }

    /// The pause before each retry of a lost refresh reply. Tests shorten it.
    static var lostReplyRetryPause: TimeInterval = SessionRefreshRecovery.retryPause

    /// The server refused this session's refresh token (`refresh_token_already_used` means Auth
    /// revoked the whole session). Its access token can still pass PostgREST and Storage until it
    /// expires, so the session comes off the phone now, written through, instead of waiting for
    /// `AuthModel` to hear about it: no request goes out with it again, and a force-quit can't
    /// bring it back. The sign-out that follows still gets the access token once, for the
    /// push-token delete (`takeRefusedSession`), with no refresh token: that one is dead. False,
    /// and nothing touched, when the stored session is no longer the refused one.
    ///
    /// `signOutUnfinishedKey` is written with it, and cleared once log out has cleared this
    /// account's data: if the app is killed in between, the next launch finishes the job
    /// (`AuthModel.finishInterruptedSignOut`). The push-token row is noted for that account's next
    /// sign-in too (`PendingPushTokenDelete`).
    private func endRefusedSession(refresh: String) -> Bool {
        guard let stored = vault.tokens, stored.refresh == refresh else { return false }
        let access: String? = stored.access
        let uid = userId
        clearSession()
        UserDefaults.standard.set(true, forKey: Self.signOutUnfinishedKey)
        // Whose data is still on the phone: a kill before log out must not cost that account the
        // stop photos of its unsaved nights.
        if let uid { UserDefaults.standard.set(uid, forKey: Self.signOutUnfinishedUserKey) }
        if let uid, let device = UserDefaults.standard.string(forKey: "push.deviceToken") {
            PendingPushTokenDelete(token: device, userId: uid).save()   // writes through
        }
        UserDefaults.standard.synchronize()
        let held = access.map { EndingSession(accessToken: $0, refreshToken: nil, userId: uid) }
        refusedSessionLock.withLock { refusedSession = held }
        if let held {
            // Not kept in memory if no signed-in `AuthModel` takes it (#298 re-review, N4).
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, SupabaseAPI.refusalHoldLimit) * 1_000_000_000))
                guard let self else { return }
                self.refusedSessionLock.withLock {
                    if self.refusedSession === held { self.refusedSession = nil }
                }
            }
        }
        return true
    }

    /// True while a refused session is held for the sign-out that follows. Tests read it.
    var holdsRefusedSession: Bool { refusedSessionLock.withLock { refusedSession != nil } }

    /// Set while a refused session is off the phone but its account's data may not be yet.
    static let signOutUnfinishedKey = "lore.signOutUnfinished"
    /// The account that sign-out is for. Cleared with `signOutUnfinishedKey`.
    static let signOutUnfinishedUserKey = "lore.signOutUnfinishedUser"

    /// How long the refresh's background hold may wait for the sign-out after a refusal, at most,
    /// and how long the refused session is held for it. Under iOS's ~30 s. Tests shorten it.
    static var refusalHoldLimit: TimeInterval = 20

    private func keepHoldForSignOut(_ release: @escaping () async -> Void) {
        let previous = refusedSessionLock.withLock { () -> (() async -> Void)? in
            defer { refusalHold = release }
            return refusalHold
        }
        Task {
            await previous?()
            // Never longer than the limit, even if no sign-out comes to release it. Ending a hold
            // twice is harmless (`BackgroundHold.end`).
            try? await Task.sleep(nanoseconds: UInt64(max(0, SupabaseAPI.refusalHoldLimit) * 1_000_000_000))
            await release()
        }
    }

    /// Lets the app be suspended again once the sign-out after a refusal is done.
    func releaseRefusalHold() async {
        let release = refusedSessionLock.withLock { () -> (() async -> Void)? in
            defer { refusalHold = nil }
            return refusalHold
        }
        await release?()
    }

    /// Reads a failed refresh for `SessionRefreshRecovery`. A dropped connection or a timeout may
    /// have lost a reply the server already sent; `refresh_token_already_used` comes as an
    /// `error_code` or, from older Auth, as `invalid_grant` with "Already Used" in its raw text.
    /// Both refusals sign out, so if that text ever changes it is still read as a refusal.
    static func refreshFailure(_ error: Error) -> SessionRefreshFailure {
        if let e = error as? URLError, e.code == .networkConnectionLost || e.code == .timedOut {
            return .replyLost
        }
        guard refreshOutcome(forFailure: error) == .rejected else { return .temporary }
        // The code only: `errorCode` gives older Auth's `invalid_grant` + "Already Used" reply
        // this code from the raw body.
        if case let Err.http(_, code, _) = error, code == "refresh_token_already_used" {
            return .alreadyUsed
        }
        return .refused
    }
}
