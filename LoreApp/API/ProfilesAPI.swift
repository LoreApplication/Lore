import Foundation
import LoreCore

/// Profiles, yours and friends': photo, stats, badges, ranks and leaderboards.
protocol ProfilesAPI: AnyObject {
    func fetchMyProfile() async throws -> SBProfile?
    func updateProfile(displayName: String?, bio: String?, tasteTags: [String], avatarUrl: String?,
                       removesAvatar: Bool) async throws
    func deleteAvatarFile(_ url: String) async
    func fetchAmbassador(_ id: String) async throws -> SBAmbassador?
    func ambassadorWelcomed() async throws
    func setDisplayNameIfNone(_ name: String) async throws
    func updateAvatarUrl(_ url: String) async throws
    func setAvatarUrlIfNone(_ url: String) async throws -> String
    func uploadAvatar(_ jpeg: Data) async throws -> String
    func fetchFriendProfile(userId id: String) async throws -> SBFriendProfile
    func fetchNights(of userId: String, offset: Int) async throws -> [SBNight]
    func fetchLeaderboardProfiles(ids: [String]) async throws -> [SBFriend]
    func fetchLeaderboardNights(userIds: [String]) async throws -> [SBLeaderboardNight]
    func refreshMyBadges() async throws
    func fetchMyBadgeProgress() async throws -> [BadgeProgress]
    func fetchMyCityRank() async -> CityRankFetch
    func fetchFriendCityRank(userId id: String) async -> CityRankFetch
    func fetchProfileMutuals(userId id: String, limit: Int) async throws -> ProfileMutuals?
    func fetchNightBriefs(ids: [String]) async throws -> [SBNightBrief]
    func fetchTopNightShown() async throws -> Bool?
    func setTopNightShown(_ shown: Bool) async throws -> Bool
    func fetchProfileTopNight(userId id: String) async -> ShelfTopNight?
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension ProfilesAPI {
    func updateProfile(displayName: String?, bio: String?, tasteTags: [String], avatarUrl: String?) async throws {
        try await updateProfile(displayName: displayName, bio: bio, tasteTags: tasteTags, avatarUrl: avatarUrl,
                                removesAvatar: false)
    }
    func fetchProfileMutuals(userId id: String) async throws -> ProfileMutuals? {
        try await fetchProfileMutuals(userId: id, limit: 3)
    }
}

extension SupabaseAPI: ProfilesAPI {}

struct SBProfile: Codable, Identifiable {
    let id: String
    let username: String
    let phone: String?
    let displayName: String?
    let bio: String?
    let avatarUrl: String?
    let tasteTags: [String]?
    let inviteCode: String?
    /// Only from `match_contacts`: which of *your own* numbers sent for matching found this
    /// person, exactly as you sent it. Never their stored phone. Nil from servers that
    /// predate the column (BB-16) and from every other endpoint.
    var matchedPhone: String? = nil
    /// Only from `match_contact_hashes`: which of the hashes you sent found this person, as you
    /// sent it (lowercase hex). Never anything stored about them.
    var matchedHash: String? = nil
    enum CodingKeys: String, CodingKey {
        case id, username, phone, bio
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case tasteTags = "taste_tags"
        case inviteCode = "invite_code"
        case matchedPhone = "matched_phone"
        case matchedHash = "matched_hash"
    }
}

struct SBProfileSlim: Codable {
    let username: String
    let avatarUrl: String?
    enum CodingKeys: String, CodingKey {
        case username
        case avatarUrl = "avatar_url"
    }
}

extension SupabaseAPI {
    // MARK: Profile

    func fetchMyProfile() async throws -> SBProfile? {
        guard let uid = userId else { return nil }
        let data = try await call("/rest/v1/users", params: [
            "id": "eq.\(uid)",
            "select": "id,username,phone,display_name,bio,avatar_url,taste_tags"
        ])
        let mine = try decode([SBProfile].self, data).first
        // Changed on another phone, or since the App Clip handed this one its session.
        if let mine { keepUsername(mine.username, of: uid) }
        return mine
    }

