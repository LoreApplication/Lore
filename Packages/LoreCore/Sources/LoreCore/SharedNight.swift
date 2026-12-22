import Foundation

// Overlapping nights: the shared view of a night (`shared_night`, from
// supabase/migrations/20261214015225_overlapping_nights.sql), the per-stop people rule,
// the top-5 rank rule and the night map's lanes. Your night is always yours; people are
// attached to stops, and stops link across friends.
//
// These are the server's shapes ("Payload"), decoded as sent. The screens' own models
// (SharedNight, SharedNightDisplay and friends, on claude/overlap-app) are built from them;
// the names differ so both can live in LoreCore.

// MARK: Server shape

/// `shared_night(p_night)` for the signed-in user. Rows ("stops") are link groups, in time order.
public struct SharedNightPayload: Decodable, Equatable {
    public let nightId: String
    public let date: String?
    public let ownerId: String?
    /// The owner's title, or for a partial viewer one built from the stops they see
    /// ("Bar Pisellino, then Le Bain"), so the owner's title can't name the other group.
    public let title: String?
    /// The caller sees some, not all, of this night's stops.
    public let partial: Bool
    public let people: [SharedNightPayloadPerson]
    public let stops: [SharedNightPayloadStop]
    public let lanes: [SharedNightPayloadLane]
    /// People and rows past the server's caps (12 people, 20 rows).
    public let morePeople: Int
    public let moreStops: Int

    public init(nightId: String, date: String? = nil, ownerId: String? = nil, title: String? = nil,
                partial: Bool = false, people: [SharedNightPayloadPerson], stops: [SharedNightPayloadStop],
                lanes: [SharedNightPayloadLane], morePeople: Int = 0, moreStops: Int = 0) {
        self.nightId = nightId
        self.date = date
        self.ownerId = ownerId
        self.title = title
        self.partial = partial
        self.people = people
        self.stops = stops
        self.lanes = lanes
        self.morePeople = morePeople
        self.moreStops = moreStops
    }

    enum CodingKeys: String, CodingKey {
        case date, title, partial, people, stops, lanes
        case nightId = "night_id"
        case ownerId = "owner_id"
        case morePeople = "more_people"
        case moreStops = "more_stops"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nightId = try c.decode(String.self, forKey: .nightId)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        partial = try c.decodeIfPresent(Bool.self, forKey: .partial) ?? false
        people = try c.decodeIfPresent([SharedNightPayloadPerson].self, forKey: .people) ?? []
        stops = try c.decodeIfPresent([SharedNightPayloadStop].self, forKey: .stops) ?? []
        lanes = try c.decodeIfPresent([SharedNightPayloadLane].self, forKey: .lanes) ?? []
        morePeople = try c.decodeIfPresent(Int.self, forKey: .morePeople) ?? 0
        moreStops = try c.decodeIfPresent(Int.self, forKey: .moreStops) ?? 0
    }

    /// The people with a name, in the server's order (you first).
    public var namedPeople: [SharedNightPayloadPerson] { people.filter { !$0.isPrivate } }
    /// "Someone else who was there": people whose own night is private. No id, name or lane.
    public var anonymousCount: Int { people.filter(\.isPrivate).count }
}

public struct SharedNightPayloadPerson: Decodable, Equatable {
    /// Nil only for a private copy ("Someone else who was there").
    public let userId: String?
    /// Display name, else username. Nil for a private copy.
    public let name: String?
    public let username: String?
    public let avatarUrl: String?
    public let isMe: Bool
    /// Their own night here (nil for someone who was only tagged).
    public let nightId: String?
    public let hasOwnNight: Bool
    /// 1-based place of their night among their own nights, sent only inside their top 10
    /// (always for you). See `SharedRank`.
    public let rankPosition: Int?
    public let ranked: Bool
    /// How many nights you've ranked ("of 24"). Yours only; nil for everyone else.
    public let rankedCount: Int?
    /// Their own copy is private: no id, name, night, rank, lane or stops.
    public let isPrivate: Bool

