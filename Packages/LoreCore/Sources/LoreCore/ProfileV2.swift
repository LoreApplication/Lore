import Foundation

// Profile v2 (behind `LaunchFlags.profileV2`): the People, Nights and Gallery tabs, the circle
// web and "You and Ben · 3 weekends in a row". What the server sends (`circle`,
// `nights_together`), read tolerantly, and the words and orderings the views draw, so they can be
// tested. The server applies every privacy rule; nothing here decides who may see whom.

// MARK: - Tabs

/// The three tabs under a profile's header.
public enum ProfileV2Tab: String, CaseIterable, Identifiable, Equatable, Sendable {
    case people, nights, gallery

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .people: return "People"
        case .nights: return "Nights"
        case .gallery: return "Gallery"
        }
    }
}

public extension ProfileV2Tab {
    /// The tab your own Profile opens on: Nights until People has someone in it, then People.
    /// An empty People tab is a dead end; your nights are what you have.
    static func ownProfileOpening(hasPeople: Bool) -> ProfileV2Tab { hasPeople ? .people : .nights }

    /// Your web grows with you (#363): nights first while the web is still "Two of you" (no one,
    /// or one person, with nights together; People is one small card then). From "Your table"
    /// (2+ people) on, People. The tier never steps back down, so neither does this.
    static func ownProfileOpening(tier: WebTier) -> ProfileV2Tab { tier >= .table ? .people : .nights }
}

// MARK: - `circle(p_user)`

/// One person in a circle, as `circle` sends them.
public struct CircleMember: Decodable, Equatable, Hashable, Identifiable, Sendable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    /// Shared posted nights in the last 12 months.
    public let nightsTogether: Int
    /// Recent nights count double; the web's size and closeness.
    public let weight: Int
    /// "yyyy-MM-dd" of the latest shared night.
    public let lastNightAt: String?
    /// Also in the caller's own circle.
    public let isMutual: Bool

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                nightsTogether: Int, weight: Int, lastNightAt: String? = nil, isMutual: Bool = false) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.nightsTogether = nightsTogether
        self.weight = weight
        self.lastNightAt = lastNightAt
        self.isMutual = isMutual
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case nightsTogether = "nights_together"
        case weight
        case lastNightAt = "last_night_at"
        case isMutual = "is_mutual"
    }

    /// Only the id is required. A null or missing anything else reads as blank, 0 or false,
    /// and keys this build doesn't know are ignored.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? ""
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
        avatarUrl = (try? c.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        let nights = (try? c.decodeIfPresent(Int.self, forKey: .nightsTogether)) ?? nil
        nightsTogether = max(0, nights ?? 0)
        weight = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .weight)) ?? nil) ?? nightsTogether)
        lastNightAt = (try? c.decodeIfPresent(String.self, forKey: .lastNightAt)) ?? nil
        isMutual = ((try? c.decodeIfPresent(Bool.self, forKey: .isMutual)) ?? nil) ?? false
    }

    /// The name the web and the list show: the display name, else the username.
    public var shownName: String {
        if let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return username.isEmpty ? "Someone" : username
    }

    /// "Ben" from "Ben Wilson": the label under a face and the crumb.
    public var firstName: String {
        let shown = shownName
        return shown.split(separator: " ").first.map(String.init) ?? shown
    }
}

/// A line between two people shown in the web who share nights too.
public struct CircleEdge: Decodable, Equatable, Hashable, Sendable {
    public let a: String
    public let b: String
    public let nightsTogether: Int

    public init(a: String, b: String, nightsTogether: Int) {
        self.a = a
        self.b = b
        self.nightsTogether = nightsTogether
    }

    enum CodingKeys: String, CodingKey {
        case a, b
        case nightsTogether = "nights_together"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        a = try c.decode(String.self, forKey: .a)
        b = try c.decode(String.self, forKey: .b)
        nightsTogether = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .nightsTogether)) ?? nil) ?? 0)
    }
}