    /// `avatarUrl` nil leaves the photo as it is; `removesAvatar` takes it off.
    func updateProfile(displayName: String?, bio: String?, tasteTags: [String],
                       avatarUrl: String?, removesAvatar: Bool = false) async throws {
        guard let uid = userId else { return }
        guard PostFilter.allows(displayName, bio) else { throw Err.api(PostFilter.refusal) }
        var body: [String: Any] = ["taste_tags": tasteTags]
        body["display_name"] = displayName ?? NSNull()
        body["bio"] = bio ?? NSNull()
        if let a = avatarUrl { body["avatar_url"] = a } else if removesAvatar { body["avatar_url"] = NSNull() }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)"], body: body, prefer: "return=minimal")
    }

    /// Deletes a profile photo that was taken off, so its public link stops working. Best effort: the
    /// profile no longer points to it either way. Only ever a file in your own folder.
    func deleteAvatarFile(_ url: String) async {
        let folder = "\(base)/storage/v1/object/public/avatars/"
        guard let uid = userId, url.lowercased().hasPrefix((folder + uid + "/").lowercased()) else { return }
        do {
            _ = try await call("/storage/v1/object/avatars", method: "DELETE",
                               body: ["prefixes": [String(url.dropFirst(folder.count))]])
        } catch {
            ErrorReporter.shared.report(error, source: "profile.avatar_delete")
        }
    }

    /// Whether a profile carries the ambassador seal, from `ambassador_status`
    /// (supabase/migrations/20261229120000_ambassador_seal.sql). No for everyone until that's on the server.
    func fetchAmbassador(_ id: String) async throws -> SBAmbassador? {
        guard isLoggedIn else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/ambassador_status", method: "POST", body: ["p_user": id])
            return try decode([SBAmbassador].self, data).first ?? .no
        } catch let error as Err where error.isMissingFunction {
            return .no
        }
    }

    /// The welcome was on screen, so it isn't due on any phone again.
    func ambassadorWelcomed() async throws {
        guard isLoggedIn else { return }
        _ = try await call("/rest/v1/rpc/ambassador_welcomed", method: "POST", body: [String: Any]())
    }

    /// Sign-up's name, only when the account has none: a sign-up can end in an account that was
    /// already there, whose own name, bio and tags stay as they are.
    func setDisplayNameIfNone(_ name: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)", "display_name": "is.null"],
                           body: ["display_name": name], prefer: "return=minimal")
    }

    /// Saves a new avatar URL and nothing else, for Change photo outside Edit profile.
    func updateAvatarUrl(_ url: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)"], body: ["avatar_url": url], prefer: "return=minimal")
    }

    /// The photo picked at sign-up, only when the profile has none: one added another way meanwhile
    /// stays. Returns the one the profile has now.
    func setAvatarUrlIfNone(_ url: String) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        _ = try await call("/rest/v1/users", method: "PATCH",
                           params: ["id": "eq.\(uid)", "avatar_url": "is.null"],
                           body: ["avatar_url": url], prefer: "return=minimal")
        return (try? await fetchMyProfile())?.avatarUrl ?? url
    }

    /// Uploads JPEG data to the public `avatars` bucket, returns the public URL.
    /// Longest side, in pixels, of an uploaded avatar.
    static let avatarMaxPixels: CGFloat = 1024

    func uploadAvatar(_ jpeg: Data) async throws -> String {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let path = "\(uid)/avatar_\(Int(Date().timeIntervalSince1970)).jpg"
        var rq = URLRequest(url: URL(string: "\(base)/storage/v1/object/avatars/\(path)")!)
        rq.httpMethod = "POST"
        rq.setValue(anon, forHTTPHeaderField: "apikey")
        rq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        rq.setValue("true", forHTTPHeaderField: "x-upsert")
        rq.httpBody = jpeg
        let (_, resp) = try await send(rq, upload: jpeg, label: "POST /storage/v1/object/avatars", asSession: true)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw StorageUploadError(status: h.statusCode)
        }
        return "\(base)/storage/v1/object/public/avatars/\(path)"
    }
}