    public init(userId: String?, name: String? = nil, username: String? = nil, avatarUrl: String? = nil,
                isMe: Bool = false, nightId: String? = nil, hasOwnNight: Bool = false,
                rankPosition: Int? = nil, ranked: Bool = false, rankedCount: Int? = nil,
                isPrivate: Bool = false) {
        self.userId = userId
        self.name = name
        self.username = username
        self.avatarUrl = avatarUrl
        self.isMe = isMe
        self.nightId = nightId
        self.hasOwnNight = hasOwnNight
        self.rankPosition = rankPosition
        self.ranked = ranked
        self.rankedCount = rankedCount
        self.isPrivate = isPrivate
    }

    enum CodingKeys: String, CodingKey {
        case name, username, ranked
        case userId = "user_id"
        case avatarUrl = "avatar_url"
        case isMe = "is_me"
        case nightId = "night_id"
        case hasOwnNight = "has_own_night"
        case rankPosition = "rank_position"
        case rankedCount = "ranked_count"
        case isPrivate = "is_private"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decodeIfPresent(String.self, forKey: .userId)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        username = try c.decodeIfPresent(String.self, forKey: .username)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        isMe = try c.decodeIfPresent(Bool.self, forKey: .isMe) ?? false
        nightId = try c.decodeIfPresent(String.self, forKey: .nightId)
        hasOwnNight = try c.decodeIfPresent(Bool.self, forKey: .hasOwnNight) ?? (nightId != nil)
        rankPosition = try c.decodeIfPresent(Int.self, forKey: .rankPosition)
        ranked = try c.decodeIfPresent(Bool.self, forKey: .ranked) ?? false
        rankedCount = try c.decodeIfPresent(Int.self, forKey: .rankedCount)
        isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
    }

    /// The name to show: "Someone else who was there" for a private copy.
    public var shownName: String {
        if isPrivate { return compareAnonymousName }
        if let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        return username ?? ""
    }
}

public struct SharedNightPayloadStop: Decodable, Equatable {
    /// The link group (the same for every friend's copy of this stop). Lanes refer to it.
    public let id: String
    /// The stop this row shows (yours when you have one here).
    public let stopId: String
    /// Nil for a private place you weren't at: show `placeLabel` instead.
    public let name: String?
    public let area: String?
    public let category: String?
    public let subtype: String?
    public let timeMinutes: Int?
    public let latitude: Double?
    public let longitude: Double?
    /// "venue" or "private" (a house party: never has coordinates).
    public let placeKind: String
    /// User ids of the named people here, in `SharedNightPayload.people` order.
    public let people: [String]
    /// You have a stop of your own in this group.
    public let mine: Bool
    /// Pass this to `add_stop_to_my_night` ("+ Add to my night"). Nil when it's already yours
    /// or you weren't tagged here.
    public let addSourceStopId: String?
    /// Whoever logged this stop first ("Added by Ben").
    public let addedBy: String?

    public init(id: String, stopId: String, name: String?, area: String? = nil, category: String? = nil,
                subtype: String? = nil, timeMinutes: Int? = nil, latitude: Double? = nil,
                longitude: Double? = nil, placeKind: String = "venue", people: [String] = [],
                mine: Bool = false, addSourceStopId: String? = nil, addedBy: String? = nil) {
        self.id = id
        self.stopId = stopId
        self.name = name
        self.area = area
        self.category = category
        self.subtype = subtype
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.placeKind = placeKind
        self.people = people
        self.mine = mine
        self.addSourceStopId = addSourceStopId
        self.addedBy = addedBy
    }