/// What `circle(p_user)` returns: the people shown, the lines between them, and how many more
/// keep their profile private.
public struct CirclePayload: Decodable, Equatable, Sendable {
    public let userId: String?
    public let members: [CircleMember]
    public let edges: [CircleEdge]
    public let privateCount: Int

    public static let empty = CirclePayload(userId: nil, members: [], edges: [], privateCount: 0)

    public init(userId: String?, members: [CircleMember], edges: [CircleEdge], privateCount: Int) {
        self.userId = userId
        self.members = members
        self.edges = edges
        self.privateCount = max(0, privateCount)
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case members, edges
        case privateCount = "private_count"
    }

    /// One malformed member or edge is dropped, not the whole circle.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = (try? c.decodeIfPresent(String.self, forKey: .userId)) ?? nil
        members = ((try? c.decodeIfPresent([Lossy<CircleMember>].self, forKey: .members)) ?? nil)?
            .compactMap(\.value) ?? []
        edges = ((try? c.decodeIfPresent([Lossy<CircleEdge>].self, forKey: .edges)) ?? nil)?
            .compactMap(\.value) ?? []
        privateCount = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .privateCount)) ?? nil) ?? 0)
    }

    public var isEmpty: Bool { members.isEmpty && privateCount == 0 }

    /// What the web draws: each member once, never the profile's own person, at most
    /// `limit` (`CircleLayout.maxMembers`), heaviest first (ties: latest shared night, then id, as the
    /// server orders them); and only lines between two of those, each once.
    public func normalized(owner: String? = nil, limit: Int = CircleLayout.maxMembers) -> CirclePayload {
        let ownerKey = (owner ?? userId)?.lowercased()
        var seen = Set<String>()
        let unique = members.filter { m in
            let key = m.userId.lowercased()
            return key != ownerKey && seen.insert(key).inserted
        }
        let sorted = unique.sorted { x, y in
            if x.weight != y.weight { return x.weight > y.weight }
            let lx = x.lastNightAt ?? "", ly = y.lastNightAt ?? ""
            if lx != ly { return lx > ly }
            return x.userId.lowercased() < y.userId.lowercased()
        }
        let shown = Array(sorted.prefix(max(0, limit)))
        let ids = Set(shown.map { $0.userId.lowercased() })
        var pairs = Set<String>()
        let lines = edges.filter { e in
            let a = e.a.lowercased(), b = e.b.lowercased()
            guard a != b, ids.contains(a), ids.contains(b) else { return false }
            return pairs.insert(a < b ? "\(a)|\(b)" : "\(b)|\(a)").inserted
        }
        return CirclePayload(userId: userId, members: shown, edges: lines, privateCount: privateCount)
    }
}

/// Decodes one element of an array, or nothing if it doesn't fit.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Reads `circle`'s reply. PostgREST sends a `jsonb` function's value as the body; an array of
/// one, or an object under a `circle` key, are read too. Nil for `null` (the caller can't see
/// this profile) and for anything that isn't a circle.
public func circlePayload(fromRPCBody data: Data) -> CirclePayload? {
    let decoder = JSONDecoder()
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
    func read(_ object: Any) -> CirclePayload? {
        guard let dict = object as? [String: Any] else { return nil }
        if dict["members"] == nil, dict["private_count"] == nil, let inner = dict["circle"] {
            return read(inner)
        }
        guard dict["members"] != nil || dict["private_count"] != nil,
              let body = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
        return try? decoder.decode(CirclePayload.self, from: body)
    }
    if let rows = json as? [Any] {
        return rows.count == 1 ? read(rows[0]) : nil
    }
    return read(json)
}

// MARK: - `nights_together(p_a, p_b)`

