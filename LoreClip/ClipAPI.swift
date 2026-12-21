import Foundation
import LoreCore

/// The few server calls the App Clip makes, with URLSession only (no SDKs, to keep the clip small).
/// The same project and anon key as the app (SupabaseProject.swift).
///
/// - `clip-night` (Edge Function): the night a link opens, with a short-lived link to its photo.
/// - Sign in with Apple: Supabase's `id_token` grant (the Apple provider must be on, docs/app-clip.md).
/// - A new account: `redeem_invite` with the owner's invite code from the link, then the profile row,
///   as the app's sign-up does.
/// - `clip_add_take`: the claim rule, then the take (supabase/migrations/20261220150000_app_clip.sql).
protocol ClipServer {
    func night(for link: ClipLink) async throws -> ClipNight?
    func signInWithApple(idToken: String, nonce: String) async throws -> ClipSession
    func username(of session: ClipSession) async throws -> String?
    func makeProfile(_ session: ClipSession, inviteCode: String, displayName: String?, usernameBase: String) async throws -> String
    func addTake(_ session: ClipSession, night: String, gut: ClipGut, favoriteStop: String?, claimToken: String?,
                 shareToken: String?, ask: Bool) async throws -> ClipTakeResult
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
    static let noInvite = ClipAPIError.message("This link can't make a new account. Ask your friend for a fresh one.")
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

    func makeProfile(_ session: ClipSession, inviteCode: String, displayName: String?,
                     usernameBase: String) async throws -> String {
        // The server records the invite and follows the inviter; the profile insert needs it first.
        let (redeemed, rs) = try await request("/rest/v1/rpc/redeem_invite", body: ["code": inviteCode],
                                               bearer: session.accessToken)
        guard (200..<300).contains(rs), (try? JSONDecoder().decode(Bool.self, from: redeemed)) == true else {
            throw ClipAPIError.noInvite
        }
        let seed = UInt64(truncatingIfNeeded: session.userId.hashValue)
        for name in ClipUsername.candidates(base: usernameBase, seed: seed) {
            let (free, fs) = try await request("/rest/v1/rpc/username_is_available", body: ["name": name])
            guard (200..<300).contains(fs), (try? JSONDecoder().decode(Bool.self, from: free)) == true else { continue }
            var profile: [String: Any] = ["id": session.userId, "username": name,
                                          "invite_code": "CLIP" + String(UUID().uuidString.prefix(8))]
            if let d = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                profile["display_name"] = String(d.prefix(60))
            }
            let (_, ps) = try await request("/rest/v1/users", body: profile, bearer: session.accessToken,
                                            prefer: "return=minimal")
            if (200..<300).contains(ps) { return name }
            if ps != 409 { throw ClipAPIError.account }
        }
        throw ClipAPIError.account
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

    func signOut(_ session: ClipSession) async {
        _ = try? await request("/auth/v1/logout", body: [String: String](), bearer: session.accessToken)
    }
}
