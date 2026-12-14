import Foundation

// The shared night page: what the people tagged on a night add to it. Their photos go in the
// night's one photo grid, labelled by who added them; a missing stop goes on the route ("Added by
// Ben"); each person's lore line shows as an attributed quote. Contributions only add: nobody
// edits what someone else added; the night's owner can remove any of it, and authors their own.
//
// Server: `shared_night_contributions` and friends in
// supabase/migrations/20261213210000_shared_night_contributions.sql (a migration PR for Ben to
// apply). Until it is applied the read fails as a missing function, and the page shows none of
// this. Mockup: mockups/lore/sheet-shared-night.png.

/// The longest line, as the phone counts characters: the same as the owner's own lore line
/// (`LoreLine.maxLength` on claude/lore-line). The server allows 280 so an emoji it counts as
/// several code points never fails a save the phone allowed.
public let nightContributionLineMax = 120
/// Hours before this belong to the night before: 7 AM, as on main (#195). Kept here too so the
/// route and the starters read the same on a branch that hasn't merged #195 yet.
let contributionNightEndHour = 7

/// Per person per night, as the server caps them.
public let nightContributionPhotoMax = 30
public let nightContributionStopMax = 10

/// How the signed-in person is on the night.
public enum NightContributionRole: String, Decodable, Equatable {
    /// Started it: can remove anything on it.
    case owner
    /// Tagged on it: can add photos, a stop and a line, and remove their own.
    case tagged
    /// Follows the owner: reads only.
    case viewer
}

/// `shared_night_contributions(p_night_id)`.
public struct NightContributions: Decodable, Equatable {
    public let nightId: String
    public let ownerId: String
    public let role: NightContributionRole
    /// The owner's own line (`nights.lore_line`), when that column exists and has one.
    public let ownerLine: String?
    /// Every photo on the night, the owner's too, oldest first.
    public let photos: [NightContribPhoto]
    public let lines: [NightContribLine]
    public let stops: [NightContribStop]
    /// How many people a nudge from you would reach now (0 unless you've ranked it).
    public let nudgeable: Int

    public init(nightId: String, ownerId: String, role: NightContributionRole, ownerLine: String? = nil,
                photos: [NightContribPhoto] = [], lines: [NightContribLine] = [],
                stops: [NightContribStop] = [], nudgeable: Int = 0) {
        self.nightId = nightId
        self.ownerId = ownerId
        self.role = role
        self.ownerLine = ownerLine
        self.photos = photos
        self.lines = lines
        self.stops = stops
        self.nudgeable = nudgeable
    }

    enum CodingKeys: String, CodingKey {
        case role, photos, lines, stops, nudgeable
        case nightId = "night_id"
        case ownerId = "owner_id"
        case ownerLine = "owner_line"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nightId = try c.decode(String.self, forKey: .nightId)
        ownerId = try c.decode(String.self, forKey: .ownerId)
        role = (try? c.decode(NightContributionRole.self, forKey: .role)) ?? .viewer
        ownerLine = try c.decodeIfPresent(String.self, forKey: .ownerLine)
        photos = try c.decodeIfPresent([NightContribPhoto].self, forKey: .photos) ?? []
        lines = try c.decodeIfPresent([NightContribLine].self, forKey: .lines) ?? []
        stops = try c.decodeIfPresent([NightContribStop].self, forKey: .stops) ?? []
        nudgeable = try c.decodeIfPresent(Int.self, forKey: .nudgeable) ?? 0
    }

    /// Photos someone other than the owner added.
    public var contributedPhotos: [NightContribPhoto] {
        photos.filter { $0.userId.lowercased() != ownerId.lowercased() }
    }

    /// You've added something (a photo, your line or a stop).
    public var iHaveAdded: Bool {
        guard role == .tagged else { return false }
        return photos.contains(where: \.mine) || lines.contains(where: \.mine) || stops.contains(where: \.mine)
    }

    /// Your line, to edit it.
    public var myLine: NightContribLine? { lines.first(where: \.mine) }

    /// How many photos you can still add.
    public var photosLeft: Int { max(0, nightContributionPhotoMax - photos.filter(\.mine).count) }
}

public struct NightContribPhoto: Decodable, Equatable, Identifiable {
    public let id: String
    public let url: String
    public let stopId: String?
    public let userId: String
    /// Display name, else username, of who added it.
    public let name: String
    public let mine: Bool
    public let canRemove: Bool

    public init(id: String, url: String, stopId: String? = nil, userId: String, name: String,
                mine: Bool = false, canRemove: Bool = false) {
        self.id = id
        self.url = url
        self.stopId = stopId
        self.userId = userId
        self.name = name
        self.mine = mine
        self.canRemove = canRemove
    }

    enum CodingKeys: String, CodingKey {
        case id, url, name, mine
        case stopId = "stop_id"
        case userId = "user_id"
        case canRemove = "can_remove"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        stopId = try c.decodeIfPresent(String.self, forKey: .stopId)
        userId = try c.decode(String.self, forKey: .userId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        canRemove = try c.decodeIfPresent(Bool.self, forKey: .canRemove) ?? false
    }
}

public struct NightContribLine: Decodable, Equatable, Identifiable {
    public let id: String
    public let userId: String
    public let name: String
    public let body: String
    public let mine: Bool
    public let canRemove: Bool

