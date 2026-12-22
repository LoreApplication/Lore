import Foundation

// Who joined a plan ("Send the plan", the week's rhythm), once it's sent: the plans you sent and
// who joined them, the plans you joined, and who "Who was there?" pre-picks when you log that
// evening. Pure logic; the app reads the rows (SupabaseAPI, "Send the plan") and draws them
// (WeekRhythmExplore.swift). The server side is supabase/migrations/20261220120100_plan_joins.sql
// and 20261222120000_plan_expiry_cleanup.sql.

// MARK: - The plans

/// Someone who joined a plan of yours. `friend` is nil when their profile can't be read: they
/// still show, so they can be taken off.
public struct PlanJoiner: Equatable, Identifiable {
    public let userId: String
    public let friend: SBFriend?
    public var id: String { userId }

    public init(userId: String, friend: SBFriend?) {
        self.userId = userId
        self.friend = friend
    }

    /// Their display name, else their username.
    public var name: String { friend.map(whoName(of:)) ?? "Someone on Lore" }
    /// "@sam", or nil when it isn't known.
    public var handle: String? { friend.map { "@" + $0.username } }
}

/// A plan you sent, and who joined it.
public struct SentPlan: Equatable, Identifiable {
    public let id: String
    public let ownerId: String
    public let title: String
    public let startsAt: Date?
    public let expiresAt: Date
    public let stops: [String]
    public var joiners: [PlanJoiner]

    public init(id: String, ownerId: String, title: String, startsAt: Date?, expiresAt: Date,
                stops: [String], joiners: [PlanJoiner]) {
        self.id = id
        self.ownerId = ownerId
        self.title = title
        self.startsAt = startsAt
        self.expiresAt = expiresAt
        self.stops = stops
        self.joiners = joiners
    }

    /// From its row, with the joiners' profiles found in `profiles`. Joiners stay in the order
    /// they joined.
    public init(row: SentPlanRow, profiles: [SBFriend]) {
        self.init(id: row.id, ownerId: row.userId, title: row.title, startsAt: row.startsAt, expiresAt: row.expiresAt,
                  stops: row.stops, joiners: row.joinerIds.map { id in
                      PlanJoiner(userId: id, friend: profiles.first { $0.id.lowercased() == id.lowercased() })
                  })
    }

    public func isActive(at now: Date) -> Bool { now < expiresAt }
}

/// A `night_plans` row with its `plan_joins`, as PostgREST sends it to the plan's owner.
public struct SentPlanRow: Decodable, Equatable {
    public let id: String
    public let userId: String
    public let title: String
    public let startsAt: Date?
    public let expiresAt: Date
    public let stops: [String]
    /// Who joined, first to join first.
    public let joinerIds: [String]

    private enum CodingKeys: String, CodingKey {
        case id, title, stops
        case userId = "user_id"
        case startsAt = "starts_at"
        case expiresAt = "expires_at"
        case joins = "plan_joins"
    }

    private struct Join: Decodable {
        let user_id: String
        let joined_at: String
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        title = try c.decode(String.self, forKey: .title)
        startsAt = try c.decodeIfPresent(String.self, forKey: .startsAt).flatMap(ActivityEvent.parseTimestamp)
        expiresAt = try PlanStop.date(c, .expiresAt)
        stops = try c.decode([PlanStop].self, forKey: .stops).map(\.name)
        let joins = try c.decodeIfPresent([Join].self, forKey: .joins) ?? []
        joinerIds = joins.map { (id: $0.user_id, at: ActivityEvent.parseTimestamp($0.joined_at) ?? .distantFuture) }
            .sorted { $0.at < $1.at }
            .map(\.id)
    }
}

/// A plan someone sent you that you joined (`my_joined_plans`).
public struct JoinedPlan: Decodable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let startsAt: Date?
    public let expiresAt: Date
    public let stops: [String]
    /// Nil across a block: the plan can still be left.
    public let ownerName: String?

    private enum CodingKeys: String, CodingKey {
        case title, stops
        case id = "plan_id"
        case startsAt = "starts_at"
        case expiresAt = "expires_at"
        case ownerName = "owner_name"
    }

    public init(id: String, title: String, startsAt: Date?, expiresAt: Date, stops: [String], ownerName: String?) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.expiresAt = expiresAt
        self.stops = stops
        self.ownerName = ownerName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        startsAt = try c.decodeIfPresent(String.self, forKey: .startsAt).flatMap(ActivityEvent.parseTimestamp)
        expiresAt = try PlanStop.date(c, .expiresAt)
        stops = try c.decode([PlanStop].self, forKey: .stops).map(\.name)
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName)
    }

    public func isActive(at now: Date) -> Bool { now < expiresAt }
}

/// One of a plan's stops, as `night_plans.stops` keeps it: a place's name.
private struct PlanStop: Decodable {
    let name: String