/// Someone else's account, as `friend_profile` returns it.
struct SBFriendProfile: Decodable, Equatable {
    let id: String
    let username: String
    let displayName: String?
    let avatarUrl: String?
    let bio: String?
    let tasteTags: [String]
    let isPrivate: Bool
    /// The signed-in user follows this account.
    let iFollow: Bool
    /// The signed-in user has asked to follow this account and is still waiting.
    let iRequested: Bool
    /// This account has asked to follow the signed-in user.
    let requestedMe: Bool

    enum CodingKeys: String, CodingKey {
        case id, username, bio
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case tasteTags = "taste_tags"
        case isPrivate = "is_private"
        case iFollow = "i_follow"
        case iRequested = "i_requested"
        case requestedMe = "requested_me"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        bio = try c.decodeIfPresent(String.self, forKey: .bio)
        // Taste tags are decoration: a shape this build doesn't expect must not lose the profile.
        tasteTags = (try? c.decodeIfPresent([String].self, forKey: .tasteTags)) ?? []
        isPrivate = (try? c.decodeIfPresent(Bool.self, forKey: .isPrivate)) ?? false
        iFollow = (try? c.decodeIfPresent(Bool.self, forKey: .iFollow)) ?? false
        iRequested = (try? c.decodeIfPresent(Bool.self, forKey: .iRequested)) ?? false
        requestedMe = (try? c.decodeIfPresent(Bool.self, forKey: .requestedMe)) ?? false
    }

    /// What can be shown before `friend_profile` exists: the public name and photo, and
    /// whether the signed-in user follows them. Nobody is private yet in that world.
    init(basic: SBProfile, iFollow: Bool) {
        id = basic.id
        username = basic.username
        displayName = basic.displayName
        avatarUrl = basic.avatarUrl
        bio = nil
        tasteTags = []
        isPrivate = false
        self.iFollow = iFollow
        iRequested = false
        requestedMe = false
    }

    var state: FollowState { iFollow ? .following : (iRequested ? .requested : .none) }
}

/// `ambassador_status`: `welcome_due` comes only for your own account.
struct SBAmbassador: Decodable, Equatable {
    var ambassador = false
    var welcomeDue = false
    static let no = SBAmbassador()

    enum CodingKeys: String, CodingKey {
        case ambassador
        case welcomeDue = "welcome_due"
    }

    init(ambassador: Bool = false, welcomeDue: Bool = false) {
        self.ambassador = ambassador
        self.welcomeDue = welcomeDue
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ambassador = try c.decode(Bool.self, forKey: .ambassador)
        welcomeDue = try c.decodeIfPresent(Bool.self, forKey: .welcomeDue) ?? false
    }
}

extension SupabaseAPI {
    /// Someone's profile page data. Falls back to their public name and photo while the
    /// server has no `friend_profile` function.
    func fetchFriendProfile(userId id: String) async throws -> SBFriendProfile {
        guard isLoggedIn else { throw Err.api("Log in to see profiles.") }
        do {
            let data = try await call("/rest/v1/rpc/friend_profile", method: "POST",
                                      body: ["p_user_id": id])
            guard let profile = try decode([SBFriendProfile].self, data).first else {
                throw Err.api("That account is no longer there.")
            }
            return profile
        } catch let error as Err where error.isMissingFunction {
            guard let basic = await publicProfiles(ids: [id])[id.lowercased()] else {
                throw Err.api("Couldn't load this profile. Try again.")
            }
            let following = ((try? await followingAmong([id])) ?? []).contains(id)
            return SBFriendProfile(basic: basic, iFollow: following)
        }
    }

    /// One page of someone's nights, newest first, shaped like a feed page. The server
    /// returns only the nights the signed-in user may see, so a private account they don't
    /// follow comes back empty.
    func fetchNights(of userId: String, offset: Int) async throws -> [SBNight] {
        try await fetchFeed(followedIds: [userId], offset: offset)
    }

