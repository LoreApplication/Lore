import Foundation

// Takes on a night, in the app: a gut (Loved, Fine, Meh) and a favorite stop from each person who
// was there, made in one tap. The same take the App Clip makes (`ClipGut`, `clip_takes`), so one
// made from a friend's link is on the night when they open the full app.
//
//   * Someone the owner tagged adds theirs from the top of the night (`clip_add_take`, which answers
//     'on_night' for a tagged person).
//   * Everyone on the night sees who added their side (`night_takes`, supabase/migrations/
//     20261224100000_night_takes.sql). Until that is applied, each person sees their own.
//   * As with ranks on a shared night (`FriendRank`), someone else's gut shows only when it
//     flatters the night: a Loved. A Fine or a Meh says "added their side". The server never sends it.
//
// Everything here is pure (Foundation only), so it's tested offline (NightTakesTests).

// MARK: - A take

public struct NightTake: Equatable, Identifiable, Decodable {
    public let userId: String
    public let name: String
    public let avatarURL: String?
    /// Nil for someone else's Fine or Meh: the server keeps it to them.
    public let gut: ClipGut?
    public let favoriteStop: String?

    public var id: String { userId }

    public init(userId: String, name: String, avatarURL: String? = nil, gut: ClipGut?, favoriteStop: String? = nil) {
        self.userId = userId.lowercased()
        self.name = name
        self.avatarURL = avatarURL
        self.gut = gut
        self.favoriteStop = favoriteStop
    }

    enum CodingKeys: String, CodingKey {
        case name, gut
        case userId = "user_id", avatarURL = "avatar_url", favoriteStop = "favorite_stop"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let stop = whoSpaced(try c.decodeIfPresent(String.self, forKey: .favoriteStop) ?? "")
        self.init(userId: try c.decode(String.self, forKey: .userId),
                  name: inviteFirstName(try c.decodeIfPresent(String.self, forKey: .name) ?? ""),
                  avatarURL: try c.decodeIfPresent(String.self, forKey: .avatarURL),
                  gut: try c.decodeIfPresent(String.self, forKey: .gut).flatMap(ClipGut.init(rawValue:)),
                  favoriteStop: stop.isEmpty ? nil : stop)
    }

    /// The rows of a `night_takes` answer. Rows this build can't read are skipped.
    public static func decodeList(_ data: Data) throws -> [NightTake] {
        struct Lenient: Decodable {
            let take: NightTake?
            init(from decoder: Decoder) throws { take = try? NightTake(from: decoder) }
        }
        return try JSONDecoder().decode([Lenient].self, from: data).compactMap(\.take)
    }

    /// "Loved it · Smalls", "added their side · Smalls". Never a Fine or a Meh, whatever the server sent.
    public var line: String {
        [gut == .loved ? "Loved it" : "added their side", favoriteStop].compactMap { $0 }.joined(separator: " · ")
    }
}

public enum NightTakes {
    /// Everyone else's takes, each person once, in the server's order. Blocked people left out.
    public static func others(_ takes: [NightTake], meId: String?, blockedIds: Set<String> = []) -> [NightTake] {
        let hidden = Set(blockedIds.map { $0.lowercased() } + [meId?.lowercased()].compactMap { $0 })
        var seen = Set<String>()
        return takes.filter { !$0.name.isEmpty && !hidden.contains($0.userId) && seen.insert($0.userId).inserted }
    }

    /// What a night page does for the person looking.
    public enum Role: Equatable {
        /// Their own night: they see the takes their friends added.
        case owner
        /// Tagged on it: they add theirs, and see the others.
        case onNight
        /// Anyone else: nothing, and nothing is asked for.
        case none
    }

    public static func role(viewerId: String?, ownerId: String?, taggedIds: [String]) -> Role {
        guard let me = viewerId?.lowercased(), !me.isEmpty, let owner = ownerId?.lowercased(), !owner.isEmpty else { return .none }
        if me == owner { return .owner }
        return taggedIds.contains { $0.lowercased() == me } ? .onNight : .none
    }

    /// Whether the others' takes show, and what is worked out from them (the night's favorite). On a
    /// friend's night you were on they wait for yours: `given` is a take the server has, or your own
    /// ranking of the night. `canAdd` is nil until the server has answered; false when it can't take one,
    /// and then nothing is held back.
    public static func areOpen(role: Role, given: Bool, canAdd: Bool?,
                               wait: Bool = LaunchFlags.takesWaitForYours) -> Bool {
        guard wait, role == .onNight, !given else { return true }
        return canAdd == false
    }

    // MARK: Words

    /// "Sam and Ava ranked this night. Add your take to see theirs."
    public static func waiting(_ names: [String]) -> String? {
        let shown = names.count > 3 ? Array(names.prefix(2)) : names
        return NightLink.list(NightLink.People(names: shown, others: names.count - shown.count)).map {
            "\($0) ranked this night. Add your take to see theirs."
        }
    }

    public static let ask = "How was it?"
    public static let mineTitle = "Saved. Tap another to change it."
    public static let othersTitle = "Their side of it"
    /// Under the buttons, once friends can see takes: exactly what they see.
    public static let sharedNote = "People on the night see it if you loved it. Fine and Meh stay private."
    /// Before `night_takes` is on the server.
    public static let ownNote = "One tap saves it. You can rank the night later."
    public static let failed = "Couldn't save that. Try again."
    public static let refused = "Couldn't add your side to this night."

    // The morning after.
    /// "Noah added you to last night"
    public static func lastNightHeadline(owner: String) -> String { "\(owner) added you to last night" }
}

// MARK: - A friend already built last night

/// One of the nights friends tagged you on, as the morning check reads it.
public struct TaggedNightRow: Equatable, Decodable {
    public let id: String
    public let ownerId: String
    public let date: String
    public let createdAt: String?

    public init(id: String, ownerId: String, date: String, createdAt: String? = nil) {
        self.id = id
        self.ownerId = ownerId
        self.date = date
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, date
        case ownerId = "user_id", createdAt = "created_at"
    }
}

public enum FriendsLastNight {
    /// The friend's night to open in the morning in place of drafting your own, or nil. It has to be
    /// about last night (one logged at 2 AM is dated the next day, `nightOfDate`), someone else's,
    /// and you have none for that night yet, your own or your copy of theirs. Newest first when two
    /// friends built it. `rows` are only nights the server lets you read.
    public static func pick(_ rows: [TaggedNightRow], night: String, me: String, loggedNightDates: Set<String>,
                            hasCopy: (String) -> Bool = { _ in false }, blockedIds: Set<String> = [],
                            calendar: Calendar) -> String? {
        guard !loggedNightDates.contains(night) else { return nil }
        let skip = Set(blockedIds.map { $0.lowercased() } + [me.lowercased()])
        let found = rows.compactMap { row -> (id: String, at: Date)? in
            let at = row.createdAt.flatMap(ActivityEvent.parseTimestamp)
            guard !skip.contains(row.ownerId.lowercased()), !hasCopy(row.id),
                  nightOfDate(String(row.date.prefix(10)), loggedAt: at, calendar: calendar) == night else { return nil }
            return (row.id.lowercased(), at ?? .distantPast)
        }
        return found.max { $0.at < $1.at }?.id
    }
}