    public init(id: String, userId: String, name: String, body: String, mine: Bool = false,
                canRemove: Bool = false) {
        self.id = id
        self.userId = userId
        self.name = name
        self.body = body
        self.mine = mine
        self.canRemove = canRemove
    }

    enum CodingKeys: String, CodingKey {
        case id, name, body, mine
        case userId = "user_id"
        case canRemove = "can_remove"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        body = try c.decode(String.self, forKey: .body)
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        canRemove = try c.decodeIfPresent(Bool.self, forKey: .canRemove) ?? false
    }
}

public struct NightContribStop: Decodable, Equatable, Identifiable {
    public let id: String
    public let userId: String
    /// Who added it.
    public let name: String
    /// The place: "Joe's Pizza".
    public let place: String
    public let area: String?
    public let timeMinutes: Int?
    public let mine: Bool
    public let canRemove: Bool

    public init(id: String, userId: String, name: String, place: String, area: String? = nil,
                timeMinutes: Int? = nil, mine: Bool = false, canRemove: Bool = false) {
        self.id = id
        self.userId = userId
        self.name = name
        self.place = place
        self.area = area
        self.timeMinutes = timeMinutes
        self.mine = mine
        self.canRemove = canRemove
    }

    enum CodingKeys: String, CodingKey {
        case id, name, place, area, mine
        case userId = "user_id"
        case timeMinutes = "time_minutes"
        case canRemove = "can_remove"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        place = try c.decode(String.self, forKey: .place)
        area = try c.decodeIfPresent(String.self, forKey: .area)
        timeMinutes = try c.decodeIfPresent(Int.self, forKey: .timeMinutes)
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        canRemove = try c.decodeIfPresent(Bool.self, forKey: .canRemove) ?? false
    }
}

/// What a contribution is, for removing it (`remove_shared_night_contribution`'s p_kind).
public enum NightContributionKind: String, Equatable {
    case photo, line, stop
}

// MARK: - Who added it

/// The label on a photo in the grid and after a line: "You" for yours, else a first name.
public func contributorLabel(name: String, mine: Bool) -> String {
    if mine { return "You" }
    let first = firstWord(name)
    return first.isEmpty ? "Someone" : first
}

/// The grid labels each photo only when more than one person added photos; a grid of one
/// person's photos needs no names.
public func contributionGridShowsLabels(_ photos: [NightContribPhoto]) -> Bool {
    Set(photos.map { $0.userId.lowercased() }).count > 1
}

/// "14 from all 4" next to "Photos" when several people added; just the count otherwise.
public func contributionPhotoCountDetail(_ photos: [NightContribPhoto]) -> String? {
    let people = Set(photos.map { $0.userId.lowercased() }).count
    guard people > 1 else { return nil }
    return "from \(people == 2 ? "both of you" : "all \(people)")"
}

/// "— Sam" under a line; "— You" under yours.
public func contributionLineAttribution(_ line: NightContribLine) -> String {
    "\u{2014} \(contributorLabel(name: line.name, mine: line.mine))"
}

// MARK: - Add yours

/// "You were there. Add yours": shown to someone tagged on the night until they add something.
/// The owner adds through the night's own •••; a follower can't add.
public func showsAddYours(_ contributions: NightContributions?) -> Bool {
    guard let c = contributions, c.role == .tagged else { return false }
    return !c.iHaveAdded
}

/// The banner's line under "You were there. Add yours". An invitation, never "yours is missing"
/// (docs/emotion-guardrails.md, Who was there / shared night).
public func addYoursLine(_ contributions: NightContributions, ownerName: String) -> String {
    let others = Set(contributions.photos.filter { !$0.mine }.map { $0.userId.lowercased() })
        .union(contributions.lines.filter { !$0.mine }.map { $0.userId.lowercased() })
    let owner = firstWord(ownerName)
    if others.count > 1 {
        return "It's filling in. What do you remember?"
    }
    return owner.isEmpty ? "What do you remember?" : "\(owner) started it. What do you remember?"
}

/// What a tagged person can add, in the sheet's order.
public enum AddYoursItem: String, CaseIterable, Equatable {
    case photos, line, stop

    public var title: String {
        switch self {
        case .photos: return "Photos"
        case .line: return "Your line"
        case .stop: return "A stop we missed"
        }
    }

