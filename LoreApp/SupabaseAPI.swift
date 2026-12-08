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

/// A Lore account the signed-in user follows: who the tag picker offers, and
/// who a night's tag row shows.
struct SBFriend: Codable, Identifiable, Hashable {
    let id: String
    let username: String
    let displayName: String?
    let avatarUrl: String?
    enum CodingKeys: String, CodingKey {
        case id, username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
    }
}

/// A `night_tags` row with the tagged account embedded.
struct SBNightTagRow: Decodable {
    let nightId: String
    let stopId: String?
    let tagged: SBFriend?
    enum CodingKeys: String, CodingKey {
        case tagged
        case nightId = "night_id"
        case stopId = "stop_id"
    }
}

/// A friend tag waiting for its night to reach the server. `stopIndex` is the
/// stop's position in the night (its `sort_order`), nil for the whole night.
struct PendingNightTag {
    let taggedUserId: String
    let stopIndex: Int?
}

/// Tags the add flow stages for a night just before `AppModel.commit`.
/// `syncNight` takes them once it has inserted that night.
final class NightTagQueue {
    static let shared = NightTagQueue()
    private init() {}

    private let lock = NSLock()
    private var pending: [String: [PendingNightTag]] = [:]

    func stage(_ tags: [PendingNightTag], nightId: String) {
        lock.lock(); defer { lock.unlock() }
        pending[nightId] = tags.isEmpty ? nil : tags
    }

    func take(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return pending.removeValue(forKey: nightId) ?? []
    }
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
        /// PostgREST couldn't find the table (PGRST205), e.g. a migration that
        /// hasn't been applied yet.
        case missingTable(String)
        var errorDescription: String? {
            switch self {
            case .api(let m), .missingTable(let m): return m
            }
        }
    }

    /// True for ids a Postgres uuid column accepts. IDGen's "id1001" is not one.
    static func isUUID(_ id: String) -> Bool { UUID(uuidString: id) != nil }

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
            // Read leniently: GoTrue puts a number under "code", PostgREST a string.
            let code = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["code"] as? String
            if code == "PGRST205" || code == "42P01" { throw Err.missingTable(msg) }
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
        // Friends the add flow staged for this night. Taken first so they never
        // outlive this call, whichever insert below fails.
        let tags = NightTagQueue.shared.take(nightId: id)
        guard let uid = userId else { return }
        var nb: [String: Any] = ["id": id, "user_id": uid, "title": title, "person": person, "date": date]
        if let s = score { nb["score"] = s }
        _ = try await call("/rest/v1/nights", method: "POST", body: nb, prefer: "return=minimal")
        // The night row exists now, so whole-night tags can follow it.
        await insertNightTags(tags.filter { $0.stopIndex == nil }, nightId: id, taggedBy: uid)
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
        // Stop tags need the stops' server ids, which only exist from here on.
        await insertNightTags(tags.filter { $0.stopIndex != nil }, nightId: id, taggedBy: uid)
    }

    /// Inserts friend tags for a night that is already on the server, tagged by
    /// the signed-in user. Best effort: a failure here (PGRST205 until the
    /// migration is applied) never fails the night itself.
    private func insertNightTags(_ tags: [PendingNightTag], nightId: String, taggedBy uid: String) async {
        guard !tags.isEmpty else { return }
        // `night_tags.night_id` is a uuid. IDGen's "id1001" nights can't be
        // referenced, so their tags stay on the local night only.
        guard SupabaseAPI.isUUID(nightId) else { return }
        var stopIds: [Int: String] = [:]
        if tags.contains(where: { $0.stopIndex != nil }) {
            guard let ids = try? await stopIdsBySortOrder(nightId: nightId) else { return }
            stopIds = ids
        }
        var seen = Set<String>()
        var rows: [[String: Any]] = []
        for t in tags {
            var stopId: String? = nil
            if let i = t.stopIndex {
                guard let sid = stopIds[i] else { continue }   // that stop never reached the server
                stopId = sid
            }
            guard seen.insert("\(t.taggedUserId)|\(stopId ?? "")").inserted else { continue }
            // Same keys on every row (stop_id null for the whole night): PostgREST
            // wants uniform objects in a bulk insert.
            var row: [String: Any] = ["night_id": nightId, "tagged_user_id": t.taggedUserId, "tagged_by": uid]
            if let sid = stopId { row["stop_id"] = sid } else { row["stop_id"] = NSNull() }
            rows.append(row)
        }
        guard !rows.isEmpty else { return }
        _ = try? await call("/rest/v1/night_tags", method: "POST", body: rows, prefer: "return=minimal")
    }

    /// Server ids of a night's stops, keyed by `sort_order` (their position in the night).
    private func stopIdsBySortOrder(nightId: String) async throws -> [Int: String] {
        let data = try await call("/rest/v1/stops",
                                  params: ["night_id": "eq.\(nightId)", "select": "id,sort_order"])
        struct StopIdRow: Decodable { let id: String; let sort_order: Int? }
        var out: [Int: String] = [:]
        for r in try decode([StopIdRow].self, data) {
            if let i = r.sort_order { out[i] = r.id }
        }
        return out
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

    // MARK: Friend tags

    /// Accounts the signed-in user follows, for the tag picker: `follows`
    /// first, then those users. Never the whole users table.
    func fetchTaggableFriends() async throws -> [SBFriend] {
        guard let uid = userId else { return [] }
        let fd = try await call("/rest/v1/follows",
                                params: ["follower_id": "eq.\(uid)", "select": "following_id"])
        let follows = try decode([SBFollowRow].self, fd)
        let ids = Array(Set(follows.map { $0.followingId })).filter { $0 != uid }
        var friends: [SBFriend] = []
        // In chunks so a long follow list can't overflow the URL.
        for start in stride(from: 0, to: ids.count, by: 100) {
            let chunk = ids[start..<min(start + 100, ids.count)]
            let data = try await call("/rest/v1/users", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,username,display_name,avatar_url"
            ])
            friends += try decode([SBFriend].self, data)
        }
        return friends.sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }

    /// Friend tags on these nights, keyed by night id. A request of its own,
    /// never part of `fetchFeed`. Ids that aren't uuids can't have server tags
    /// and are skipped. Throws `Err.missingTable` until night_tags exists.
    func fetchNightTags(nightIds: [String]) async throws -> [String: [NightTag]] {
        let ids = nightIds.filter(SupabaseAPI.isUUID)
        guard !ids.isEmpty else { return [:] }
        let data = try await call("/rest/v1/night_tags", params: [
            "night_id": "in.(\(ids.joined(separator: ",")))",
            "select": "night_id,stop_id,tagged:users!night_tags_tagged_user_id_fkey(id,username,display_name,avatar_url)",
            "order": "created_at.asc"
        ])
        var out: [String: [NightTag]] = [:]
        for row in try decode([SBNightTagRow].self, data) {
            guard let friend = row.tagged else { continue }
            out[row.nightId, default: []].append(NightTag(friend: friend, stopId: row.stopId))
        }
        return out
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