    enum CodingKeys: String, CodingKey {
        case id, name, area, category, subtype, latitude, longitude, people, mine
        case stopId = "stop_id"
        case timeMinutes = "time_minutes"
        case placeKind = "place_kind"
        case addSourceStopId = "add_source_stop_id"
        case addedBy = "added_by"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        stopId = try c.decode(String.self, forKey: .stopId)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        area = try c.decodeIfPresent(String.self, forKey: .area)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        subtype = try c.decodeIfPresent(String.self, forKey: .subtype)
        timeMinutes = try c.decodeIfPresent(Int.self, forKey: .timeMinutes)
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
        placeKind = try c.decodeIfPresent(String.self, forKey: .placeKind) ?? "venue"
        people = try c.decodeIfPresent([String].self, forKey: .people) ?? []
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        addSourceStopId = try c.decodeIfPresent(String.self, forKey: .addSourceStopId)
        addedBy = try c.decodeIfPresent(String.self, forKey: .addedBy)
    }

    public var isPrivatePlace: Bool { placeKind == "private" }

    /// The row's title: the name, or "A private place in Bed-Stuy" when the name is hidden.
    public var placeLabel: String { name ?? privatePlaceLabel(area: area) }
}

public struct SharedNightPayloadLane: Decodable, Equatable {
    public let userId: String
    /// Row ids (`SharedNightPayloadStop.id`) this person was at, in time order.
    public let stops: [String]

    public init(userId: String, stops: [String]) {
        self.userId = userId
        self.stops = stops
    }

    enum CodingKeys: String, CodingKey {
        case stops
        case userId = "user_id"
    }
}

/// What `add_stop_to_my_night` returns.
public struct AddedToMyNight: Decodable, Equatable {
    public let nightId: String
    public let stopId: String
    /// The night's date (yyyy-MM-dd), for "Added to your Friday night".
    public let date: String?
    /// A night was made for that date (you had none).
    public let nightCreated: Bool
    /// False when the stop was already on your night (the call is idempotent).
    public let stopCreated: Bool

    public init(nightId: String, stopId: String, date: String? = nil, nightCreated: Bool, stopCreated: Bool) {
        self.nightId = nightId
        self.stopId = stopId
        self.date = date
        self.nightCreated = nightCreated
        self.stopCreated = stopCreated
    }

    enum CodingKeys: String, CodingKey {
        case date
        case nightId = "night_id"
        case stopId = "stop_id"
        case nightCreated = "night_created"
        case stopCreated = "stop_created"
    }
}

// MARK: Private places

/// What people who weren't there see for a private place.
public func privatePlaceLabel(area: String?) -> String {
    guard let a = area?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty else {
        return "A private place"
    }
    return "A private place in \(a)"
}

// MARK: People per stop

/// One `night_tags` row: who, and the stop (nil = the whole night).
public struct StopTag: Equatable {
    public let userId: String
    public let stopId: String?
    public init(userId: String, stopId: String?) {
        self.userId = userId
        self.stopId = stopId
    }
}

/// Who was at a stop, from one night's tags. A person with any per-stop tag on the night was
/// at only those stops; otherwise their whole-night tag means every stop. The same rule the
/// server applies. Order: first tag first; ids compared case-insensitively.
public func peopleAtStop(tags: [StopTag], stopId: String) -> [String] {
    let stop = stopId.lowercased()
    var perStop = Set<String>()
    for t in tags where t.stopId != nil { perStop.insert(t.userId.lowercased()) }
    var out: [String] = []
    var seen = Set<String>()
    for t in tags {
        let user = t.userId.lowercased()
        let here: Bool
        if let s = t.stopId { here = s.lowercased() == stop } else { here = !perStop.contains(user) }
        if here, seen.insert(user).inserted { out.append(t.userId) }
    }
    return out
}

// MARK: Top-10 rank rule

/// How a person's rank shows on the shared night: their place only inside their own top 10
/// (always for you); outside it just "Ranked"; nothing before they rank.
public enum SharedRank: Equatable {
    case position(Int)
    case ranked
    case notRanked

