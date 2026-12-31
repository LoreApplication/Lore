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
    /// The code in its link. Only you can read it.
    public let shareToken: String?
    /// The stops with their times and spots, when the plan has them (Lore 1.1).
    public let places: [InviteStop]

    public init(id: String, ownerId: String, title: String, startsAt: Date?, expiresAt: Date,
                stops: [String], joiners: [PlanJoiner], shareToken: String? = nil, places: [InviteStop]? = nil) {
        self.id = id
        self.ownerId = ownerId
        self.title = title
        self.startsAt = startsAt
        self.expiresAt = expiresAt
        self.stops = stops
        self.joiners = joiners
        self.shareToken = shareToken
        self.places = places ?? stops.map { InviteStop(name: $0) }
    }

    /// From its row, with the joiners' profiles found in `profiles`. Joiners stay in the order
    /// they joined.
    public init(row: SentPlanRow, profiles: [SBFriend]) {
        self.init(id: row.id, ownerId: row.userId, title: row.title, startsAt: row.startsAt, expiresAt: row.expiresAt,
                  stops: row.stops, joiners: row.joinerIds.map { id in
                      PlanJoiner(userId: id, friend: profiles.first { $0.id.lowercased() == id.lowercased() })
                  }, shareToken: row.shareToken, places: row.places)
    }

    public func isActive(at now: Date) -> Bool { now < expiresAt }

    /// The text that sends this plan to someone else, as it first went out, with the same link. Nil
    /// when its link isn't known.
    public func shareText(calendar: Calendar) -> String? {
        guard let link = shareToken.flatMap(PlanLink.init(token:)) else { return nil }
        let when = startsAt.map {
            WeekRhythm.format("EEE, MMM d", $0, calendar) + ", from " + NightPlan.hourLabel(calendar.component(.hour, from: $0))
        }
        return NightPlan.shareText(title: title, when: when, stopNames: stops, link: link.urlString)
    }

    /// The link of an open plan that is this very one (title, start and stops), so sending the same
    /// plan again doesn't split who joins between two. Nil when there isn't one.
    public static func link(in plans: [SentPlan], title: String, startsAt: Date?, stopNames: [String],
                            now: Date) -> PlanLink? {
        let title = PlanJoinRules.title(title)
        let stops = PlanJoinRules.stopNames(stopNames)
        return plans.lazy
            .filter { $0.isActive(at: now) && $0.title == title && $0.stops == stops && sameStart($0.startsAt, startsAt) }
            .compactMap { $0.shareToken.flatMap(PlanLink.init(token:)) }
            .first
    }

    /// To the second: that's how a start is sent.
    private static func sameStart(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a.timeIntervalSince(b)) < 1
    }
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
    public let shareToken: String?
    public let places: [InviteStop]

    private enum CodingKeys: String, CodingKey {
        case id, title, stops
        case shareToken = "share_token"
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
        stops = try PlanStop.names(c, .stops)
        places = InviteStop.list(c, .stops)
        let joins = try c.decodeIfPresent([Join].self, forKey: .joins) ?? []
        joinerIds = joins.map { (id: $0.user_id, at: ActivityEvent.parseTimestamp($0.joined_at) ?? .distantFuture) }
            .sorted { $0.at < $1.at }
            .map(\.id)
        shareToken = try c.decodeIfPresent(String.self, forKey: .shareToken)
    }

    /// The rows of an answer. One this build can't read is skipped, not fatal.
    public static func decodeList(_ data: Data) throws -> [SentPlanRow] {
        try JSONDecoder().decode([ReadableRow<SentPlanRow>].self, from: data).compactMap(\.row)
    }
}

/// A row, or nil when it can't be read.
struct ReadableRow<Row: Decodable>: Decodable {
    let row: Row?
    init(from decoder: Decoder) throws { row = try? Row(from: decoder) }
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
        stops = try PlanStop.names(c, .stops)
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName)
    }

    /// The rows of a `my_joined_plans` answer. One this build can't read is skipped: a friend's odd
    /// plan must not hide the others, or keep them from being left.
    public static func decodeList(_ data: Data) throws -> [JoinedPlan] {
        try JSONDecoder().decode([ReadableRow<JoinedPlan>].self, from: data).compactMap(\.row)
    }

    public func isActive(at now: Date) -> Bool { now < expiresAt }
}