    public var detail: String {
        switch self {
        case .photos: return "They go in the night's photos, with your name on them."
        case .line: return "One line you'll all remember."
        case .stop: return "Shows on the route as added by you."
        }
    }
}

/// The note at the bottom of the Add yours sheet.
public func addYoursFootnote(ownerName: String) -> String {
    let owner = firstWord(ownerName)
    let who = owner.isEmpty ? "Whoever started the night" : owner
    return "Only people who can see this night see what you add. \(who) can remove anything on it. You can always remove your own."
}

// MARK: - Your line

/// The line as typed: one line (breaks become spaces), at most `nightContributionLineMax`
/// characters. Spaces are kept so typing between words still works.
public func contributionLineTyped(_ text: String) -> String {
    var out = ""
    for ch in text {
        out.append(ch.isNewline ? " " : ch)
        if out.count == nightContributionLineMax { break }
    }
    return out
}

/// The line as saved, or nil (empty, or only spaces): one line, trimmed, capped.
public func contributionLineSaved(_ text: String) -> String? {
    let one = singleLineText(text).trimmingCharacters(in: .whitespacesAndNewlines)
    let capped = String(one.prefix(nightContributionLineMax)).trimmingCharacters(in: .whitespacesAndNewlines)
    return capped.isEmpty ? nil : capped
}

/// "51/120" under the field.
public func contributionLineCounter(_ text: String) -> String {
    "\(min(text.count, nightContributionLineMax))/\(nightContributionLineMax)"
}

/// Starters above the field, from the night itself, most specific first; at most four.
/// `endMinutes`: the last stop's time. `stops`: the route's names. `friends`: first names tagged.
public func contributionLineStarters(endMinutes: Int?, stops: [String], friends: [String]) -> [String] {
    var out: [String] = []
    // After 2 AM is late enough to be a story.
    if let end = endMinutes, end >= 2 * 60, end < contributionNightEndHour * 60 {
        out.append("Out until \(routeStartTime(end)) because\u{2026}")
    }
    if let stop = stops.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
        out.append("At \(stop), \u{2026}")
    }
    if let friend = friends.first(where: { !$0.isEmpty }) {
        out.append("\(friend)\u{2026}")
    }
    out.append("Quote of the night: \u{201C}")
    return Array(out.prefix(4))
}

// MARK: - The shared route

/// One row of the route: one of the night's own stops (by its index in the owner's order), or a
/// stop someone tagged added.
public enum SharedRouteItem: Equatable {
    case own(Int)
    case added(NightContribStop)
}

/// The owner's stops in their order, with added stops placed by time on the night's timeline
/// (after-midnight times sort after the evening). An added stop with no time goes last. Own
/// stops never move.
public func sharedRoute(ownTimes: [Int?], added: [NightContribStop]) -> [SharedRouteItem] {
    func key(_ m: Int) -> Int { m < contributionNightEndHour * 60 ? m + 24 * 60 : m }
    let timed = added.filter { $0.timeMinutes != nil }
        .enumerated()
        .sorted { a, b in
            let ka = key(a.element.timeMinutes!), kb = key(b.element.timeMinutes!)
            return ka != kb ? ka < kb : a.offset < b.offset
        }
        .map { $0.element }
    var out: [SharedRouteItem] = []
    var next = 0
    for (i, t) in ownTimes.enumerated() {
        if let t {
            while next < timed.count, key(timed[next].timeMinutes!) < key(t) {
                out.append(.added(timed[next]))
                next += 1
            }
        }
        out.append(.own(i))
    }
    out += timed[next...].map { SharedRouteItem.added($0) }
    out += added.filter { $0.timeMinutes == nil }.map { SharedRouteItem.added($0) }
    return out
}

/// An added stop's grey line: "2:30 AM · Greenwich Village · Added by Ben".
public func addedStopMeta(_ stop: NightContribStop) -> String {
    let area = stop.area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let by = stop.mine ? "Added by you" : "Added by \(contributorLabel(name: stop.name, mine: false))"
    return [stop.timeMinutes.map(routeStartTime) ?? "", area, by]
        .filter { !$0.isEmpty }.joined(separator: nightMetaSeparator)
}

// MARK: - Removing

/// The confirm before removing: "Remove Sam's photo?" and what happens.
public func removeContributionPrompt(kind: NightContributionKind, authorName: String,
                                     mine: Bool) -> (title: String, message: String) {
    let thing: String
    switch kind {
    case .photo: thing = "photo"
    case .line: thing = "line"
    case .stop: thing = "stop"
    }
    if mine {
        return (title: "Remove your \(thing)?", message: "It goes from the night for everyone.")
    }
    let who = contributorLabel(name: authorName, mine: false)
    return (title: "Remove \(who)'s \(thing)?",
            message: "It goes from your night for everyone. \(who) isn't told.")
}

// MARK: - Errors

/// A short reason for a failed add, from the server's error text.
public func contributionErrorMessage(_ serverText: String) -> String {
    let t = serverText.lowercased()
    if t.contains("photo_limit") { return "That's the most photos one person can add to a night (\(nightContributionPhotoMax))." }
    if t.contains("stop_limit") { return "That's the most stops one person can add to a night (\(nightContributionStopMax))." }
    if t.contains("not_tagged") || t.contains("not_on_this_night") {
        return "You're no longer tagged on this night, so you can't add to it."
    }
    if t.contains("line_too_long") { return "That line is too long. Keep it to one line." }
    return "Couldn't add it. Try again."
}
