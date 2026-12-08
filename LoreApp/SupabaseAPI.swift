import Foundation

// MARK: - Response models

struct SBAuthResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let user: SBUser
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case user
    }
}
struct SBUser: Codable { let id: String }

struct SBProfile: Codable, Identifiable {
    let id: String
    let username: String
    let phone: String?
    let displayName: String?
    let bio: String?
    let avatarUrl: String?
    let tasteTags: [String]?
    let inviteCode: String?
    enum CodingKeys: String, CodingKey {
        case id, username, phone, bio
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case tasteTags = "taste_tags"
        case inviteCode = "invite_code"
    }
}

struct SBProfileSlim: Codable { let username: String }

struct SBStopRow: Codable {
    let id: String?
    let name: String
    let category: String
    let subtype: String?
    let area: String?
    let highlight: Bool
    let sortOrder: Int?
    let timeMinutes: Int?
    enum CodingKeys: String, CodingKey {
        case id, name, category, subtype, area, highlight
        case sortOrder = "sort_order"
        case timeMinutes = "time_minutes"
    }
}

struct SBPhotoRow: Codable { let url: String }

struct SBNight: Codable, Identifiable {
    let id: String
    let userId: String
    let title: String
    let person: String
    let date: String
    let score: Double?
    let createdAt: String
    let stops: [SBStopRow]?
    let users: SBProfileSlim?
    let nightPhotos: [SBPhotoRow]?
    enum CodingKeys: String, CodingKey {
        case id, title, person, date, score, stops, users
        case userId = "user_id"
        case createdAt = "created_at"
        case nightPhotos = "night_photos"
    }
}

struct SBFollowRow: Codable {
    let followingId: String
    enum CodingKeys: String, CodingKey { case followingId = "following_id" }
}

private struct SBErrorBody: Codable {
    let message: String?
    let error: String?
    let error_description: String?
    var display: String { error_description ?? message ?? error ?? "Something went wrong." }
}

// MARK: - Helpers

func timeAgo(_ iso: String) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let f2 = ISO8601DateFormatter()
    guard let date = f.date(from: iso) ?? f2.date(from: iso) else { return "" }
    let s = Date().timeIntervalSince(date)
    if s < 3600 { return "\(max(1, Int(s / 60)))m" }
    if s < 86400 { return "\(Int(s / 3600))h" }
    if s < 172800 { return "Yesterday" }
    return "\(Int(s / 86400))d"
}

// MARK: - API Client

final class SupabaseAPI {
    static let shared = SupabaseAPI()
    private init() {}

    private let base = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    private let anon = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1dm1rbnR6cmlpd25ycWJqZHRnIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODI2NjY4NDksImV4cCI6MjA5ODI0Mjg0OX0.cQlz33AjVf8l7aCg7lvb01L2c6QjxFGbi_SJQxzkCyA"

    private let kAccess = "sb.access", kRefresh = "sb.refresh"
    private let kUID = "sb.uid", kUsername = "sb.username"

    var accessToken: String? { UserDefaults.standard.string(forKey: kAccess) }
    var userId: String? { UserDefaults.standard.string(forKey: kUID) }
    var storedUsername: String? { UserDefaults.standard.string(forKey: kUsername) }
    var isLoggedIn: Bool { accessToken != nil && userId != nil }

    private func save(_ auth: SBAuthResponse, username: String) {
        let ud = UserDefaults.standard
        ud.set(auth.accessToken, forKey: kAccess)
        ud.set(auth.refreshToken, forKey: kRefresh)
        ud.set(auth.user.id, forKey: kUID)
        ud.set(username, forKey: kUsername)
    }

