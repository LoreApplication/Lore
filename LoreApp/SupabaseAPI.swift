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
    /// Filled from `public_profiles` after the fetch; the users table only returns your own row.
    var users: SBProfileSlim?
    /// URLs are replaced with signed URLs after the fetch when signing succeeds.
    var nightPhotos: [SBPhotoRow]?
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

/// One entry from Storage's batch sign endpoint.
private struct SBSignedURL: Decodable {
    let path: String?
    let signedURL: String?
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

        if !isDevCode {
            guard try await validateInviteCode(codeUsed) else {
                throw Err.api("That invite code isn't valid. Ask a friend for theirs.")
            }
        }

        // The users table is closed to anonymous reads; ask the server instead.
        let availData = try await call("/rest/v1/rpc/username_is_available", method: "POST",
                                       body: ["name": username], authd: false)
        guard (try? decode(Bool.self, availData)) == true else {
            throw Err.api("Username '\(username)' is already taken.")
        }

        let data = try await call("/auth/v1/signup", method: "POST",
                                  body: ["email": email, "password": password], authd: false)
        let auth = try decode(SBAuthResponse.self, data)
        save(auth, username: username)

        // The server looks up the inviter, records the invite, and makes us follow
        // the inviter. It must run before the profile insert: the database rejects
        // a profile with no invite row. Debug LOREDEV skips this, so that profile
        // insert fails once the server trigger is in place.
        if !isDevCode {
            let redeemed = try await call("/rest/v1/rpc/redeem_invite", method: "POST",
                                          body: ["code": codeUsed])
            guard (try? decode(Bool.self, redeemed)) == true else {
                throw Err.api("That invite code couldn't be used. Ask a friend for theirs.")
            }
        }

