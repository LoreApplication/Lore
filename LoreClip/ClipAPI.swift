import Foundation
import LoreCore

/// The few server calls the App Clip makes, with URLSession only (no SDKs, to keep the clip small).
/// The same project and anon key as the app (SupabaseProject.swift).
///
/// - `clip-night` (Edge Function): the night a link opens, with a short-lived link to its photo.
/// - Sign in with Apple: Supabase's `id_token` grant (the Apple provider must be on, docs/app-clip.md).
/// - A new account: `redeem_invite` with the owner's invite code when the link has one, then the
///   profile row, as the app's sign-up does. Sign-up is open: the code credits that friend, it is
///   never a gate.
/// - `claim_pending_night_tag` and `ask_to_join_night`: the app's own claim and ask, for the clip with
///   one button (`LaunchFlags.inviteIsTheNight`).
/// - `clip_add_take`: the claim rule, then the take (supabase/migrations/20261220150001_app_clip.sql).
protocol ClipServer {
    func night(for link: ClipLink) async throws -> ClipNight?
    func signInWithApple(idToken: String, nonce: String) async throws -> ClipSession
    func username(of session: ClipSession) async throws -> String?
    func makeProfile(_ session: ClipSession, inviteCode: String?, displayName: String?, usernameBase: String) async throws -> String
    func addTake(_ session: ClipSession, night: String, gut: ClipGut, favoriteStop: String?, claimToken: String?,
                 shareToken: String?, ask: Bool) async throws -> ClipTakeResult
    /// The personal link's spot, claimed on its own: they're on the night before they say how it was.
    func claim(_ session: ClipSession, token: String) async throws -> ClipTakeResult
    /// One ask, from the owner's own share link.
    func ask(_ session: ClipSession, shareToken: String) async throws -> ClipTakeResult
    func signOut(_ session: ClipSession) async
}

struct ClipSession: Equatable {
    let accessToken: String
    let refreshToken: String
    let userId: String
}

enum ClipAPIError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(m): return m
        }
    }

    static let offline = ClipAPIError.message("Couldn't reach Lore. Check your connection and try again.")
    static let signIn = ClipAPIError.message("Couldn't sign in with Apple. Try again.")
    static let account = ClipAPIError.message("Couldn't finish your account. Try again.")
}

struct ClipAPI: ClipServer {
    var base = SupabaseProject.url
    var anonKey = SupabaseProject.anonKey
    var session: URLSession = .shared