    func clearSession() {
        [kAccess, kRefresh, kUID, kUsername, kInviteCode].forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    // MARK: Errors

    enum Err: LocalizedError {
        case api(String)
        var errorDescription: String? { if case .api(let m) = self { return m }; return nil }
    }

    // MARK: HTTP

    private func makeURL(_ path: String, params: [String: String] = [:]) -> URL {
        var c = URLComponents(string: base + path)!
        var items = c.queryItems ?? []
        items += params.map { URLQueryItem(name: $0.key, value: $0.value) }
        if !items.isEmpty { c.queryItems = items }
        return c.url!
    }

    private func call(_ path: String, method: String = "GET", params: [String: String] = [:],
                      body: Any? = nil, prefer: String? = nil, authd: Bool = true) async throws -> Data {
        var rq = URLRequest(url: makeURL(path, params: params))
        rq.httpMethod = method
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rq.setValue("application/json", forHTTPHeaderField: "Accept")
        rq.setValue("Bearer \((authd ? accessToken : nil) ?? anon)", forHTTPHeaderField: "Authorization")
        if let p = prefer { rq.setValue(p, forHTTPHeaderField: "Prefer") }
        if let b = body { rq.httpBody = try JSONSerialization.data(withJSONObject: b) }
        let (data, resp) = try await URLSession.shared.data(for: rq)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let msg = (try? JSONDecoder().decode(SBErrorBody.self, from: data))?.display ?? "HTTP \(h.statusCode)"
            throw Err.api(msg)
        }
        return data
    }