/// One of a plan's stops, as `night_plans.stops` keeps it: a place's name.
private struct PlanStop: Decodable {
    let name: String

    /// The names in `stops`. The server only checks that it's a list, so a stop with no name in it
    /// is left out and the plan still reads.
    static func names<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) throws -> [String] {
        PlanJoinRules.stopNames(try c.decode([ReadableRow<PlanStop>].self, forKey: key).compactMap(\.row?.name))
    }

    /// A time the plan can't be read without.
    static func date<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) throws -> Date {
        guard let d = ActivityEvent.parseTimestamp(try c.decode(String.self, forKey: key)) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "Not a timestamp")
        }
        return d
    }
}

// MARK: - Your plans, kept current

/// The plans you sent and joined, as Explore holds them while reads and changes overlap. A read
/// that started before a change is dropped, so it can't bring back someone just taken off, or
/// another account's plans; `takeMissedRead` then says to read again.
public struct PlanLists: Equatable {
    public private(set) var sent: [SentPlan] = []
    public private(set) var joined: [JoinedPlan] = []
    private var turn = 0
    private var reading = false
    private var missed = false
    /// People being taken off, until the server answers: a read meanwhile still has them.
    private var leaving: Set<String> = []

    public init() {}

    /// Starts a read. Hand the turn back to `finishRead`.
    public mutating func beginRead() -> Int {
        turn += 1
        reading = true
        missed = false
        return turn
    }

    /// A list that couldn't be read (nil) stays as it was. Expired plans go either way. False when
    /// the read came too late and was dropped.
    @discardableResult
    public mutating func finishRead(_ read: Int, sent freshSent: [SentPlan]?, joined freshJoined: [JoinedPlan]?, now: Date) -> Bool {
        guard read == turn else { return false }
        reading = false
        sent = (freshSent ?? sent).filter { $0.isActive(at: now) }.map { plan in
            var plan = plan
            plan.joiners = plan.joiners.filter { [id = plan.id] in !leaving.contains(Self.key(id, $0.userId)) }
            return plan
        }
        joined = (freshJoined ?? joined).filter { $0.isActive(at: now) }
        return true
    }

    /// Signed out: nothing here is the next account's.
    public mutating func clear() {
        self = PlanLists(turn: turn + 1)
    }

    /// Takes someone off at once. Returns where they were, or nil when they're off already.
    public mutating func startRemoving(_ joiner: PlanJoiner, from planId: String) -> Int? {
        guard let i = sent.firstIndex(where: { $0.id == planId }),
              let at = sent[i].joiners.firstIndex(where: { $0.userId == joiner.userId }) else { return nil }
        changed()
        leaving.insert(Self.key(planId, joiner.userId))
        sent[i].joiners.remove(at: at)
        return at
    }

    public mutating func removed(_ joiner: PlanJoiner, from planId: String) {
        changed()
        leaving.remove(Self.key(planId, joiner.userId))
    }

    /// The server didn't take them off: back where they were.
    public mutating func putBack(_ joiner: PlanJoiner, on planId: String, at: Int) {
        leaving.remove(Self.key(planId, joiner.userId))
        guard let i = sent.firstIndex(where: { $0.id == planId }),
              !sent[i].joiners.contains(where: { $0.userId == joiner.userId }) else { return }
        sent[i].joiners.insert(joiner, at: min(at, sent[i].joiners.count))
    }

    public mutating func cancelled(planId: String) {
        changed()
        sent.removeAll { $0.id == planId }
    }

    public mutating func left(planId: String) {
        changed()
        joined.removeAll { $0.id == planId }
    }

    /// True once after a change dropped a read that was under way.
    public mutating func takeMissedRead() -> Bool {
        defer { missed = false }
        return missed
    }

    private init(turn: Int) { self.turn = turn }