    /// The friend profile's "Together" numbers with this person, from `together_stats`
    /// (supabase/migrations/20261212180000_together_stats.sql). The server applies the privacy
    /// rules: a private account you don't follow only counts your own nights that tag them, and
    /// a block either way gives zeros. An id that isn't a server account id (a sample profile)
    /// is `.empty` without a request. Throws `Err.isMissingFunction` until that migration is
    /// applied.
    func fetchTogetherStats(otherUser id: String) async throws -> TogetherStatsRow {
        guard isLoggedIn else { throw Err.api("Log in to see profiles.") }
        guard UUID(uuidString: id) != nil else { return .empty }
        let data = try await call("/rest/v1/rpc/together_stats", method: "POST",
                                  body: ["other_user": id])
        guard let stats = togetherStats(fromRPCBody: data) else {
            throw Err.api("Couldn't load what you've done together. Try again.")
        }
        return stats
    }
}

// MARK: - Friend leaderboard
//
// Reads only: the people the signed-in user follows, and those people's nights. Both are
// rows the feed already reads, so there is no SQL for this. See docs/leaderboards.md.

// `SBLeaderboardNight` (the parts of a `nights` row the leaderboard counts) lives in
// LoreCore (Leaderboard.swift).
extension SupabaseAPI {
    /// Rows asked for per request. The server may hand back fewer than this even when there
    /// are more, so paging stops on an empty page and never on a short one.
    static let leaderboardPageSize = 1000
    /// Stops a loop if the server keeps answering. Far more nights than a circle of friends has.
    private static let leaderboardMaxPages = 100

    /// Names and avatars for these accounts. An id with no readable account is left out.
    func fetchLeaderboardProfiles(ids: [String]) async throws -> [SBFriend] {
        var out: [SBFriend] = []
        for chunk in chunked(ids, size: 100) {
            let params = ["id": "in.(\(chunk.joined(separator: ",")))",
                          "select": "id,username,display_name,avatar_url"]
            do {
                out += try decode([SBFriend].self, try await call("/rest/v1/public_profiles", params: params))
            } catch let error where isFeedSchemaError(error) {
                // No `public_profiles` view: a database from before the RLS migration, where
                // `users` still answers for everyone.
                out += try decode([SBFriend].self, try await call("/rest/v1/users", params: params))
            }
        }
        return SupabaseAPI.removingBlocked(out, blocked: blockedIds, id: { $0.id })
    }

    /// Every night logged by `userIds`, as owner, score and date. Callers pass the signed-in
    /// user and the people they follow; the filter names those ids, so no one else's night
    /// can come back even on a database with no row level security. The board then keeps
    /// this month's nights (`Leaderboard.nights(_:inMonthOf:)`).
    func fetchLeaderboardNights(userIds: [String]) async throws -> [SBLeaderboardNight] {
        guard isLoggedIn else { return [] }
        var rows: [SBLeaderboardNight] = []
        // Counted across every chunk, so the cap is on the whole load, not per 100 people.
        var pages = 0
        for chunk in chunked(userIds, size: 100) {
            // Pages by id, not by offset, so a night logged mid-load can't shift a row
            // onto two pages or off both.
            var after: String? = nil
            while true {
                var params = [
                    "user_id": "in.(\(chunk.joined(separator: ",")))",
                    "select": "id,user_id,score,date",
                    "order": "id.asc",
                    "limit": "\(SupabaseAPI.leaderboardPageSize)",
                ]
                if let after { params["id"] = "gt.\(after)" }
                let page = try decode([SBLeaderboardNight].self,
                                      try await call("/rest/v1/nights", params: params))
                guard let last = page.last?.id, last != after else { break }
                // Better no board than one that quietly stopped counting. This is only reached
                // with a non-empty page in hand, so a load of exactly the cap still finishes.
                guard pages < SupabaseAPI.leaderboardMaxPages else {
                    throw Err.api("Couldn't load the leaderboard. Try again.")
                }
                rows += page
                after = last
                pages += 1
            }
        }
        return rows
    }
}

