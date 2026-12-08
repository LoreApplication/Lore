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
    /// Null for stops saved before the stop_coordinates migration, and for names MapKit never resolved.
    let latitude: Double?
    let longitude: Double?
    enum CodingKeys: String, CodingKey {
        case id, name, category, subtype, area, highlight, latitude, longitude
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

/// PostgREST puts a string `code` on its errors. Decoded on its own so an auth error,
/// whose `code` is a number, still reads its message through `SBErrorBody`.
private struct SBErrorCode: Decodable { let code: String }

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
        /// The request named a column the server does not have yet: Postgres `42703` on a
        /// read, PostgREST `PGRST204` on a write. Means a migration has not been applied.
        case missingColumn(String)
        var errorDescription: String? {
            switch self { case .api(let m), .missingColumn(let m): return m }
        }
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
            let code = (try? JSONDecoder().decode(SBErrorCode.self, from: data))?.code
            if code == "42703" || code == "PGRST204" { throw Err.missingColumn(msg) }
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

    /// A stop as it is written to `stops`. `latitude` and `longitude` go on the payload
    /// only when both are present.
    typealias SyncStop = (name: String, category: Category, subtype: String?, area: String?,
                          highlight: Bool, timeMinutes: Int?, latitude: Double?, longitude: Double?)

    // Coordinate hand-off.
    // `AppModel.commit` (RootView.swift, owned by another branch) builds the six-field stop
    // tuple and has nowhere to put a coordinate. Until it does, the add flow parks each
    // stop's coordinates here just before `commit`, and the six-field `syncNight` below joins
    // them back on by position. Once `commit` sends `SyncStop`s, delete this block and that
    // overload.
    typealias StagedCoordinate = (name: String, latitude: Double?, longitude: Double?)
    private var stagedCoordinates: [String: [StagedCoordinate]] = [:]
    private let stagedLock = NSLock()

    /// `stops` must be in the order `commit` syncs them, which is the night's `stopIds` order.
    func stageStopCoordinates(nightId: String, stops: [StagedCoordinate]) {
        stagedLock.lock(); defer { stagedLock.unlock() }
        stagedCoordinates[nightId] = stops
    }

    private func takeStagedCoordinates(nightId: String) -> [StagedCoordinate] {
        stagedLock.lock(); defer { stagedLock.unlock() }
        return stagedCoordinates.removeValue(forKey: nightId) ?? []
    }

    /// The shape `AppModel.commit` sends today. Adds any parked coordinates, then syncs.
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   stops: [(name: String, category: Category, subtype: String?, area: String?, highlight: Bool, timeMinutes: Int?)]) async throws {
        let staged = takeStagedCoordinates(nightId: id)
        // Parked entries line up with `stops` by position. If the names disagree the two
        // lists have drifted, and no coordinate is better than the wrong one.
        let aligned = staged.count == stops.count && zip(staged, stops).allSatisfy { $0.name == $1.name }
        let full: [SyncStop] = stops.enumerated().map { i, s in
            (s.name, s.category, s.subtype, s.area, s.highlight, s.timeMinutes,
             aligned ? staged[i].latitude : nil, aligned ? staged[i].longitude : nil)
        }
        try await syncNight(id: id, title: title, person: person, date: date, score: score, stops: full)
    }

    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   stops: [SyncStop]) async throws {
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
            // Half a coordinate is no coordinate: write the pair or neither.
            if let lat = s.latitude, let lng = s.longitude {
                d["latitude"] = lat
                d["longitude"] = lng
            }
            return d
        }
        do {
            try await insertStops(sb)
        } catch Err.missingColumn where sb.contains(where: { $0["latitude"] != nil }) {
            // The stop_coordinates migration is not on the server yet. Keep the stops and
            // drop the coordinates rather than lose the whole night's stops.
            let plain = sb.map { row in row.filter { $0.key != "latitude" && $0.key != "longitude" } }
            try await insertStops(plain)
        }
    }

    /// Bulk insert into `stops`. Optional fields are left off a row, so one night's rows can
    /// have different keys (a place MapKit resolved next to a name it did not). PostgREST
    /// rejects a JSON array with non-uniform keys ("All object keys must match") unless
    /// `columns` names them, so name the union. A key a row leaves off is written as null.
    private func insertStops(_ rows: [[String: Any]]) async throws {
        let columns = Set(rows.flatMap { $0.keys }).sorted().joined(separator: ",")
        _ = try await call("/rest/v1/stops", method: "POST", params: ["columns": columns],
                           body: rows, prefer: "return=minimal")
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

    // MARK: Map

    /// Nights for the places map, each with its stops and their coordinates.
    /// `friends == false` is nights whose `user_id` is the signed-in user; `true` is nights
    /// of the people they follow (`follows.follower_id = me`). Scoped by owner, newest 300
    /// nights, never the whole `stops` table.
    /// Throws `Err.missingColumn` while the stop_coordinates migration is unapplied.
    func fetchMapNights(friends: Bool) async throws -> [SBNight] {
        guard let uid = userId else { return [] }
        let owner: String
        if friends {
            let fd = try await call("/rest/v1/follows",
                                    params: ["follower_id": "eq.\(uid)", "select": "following_id"])
            let ids = try decode([SBFollowRow].self, fd).map { $0.followingId }.filter { $0 != uid }
            guard !ids.isEmpty else { return [] }
            owner = "in.(\(ids.joined(separator: ",")))"
        } else {
            owner = "eq.\(uid)"
        }
        let data = try await call("/rest/v1/nights", params: [
            "user_id": owner,
            "select": "id,user_id,title,person,date,score,created_at,users(username),"
                + "stops(name,category,subtype,area,highlight,sort_order,time_minutes,latitude,longitude)",
            "order": "created_at.desc",
            "limit": "300"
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