    /// From a night's 0-based `rank_index` (and bucket, for a night ranked into a bucket only).
    public init(rankIndex: Int?, bucket: String? = nil, isMe: Bool) {
        if let i = rankIndex, i >= 0, isMe || i < FriendRank.showMax {
            self = .position(i + 1)
        } else if rankIndex != nil || bucket != nil {
            self = .ranked
        } else {
            self = .notRanked
        }
    }

    /// From what `shared_night` sends (the server has already applied the rule).
    public init(person: SharedNightPayloadPerson) {
        if let p = person.rankPosition, p >= 1, person.isMe || p <= FriendRank.showMax {
            self = .position(p)
        } else if person.ranked {
            self = .ranked
        } else {
            self = .notRanked
        }
    }

    /// "#2", "Ranked", or nil.
    public var label: String? {
        switch self {
        case .position(let p): return "#\(p)"
        case .ranked: return "Ranked"
        case .notRanked: return nil
        }
    }
}

// MARK: Lanes

/// The most lanes the night map draws; the rest go under "+N more".
public let sharedNightMaxLanes = 5

/// True when the named people didn't all go to the same stops: then the night page shows the
/// "Night map" row with one lane per person. False when everyone was at every stop (the page
/// is today's plain route), or there is at most one person.
public func sharedNightPathsDiffer(_ night: SharedNightPayload) -> Bool {
    let paths = sharedNightPaths(night)
    guard let first = paths.first?.stops else { return false }
    return paths.dropFirst().contains { Set($0.stops) != Set(first) }
}

/// How the night page draws a shared night.
public enum SharedNightLayout: Equatable {
    /// Everyone was at every stop: today's route.
    case route
    /// One lane per person (you first, then by stops shared with you), at most `maxLanes`,
    /// and how many more people there are ("+3 more"). Includes people past the server's cap.
    case lanes([SharedNightPayloadLane], more: Int)
}

public func sharedNightLayout(_ night: SharedNightPayload, maxLanes: Int = sharedNightMaxLanes) -> SharedNightLayout {
    guard sharedNightPathsDiffer(night) else { return .route }
    let paths = sharedNightPaths(night)
    let myId = night.people.first(where: \.isMe)?.userId?.lowercased()
    let mine = Set(paths.first { $0.userId.lowercased() == myId }?.stops ?? [])
    let order = Dictionary(paths.enumerated().map { ($1.userId.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    let sorted = paths.sorted { a, b in
        let aMe = a.userId.lowercased() == myId, bMe = b.userId.lowercased() == myId
        if aMe != bMe { return aMe }
        let sa = a.stops.filter(mine.contains).count, sb = b.stops.filter(mine.contains).count
        if sa != sb { return sa > sb }
        return (order[a.userId.lowercased()] ?? 0) < (order[b.userId.lowercased()] ?? 0)
    }
    let cap = max(maxLanes, 1)
    let more = max(sorted.count - cap, 0) + night.morePeople + night.anonymousCount
    return .lanes(Array(sorted.prefix(cap)), more: more)
}

/// Each named person's stops, in server order (row order = time order), people with no stop dropped.
private func sharedNightPaths(_ night: SharedNightPayload) -> [SharedNightPayloadLane] {
    let rowOrder = Dictionary(night.stops.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    let lanes = Dictionary(night.lanes.map { ($0.userId.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    return night.namedPeople.compactMap { p -> SharedNightPayloadLane? in
        guard let id = p.userId else { return nil }
        let keys = lanes[id.lowercased()]?.stops ?? night.stops.filter { s in
            s.people.contains { $0.lowercased() == id.lowercased() }
        }.map(\.id)
        let ordered = keys.filter { rowOrder[$0] != nil }.sorted { rowOrder[$0]! < rowOrder[$1]! }
        return ordered.isEmpty ? nil : SharedNightPayloadLane(userId: id, stops: ordered)
    }
}
