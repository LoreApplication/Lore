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
    var bucket: String? = nil
    var categoryRank: Int? = nil
    enum CodingKeys: String, CodingKey {
        case id, name, category, subtype, area, highlight, bucket
        case sortOrder = "sort_order"
        case timeMinutes = "time_minutes"
        case categoryRank = "category_rank"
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
    var bucket: String? = nil
    var rankIndex: Int? = nil
    enum CodingKeys: String, CodingKey {
        case id, title, person, date, score, stops, users, bucket
        case userId = "user_id"
        case createdAt = "created_at"
        case nightPhotos = "night_photos"
        case rankIndex = "rank_index"
    }
}

/// One stop as sent by `syncNight`.
struct SyncStop {
    let id: String
    let name: String
    let category: Category
    let subtype: String?
    let area: String?
    let highlight: Bool
    let bucket: Bucket?
    let categoryRank: Int?
    let timeMinutes: Int?
}

/// Rank fields for a night that already exists on the server.
struct NightRankRow {
    let id: String
    let bucket: Bucket
    let rankIndex: Int
    let score: Double?
}

/// Rank fields for a stop that already exists on the server.
struct StopRankRow {
    let id: String
    let bucket: Bucket
    let categoryRank: Int
}

/// The signed-in user's nights, rebuilt into the app's local database.
struct MyLibrary {
    let db: AppDatabase
    /// False when the server has not had the rank migration applied yet.
    let rankingColumnsAvailable: Bool
}

/// The night (or stop) saved, but the server has no ranking columns yet.
struct RankingColumnsMissingError: LocalizedError {
    var errorDescription: String? {
        "Your night saved, but rankings aren't stored on the server until the ranking migration is applied."
    }
}

/// The night row saved, but inserting its stops failed.
struct NightSavedStopsFailedError: LocalizedError {
    let reason: String
    var errorDescription: String? { "Your night saved, but its stops didn't: \(reason)" }
}

