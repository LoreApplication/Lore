import Foundation
import LoreCore

/// An error reply's text. PostgREST and Storage use `message` (Storage also `error`). Supabase
/// Auth answers in one of two shapes: without an `X-Supabase-Api-Version` header (how the app
/// calls it) it sends `{"code":422,"error_code":"weak_password","msg":"..."}`; older and OAuth
/// replies send `{"error":"invalid_grant","error_description":"..."}`. Each field is read on its
/// own, so one with an unexpected type (Auth's numeric `code`) doesn't lose the others.
private struct SBErrorBody: Decodable {
    let message: String?
    let msg: String?
    let error: String?
    let error_description: String?
    let error_code: String?
    /// Only when it is a string: Auth with the version header puts its error code here.
    let code: String?

    private enum Keys: String, CodingKey { case message, msg, error, error_description, error_code, code }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func text(_ k: Keys) -> String? {
            guard let v = try? c.decodeIfPresent(String.self, forKey: k) else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        message = text(.message); msg = text(.msg); error = text(.error)
        error_description = text(.error_description); error_code = text(.error_code); code = text(.code)
    }

    /// The server's own words, or nil when the body had none.
    var serverText: String? { error_description ?? msg ?? message ?? error }
    var display: String { serverText ?? Self.somethingWentWrong }
    static let somethingWentWrong = "Something went wrong. Try again."

    /// A short plain sentence for a Supabase Auth error, from its error code or, when the reply
    /// has none, its text. Falls back to the server's text, then "Something went wrong. Try again."
    /// When the server itself failed (5xx) its text ("Database error saving new user") is for us,
    /// not the person signing up.
    func authDisplay(status: Int) -> String {
        let codeText = (error_code ?? code ?? "").lowercased()
        let text = (serverText ?? "").lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { text.contains($0) } }

        if codeText == "weak_password" || has("password should be at least", "password should contain",
                                                "password is too short", "password is known to be weak") {
            if has("easy to guess", "known to be weak", "pwned") {
                return "That password is too easy to guess. Choose a different one."
            }
            if has("should contain") {
                return "Use a stronger password with a mix of letters, numbers and symbols."
            }
            return "Use at least 6 characters for your password."
        }
        if codeText == "invalid_credentials" || has("invalid login credentials") {
            return "That email and password don't match."
        }
        if codeText == "user_already_exists" || codeText == "email_exists"
            || has("user already registered", "already been registered") {
            return "There's already an account with that email. Try logging in."
        }
        if codeText == "email_address_invalid" || has("unable to validate email address", "invalid format",
                                                       "email address is invalid") {
            return "That email address doesn't look right. Check it and try again."
        }
        if codeText == "email_not_confirmed" || has("email not confirmed") {
            return "Confirm your email first. Open the link we sent you, then log in."
        }
        if codeText == "over_email_send_rate_limit" || has("email rate limit") {
            return "We've sent a lot of emails to that address. Wait a few minutes and try again."
        }
        if status == 429 || codeText.hasPrefix("over_") || codeText.hasSuffix("rate_limit")
            || has("rate limit", "too many requests", "for security purposes, you can only request this") {
            return "Too many tries. Wait a minute and try again."
        }
        return status >= 500 ? Self.somethingWentWrong : display
    }
}

/// PostgREST puts the Postgres error code (e.g. "42703") in `code`. Auth errors can put a number
/// there, so this is decoded on its own and just comes back nil for those.
private struct SBErrorCode: Codable { let code: String? }

/// Supabase Auth's error shape without an API version header puts its named code in
/// `error_code` (`{"code":422,"error_code":"user_already_exists","msg":"User already registered"}`).
private struct SBAuthErrorCode: Codable { let error_code: String? }

/// OAuth-style Auth replies (`{"error":"invalid_grant"}`) carry the reason here instead. Decoded
/// on its own, so an `error` that isn't a string can't hide a valid `error_code`.
private struct SBOAuthError: Codable { let error: String? }

/// The OAuth-style reply's description, decoded on its own for the same reason.
private struct SBOAuthDescription: Codable { let error_description: String? }

// MARK: - API Client
/// Lore's Supabase client. This file holds what every feature shares: the stored state, HTTP and
/// errors. Each feature is an extension in LoreApp/API, behind its own protocol (see `LoreAPI`).
/// What isn't on a protocol is internal only so those extensions can reach it: screens don't call it.
final class SupabaseAPI {
    static let shared = SupabaseAPI()
    private init() {}