    private mutating func changed() {
        turn += 1
        if reading { missed = true }
        reading = false
    }

    private static func key(_ planId: String, _ userId: String) -> String { (planId + "|" + userId).lowercased() }
}

/// "Send the plan", from the tap to the text going out. The plan is made on the server only when
/// it's being sent, once, and one that was never handed on is taken back.
public struct PlanSend: Equatable {
    public enum Step: Equatable {
        /// Ask the server for the link.
        case make
        /// Send the text, with its link when there is one.
        case handOff(link: String?)
        /// Nothing now.
        case wait
        /// Nobody will get this plan: delete it.
        case discard(planId: String)
    }

    public private(set) var isMaking = false
    private var link: String?
    /// The plan this send made. Nil for one that was already there.
    private var madePlanId: String?
    private var wanted = false
    private var handedOff = false
    private var gone = false

    public init(link: String? = nil) { self.link = link }

    /// Send in Messages, or More.
    public mutating func tapped() -> Step {
        guard !isMaking else { return .wait }
        if let link {
            handedOff = true
            return .handOff(link: link)
        }
        wanted = true
        isMaking = true
        return .make
    }

    /// The server answered: a nil link when it couldn't make one.
    public mutating func made(link: String?, planId: String?) -> Step {
        isMaking = false
        self.link = link
        madePlanId = planId
        if wanted {
            wanted = false
            handedOff = true
            return .handOff(link: link)
        }
        // Closed while waiting: they changed their mind. The link is kept for another try, unless
        // the whole draft is closed too.
        return gone ? takeBack() : .wait
    }

    /// The sheet was closed.
    public mutating func sheetClosed() { wanted = false }

    /// The draft is on screen (again: another tab was in front of it).
    public mutating func draftOpened() { gone = false }

    /// The draft was closed.
    public mutating func draftClosed() -> Step {
        wanted = false
        gone = true
        return isMaking ? .wait : takeBack()
    }

    private mutating func takeBack() -> Step {
        guard !handedOff, let id = madePlanId else { return .wait }
        madePlanId = nil
        link = nil
        return .discard(planId: id)
    }
}

// MARK: - Who was there

/// Pre-picks the people you follow who joined your plan on "Who was there?" when you log that evening. Only
/// a suggestion: nothing is on the night until you tap Done or Save, each person is offered once,
/// and someone you took off is never picked again, however late the plan's joiners arrive.
public struct PlanJoinPreselection: Equatable {
    private var offered: Set<String> = []
    private var unpicked: Set<String> = []
    /// Taken off by the page itself, for another date. Not yet told of by `tagsChanged`.
    private var takenBack: Set<String> = []

    public init() {}

    /// The night moved to another date, so these picks (still on it) go with the old one: nobody took
    /// them off, and the plan for the new date can pick them again.
    public mutating func takeBack<Ids: Sequence>(_ ids: Ids) where Ids.Element == String {
        let ids = Set(ids.map { $0.lowercased() })
        offered.subtract(ids)
        takenBack.formUnion(ids)
    }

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
        let gone = Set(old.map { $0.lowercased() }).subtracting(new.map { $0.lowercased() })
        unpicked.formUnion(gone.subtracting(takenBack))
        takenBack.subtract(gone)
    }

    /// Who to pick now: the joiners you follow (`PlanJoinRules.preselected`) not offered before, not
    /// taken off, and not on the night already. All of them count as offered from here on.
    public mutating func picks(from joiners: [SBFriend], tagged: [SBFriend], followedIds: Set<String>?) -> [SBFriend] {
        let fresh = PlanJoinRules.preselected(joinedIds: joiners.map(\.id), followedIds: followedIds,
                                              alreadyTagged: Set(tagged.map(\.id)).union(offered).union(unpicked))
        offered.formUnion(joiners.map { $0.id.lowercased() })
        // On the night again before `tagsChanged` heard: the next time they go, someone took them off.
        takenBack.subtract(fresh.map { $0.lowercased() })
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
    public static let sendAgain = "Send again"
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