    /// A time the plan can't be read without.
    static func date<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) throws -> Date {
        guard let d = ActivityEvent.parseTimestamp(try c.decode(String.self, forKey: key)) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "Not a timestamp")
        }
        return d
    }
}

// MARK: - Who was there

/// Pre-picks the friends who joined your plan on "Who was there?" when you log that evening. Only
/// a suggestion: nothing is on the night until you tap Done or Save, each person is offered once,
/// and someone you took off is never picked again, however late the plan's joiners arrive.
public struct PlanJoinPreselection: Equatable {
    private var offered: Set<String> = []
    private var unpicked: Set<String> = []

    public init() {}

    /// The friends who joined your plans for the evening dated `nightDate` ("yyyy-MM-dd"), each
    /// once. The evening changes at 5 AM, as everywhere in the week's rhythm. Never from an
    /// expired plan or someone else's, and never you, anyone blocked, or anyone whose profile
    /// can't be read.
    public static func joiners(of plans: [SentPlan], nightDate: String, ownerId: String, blockedIds: Set<String> = [],
                               now: Date, timeZone: TimeZone = .current) -> [SBFriend] {
        // Night dates are Gregorian on every phone.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let evening = String(nightDate.prefix(10))
        let me = ownerId.lowercased()
        let blocked = Set(blockedIds.map { $0.lowercased() })
        let friends = plans
            .filter { plan in
                guard plan.isActive(at: now), plan.ownerId.lowercased() == me, let start = plan.startsAt else { return false }
                return WeekRhythm.dayString(start, calendar: calendar) == evening
            }
            .flatMap(\.joiners)
            .compactMap(\.friend)
        var seen = blocked.union([me])
        return friends.filter { seen.insert($0.id.lowercased()).inserted }
    }

    /// The tags changed from `old` to `new`, ids both: whoever went was taken off on purpose.
    public mutating func tagsChanged(from old: [String], to new: [String]) {
        unpicked.formUnion(Set(old.map { $0.lowercased() }).subtracting(new.map { $0.lowercased() }))
    }

    /// Who to pick now: the joiners not offered before, not taken off, and not on the night
    /// already. They count as offered from here on.
    public mutating func picks(from joiners: [SBFriend], tagged: [SBFriend]) -> [SBFriend] {
        let fresh = PlanJoinRules.preselected(joinedIds: joiners.map(\.id),
                                              alreadyTagged: Set(tagged.map(\.id)).union(offered).union(unpicked))
        offered.formUnion(joiners.map { $0.id.lowercased() })
        return fresh.compactMap { id in joiners.first { $0.id == id } }
    }
}

// MARK: - The copy

/// Your plans on Explore, a plan's page, and the joiners on "Who was there?".
public enum PlanCopy {
    public static let sectionKicker = "each one lasts 3 days"
    public static let sectionTitle = "Your plans"
    public static let joinedLabel = "who joined"
    public static let nobodyJoined = "Friends you follow can join from the link you sent."
    public static let remove = "Remove"
    public static let removeFine = "Taking someone off is quiet. They aren't told."
    public static let cancelPlan = "Cancel plan"
    public static let cancelTitle = "Cancel this plan?"
    public static let cancelMessage = "It's deleted, with who joined, and its link stops working."
    public static let keepPlan = "Keep it"
    public static let leavePlan = "Leave plan"
    public static let leaveFine = "Leaving is quiet. Nobody is told."
    public static let removeFailed = "Couldn't take them off the plan. Try again."
    public static let leaveFailed = "Couldn't leave the plan. Try again."
    public static let cancelFailed = "Couldn't cancel the plan. Try again."
    /// Under each joiner on "Who was there?".
    public static let joinedYourPlan = "joined your plan"

    /// "sat, dec 19 · from 9 pm", or nil when the plan has no time.
    public static func when(_ startsAt: Date?, calendar: Calendar) -> String? {
        guard let startsAt else { return nil }
        return NightPlan.cardKicker(dateLabel: WeekRhythm.format("EEE, MMM d", startsAt, calendar),
                                    hour: calendar.component(.hour, from: startsAt))
    }

    /// "Sam and Ava joined", or how friends join while nobody has.
    public static func joinedLine(_ plan: SentPlan) -> String {
        let names = plan.joiners.map { $0.friend == nil ? $0.name : inviteFirstName($0.name) }
        return names.isEmpty ? nobodyJoined : sharedNightNameList(names) + " joined"
    }

    /// "from Noah".
    public static func fromLine(_ plan: JoinedPlan) -> String {
        plan.ownerName.map { "from \($0)" } ?? "you joined this plan"
    }

    public static func removeLabel(_ name: String) -> String { "Remove \(name) from the plan" }

    /// The button beside a joiner on "Who was there?", as VoiceOver reads it.
    public static func pickLabel(_ name: String, picked: Bool) -> String {
        picked ? "\(name) added. Remove \(name)" : "Add \(name)"
    }
}