        // The server replaces invite_code with its own long random code; cache that one.
        var profile: [String: Any] = ["id": auth.user.id, "username": username,
                                      "invite_code": generateInviteCode(username)]
        if let ph = phone, !ph.trimmingCharacters(in: .whitespaces).isEmpty { profile["phone"] = ph }
        let created = try await call("/rest/v1/users", method: "POST", params: ["select": "invite_code"],
                                     body: profile, prefer: "return=representation")
        struct CodeOnly: Codable { let invite_code: String? }
        if let code = (try? decode([CodeOnly].self, created))?.first?.invite_code {
            UserDefaults.standard.set(code, forKey: kInviteCode)
        }
    }

    private let kInviteCode = "sb.invite"
    var myInviteCode: String? { UserDefaults.standard.string(forKey: kInviteCode) }

    /// Always asks the server; falls back to the cached code only if that request fails.
    func fetchMyInviteCode() async -> String? {
        guard let uid = userId else { return nil }
        struct CodeOnly: Codable { let invite_code: String? }
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "invite_code"])
            let code = try decode([CodeOnly].self, data).first?.invite_code
            if let c = code {
                UserDefaults.standard.set(c, forKey: kInviteCode)
            } else {
                UserDefaults.standard.removeObject(forKey: kInviteCode)
            }
            return code
        } catch {
            return myInviteCode
        }
    }

    func signIn(email: String, password: String) async throws {
        let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                  body: ["email": email, "password": password], authd: false)
        let auth = try decode(SBAuthResponse.self, data)
        // Store the token before reading users: that table no longer answers anon requests.
        save(auth, username: email)
        let pd: Data
        do {
            pd = try await call("/rest/v1/users", params: ["id": "eq.\(auth.user.id)", "select": "username"])
        } catch {
            clearSession()
            throw error
        }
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
            "select": "*,stops(*),night_photos(url)",
            "order": "created_at.desc",
            "limit": "50"
        ])
        var nights = try decode([SBNight].self, data)

        // Author names come from public_profiles; users only returns your own row.
        let authorIds = Array(Set(nights.map { $0.userId }))
        if !authorIds.isEmpty,
           let pd = try? await call("/rest/v1/public_profiles", params: [
               "id": "in.(\(authorIds.joined(separator: ",")))",
               "select": "id,username,display_name,avatar_url"
           ]),
           let authors = try? decode([SBProfile].self, pd) {
            let names = Dictionary(authors.map { ($0.id.lowercased(), $0.username) },
                                   uniquingKeysWith: { first, _ in first })
            for i in nights.indices {
                if let name = names[nights[i].userId.lowercased()] {
                    nights[i].users = SBProfileSlim(username: name)
                }
            }
        }

        let stored = nights.flatMap { $0.nightPhotos?.map { $0.url } ?? [] }
        if !stored.isEmpty {
            let resolved = await resolveNightPhotoURLs(stored)
            for i in nights.indices {
                nights[i].nightPhotos = nights[i].nightPhotos?.map { SBPhotoRow(url: resolved[$0.url] ?? $0.url) }
            }
        }
        return nights
    }

    // MARK: Night photo URLs

    private let nightPhotoBucket = "night-photos"

    /// Night photo rows hold either a full Storage URL (older rows) or a bare path
    /// like `<uid>/<nightId>/<file>.jpg`. Returns the object path, or nil for a
    /// URL that isn't in the night-photos bucket.
    private func nightPhotoPath(_ stored: String) -> String? {
        let markers = ["/storage/v1/object/public/\(nightPhotoBucket)/",
                       "/storage/v1/object/sign/\(nightPhotoBucket)/",
                       "/storage/v1/object/authenticated/\(nightPhotoBucket)/",
                       "/storage/v1/object/\(nightPhotoBucket)/"]
        for m in markers {
            if let r = stored.range(of: m) {
                let rest = String(stored[r.upperBound...])
                let path = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
                    .first.map(String.init) ?? ""
                return path.isEmpty ? nil : path
            }
        }
        if stored.contains("://") { return nil }
        var p = Substring(stored)
        while p.hasPrefix("/") { p = p.dropFirst() }
        if p.hasPrefix("\(nightPhotoBucket)/") { p = p.dropFirst(nightPhotoBucket.count + 1) }
        return p.isEmpty ? nil : String(p)
    }

    /// The stored public URL, or the public URL for a stored path.
    private func nightPhotoPublicURL(_ stored: String) -> String {
        if stored.contains("://") { return stored }
        guard let p = nightPhotoPath(stored) else { return stored }
        return "\(base)/storage/v1/object/public/\(nightPhotoBucket)/\(p)"
    }

    private func absoluteStorageURL(_ s: String) -> String {
        if s.hasPrefix("http") { return s }
        if s.hasPrefix("/storage/v1") { return base + s }
        return base + "/storage/v1" + (s.hasPrefix("/") ? s : "/" + s)
    }

    /// Maps each stored night-photo value to a signed URL (valid one hour).
    /// Anything that can't be signed falls back to its public URL.
    func resolveNightPhotoURLs(_ stored: [String]) async -> [String: String] {
        let paths = Array(Set(stored.compactMap { nightPhotoPath($0) }))
        var signed: [String: String] = [:]
        if !paths.isEmpty,
           let data = try? await call("/storage/v1/object/sign/\(nightPhotoBucket)", method: "POST",
                                      body: ["expiresIn": 3600, "paths": paths] as [String: Any]),
           let rows = try? decode([SBSignedURL].self, data) {
            for (i, row) in rows.enumerated() {
                guard let url = row.signedURL else { continue }
                // Results come back in request order; use the echoed path if counts differ.
                let key: String? = rows.count == paths.count ? paths[i] : row.path
                if let k = key { signed[k] = absoluteStorageURL(url) }
            }
        }
        var out: [String: String] = [:]
        for s in stored {
            out[s] = nightPhotoPath(s).flatMap { signed[$0] } ?? nightPhotoPublicURL(s)
        }
        return out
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

    /// Fetch photo URLs for a night: signed when possible, otherwise the public URL.
    func fetchNightPhotos(nightId: String) async throws -> [String] {
        let data = try await call("/rest/v1/night_photos",
                                  params: ["night_id": "eq.\(nightId)", "select": "url",
                                           "order": "created_at.asc"])
        struct UrlRow: Codable { let url: String }
        let stored = (try decode([UrlRow].self, data)).map { $0.url }
        guard !stored.isEmpty else { return [] }
        let resolved = await resolveNightPhotoURLs(stored)
        return stored.map { resolved[$0] ?? $0 }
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
    /// The server matches exact numbers, excludes you, and never returns phones.
    /// Results carry id, username, display_name and avatar_url only.
    func matchContacts(phones: [String]) async throws -> [SBProfile] {
        guard userId != nil, !phones.isEmpty else { return [] }
        // The server also caps at 300.
        let capped = Array(phones.prefix(300))
        let data = try await call("/rest/v1/rpc/match_contacts", method: "POST",
                                  body: ["phones": capped])
        return try decode([SBProfile].self, data)
    }

    func searchUsers(_ query: String) async throws -> [SBProfile] {
        guard let uid = userId, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let data = try await call("/rest/v1/public_profiles", params: [
            "username": "ilike.*\(query)*",
            "id": "neq.\(uid)",
            "select": "id,username,display_name,avatar_url",
            "limit": "20"
        ])
        return try decode([SBProfile].self, data)
    }
}