/// Reads `nights_together`'s reply (night ids, newest first): a plain array of ids, or rows with
/// the id under any key (PostgREST names a `setof uuid` column after the function). Each id
/// once, in order. Nil when the reply isn't a list.
public func nightsTogetherIds(fromRPCBody data: Data) -> [String]? {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
          let rows = json as? [Any] else { return nil }
    var seen = Set<String>()
    var out: [String] = []
    for row in rows {
        let id: String?
        if let s = row as? String {
            id = s
        } else if let dict = row as? [String: Any] {
            id = (dict["nights_together"] as? String) ?? (dict["id"] as? String)
                ?? dict.values.compactMap { $0 as? String }.first
        } else {
            id = nil
        }
        if let id, !id.isEmpty, seen.insert(id.lowercased()).inserted { out.append(id) }
    }
    return out
}

// MARK: - How a member shows

/// What a tap on a face or a row does.
public enum CircleFaceTap: Equatable, Sendable {
    /// Push that person's profile, on its People tab.
    case pushProfile
    /// It's you: switch to your own Profile tab (People), never push your profile onto the stack.
    case showOwnProfile
}

/// How one member is drawn, from who is looking. The signed-in person can be in someone else's
/// circle (the server sends them as a member): they show as "You", with their own photo, are
/// never marked mutual, and a tap goes to their own Profile tab.
public struct CircleMemberDisplay: Equatable, Sendable {
    public let isMe: Bool
    /// "You", or the member's name (list rows).
    public let name: String
    /// "You", or the first name (under the face).
    public let label: String
    public let avatarURL: String?
    public let initial: String
    public let showsMutual: Bool
    public let tap: CircleFaceTap
    /// What VoiceOver reads: "Ben Wilson, 7 nights together, mutual" or "You, 7 nights together".
    public let accessibilityLabel: String

