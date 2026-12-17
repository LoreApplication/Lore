import Foundation

// MARK: - Profile reads (server: supabase/migrations/20261217150000_profile_reads.sql and
// 20261217151000_own_people.sql). Models and parsers only; no view reads these yet.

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

// MARK: `own_people(p_user)`

/// Someone on Lore from your own nights.
public struct OwnLorePerson: Decodable, Equatable, Sendable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let nightsTogether: Int
    /// "yyyy-MM-dd", or nil.
    public let lastNightAt: String?
    /// The People list (PeopleList.swift). Read when the server sends them, else false / nil:
    /// a private account you don't follow, and the latest shared night's title.
    public let isPrivate: Bool
    public let iFollow: Bool
    public let lastNightTitle: String?

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                nightsTogether: Int, lastNightAt: String? = nil, isPrivate: Bool = false, iFollow: Bool = false,
                lastNightTitle: String? = nil) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.nightsTogether = max(0, nightsTogether)
        self.lastNightAt = lastNightAt
        self.isPrivate = isPrivate
        self.iFollow = iFollow
        self.lastNightTitle = lastNightTitle
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case nightsTogether = "nights_together"
        case lastNightAt = "last_night_at"
        case isPrivate = "is_private"
        case iFollow = "i_follow"
        case lastNightTitle = "last_night_title"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = ((try? c.decodeIfPresent(String.self, forKey: .username)) ?? nil) ?? ""
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        nightsTogether = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .nightsTogether)) ?? nil) ?? 0)
        lastNightAt = (try? c.decodeIfPresent(String.self, forKey: .lastNightAt)) ?? nil
        isPrivate = ((try? c.decodeIfPresent(Bool.self, forKey: .isPrivate)) ?? nil) ?? false
        iFollow = ((try? c.decodeIfPresent(Bool.self, forKey: .iFollow)) ?? nil) ?? false
        lastNightTitle = (try? c.decodeIfPresent(String.self, forKey: .lastNightTitle)) ?? nil
    }

    /// Display name, else username.
    public var shownName: String {
        if let d = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty { return d }
        return username
    }
}

/// Someone from your own nights who isn't on Lore: a name you typed, or an invite not yet claimed.
public struct OwnNamedPerson: Decodable, Equatable, Sendable, Identifiable {
    public let name: String
    public let nightsTogether: Int
    /// "yyyy-MM-dd", or nil.
    public let lastNightAt: String?
    /// There is a live invite for them (unclaimed, not expired), so the link can be sent again.
    public let canResend: Bool
    /// That invite's claim token (your own row), when there is one.
    public let inviteToken: String?
    public let inviteNightId: String?

    /// Names compare as `whoKey` does: one entry per name.
    public var id: String { whoKey(name) }

    public init(name: String, nightsTogether: Int, lastNightAt: String? = nil, canResend: Bool = false,
                inviteToken: String? = nil, inviteNightId: String? = nil) {
        self.name = name
        self.nightsTogether = max(0, nightsTogether)
        self.lastNightAt = lastNightAt
        self.inviteToken = inviteToken
        self.inviteNightId = inviteNightId
        self.canResend = canResend && inviteToken != nil
    }

    enum CodingKeys: String, CodingKey {
        case name
        case nightsTogether = "nights_together"
        case lastNightAt = "last_night_at"
        case canResend = "can_resend"
        case inviteToken = "invite_token"
        case inviteNightId = "invite_night_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .name)
        guard !whoKey(name).isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "blank name")
        }
        self.init(name: whoSpaced(name),
                  nightsTogether: ((try? c.decodeIfPresent(Int.self, forKey: .nightsTogether)) ?? nil) ?? 0,
                  lastNightAt: (try? c.decodeIfPresent(String.self, forKey: .lastNightAt)) ?? nil,
                  canResend: ((try? c.decodeIfPresent(Bool.self, forKey: .canResend)) ?? nil) ?? false,
                  inviteToken: (try? c.decodeIfPresent(String.self, forKey: .inviteToken)) ?? nil,
                  inviteNightId: (try? c.decodeIfPresent(String.self, forKey: .inviteNightId)) ?? nil)
    }
}

/// What `own_people` returns: everyone from your own nights, on Lore or not. Only ever yours.
public struct OwnPeople: Decodable, Equatable, Sendable {
    public let userId: String?
    public let lore: [OwnLorePerson]
    public let notOnLore: [OwnNamedPerson]

    public static let empty = OwnPeople(userId: nil, lore: [], notOnLore: [])

    public init(userId: String?, lore: [OwnLorePerson], notOnLore: [OwnNamedPerson]) {
        self.userId = userId
        self.lore = lore
        self.notOnLore = notOnLore
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case lore
        case notOnLore = "not_on_lore"
    }

    /// One malformed entry is dropped, not the whole list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = (try? c.decodeIfPresent(String.self, forKey: .userId)) ?? nil
        lore = ((try? c.decodeIfPresent([Lossy<OwnLorePerson>].self, forKey: .lore)) ?? nil)?
            .compactMap(\.value) ?? []
        notOnLore = ((try? c.decodeIfPresent([Lossy<OwnNamedPerson>].self, forKey: .notOnLore)) ?? nil)?
            .compactMap(\.value) ?? []
    }

    public var isEmpty: Bool { lore.isEmpty && notOnLore.isEmpty }

    /// Each account once (never you, nobody blocked on this phone) and each name once.
    public func normalized(me: String?, excluded: (String) -> Bool = { _ in false }) -> OwnPeople {
        let meKey = me?.lowercased()
        var ids = Set<String>()
        let accounts = lore.filter { p in
            let k = p.userId.lowercased()
            return k != meKey && !excluded(p.userId) && ids.insert(k).inserted
        }
        var keys = Set<String>()
        let names = notOnLore.filter { keys.insert(whoKey($0.name)).inserted }
        return OwnPeople(userId: userId, lore: accounts, notOnLore: names)
    }
}

/// Reads `own_people`'s reply (a `jsonb` value, or an array of one). Nil for `null` (not your own
/// profile, or signed out) and for anything that isn't the answer.
public func ownPeople(fromRPCBody data: Data) -> OwnPeople? {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
    func read(_ object: Any) -> OwnPeople? {
        guard let dict = object as? [String: Any], dict["lore"] != nil || dict["not_on_lore"] != nil,
              let body = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
        return try? JSONDecoder().decode(OwnPeople.self, from: body)
    }
    if let rows = json as? [Any] {
        return rows.count == 1 ? read(rows[0]) : nil
    }
    return read(json)
}