    private func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        try JSONDecoder().decode(t, from: data)
    }

    // MARK: Auth

    /// Checks a code is real before we let signup proceed.
    func validateInviteCode(_ code: String) async throws -> Bool {
        let c = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard !c.isEmpty else { return false }
        let data = try await call("/rest/v1/rpc/code_is_valid", method: "POST",
                                  body: ["code": c], authd: false)
        if let valid = try? JSONDecoder().decode(Bool.self, from: data) { return valid }
        return false
    }

    private func generateInviteCode(_ username: String) -> String {
        let clean = username.uppercased().filter { $0.isLetter || $0.isNumber }
        let prefix = String(clean.prefix(5))
        let suffix = String(format: "%04d", Int.random(in: 0...9999))
        return "\(prefix.isEmpty ? "LORE" : prefix)\(suffix)"
    }

    func signUp(email: String, password: String, username: String, phone: String?,
                inviteCode: String) async throws {
        let codeUsed = inviteCode.trimmingCharacters(in: .whitespaces).uppercased()

        // Dev bypass: a fixed code testers can use in Debug builds only.
        // Compiled out of Release so the invite gate stays intact for shipped builds.
        #if DEBUG
        let isDevCode = codeUsed == "LOREDEV"
        #else
        let isDevCode = false
        #endif

        var inviterId: String? = nil
        if !isDevCode {
            guard try await validateInviteCode(codeUsed) else {
                throw Err.api("That invite code isn't valid. Ask a friend for theirs.")
            }
            let inviterData = try await call("/rest/v1/rpc/inviter_for_code", method: "POST",
                                             body: ["code": codeUsed], authd: false)
            inviterId = try? JSONDecoder().decode(String.self, from: inviterData)
        }

        let check = try await call("/rest/v1/users",
                                   params: ["username": "eq.\(username)", "select": "id"], authd: false)
        struct IdOnly: Codable { let id: String }
        if let rows = try? decode([IdOnly].self, check), !rows.isEmpty {
            throw Err.api("Username '\(username)' is already taken.")
        }

        let data = try await call("/auth/v1/signup", method: "POST",
                                  body: ["email": email, "password": password], authd: false)
        let auth = try decode(SBAuthResponse.self, data)
        save(auth, username: username)

        let myCode = generateInviteCode(username)
        var profile: [String: Any] = ["id": auth.user.id, "username": username, "invite_code": myCode]
        if let ph = phone, !ph.trimmingCharacters(in: .whitespaces).isEmpty { profile["phone"] = ph }
        _ = try await call("/rest/v1/users", method: "POST", body: profile, prefer: "return=minimal")

        // Record the invite relationship.
        var inviteRow: [String: Any] = ["invitee_id": auth.user.id, "code_used": codeUsed]
        if let inv = inviterId { inviteRow["inviter_id"] = inv }
        _ = try? await call("/rest/v1/invites", method: "POST", body: inviteRow, prefer: "return=minimal")

        // Auto-follow the inviter both ways for an instant connection.
        if let inv = inviterId {
            _ = try? await call("/rest/v1/follows", method: "POST",
                                body: ["follower_id": auth.user.id, "following_id": inv],
                                prefer: "return=minimal")
        }
        UserDefaults.standard.set(myCode, forKey: kInviteCode)
    }

    private let kInviteCode = "sb.invite"
    var myInviteCode: String? { UserDefaults.standard.string(forKey: kInviteCode) }

    func fetchMyInviteCode() async -> String? {
        if let c = myInviteCode { return c }
        guard let uid = userId else { return nil }
        let data = try? await call("/rest/v1/users",
                                   params: ["id": "eq.\(uid)", "select": "invite_code"])
        struct CodeOnly: Codable { let invite_code: String? }
        if let d = data, let code = (try? decode([CodeOnly].self, d))?.first?.invite_code {
            UserDefaults.standard.set(code, forKey: kInviteCode)
            return code
        }
        return nil
    }

    func signIn(email: String, password: String) async throws {
        let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                  body: ["email": email, "password": password], authd: false)
        let auth = try decode(SBAuthResponse.self, data)
        let pd = try await call("/rest/v1/users", params: ["id": "eq.\(auth.user.id)", "select": "username"])
        struct UsernameOnly: Codable { let username: String }
        let username = (try? decode([UsernameOnly].self, pd))?.first?.username ?? email
        save(auth, username: username)
    }

    // MARK: Nights + Stops

    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   stops: [(name: String, category: Category, subtype: String?, area: String?, highlight: Bool, timeMinutes: Int?)]) async throws {
        guard let uid = userId else { return }
        var nb: [String: Any] = ["id": id, "user_id": uid, "title": title, "person": person, "date": date]
        if let s = score { nb["score"] = s }
        _ = try await call("/rest/v1/nights", method: "POST", body: nb, prefer: "return=minimal")
        guard !stops.isEmpty else { return }
        let sb: [[String: Any]] = stops.enumerated().map { i, s in
            var d: [String: Any] = ["night_id": id, "name": s.name,
                                    "category": s.category.rawValue,
                                    "highlight": s.highlight, "sort_order": i]
            if let sub = s.subtype { d["subtype"] = sub }
            if let a = s.area { d["area"] = a }
            if let t = s.timeMinutes { d["time_minutes"] = t }
            return d
        }
        _ = try await call("/rest/v1/stops", method: "POST", body: sb, prefer: "return=minimal")
    }

    // MARK: Feed

    func fetchFeed() async throws -> [SBNight] {
        guard let uid = userId else { return [] }
        let fd = try await call("/rest/v1/follows",
                                params: ["follower_id": "eq.\(uid)", "select": "following_id"])
        let follows = try decode([SBFollowRow].self, fd)
        let ids = ([uid] + follows.map { $0.followingId }).joined(separator: ",")
        let data = try await call("/rest/v1/nights", params: [
            "user_id": "in.(\(ids))",
            "select": "*,stops(*),users(username),night_photos(url)",
            "order": "created_at.desc",
            "limit": "50"
        ])
        return try decode([SBNight].self, data)
    }

    // MARK: Follows

    func follow(_ targetId: String) async throws {
        guard let uid = userId else { return }
        _ = try await call("/rest/v1/follows", method: "POST",
                           body: ["follower_id": uid, "following_id": targetId], prefer: "return=minimal")
    }

    func unfollow(_ targetId: String) async throws {
        guard let uid = userId else { return }
        _ = try await call("/rest/v1/follows", method: "DELETE",
                           params: ["follower_id": "eq.\(uid)", "following_id": "eq.\(targetId)"])
    }

    func followingAmong(_ ids: [String]) async throws -> Set<String> {
        guard let uid = userId, !ids.isEmpty else { return [] }
        let data = try await call("/rest/v1/follows", params: [
            "follower_id": "eq.\(uid)",
            "following_id": "in.(\(ids.joined(separator: ",")))",
            "select": "following_id"
        ])
        let rows = try decode([SBFollowRow].self, data)
        return Set(rows.map { $0.followingId })
    }

    func updateNight(id: String, title: String, person: String, date: String) async throws {
        _ = try await call("/rest/v1/nights", method: "PATCH",
                           params: ["id": "eq.\(id)"],
                           body: ["title": title, "person": person, "date": date],
                           prefer: "return=minimal")
    }

    // MARK: Profile

    func fetchMyProfile() async throws -> SBProfile? {
        guard let uid = userId else { return nil }
        let data = try await call("/rest/v1/users", params: [
            "id": "eq.\(uid)",
            "select": "id,username,phone,display_name,bio,avatar_url,taste_tags"
        ])
        return try decode([SBProfile].self, data).first
    }

    func updateProfile(displayName: String?, bio: String?, tasteTags: [String],
                       avatarUrl: String?) async throws {
        guard let uid = userId else { return }
        var body: [String: Any] = ["taste_tags": tasteTags]
        body["display_name"] = displayName ?? NSNull()
        body["bio"] = bio ?? NSNull()
        if let a = avatarUrl { body["avatar_url"] = a }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)"], body: body, prefer: "return=minimal")
    }

    /// Uploads JPEG data to the public `avatars` bucket, returns the public URL.
    func uploadAvatar(_ jpeg: Data) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let path = "\(uid)/avatar_\(Int(Date().timeIntervalSince1970)).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/avatars/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("Bearer \(accessToken ?? anon)", forHTTPHeaderField: "Authorization")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.setValue("true", forHTTPHeaderField: "x-upsert")
        rq.httpBody = jpeg
        let (data, resp) = try await URLSession.shared.upload(for: rq, from: jpeg)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let msg = String(data: data, encoding: .utf8) ?? "Upload failed (\(h.statusCode))"
            throw Err.api(msg)
        }
        return "\(base)/storage/v1/object/public/avatars/\(path)"
    }

    /// Uploads a night photo to the public `night-photos` bucket, returns its public URL.
    func uploadNightPhoto(_ jpeg: Data, nightId: String) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let path = "\(uid)/\(nightId)/\(Int(Date().timeIntervalSince1970))_\(Int.random(in: 1000...9999)).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/night-photos/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("Bearer \(accessToken ?? anon)", forHTTPHeaderField: "Authorization")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.httpBody = jpeg
        let (data, resp) = try await URLSession.shared.upload(for: rq, from: jpeg)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let msg = String(data: data, encoding: .utf8) ?? "Upload failed (\(h.statusCode))"
            throw Err.api(msg)
        }
        let url = "\(base)/storage/v1/object/public/night-photos/\(path)"
        _ = try await call("/rest/v1/night_photos", method: "POST",
                           body: ["night_id": nightId, "user_id": uid, "url": url],
                           prefer: "return=minimal")
        return url
    }

    /// Fetch photo URLs for a night.
    func fetchNightPhotos(nightId: String) async throws -> [String] {
        let data = try await call("/rest/v1/night_photos",
                                  params: ["night_id": "eq.\(nightId)", "select": "url",
                                           "order": "created_at.asc"])
        struct UrlRow: Codable { let url: String }
        return (try decode([UrlRow].self, data)).map { $0.url }
    }

    /// Uploads several photos for a night, ignoring individual failures.
    func uploadNightPhotos(_ images: [Data], nightId: String) async {
        for data in images {
            _ = try? await uploadNightPhoto(data, nightId: nightId)
        }
    }

    /// Renders-share-card: uploads the finished card image to the `night-cards`
    /// bucket and stores its URL on the night so it persists in Nights.
    @discardableResult
    func saveNightCard(_ jpeg: Data, nightId: String) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let path = "\(uid)/\(nightId)/card_\(Int(Date().timeIntervalSince1970)).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/night-cards/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("Bearer \(accessToken ?? anon)", forHTTPHeaderField: "Authorization")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.setValue("true", forHTTPHeaderField: "x-upsert")
        rq.httpBody = jpeg
        let (data, resp) = try await URLSession.shared.upload(for: rq, from: jpeg)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            let msg = String(data: data, encoding: .utf8) ?? "Upload failed (\(h.statusCode))"
            throw Err.api(msg)
        }
        let url = "\(base)/storage/v1/object/public/night-cards/\(path)"
        _ = try await call("/rest/v1/nights", method: "PATCH",
                           params: ["id": "eq.\(nightId)"],
                           body: ["card_url": url], prefer: "return=minimal")
        return url
    }

    /// Given normalized phone numbers from the device's contacts, returns
    /// registered users whose phone matches — the basis for suggested friends.
    func matchContacts(phones: [String]) async throws -> [SBProfile] {
        guard let uid = userId, !phones.isEmpty else { return [] }
        // Supabase `in` filter; cap to avoid an over-long URL.
        let capped = Array(phones.prefix(300))
        let list = capped.map { "\"\($0)\"" }.joined(separator: ",")
        let data = try await call("/rest/v1/users", params: [
            "phone": "in.(\(list))",
            "id": "neq.\(uid)",
            "select": "id,username,phone,display_name,bio,avatar_url,taste_tags"
        ])
        return try decode([SBProfile].self, data)
    }

    func searchUsers(_ query: String) async throws -> [SBProfile] {
        guard let uid = userId, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let data = try await call("/rest/v1/users", params: [
            "username": "ilike.*\(query)*",
            "id": "neq.\(uid)",
            "select": "id,username,phone",
            "limit": "20"
        ])
        return try decode([SBProfile].self, data)
    }
}