// MARK: - Badges

/// One `my_badge_progress()` row. The server sends `tier` 0 below Bronze and
/// `next_threshold` null at Diamond.
struct SBBadgeProgress: Decodable, Equatable {
    let kind: String
    let value: Int?
    let tier: Int?
    let nextThreshold: Int?
    enum CodingKeys: String, CodingKey {
        case kind, value, tier
        case nextThreshold = "next_threshold"
    }

    /// Nil for a kind this build doesn't know yet.
    var progress: BadgeProgress? {
        BadgeProgress(serverKind: kind, value: value ?? 0, tier: tier, nextThreshold: nextThreshold)
    }
}

extension SupabaseAPI {
    /// Recomputes the signed-in user's badges on the server. Cheap and idempotent: it catches
    /// anything the save triggers missed. Does nothing while the server has no badges function.
    func refreshMyBadges() async throws {
        guard isLoggedIn else { return }
        do {
            _ = try await call("/rest/v1/rpc/refresh_my_badges", method: "POST", body: [String: Any]())
        } catch let error as Err where error.isMissingFunction {
            return
        }
    }

    /// Live progress on every badge kind for the signed-in user. Kinds this build doesn't know
    /// are dropped. Empty while the server has no badges function.
    func fetchMyBadgeProgress() async throws -> [BadgeProgress] {
        guard isLoggedIn else { return [] }
        do {
            let data = try await call("/rest/v1/rpc/my_badge_progress", method: "POST", body: [String: Any]())
            return try decode([SBBadgeProgress].self, data).compactMap { $0.progress }
        } catch let error as Err where error.isMissingFunction {
            return []
        }
    }
}

// MARK: - City rank
extension SupabaseAPI {
    /// "Top x% in NYC" by nights logged (`my_city_rank()`). `.answered(nil)` when the server
    /// sends no bucket (under its minimum-users floor, or below the top half) or when signed out.
    /// `.failed` when there was no answer (offline, a timeout, an error reply, the function
    /// missing, or a body that isn't the RPC's JSON, like a captive portal's page), so Profile
    /// keeps the rank it last showed (`cityRankAfterLoad`).
    func fetchMyCityRank() async -> CityRankFetch {
        guard isLoggedIn else { return .answered(nil) }
        do {
            let data = try await call("/rest/v1/rpc/my_city_rank", method: "POST",
                                      body: [String: String]())
            return cityRankFetch(fromRPCBody: data)
        } catch {
            return .failed
        }
    }
}

// MARK: - A friend's profile: mutuals line and their Top x%
// (supabase/migrations/20261217231500_profile_mutuals_friend_city_rank.sql)
extension SupabaseAPI {
    /// Someone else's "Top x% in NYC" (`friend_city_rank(p_user)`): the tier `my_city_rank()`
    /// gives them. `.answered(nil)` when the server has none to show (they turned Anonymous trends
    /// off, you can open fewer than its minimum of their NYC nights, they are private and not
    /// followed, a block, or no tier), or when signed out. `.failed` when there was no answer
    /// (offline, an error, the function not on the server yet, or a body that isn't its JSON).
    func fetchFriendCityRank(userId id: String) async -> CityRankFetch {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return .answered(nil) }
        do {
            let data = try await call("/rest/v1/rpc/friend_city_rank", method: "POST", body: ["p_user": id])
            return cityRankFetch(fromRPCBody: data)
        } catch {
            return .failed
        }
    }

    /// "You and Ben both go out with Jake": `profile_mutuals(p_user, p_limit)`. The server names
    /// only people you can see and counts only nights you can open. Nil when it returns null (your
    /// own profile, or one you can't see) or something that isn't the answer. Throws when the
    /// call fails (offline, or the function isn't on the server yet).
    func fetchProfileMutuals(userId id: String, limit: Int = 3) async throws -> ProfileMutuals? {
        guard isLoggedIn, SupabaseAPI.isUUID(id) else { return nil }
        if let me = userId, me.caseInsensitiveCompare(id) == .orderedSame { return nil }
        let body: [String: Any] = ["p_user": id, "p_limit": min(max(limit, 1), 10)]
        let data = try await call("/rest/v1/rpc/profile_mutuals", method: "POST", body: body)
        guard let answer = profileMutuals(fromRPCBody: data) else { return nil }
        // A block made on this phone may not have reached the server's answer yet.
        return answer.shown(me: userId, owner: id, excluded: { self.isBlocked($0) })
    }
}