    private func request(_ path: String, method: String = "POST", body: Any? = nil,
                         bearer: String? = nil, prefer: String? = nil) async throws -> (Data, Int) {
        guard let url = URL(string: base + path) else { throw ClipAPIError.offline }
        var rq = URLRequest(url: url, timeoutInterval: 20)
        rq.httpMethod = method
        rq.setValue(anonKey, forHTTPHeaderField: "apikey")
        rq.setValue("Bearer \(bearer ?? anonKey)", forHTTPHeaderField: "Authorization")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { rq.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body { rq.httpBody = try JSONSerialization.data(withJSONObject: body) }
        do {
            let (data, response) = try await session.data(for: rq)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw ClipAPIError.offline
        }
    }

    func night(for link: ClipLink) async throws -> ClipNight? {
        var body: [String: String] = [:]
        if let n = link.nightId { body["night"] = n }
        if let s = link.shareToken { body["s"] = s }
        if let t = link.claimToken { body["t"] = t }
        let (data, status) = try await request("/functions/v1/clip-night", body: body)
        guard (200..<300).contains(status) else { throw ClipAPIError.offline }
        return try ClipNight.decodeAnswer(data)
    }

    private struct AuthAnswer: Decodable {
        struct User: Decodable { let id: String }
        let access_token: String
        let refresh_token: String
        let user: User
    }

    func signInWithApple(idToken: String, nonce: String) async throws -> ClipSession {
        let (data, status) = try await request("/auth/v1/token?grant_type=id_token",
                                               body: ["provider": "apple", "id_token": idToken, "nonce": nonce])
        guard (200..<300).contains(status), let a = try? JSONDecoder().decode(AuthAnswer.self, from: data) else {
            throw ClipAPIError.signIn
        }
        return ClipSession(accessToken: a.access_token, refreshToken: a.refresh_token, userId: a.user.id)
    }

    func username(of session: ClipSession) async throws -> String? {
        struct Row: Decodable { let username: String }
        guard let id = UUID(uuidString: session.userId)?.uuidString.lowercased() else { throw ClipAPIError.account }
        let (data, status) = try await request("/rest/v1/users?id=eq.\(id)&select=username", method: "GET",
                                               bearer: session.accessToken)
        guard (200..<300).contains(status) else { throw ClipAPIError.account }
        return (try? JSONDecoder().decode([Row].self, from: data))?.first?.username
    }

    func makeProfile(_ session: ClipSession, inviteCode: String?, displayName: String?,
                     usernameBase: String) async throws -> String {
        // The server records the invite and follows the inviter (or asks to, on a private account), before the profile insert. A code it
        // can't use (an old link) answers false: the account goes on without the credit. A request
        // that failed stops here, so trying again can still redeem it.
        if let inviteCode {
            let (_, rs) = try await request("/rest/v1/rpc/redeem_invite", body: ["code": inviteCode],
                                            bearer: session.accessToken)
            guard (200..<300).contains(rs) else { throw ClipAPIError.account }
        }
        let seed = UInt64(truncatingIfNeeded: session.userId.hashValue)
        for name in ClipUsername.candidates(base: usernameBase, seed: seed) {
            let (free, fs) = try await request("/rest/v1/rpc/username_is_available", body: ["name": name])
            guard (200..<300).contains(fs), (try? JSONDecoder().decode(Bool.self, from: free)) == true else { continue }
            // Only the columns the server lets an insert name (20261208050000_rls_policies.sql): one
            // more, `display_name`, and it refuses the whole row.
            let (_, ps) = try await request("/rest/v1/users", body: ClipRules.newProfile(userId: session.userId, username: name),
                                            bearer: session.accessToken, prefer: "return=minimal")
            if (200..<300).contains(ps) {
                await setDisplayName(displayName, session: session)
                return name
            }
            if ps == 409, let existing = try await username(of: session) {
                // The row is there from a try whose reply was lost.
                return existing
            }
            if ps != 409 { throw ClipAPIError.account }
        }
        throw ClipAPIError.account
    }

    /// Apple gives the name once. Best effort: the account works without it, and Edit profile sets it.
    private func setDisplayName(_ name: String?, session: ClipSession) async {
        guard let name = ClipRules.displayName(name),
              let id = UUID(uuidString: session.userId)?.uuidString.lowercased() else { return }
        _ = try? await request("/rest/v1/users?id=eq.\(id)", method: "PATCH", body: ["display_name": name],
                               bearer: session.accessToken, prefer: "return=minimal")
    }

    func addTake(_ session: ClipSession, night: String, gut: ClipGut, favoriteStop: String?, claimToken: String?,
                 shareToken: String?, ask: Bool) async throws -> ClipTakeResult {
        var body: [String: Any] = ["p_night": night, "p_gut": gut.rawValue, "p_ask": ask]
        // The function takes every argument; a missing one goes as JSON null.
        body["p_favorite_stop"] = favoriteStop.map { $0 as Any } ?? NSNull()
        body["p_claim"] = claimToken.map { $0 as Any } ?? NSNull()
        body["p_share"] = shareToken.map { $0 as Any } ?? NSNull()
        let (data, status) = try await request("/rest/v1/rpc/clip_add_take", body: body, bearer: session.accessToken)
        guard (200..<300).contains(status) else { throw ClipAPIError.offline }
        return ClipTakeResult.parse(data)
    }

    func claim(_ session: ClipSession, token: String) async throws -> ClipTakeResult {
        try await status(of: "/rest/v1/rpc/claim_pending_night_tag", body: ["token": token], session: session)
    }

    func ask(_ session: ClipSession, shareToken: String) async throws -> ClipTakeResult {
        try await status(of: "/rest/v1/rpc/ask_to_join_night", body: ["p_token": shareToken], session: session)
    }

    private func status(of path: String, body: [String: String], session: ClipSession) async throws -> ClipTakeResult {
        let (data, status) = try await request(path, body: body, bearer: session.accessToken)
        guard (200..<300).contains(status) else { throw ClipAPIError.offline }
        return ClipInvite.status(data)
    }

    func signOut(_ session: ClipSession) async {
        _ = try? await request("/auth/v1/logout", body: [String: String](), bearer: session.accessToken)
    }
}