// MARK: - Likes + Comments
//
// Backed by `night_likes`, `night_comments` and the `night_social_summary` RPC from
// supabase/migrations/20261208080000_night_likes_comments.sql. Until that file is
// applied these calls throw, and callers leave the counts where they were.

/// Like and comment totals for one night, as `night_social_summary` returns them.
struct SBNightSocial: Decodable {
    let nightId: String
    let likeCount: Int
    let commentCount: Int
    let likedByMe: Bool
    enum CodingKeys: String, CodingKey {
        case nightId = "night_id"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case likedByMe = "liked_by_me"
    }
}

struct SBNightComment: Decodable, Identifiable {
    let id: String
    let nightId: String
    let userId: String
    let body: String
    let createdAt: String
    /// Not a column. Filled in after the fetch; nil when the author's profile can't be read.
    var username: String? = nil
    enum CodingKeys: String, CodingKey {
        case id, body
        case nightId = "night_id"
        case userId = "user_id"
        case createdAt = "created_at"
    }
}

extension SupabaseAPI {
    /// The database allows 500 characters in a comment and counts them the way
    /// `unicodeScalars` does, so that is what gets counted here too.
    static let commentMaxLength = 500
    /// `fetchComments` returns at most this many, the newest ones.
    static let commentPageSize = 100
    private static let commentColumns = "id,night_id,user_id,body,created_at"