/// Builds the local database from the server's nights and nested stops.
/// Nights sort by `rank_index` (missing last, then `created_at`). Stops in each
/// category sort by `category_rank` (missing last, then `sort_order`, then id).
func buildLibraryDatabase(_ nights: [SBNight]) -> AppDatabase {
    var db = emptyDatabase()

    let sortedNights = nights.enumerated().sorted { a, b in
        switch (a.element.rankIndex, b.element.rankIndex) {
        case let (x?, y?) where x != y: return x < y
        case (.some, .none): return true
        case (.none, .some): return false
        default:
            if a.element.createdAt != b.element.createdAt { return a.element.createdAt < b.element.createdAt }
            return a.offset < b.offset
        }
    }.map { $0.element }

    struct StopKey { let id: String; let rank: Int?; let sort: Int }
    var perCategory: [Category: [StopKey]] = [:]

    for n in sortedNights {
        let bucket = n.bucket.flatMap { Bucket(rawValue: $0.lowercased()) }
        let stops = (n.stops ?? []).enumerated().sorted { a, b in
            let sa = a.element.sortOrder ?? Int.max, sb = b.element.sortOrder ?? Int.max
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map { $0.element }

        var stopIds: [String] = []
        for (i, s) in stops.enumerated() {
            let sid = (s.id?.isEmpty == false ? s.id! : IDGen.next())
            let category = Category(rawValue: s.category) ?? .other
            let sBucket = s.bucket.flatMap { Bucket(rawValue: $0.lowercased()) }
            db.items[sid] = Venue(id: sid, name: s.name, category: category, eveningId: n.id,
                                  bucket: sBucket, subtype: s.subtype, area: s.area, price: nil,
                                  timeMinutes: s.timeMinutes)
            if s.highlight { db.highlights.insert(sid) }
            perCategory[category, default: []].append(
                StopKey(id: sid, rank: s.categoryRank, sort: s.sortOrder ?? i))
            stopIds.append(sid)
        }

        db.evenings[n.id] = Evening(id: n.id, title: n.title, person: n.person, date: n.date,
                                    stopIds: stopIds, serverScore: bucket == nil ? n.score : nil)
        if let b = bucket { db.eveningBucket[n.id] = b }
    }

    // The saved order is the order. Do not regroup by bucket here: a Fine night
    // saved between two Loved nights must load between them.
    db.eveningRank = sortedNights.map { $0.id }

    for c in Category.allCases {
        let keys = (perCategory[c] ?? []).sorted { a, b in
            switch (a.rank, b.rank) {
            case let (x?, y?) where x != y: return x < y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.sort != b.sort ? a.sort < b.sort : a.id < b.id
            }
        }
        db.catRanks[c] = keys.map { $0.id }
    }
    return db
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
        if let b = body {
            // JSONSerialization raises (crashes) on NaN or infinity instead of throwing.
            guard JSONSerialization.isValidJSONObject(b) else {
                throw Err.api("Couldn't send this change: it contains a value the server can't store.")
            }
            rq.httpBody = try JSONSerialization.data(withJSONObject: b)
        }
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

    private static let rankingKeys = ["bucket", "rank_index", "category_rank"]

    private func stripRankingKeys(_ body: Any) -> Any {
        if let d = body as? [String: Any] {
            return d.filter { !Self.rankingKeys.contains($0.key) }
        }
        if let rows = body as? [[String: Any]] {
            return rows.map { $0.filter { !Self.rankingKeys.contains($0.key) } }
        }
        return body
    }

    /// Sends a write. If it fails only because the ranking columns are missing,
    /// retries once without them and returns true ("columns missing").
    private func writeWithRankingFallback(_ path: String, method: String, params: [String: String] = [:],
                                          body: Any) async throws -> Bool {
        do {
            _ = try await call(path, method: method, params: params, body: body, prefer: "return=minimal")
            return false
        } catch Err.api(let msg) where isMissingRankingColumn(msg) {
            let stripped = stripRankingKeys(body)
            if let d = stripped as? [String: Any], d.isEmpty { return true }
            _ = try await call(path, method: method, params: params, body: stripped, prefer: "return=minimal")
            return true
        }
    }

    /// Saves a new night and its stops, including bucket and rank order.
    /// Throws `RankingColumnsMissingError` after saving if the server lacks the rank columns.
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop]) async throws {
        guard let uid = userId else { throw Err.api("Not signed in, so this night was not saved to the server.") }
        var nb: [String: Any] = ["id": id, "user_id": uid, "title": title, "person": person, "date": date]
        if let s = score, s.isFinite { nb["score"] = s }
        if let b = bucket { nb["bucket"] = b.rawValue }
        if let r = rankIndex { nb["rank_index"] = r }
        var missing = try await writeWithRankingFallback("/rest/v1/nights", method: "POST", body: nb)

        if !stops.isEmpty {
            let sb: [[String: Any]] = stops.enumerated().map { i, s in
                var d: [String: Any] = ["id": s.id, "night_id": id, "name": s.name,
                                        "category": s.category.rawValue,
                                        "highlight": s.highlight, "sort_order": i,
                                        "subtype": s.subtype.map { $0 as Any } ?? NSNull(),
                                        "area": s.area.map { $0 as Any } ?? NSNull(),
                                        "time_minutes": s.timeMinutes.map { $0 as Any } ?? NSNull()]
                if !missing {
                    if let b = s.bucket { d["bucket"] = b.rawValue }
                    if let r = s.categoryRank { d["category_rank"] = r }
                }
                return d
            }
            // A PostgREST bulk insert needs every row to have the same keys, so rows
            // that omit a nil bucket or rank go in their own request.
            let groups = Dictionary(grouping: sb) { $0.keys.sorted().joined(separator: ",") }
            for key in groups.keys.sorted() {
                do {
                    if try await writeWithRankingFallback("/rest/v1/stops", method: "POST", body: groups[key] ?? []) {
                        missing = true
                    }
                } catch {
                    // The night row is already saved; say so instead of "didn't save".
                    throw NightSavedStopsFailedError(reason: error.localizedDescription)
                }
            }
        }
        if missing { throw RankingColumnsMissingError() }
    }

    /// PATCHes rank fields on nights and stops that already exist, so an insert
    /// that shifts neighbors keeps the server in step.
    /// Every row is attempted even if an earlier one fails. Afterwards it throws one
    /// error: the first unexpected failure, or else `RankingColumnsMissingError`.
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
        guard userId != nil else { return }
        var missing = false
        var firstError: Error? = nil
        for n in nights {
            var body: [String: Any] = [:]
            if let s = n.score, s.isFinite { body["score"] = s }
            if !missing {
                body["bucket"] = n.bucket.rawValue
                body["rank_index"] = n.rankIndex
            }
            guard !body.isEmpty else { continue }
            do {
                if try await writeWithRankingFallback("/rest/v1/nights", method: "PATCH",
                                                      params: ["id": "eq.\(n.id)"], body: body) {
                    missing = true
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        // Stops carry only rank fields, so there is nothing to save once the columns are known missing.
        if !missing {
            for s in stops {
                let body: [String: Any] = ["bucket": s.bucket.rawValue, "category_rank": s.categoryRank]
                do {
                    if try await writeWithRankingFallback("/rest/v1/stops", method: "PATCH",
                                                          params: ["id": "eq.\(s.id)"], body: body) {
                        missing = true
                        break
                    }
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
        }
        if let e = firstError { throw e }
        if missing { throw RankingColumnsMissingError() }
    }

    /// Loads the signed-in user's nights and stops, oldest first, and rebuilds the local database.
    func fetchMyLibrary() async throws -> MyLibrary {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let withRanks = "id,user_id,title,person,date,score,created_at,bucket,rank_index,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes,bucket,category_rank)"
        let withoutRanks = "id,user_id,title,person,date,score,created_at,"
            + "stops(id,name,category,subtype,area,highlight,sort_order,time_minutes)"
        func params(_ select: String) -> [String: String] {
            ["user_id": "eq.\(uid)", "select": select, "order": "created_at.asc"]
        }
        var available = true
        let data: Data
        do {
            data = try await call("/rest/v1/nights", params: params(withRanks))
        } catch Err.api(let msg) where isMissingRankingColumn(msg) {
            available = false
            data = try await call("/rest/v1/nights", params: params(withoutRanks))
        }
        let nights = try decode([SBNight].self, data)
        return MyLibrary(db: buildLibraryDatabase(nights), rankingColumnsAvailable: available)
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

    /// Uploads several photos for a night. Returns one message per failed photo.
    @discardableResult
    func uploadNightPhotos(_ images: [Data], nightId: String) async -> [String] {
        var errors: [String] = []
        for (i, data) in images.enumerated() {
            do {
                _ = try await uploadNightPhoto(data, nightId: nightId)
            } catch {
                errors.append("Photo \(i + 1) didn't upload: \(error.localizedDescription)")
            }
        }
        return errors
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