    /// `isOwnCircle`: the circle is the signed-in person's own (nobody is mutual there).
    /// `myAvatarURL` / `myInitial`: the signed-in person's own photo and initial, when known.
    public init(member: CircleMember, myId: String?, isOwnCircle: Bool,
                myAvatarURL: String? = nil, myInitial: String? = nil) {
        let me = myId.map { $0.lowercased() == member.userId.lowercased() } ?? false
        isMe = me
        name = me ? "You" : member.shownName
        label = me ? "You" : member.firstName
        avatarURL = me ? (myAvatarURL ?? member.avatarUrl) : member.avatarUrl
        let own = myInitial.flatMap { $0.isEmpty ? nil : String($0.prefix(1)).uppercased() }
        initial = me ? (own ?? String(member.shownName.prefix(1)).uppercased())
            : String(member.shownName.prefix(1)).uppercased()
        showsMutual = !me && !isOwnCircle && member.isMutual
        tap = me ? .showOwnProfile : .pushProfile
        let nights = ProfileV2Copy.nightsTogether(member.nightsTogether)
        accessibilityLabel = [name, nights, showsMutual ? "mutual" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Copy

public enum ProfileV2Copy {
    /// "Your circle" or "Ben's circle".
    public static func circleHeading(isOwn: Bool, firstName: String) -> String {
        isOwn ? "Your circle" : "\(firstName)\u{2019}s circle"
    }

    /// The grey line beside the heading.
    public static func circleSubheading(isOwn: Bool) -> String {
        isOwn ? "From who you\u{2019}re tagged with" : "From who they\u{2019}re tagged with"
    }

    /// Your own circle with nobody in it yet.
    public static let emptyOwnCircle = "Tag friends on your nights and your circle shows up here"

    /// Under the web.
    public static let tapHint = "Tap a face to see their circle"

    /// "1 night together", "7 nights together".
    public static func nightsTogether(_ n: Int) -> String {
        n == 1 ? "1 night together" : "\(n) nights together"
    }

    /// The private bubble: "+2 private".
    public static func privateBubble(_ n: Int) -> String { "+\(n) private" }

    /// What a tap on the private bubble says. One line, nothing more.
    public static func privateExplanation(_ n: Int) -> String {
        n == 1 ? "1 person in this circle keeps their profile private"
            : "\(n) people in this circle keep their profile private"
    }

    /// On a friend's profile: "You and Ben · 3 weekends in a row" (2 or more weekends), else
    /// "You and Ben · 4 nights together" (1 or more nights), else nothing at all. A no-break space
    /// keeps the number with its word, so big text never wraps as "3" / "weekends in a row".
    public static func youAnd(name: String, weekendStreak: Int, nightsTogether: Int) -> String? {
        if weekendStreak >= 2 { return "You and \(name) · \(weekendStreak)\u{00A0}weekends in a row" }
        if nightsTogether >= 1 {
            let nights = nightsTogether == 1 ? "1\u{00A0}night" : "\(nightsTogether)\u{00A0}nights"
            return "You and \(name) · \(nights) together"
        }
        return nil
    }

    /// The web for VoiceOver: "Your circle: Ben, Maya and Sam, and 2 private people".
    public static func webSummary(isOwn: Bool, firstName: String, memberNames: [String], privateCount: Int) -> String {
        var parts: [String] = []
        if !memberNames.isEmpty { parts.append(listed(memberNames)) }
        if privateCount > 0 { parts.append(privateCount == 1 ? "1 private person" : "\(privateCount) private people") }
        return "\(circleHeading(isOwn: isOwn, firstName: firstName)): " + parts.joined(separator: ", and ")
    }

    /// A face for VoiceOver: "Ben Wilson, 14 nights together, mutual".
    public static func faceLabel(_ member: CircleMember) -> String {
        [member.shownName, nightsTogether(member.nightsTogether), member.isMutual ? "mutual" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// The sheet a tap on a line opens: "Ben and Maya".
    public static func pairTitle(_ a: String, _ b: String) -> String { "\(a) and \(b)" }

    /// Over the gallery: "128 photos from 42 nights".
    public static func galleryLine(photos: Int, nights: Int) -> String {
        "\(photos == 1 ? "1 photo" : "\(photos) photos") from \(nights == 1 ? "1 night" : "\(nights) nights")"
    }

    /// "Ben", "Ben and Maya", "Ben, Maya and Sam".
    static func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}

// MARK: - Nights tab and Gallery

/// Every ranked night, newest first by stored date; nights on the same day keep the ranking's
/// order. The #1 is just one of them (no hero on this tab).
public func profileTimelineNightIds(rankedIds: [String], dates: [String: String]) -> [String] {
    var seen = Set<String>()
    let unique = rankedIds.filter { seen.insert($0).inserted }
    return unique.enumerated().sorted { a, b in
        let da = dates[a.element] ?? "", db = dates[b.element] ?? ""
        return da != db ? da > db : a.offset < b.offset
    }.map(\.element)
}

/// One night's photos for the gallery.
public struct GalleryNight: Equatable, Sendable {
    public let nightId: String
    /// Stored "yyyy-MM-dd".
    public let date: String
    public let title: String
    public let photoURLs: [String]

    public init(nightId: String, date: String, title: String, photoURLs: [String]) {
        self.nightId = nightId
        self.date = date
        self.title = title
        self.photoURLs = photoURLs
    }
}

/// One square in the gallery.
public struct GalleryPhoto: Equatable, Hashable, Identifiable, Sendable {
    public let url: String
    public let nightId: String
    public let date: String
    public let title: String
    public var id: String { url }
}

/// Every photo from the nights given, newest night first (same-day nights keep the order given),
/// each night's photos in their own order (cover first), each URL once.
public func profileGallery(_ nights: [GalleryNight]) -> [GalleryPhoto] {
    let ordered = nights.enumerated().sorted { a, b in
        a.element.date != b.element.date ? a.element.date > b.element.date : a.offset < b.offset
    }.map(\.element)
    var seen = Set<String>()
    var out: [GalleryPhoto] = []
    for night in ordered {
        for url in night.photoURLs where !url.isEmpty && seen.insert(url).inserted {
            out.append(GalleryPhoto(url: url, nightId: night.nightId, date: night.date, title: night.title))
        }
    }
    return out
}
