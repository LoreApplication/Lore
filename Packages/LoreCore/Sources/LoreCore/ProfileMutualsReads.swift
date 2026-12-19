import Foundation

// MARK: - Server reads for a friend's profile (supabase/migrations/
// 20261217231500_profile_mutuals_friend_city_rank.sql). Models and parser only; the views are
// ProfileMutualsLine.swift and FriendTopPercent.swift, the words ProfileMutuals.swift.

// MARK: `profile_mutuals(p_user, p_limit)`

/// One person both you and the profile's owner go out with ("You and Ben both go out with Jake").
/// The server names only people you can already see, and counts only nights you can open.
public struct MutualPerson: Decodable, Equatable, Sendable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    /// Nights out you were on with them.
    public let nightsWithYou: Int
    /// Nights out the profile's owner was on with them.
    public let nightsWithThem: Int

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                nightsWithYou: Int, nightsWithThem: Int) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.nightsWithYou = max(0, nightsWithYou)
        self.nightsWithThem = max(0, nightsWithThem)
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case nightsWithYou = "nights_with_you"
        case nightsWithThem = "nights_with_them"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = ((try? c.decodeIfPresent(String.self, forKey: .username)) ?? nil) ?? ""
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        nightsWithYou = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .nightsWithYou)) ?? nil) ?? 0)
        nightsWithThem = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .nightsWithThem)) ?? nil) ?? 0)
    }

    /// Display name, else username.
    public var shownName: String {
        if let d = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty { return d }
        return username
    }
}

/// What `profile_mutuals` returns: the first few people (server order) and how many qualify.
public struct ProfileMutuals: Decodable, Equatable, Sendable {
    public let userId: String?
    public let people: [MutualPerson]
    /// Everyone who qualifies, shown or past the limit. Never less than `people.count`.
    public let total: Int

    public static let empty = ProfileMutuals(userId: nil, people: [], total: 0)

    public init(userId: String?, people: [MutualPerson], total: Int) {
        self.userId = userId
        self.people = people
        self.total = max(total, people.count)
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case people, total
    }

    /// One malformed person is dropped, not the whole answer.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = (try? c.decodeIfPresent(String.self, forKey: .userId)) ?? nil
        let rows = ((try? c.decodeIfPresent([Lossy<MutualPerson>].self, forKey: .people)) ?? nil)?
            .compactMap(\.value) ?? []
        let total = ((try? c.decodeIfPresent(Int.self, forKey: .total)) ?? nil) ?? 0
        self.init(userId: id, people: rows, total: total)
    }

    /// The people to show: each once, never you or the profile's owner, and nobody blocked on
    /// this phone (`excluded`). `total` drops by however many were removed.
    public func shown(me: String?, owner: String?, excluded: (String) -> Bool = { _ in false }) -> ProfileMutuals {
        let skip = Set([me, owner].compactMap { $0?.lowercased() })
        var seen = Set<String>()
        let kept = people.filter { p in
            let k = p.userId.lowercased()
            return !skip.contains(k) && !excluded(p.userId) && seen.insert(k).inserted
        }
        return ProfileMutuals(userId: userId, people: kept, total: max(0, total - (people.count - kept.count)))
    }

    public var isEmpty: Bool { people.isEmpty }
}

/// Reads `profile_mutuals`'s reply (a `jsonb` value, or an array of one). Nil for `null` (the
/// caller can't see that profile, or it is their own) and for anything that isn't the answer.
public func profileMutuals(fromRPCBody data: Data) -> ProfileMutuals? {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
    func read(_ object: Any) -> ProfileMutuals? {
        guard let dict = object as? [String: Any], dict["people"] != nil,
              let body = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
        return try? JSONDecoder().decode(ProfileMutuals.self, from: body)
    }
    if let rows = json as? [Any] {
        return rows.count == 1 ? read(rows[0]) : nil
    }
    return read(json)
}

// MARK: `friend_city_rank(p_user)`
//
// Same reply as `my_city_rank()` (`[{"bucket": 5}]`, or no row), so `cityRankFetch(fromRPCBody:)`
// reads it.