    /// The live project. Debug builds launched with `-LoreFakeServer <scenario>` use
    /// `FakeServer.baseURL` instead (see FakeServer.swift), so simulator tests never reach it.
    static let liveBase = SupabaseProject.url
    var base: String {
        #if DEBUG
        if let fake = FakeServer.activeBaseURL { return fake }
        #endif
        return SupabaseAPI.liveBase
    }
    let anon = SupabaseProject.anonKey

    let kUsername = "sb.username"

    /// The tokens (in the Keychain) and the signed-in account's id.
    private(set) var vault = SessionVault(store: KeychainStore())
    /// The password reset asked for on this phone, if its link hasn't been opened yet.
    private(set) var resetVerifiers = ResetVerifierStore(store: KeychainStore())

    /// Tests swap the Keychain for an in-memory fake. The app never calls this.
    func useSecretStore(_ store: SecretStore) {
        vault = SessionVault(store: store)
        resetVerifiers = ResetVerifierStore(store: store)
        // Another session store: nothing remembered from the last one carries over.
        contactMatchLock.withLock { contactMatchMemo.clear() }
        rankRecordLock.withLock { rankRecord.clear() }
    }

    var accessToken: String? { vault.tokens?.access }
    var userId: String? { vault.userId }
    var storedUsername: String? { UserDefaults.standard.string(forKey: kUsername) }
    var isLoggedIn: Bool { accessToken != nil }

    /// A session the server refused, already taken off the phone by `endRefusedSession`, held in
    /// memory only for the sign-out that follows (`AuthModel.signOutAfterRejectedSession`, for
    /// its push-token delete). Without a refresh token.
    var refusedSession: EndingSession?
    let refusedSessionLock = NSLock()

    // MARK: Errors

    enum Err: LocalizedError {
        case api(String)
        /// A request that needs the signed-in account, with no session on the phone (or none that can
        /// be read yet). Nothing was sent.
        case notSignedIn
        static let notSignedInMessage = "You're not signed in. Log in and try again."
        /// PostgREST couldn't find the table (PGRST205), e.g. a migration that
        /// hasn't been applied yet.
        case missingTable(String)
        /// An HTTP error reply, with the PostgREST / Postgres error code when the body had one.
        case http(status: Int, code: String?, message: String)
        var errorDescription: String? {
            switch self {
            case .api(let m), .missingTable(let m): return m
            case .notSignedIn: return Self.notSignedInMessage
            case .http(_, _, let m): return m
            }
        }
        /// The request named a column the table doesn't have: 42703 on a select, PGRST204 on an
        /// insert. That is what `night_photos.stop_id` returns until its migration is applied.
        var isMissingColumn: Bool {
            if case .http(_, let code, _) = self { return code == "42703" || code == "PGRST204" }
            return false
        }
        /// A value the table's own check doesn't take (23514), such as a kind it doesn't know yet.
        var isUnknownValue: Bool {
            if case .http(_, let code, _) = self { return code == "23514" }
            return false
        }
        /// The database said no to a write (42501): a row level security policy, or the
        /// trigger that stops a follow across a block.
        var isRefused: Bool {
            if case .http(_, let code, _) = self { return code == "42501" }
            return false
        }
        /// A row names something the database doesn't have (23503).
        var isMissingReference: Bool {
            if case .http(_, let code, _) = self { return code == "23503" }
            return false
        }
        /// The tag names someone whose account is gone: no later try can save it.
        var isTaggedAccountGone: Bool {
            guard isMissingReference, case .http(_, _, let message) = self else { return false }
            return message.contains("night_tags_tagged_user_id_fkey")
        }
        /// PostgREST has no function with this name and argument (PGRST202), or Postgres
        /// reports the function itself is undefined (42883).
        var isMissingUsernameCheck: Bool {
            guard case .http(let status, let code, let message) = self else { return false }
            if code == "PGRST202" || code == "42883" { return true }
            return status == 404 && message.localizedCaseInsensitiveContains("username_is_available")
        }
        /// The server has no function with this name and arguments (PGRST202 from PostgREST,
        /// 42883 from Postgres): the migration that adds it hasn't been applied.
        var isMissingFunction: Bool {
            guard case .http(_, let code, _) = self else { return false }
            return code == "PGRST202" || code == "42883"
        }
        /// Sign-up was refused because a login with this email already exists. Supabase Auth
        /// names it `user_already_exists` (or `email_exists`), in `code` or `error_code`
        /// depending on the API version; older servers only say "User already registered".
        var isUserAlreadyRegistered: Bool {
            guard case .http(_, let code, let message) = self else { return false }
            if code == "user_already_exists" || code == "email_exists" { return true }
            return message.localizedCaseInsensitiveContains("already registered")
                || message.localizedCaseInsensitiveContains("already been registered")
                // `errorMessage` rewrites Auth's "User already registered" into this sentence
                // before it gets here, so servers that send no code are still recognised.
                || message.localizedCaseInsensitiveContains("already an account with that email")
        }
        /// Auth refused a new password because it is the one the account already has.
        var isSamePassword: Bool {
            if case .http(_, let code, _) = self { return code == "same_password" }
            return false
        }
        /// A unique constraint said no (23505): on the users insert, the username was taken
        /// between the availability check and the insert.
        var isUniqueViolation: Bool {
            if case .http(_, let code, _) = self { return code == "23505" }
            return false
        }
    }