    /// Night ids on the server are UUIDs. Sample posts ("f1") and ids that only ever
    /// lived on the device ("id1001") are not, and are never sent to these endpoints.
    static func isServerNightId(_ id: String) -> Bool { UUID(uuidString: id) != nil }

    /// Trimmed, and cut to what the database accepts.
    static func clampedComment(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count > commentMaxLength else { return trimmed }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(commentMaxLength)))
    }

    /// Like count, comment count and whether you liked it, for each night you can see.
    func fetchNightSocial(nightIds: [String]) async throws -> [SBNightSocial] {
        let ids = nightIds.filter { SupabaseAPI.isServerNightId($0) }
        guard isLoggedIn, !ids.isEmpty else { return [] }
        let data = try await call("/rest/v1/rpc/night_social_summary", method: "POST",
                                  body: ["p_night_ids": ids])
        return try decode([SBNightSocial].self, data)
    }

    /// Liking a night you already like is a no-op, not an error.
    func likeNight(_ nightId: String) async throws {
        guard let uid = userId, SupabaseAPI.isServerNightId(nightId) else {
            throw Err.api("Couldn't save your like.")
        }
        _ = try await call("/rest/v1/night_likes", method: "POST",
                           params: ["on_conflict": "night_id,user_id"],
                           body: ["night_id": nightId, "user_id": uid],
                           prefer: "resolution=ignore-duplicates,return=minimal")
    }

    func unlikeNight(_ nightId: String) async throws {
        guard let uid = userId, SupabaseAPI.isServerNightId(nightId) else {
            throw Err.api("Couldn't save your like.")
        }
        _ = try await call("/rest/v1/night_likes", method: "DELETE",
                           params: ["night_id": "eq.\(nightId)", "user_id": "eq.\(uid)"])
    }

    /// A night's comments, oldest first, each with its author's username.
    func fetchComments(nightId: String) async throws -> [SBNightComment] {
        guard isLoggedIn, SupabaseAPI.isServerNightId(nightId) else { return [] }
        // Newest page from the server, then flipped so the thread reads top to bottom.
        let data = try await call("/rest/v1/night_comments", params: [
            "night_id": "eq.\(nightId)",
            "select": SupabaseAPI.commentColumns,
            "order": "created_at.desc,id.desc",
            "limit": "\(SupabaseAPI.commentPageSize)"
        ])
        let newestFirst = try decode([SBNightComment].self, data)
        var comments = Array(newestFirst.reversed())
        let names = await usernames(for: comments.map { $0.userId })
        for i in comments.indices {
            comments[i].username = names[comments[i].userId.lowercased()]
        }
        return comments
    }

    /// Posts a comment as the signed-in user and returns the saved row.
    func addComment(nightId: String, body: String) async throws -> SBNightComment {
        let text = SupabaseAPI.clampedComment(body)
        guard let uid = userId, SupabaseAPI.isServerNightId(nightId), !text.isEmpty else {
            throw Err.api("Couldn't send your comment.")
        }
        let data = try await call("/rest/v1/night_comments", method: "POST",
                                  params: ["select": SupabaseAPI.commentColumns],
                                  body: ["night_id": nightId, "user_id": uid, "body": text],
                                  prefer: "return=representation")
        guard var comment = try decode([SBNightComment].self, data).first else {
            throw Err.api("Couldn't send your comment.")
        }
        comment.username = storedUsername
        return comment
    }

    /// Deletes your own comment, or any comment on a night you own.
    func deleteComment(id: String) async throws {
        let data = try await call("/rest/v1/night_comments", method: "DELETE",
                                  params: ["id": "eq.\(id)", "select": "id"],
                                  prefer: "return=representation")
        struct IdOnly: Decodable { let id: String }
        // Row level security turns a delete you aren't allowed to make into
        // "no rows deleted" rather than an error, so check something came back.
        let deleted = try decode([IdOnly].self, data)
        if deleted.isEmpty { throw Err.api("Couldn't delete that comment.") }
    }

    /// Usernames keyed by lowercased user id. Comments carry no embed of their author
    /// (see the migration for why), so names are a second lookup.
    private func usernames(for userIds: [String]) async -> [String: String] {
        var names: [String: String] = [:]
        var missing = Set(userIds.map { $0.lowercased() })
        if let me = userId?.lowercased(), let mine = storedUsername, missing.remove(me) != nil {
            names[me] = mine
        }
        struct NameRow: Decodable { let id: String; let username: String? }
        // `users` answers for everyone today. Once ben/rls-policies is applied it only
        // returns your own row and other people come from the `public_profiles` view,
        // so ask each in turn for whoever is still missing.
        for table in ["users", "public_profiles"] where !missing.isEmpty {
            guard let data = try? await call("/rest/v1/\(table)", params: [
                      "id": "in.(\(missing.joined(separator: ",")))",
                      "select": "id,username"
                  ]),
                  let rows = try? decode([NameRow].self, data) else { continue }
            for row in rows {
                guard let name = row.username else { continue }
                names[row.id.lowercased()] = name
                missing.remove(row.id.lowercased())
            }
        }
        return names
    }
}