// MARK: - Profile v2 (behind `LaunchFlags.profileV2`)

/// A night's id, owner, title and date: the rows a tap on a circle line lists, and the dates
/// "You and Ben · 3 weekends in a row" counts. Row level security decides which come back.
struct SBNightBrief: Decodable, Identifiable, Equatable {
    let id: String
    let userId: String?
    let title: String
    /// Stored "yyyy-MM-dd".
    let date: String

    init(id: String, userId: String?, title: String, date: String) {
        self.id = id
        self.userId = userId
        self.title = title
        self.date = date
    }

    enum CodingKeys: String, CodingKey {
        case id, title, date
        case userId = "user_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = (try? c.decodeIfPresent(String.self, forKey: .userId)) ?? nil
        title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        date = ((try? c.decodeIfPresent(String.self, forKey: .date)) ?? nil) ?? ""
    }
}

extension SupabaseAPI {
    /// Title and date of each of these nights, in the order asked for. Nights the caller can't
    /// read, and nights by someone they blocked, are left out.
    func fetchNightBriefs(ids: [String]) async throws -> [SBNightBrief] {
        let wanted = ids.filter(SupabaseAPI.isUUID)
        guard isLoggedIn, !wanted.isEmpty else { return [] }
        var out: [SBNightBrief] = []
        for chunk in chunked(wanted) {
            let data = try await call("/rest/v1/nights", params: [
                "id": "in.(\(chunk.joined(separator: ",")))",
                "select": "id,user_id,title,date"
            ])
            out += try decode([SBNightBrief].self, data)
        }
        var place: [String: Int] = [:]
        for (i, id) in wanted.enumerated() where place[id.lowercased()] == nil { place[id.lowercased()] = i }
        return out.filter { !isBlocked($0.userId) }
            .sorted { (place[$0.id.lowercased()] ?? .max) < (place[$1.id.lowercased()] ?? .max) }
    }
}

// MARK: - Profile v2 shelf (your #1 night and Lately)
extension SupabaseAPI {
    /// Whether your #1 night shows on your profile (`users.show_top_night`). Nil while the column
    /// isn't on the server (supabase/migrations/20261217160000_profile_shelf.sql not applied).
    func fetchTopNightShown() async throws -> Bool? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "show_top_night"])
            struct Row: Decodable { let show_top_night: Bool? }
            return try decode([Row].self, data).first?.show_top_night ?? true
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Shows or hides your #1 night (`PATCH users?id=eq.<me>`; row level security lets it touch
    /// only your own row). False when the server doesn't have the column yet: the phone keeps
    /// the choice, and nobody else sees a #1 card until the migration is applied.
    func setTopNightShown(_ shown: Bool) async throws -> Bool {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        do {
            _ = try await call("/rest/v1/users", method: "PATCH", params: ["id": "eq.\(uid)"],
                               body: ["show_top_night": shown], prefer: "return=minimal")
            return true
        } catch let error as Err where error.isMissingColumn {
            return false
        }
    }

    /// Someone's #1 night for their profile, from `profile_shelf(p_user)`: nil when they hide it,
    /// you can't see it, the server has no such function yet, or the answer can't be read. A
    /// friend's card only ever shows what the server vouched for.
    func fetchProfileTopNight(userId id: String) async -> ShelfTopNight? {
        guard isLoggedIn, SupabaseAPI.isUUID(id), !isBlocked(id),
              let data = try? await call("/rest/v1/rpc/profile_shelf", method: "POST", body: ["p_user": id])
        else { return nil }
        return shelfTopNight(fromRPCBody: data)
    }
}