    /// True for ids a Postgres uuid column accepts. IDGen's "id1001" is not one.
    static func isUUID(_ id: String) -> Bool { UUID(uuidString: id) != nil }

    // MARK: HTTP

    /// Internal, not private, so tests can check the query strings it builds.
    func makeURL(_ path: String, params: [String: String] = [:]) -> URL {
        var c = URLComponents(string: base + path)!
        var items = c.queryItems ?? []
        items += params.map { URLQueryItem(name: $0.key, value: $0.value) }
        if !items.isEmpty {
            c.percentEncodedQueryItems = items.map {
                URLQueryItem(name: Self.queryEncoded($0.name), value: $0.value.map(Self.queryEncoded))
            }
        }
        return c.url!
    }

    /// The bytes a query name or value may carry as they are: `CharacterSet.urlQueryAllowed`
    /// without "&", "=", "+" and ";". Compared with the `URLComponents.queryItems` setter used
    /// before, which already encoded "&", "=" and "#", only "+" and ";" change: PostgREST and
    /// GoTrue read a bare "+" as a space and split on a bare ";", so they go as %2B and %3B.
    /// PostgREST's own punctuation (`.`, `*`, `,`, `(`, `)`, `:`, `!`) stays readable.
    private static let queryValueAllowed = Set(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*,/:?@".utf8)

    /// Percent-encodes every UTF-8 byte outside `queryValueAllowed` (uppercase hex, as
    /// `addingPercentEncoding` does). Total: there is no unencoded fallback.
    static func queryEncoded(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if queryValueAllowed.contains(byte) {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// `authd` (the default) needs a signed-in account: with none it throws `Err.notSignedIn` and sends
    /// nothing. Only what anyone may ask (sign-up, log in, the minimum version) passes false.
    /// `bearer` sends that token instead of the stored session's (the password-reset session).
    /// A request sent with it is never refresh-and-retried by `send`, which only does that for the
    /// stored session's own token. `timeout` replaces URLSession's default 60 s wait. Without one, a
    /// read made as the signed-in account gives up in ten seconds (`ReadLimits`).
    func call(_ path: String, method: String = "GET", params: [String: String] = [:],
                      body: Any? = nil, prefer: String? = nil, authd: Bool = true,
                      bearer: String? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        var rq = URLRequest(url: makeURL(path, params: params))
        rq.httpMethod = method
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rq.setValue("application/json", forHTTPHeaderField: "Accept")
        // The stored session's own token is put on by `send`, which also has to know which one it was.
        let asSession = bearer == nil && authd
        if let wait = timeout ?? (asSession ? ReadLimits.limit(method: method, path: path) : nil) {
            rq.timeoutInterval = wait
        }
        if !asSession { rq.setValue("Bearer \(bearer ?? anon)", forHTTPHeaderField: "Authorization") }
        if let p = prefer { rq.setValue(p, forHTTPHeaderField: "Prefer") }
        if let b = body {
            // JSONSerialization raises (crashes) on NaN or infinity instead of throwing.
            guard JSONSerialization.isValidJSONObject(b) else {
                throw Err.api("Couldn't send this change: it contains a value the server can't store.")
            }
            rq.httpBody = try JSONSerialization.data(withJSONObject: b)
        }
        let (data, resp) = try await send(rq, label: "\(method) \(path)", asSession: asSession)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let msg = Self.errorMessage(path: path, status: h.statusCode, body: data)
            let code = Self.errorCode(path: path, body: data)
            if code == "PGRST205" || code == "42P01" { throw Err.missingTable(msg) }
            throw Err.http(status: h.statusCode, code: code, message: msg)
        }
        return data
    }

    /// The named code in an error reply: PostgREST and Postgres put it in `code`, Auth in
    /// `error_code`. The OAuth-style `error` field is read only for Auth paths: a gateway's
    /// `{"error":"Bad Gateway"}` on a database call must not look like a database error (account
    /// deletion treats a coded error as a rolled-back transaction and skips its "did it go
    /// through?" check).
    static func errorCode(path: String, body: Data) -> String? {
        let decoder = JSONDecoder()
        if let code = (try? decoder.decode(SBErrorCode.self, from: body))?.code { return code }
        if let code = (try? decoder.decode(SBAuthErrorCode.self, from: body))?.error_code { return code }
        guard path.hasPrefix("/auth/v1/") else { return nil }
        let oauth = (try? decoder.decode(SBOAuthError.self, from: body))?.error
        // Older Auth says "already used" only in the description of an `invalid_grant`. Read from
        // the raw reply, so it never depends on the sentence the app would show (finding 18).
        if oauth == "invalid_grant",
           let text = (try? decoder.decode(SBOAuthDescription.self, from: body))?.error_description,
           text.lowercased().contains("already used") {
            return "refresh_token_already_used"
        }
        return oauth
    }

    /// The sentence an error reply becomes. Auth replies (`/auth/v1/...`) get short plain
    /// sentences for the common cases; other replies keep the server's text.
    static func errorMessage(path: String, status: Int, body: Data) -> String {
        guard let parsed = try? JSONDecoder().decode(SBErrorBody.self, from: body) else {
            return path.hasPrefix("/auth/v1/") ? (status == 429 ? "Too many tries. Wait a minute and try again."
                                                                 : SBErrorBody.somethingWentWrong)
                                               : "HTTP \(status)"
        }
        return path.hasPrefix("/auth/v1/") ? parsed.authDisplay(status: status) : parsed.display
    }

    /// Emails are sent trimmed: QuickType adds a trailing space after a suggested address, and
    /// Auth rejects " you@example.com " as an invalid email.
    static func cleanEmail(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs a request and tells `ErrorReporter` about a failure on the way
    /// past: no answer at all, or an error status. The caller still gets the
    /// result or the thrown error and handles it as before. `label` is the
    /// method and path only, never a query string or an id.
    ///
    /// `asSession`: sent as the signed-in account, or not at all when nobody is (`Err.notSignedIn`): a
    /// private read used to go out with the anon key. The token goes on here, from the same read the
    /// 401 path below compares with: put on earlier, one renewed in
    /// between made the request look like someone else's, and it lost its retry.
    func send(_ rq: URLRequest, upload: Data? = nil, label: String,
                      asSession: Bool = false) async throws -> (Data, URLResponse) {
        var rq = rq
        // The account and token this request goes out with. Only a request sent with the user's own
        // token is ever renewed or sent again, so the refresh call itself (sent with the anon key)
        // can never loop. The token is noted here, not read back after the reply: by then another
        // request may have renewed the session.
        let sentUser = userId
        let stored = accessToken
        if asSession {
            guard let stored else { throw Err.notSignedIn }
            rq.setValue("Bearer \(stored)", forHTTPHeaderField: "Authorization")
        }
        guard var sentToken = stored,
              rq.value(forHTTPHeaderField: "Authorization") == "Bearer \(sentToken)" else {
            return try await sendOnce(rq, upload: upload, label: label)
        }
        // Renew a token that is about to run out before using it, so the request doesn't have to
        // fail first. If the renewal fails, the request goes out as it was and the 401 path below
        // still gets its one refresh and retry, unless the renewal was already tried and failed:
        // one refresh try per request, so a refused token isn't sent twice.
        var mayRefresh = true
        if Self.isExpiringSoon(sentToken) {
            mayRefresh = false
            _ = await refreshSessionShared(replacing: sentToken)
            // A request cancelled while it waited (log out gave up on it), or whose account signed
            // out or switched while it waited, isn't sent. Neither is one whose renewal the server
            // refused: that took the session off the phone, so the revoked access token never
            // goes out again.
            switch EarlyRenewal.step(isCancelled: Task.isCancelled, sentUser: sentUser,
                                     storedToken: accessToken, storedUser: userId) {
            case .stop:
                throw CancellationError()
            case .send(let bearer):
                rq.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
                sentToken = bearer
            }
        }
        // An access token lasts about an hour. When the server says it has expired, swap the
        // refresh token for a new session and try again with the new token. When another request
        // renewed it while this one was out, there is nothing to swap: it goes again with that
        // token (`ExpiredReply`). Twice at most, so a server that refuses every token ends it.
        var resends = 0
        while true {
            let reply = try await sendOnce(rq, upload: upload, label: label)
            guard Self.isExpiredSession(reply), resends < 2 else { return reply }
            var step = ExpiredReply.step(sentToken: sentToken, sentUser: sentUser,
                                         storedToken: accessToken, storedUser: userId, mayRefresh: mayRefresh)
            // Another account signed in while it was out: its own reply is all it gets.
            if step == .stop { return reply }
            if step == .refresh {
                mayRefresh = false
                guard await refreshSessionShared(replacing: sentToken) == .renewed else { return reply }
                step = ExpiredReply.step(sentToken: sentToken, sentUser: sentUser,
                                         storedToken: accessToken, storedUser: userId, mayRefresh: false)
            }
            switch step {
            case .giveUp, .refresh:
                return reply
            case .stop:
                // Its account was replaced by another while it waited: it would go out with the
                // other account's token (#298 review, finding 15).
                throw CancellationError()
            case .resend(let bearer):
                // A request cancelled while it waited for the refresh (log out gave up on it) isn't
                // sent again: a push-token upload retried after log out's delete would put the row
                // back (BB-38).
                try Task.checkCancellation()
                rq.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
                sentToken = bearer
                resends += 1
            }
        }
    }

    /// Several requests can hit an expired token at once (a screen loads nights, tags, photos and
    /// stops together). They all wait on one refresh instead of each spending the refresh token,
    /// which is single-use: a second swap with the same token would fail and sign the user out.
    let refreshLock = NSLock()
    var refreshTask: Task<RefreshOutcome, Never>?

    /// Loads of the block list, and blocks and unblocks on their way (see `freshBlockedIds`).
    let blockLock = NSLock()
    var blockLoads = FreshLoads()

    /// Follows, unfollows and cancels on their way, from every screen (see `followStates`).
    let followLock = NSLock()
    var followWrites = FollowWrites()

    let commentIdLock = NSLock()

    /// What `match_contacts` said about each number lately (see `matchContacts`).
    let contactMatchLock = NSLock()
    var contactMatchMemo = ContactMatchMemo<SBProfile>()

    /// The ranks the server is known to have for the signed-in account (see `syncRankPositions`).
    let rankRecordLock = NSLock()
    var rankRecord = RankRecord()
    /// Tests move it on.
    var rankRecordNow: () -> Date = { Date() }

    private let nightWritesLock = NSLock()
    private var nightWritesDone = 0
    /// How many requests that may have changed your nights have ended, whichever way: one with no
    /// answer may still have landed.
    var nightWrites: Int { nightWritesLock.withLock { nightWritesDone } }

    private var badgeWritesDone = 0

    /// A recount of your badges asked for now, to compare with the last one (`BadgeRecount`).
    func badgeRecount() -> BadgeRecount {
        BadgeRecount(account: userId, activity: nightWritesLock.withLock { badgeWritesDone })
    }

    /// A read of your nights made now, to compare with the last one (`OwnNightsRead`).
    func ownNightsRead(now: Date = Date(), calendar: Calendar = .current) -> OwnNightsRead {
        OwnNightsRead(account: userId, writes: nightWrites, now: now, calendar: calendar)
    }

    /// False while an error report is sent (`postErrorReport`), and for the session refresh it starts:
    /// a report that can't be sent must not make another report.
    @TaskLocal static var reportsFailures = true

    private func sendOnce(_ rq: URLRequest, upload: Data? = nil, label: String) async throws -> (Data, URLResponse) {
        // An error report or its refresh (neither uploads a file): nothing else is told how it went.
        guard Self.reportsFailures else { return try await URLSession.shared.data(for: rq) }
        defer {
            let method = rq.httpMethod ?? "GET", path = rq.url?.path ?? ""
            if OwnNightsRead.mayChange(method: method, path: path) {
                nightWritesLock.withLock {
                    nightWritesDone += 1
                    if BadgeRecount.mayEarn(method: method, path: path) { badgeWritesDone += 1 }
                }
            }
        }
        let result: (Data, URLResponse)
        do {
            if let body = upload {
                result = try await URLSession.shared.upload(for: rq, from: body)
            } else {
                result = try await URLSession.shared.data(for: rq)
            }
        } catch {
            ErrorReporter.shared.reportTransport(error, request: label)
            ConnectionWatch.shared.requestFailed(error)
            throw error
        }
        // Any answer means the server can be reached: nights kept on the phone can go now.
        ConnectionWatch.shared.requestAnswered()
        if let h = result.1 as? HTTPURLResponse, h.statusCode >= 400 {
            ErrorReporter.shared.reportHTTP(status: h.statusCode, body: result.0, request: label)
        }
        return result
    }

    func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(t, from: data)
        } catch {
            // The server sent a shape the app doesn't expect. Callers often
            // swallow this with `try?`, so report it here.
            if Self.reportsFailures { ErrorReporter.shared.report(error, source: "decode \(T.self)") }
            throw error
        }
    }

    let kInviteCode = "sb.invite"
    let recoveryLock = NSLock()
    var recoverySession: RecoverySession?
    /// A new password sent with no answer back, so the server may have it already. In memory only.
    var unansweredPassword: String?

    /// The last reset set its password, whether or not the sign-in after it worked. In memory only.
    var passwordSetByReset = false

    /// The reply of the latest refresh (cleared when one starts), with the refresh token it was
    /// sent with. In memory only. Guarded by `refreshLock`.
    var lastRefreshReply: (sent: String, auth: SBAuthResponse)?

    /// The refresh's background hold, kept after a refusal until `AuthModel` has signed out.
    /// Guarded by `refusedSessionLock`.
    var refusalHold: (() async -> Void)?

    /// Index into `feedSelects` that page 0 settled on. Later pages start there.
    var feedSelectIndex = 0

    // MARK: Night photo and share card URLs

    // Both buckets are private (security audit H1), so nothing on screen may load a
    // night photo or a share card by its public URL. Rows store the object path (older rows a
    // full public URL; `StorageObjectRef.path` reads both), and every display path turns that
    // into a signed link here first.

    let nightPhotoBucket = "night-photos"
    let nightCardBucket = "night-cards"

    let signedCacheLock = NSLock()
    /// "<uid>|<bucket>|<path>" -> signed link and when it stops working. Keyed by account and
    /// emptied on sign-out, so one account never gets a link signed for another.
    var signedCache: [String: (url: String, expires: Date)] = [:]
    /// The clock the signed-link cache reads. Only tests change it.
    var signedURLNow: () -> Date = { Date() }

    var signFailures = 0

    /// Whether the server has `stops.left_minutes` (20261229125000_stop_left_minutes.sql). Nil until it
    /// has answered. False: nights save and load without it, and nothing offers it. A fresh launch asks
    /// again. Internal so tests can put it back.
    var stopEndsLive: Bool? = nil

    // MARK: Changing a saved stop's place

    /// Whether the server has `set_stop_place` (supabase/migrations/20261227230000_change_stop_place.sql).
    /// Nil until it has answered. Internal so tests can put it back.
    var stopPlaceIsLive: Bool? = nil

    /// Set once a select naming `night_photos.stop_id` comes back 42703, so later loads in this run
    /// go straight to the select that works. A fresh launch tries again.
    var stopColumnMissing = false

    /// Set once `nights.cover_photo_id` comes back as a missing column, so this run stops asking
    /// and every night uses the default cover. A fresh launch tries again.
    /// Internal so tests can put it back.
    var coverColumnMissing = false

    /// Set once `nights.top_photo_ids` comes back as a missing column, as `coverColumnMissing` is.
    var topPhotosColumnMissing = false
}
