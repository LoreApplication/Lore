import Foundation

// "Your web grows with you" (Ben and Noah's web tiers pick, Dec 19; web-tiers mockup):
//
// - Four sizes by the people you've had 1+ nights with: Two of you (0–1), Your table (2–4), Your
//   orbit (5–14) and Your sky (15+). The lines are `algo_params` rows (`WebTierThresholds`).
// - The app never shows a count, a level or a progress bar, and the web never steps back down:
//   the highest tier you've seen is kept (`WebTierMark`, `users.web_tier_seen`).
// - Your profile is one scroll, nights first at every size (`ProfileSectionOrder`).
// - After logging, the rank comes first and the web sits small under it, with one line about the
//   night (`WebMoment`). A new tier shows there, once, in about 2 seconds.
// - Importers get one skippable "Your web, from 40 nights" and no unlocks (`WebImportMoment`).
//
// Pure logic: the app draws it (PeopleWebView.swift, WebMomentViews.swift).

// MARK: - Tiers

public enum WebTier: Int, CaseIterable, Comparable, Sendable {
    case twoOfYou = 1, table, orbit, sky

    public static func < (a: WebTier, b: WebTier) -> Bool { a.rawValue < b.rawValue }

    /// A stored value (`web_tier_seen`), or nil for anything that isn't a tier.
    public init?(stored: Int?) {
        guard let stored, let tier = WebTier(rawValue: stored) else { return nil }
        self = tier
    }

    /// The names live in the code and in the arrival line, never as a label on screen.
    public var name: String {
        switch self {
        case .twoOfYou: return "Two of you"
        case .table: return "Your table"
        case .orbit: return "Your orbit"
        case .sky: return "Your sky"
        }
    }

    /// The line when the web arrives at this size. Two of you is where everyone starts.
    public var arrivalLine: String? {
        switch self {
        case .twoOfYou: return nil
        case .table: return "It\u{2019}s a table now"
        case .orbit: return "It\u{2019}s an orbit now"
        case .sky: return "Your whole sky"
        }
    }
}

/// Where the tiers start, by people with 1+ nights together. From `algo_params`
/// (`web_tier_2`, `web_tier_3`, `web_tier_4`; supabase/migrations/20261220120001_web_tiers.sql),
/// `standard` until those rows are there or when they can't be read.
public struct WebTierThresholds: Equatable, Sendable {
    /// Your table from this many people.
    public let table: Int
    /// Your orbit (people on rings) from this many.
    public let orbit: Int
    /// Your sky from this many.
    public let sky: Int

    public static let standard = WebTierThresholds(table: 2, orbit: 5, sky: 15)

    public static let tableKey = "web_tier_2"
    public static let orbitKey = "web_tier_3"
    public static let skyKey = "web_tier_4"
    public static let keys = [tableKey, orbitKey, skyKey]

    /// Kept in order whatever the rows say: a table from 2 to 50 people, and each tier after the
    /// one before it.
    public init(table: Int, orbit: Int, sky: Int) {
        let t = min(50, max(2, table))
        let o = min(200, max(t + 1, orbit))
        self.table = t
        self.orbit = o
        self.sky = min(500, max(o + 1, sky))
    }

    /// From `algo_params` rows (key → value). A missing or unusable value keeps the standard one.
    public init(algoParams: [String: Double]) {
        let s = WebTierThresholds.standard
        func int(_ key: String, _ fallback: Int) -> Int {
            guard let v = algoParams[key], v.isFinite, abs(v) < 1_000_000 else { return fallback }
            return Int(v.rounded())
        }
        self.init(table: int(Self.tableKey, s.table), orbit: int(Self.orbitKey, s.orbit), sky: int(Self.skyKey, s.sky))
    }

    /// From a PostgREST reply to `algo_params?key=in.(...)&select=key,value`. Anything else: `standard`.
    public static func from(algoParamsResponse data: Data) -> WebTierThresholds {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return .standard }
        var params: [String: Double] = [:]
        for row in rows {
            guard let key = row["key"] as? String, keys.contains(key) else { continue }
            if let n = row["value"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                params[key] = n.doubleValue
            } else if let s = row["value"] as? String, let d = Double(s) {
                params[key] = d
            }
        }
        return WebTierThresholds(algoParams: params)
    }

    /// The tier for this many people.
    public func tier(count: Int) -> WebTier {
        if count >= sky { return .sky }
        if count >= orbit { return .orbit }
        if count >= table { return .table }
        return .twoOfYou
    }
}

extension PeopleWeb {
    /// The people a tier counts: everyone with 1+ nights together, on Lore or not, private or
    /// not. Never you, and never someone you follow with no nights yet.
    /// `withYou`: on someone else's web you're one of their people.
    public static func tierPeople(_ rows: [PeopleRow], withYou: Bool = false) -> [PeopleRow] {
        var seen = Set<String>()
        return rows.filter { (withYou || $0.kind != .you) && $0.nightsTogether >= 1 && seen.insert($0.id.lowercased()).inserted }
    }

    /// The tier for these people, before the high-water mark.
    public static func tier(people rows: [PeopleRow], thresholds: WebTierThresholds = .standard) -> WebTier {
        thresholds.tier(count: tierPeople(rows).count)
    }

    /// The size of someone else's web: it grows with their people, you among them, as yours does with
    /// yours. With nobody to show but private accounts, their one bubble has its ring.
    public static func friendTier(people rows: [PeopleRow], thresholds: WebTierThresholds = .standard) -> WebTier {
        let count = tierPeople(rows, withYou: true).count
        return count == 0 ? .sky : thresholds.tier(count: count)
    }

    /// How your own web is drawn: at your tier. With nobody on a night yet, the people you follow go
    /// round the outer ring of the sky; the smaller webs only hold people with nights, so they'd draw
    /// you alone.
    public static func ownTier(_ tier: WebTier, people rows: [PeopleRow]) -> WebTier {
        tierPeople(rows).isEmpty && !rows.isEmpty ? .sky : tier
    }

    /// `thresholds.tier(count:)`.
    public static func tier(count: Int, thresholds: WebTierThresholds = .standard) -> WebTier {
        thresholds.tier(count: count)
    }
}

// MARK: - Never back down

/// The highest tier you've seen (`users.web_tier_seen`, with this phone's copy as the fallback).
/// Deleting a night never takes a ring away, and an unlock shows once.
public enum WebTierMark {
    /// What the web shows: the tier your people make, or the highest you've seen if that's more.
    public static func shown(computed: WebTier, seen: Int?) -> WebTier {
        max(computed, WebTier(stored: seen) ?? .twoOfYou)
    }

    /// The mark after showing `tier`: never lower than it was.
    public static func raised(_ seen: Int?, to tier: WebTier) -> Int {
        max(WebTier(stored: seen)?.rawValue ?? 0, tier.rawValue)
    }

    /// The server's copy and this phone's: the higher one (either may be missing).
    public static func merged(local: Int?, server: Int?) -> Int? {
        let a = WebTier(stored: local)?.rawValue, b = WebTier(stored: server)?.rawValue
        switch (a, b) {
        case let (x?, y?): return max(x, y)
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return nil
        }
    }

    /// The tier tonight unlocks: the tier after tonight when it's past both the tier before
    /// tonight and the highest seen. Nil otherwise (including a night that only repeats a tier
    /// you'd already reached). A night that jumps two tiers unlocks only the last.
    public static func unlock(before: WebTier, after: WebTier, seen: Int?) -> WebTier? {
        after > shown(computed: before, seen: seen) ? after : nil
    }

    /// After an import: the computed tier is set directly, and every tier under it counts as seen,
    /// so nothing replays later.
    public static func afterImport(computed: WebTier, seen: Int?) -> Int {
        raised(seen, to: computed)
    }
}

// MARK: - Your profile, nights first

public enum ProfileSection: Equatable, Sendable {
    /// Your #1 card (the shelf).
    case topNight
    /// Your top 10 as a card list under your #1.
    case topTenList
    /// Your top 10 as a strip under the header.
    case topTenStrip
    case people
    case nights
}

public enum ProfileSectionOrder {
    /// One scroll, nights first at every size; People moves up as the web fills.
    /// - Two of you: your #1, your top 10, your nights, then People as one small card.
    /// - Your table: your #1, your top 10, People, then your nights.
    /// - Your orbit and your sky: the top 10 strip under the header, People, then your nights.
    /// Nobody with a night together: no People at all. No nights yet: no #1 and no top 10.
    public static func sections(tier: WebTier, hasPeople: Bool, hasNights: Bool) -> [ProfileSection] {
        var out: [ProfileSection]
        switch tier {
        case .twoOfYou: out = [.topNight, .topTenList, .nights, .people]
        case .table: out = [.topNight, .topTenList, .people, .nights]
        case .orbit, .sky: out = [.topTenStrip, .people, .nights]
        }
        if !hasPeople { out.removeAll { $0 == .people } }
        if !hasNights { out.removeAll { $0 == .topNight || $0 == .topTenList || $0 == .topTenStrip } }
        return out
    }
}

// MARK: - Layouts for the smaller webs

extension PeopleWeb {
    /// Your table: a small cluster close around you. The closest is `near` from you and `max` across,
    /// everyone else between that and `far` and `min` (points at scale 1).
    static let table = (near: 64.0, far: 84.0, min: 34.0, max: 50.0, start: -60.0)
    /// Your orbit: the sky's rings, drawn a little smaller.
    static let orbitRadii: [Double] = [65, 109, 146]
    /// From the middle of your orbit to its top edge, before `pad`.
    static let orbitReach = 150.0
    /// Two of you: you and your one face sit this far either side of the middle, the face 50 wide.
    public static let pairOffset = 62.0
    public static let pairDiameter = 50.0
    /// Two of you: the web's height at scale 1.
    public static let pairHeight = 150.0

    /// The web at `tier`, `width` wide. Your sky is `layout(people:privateCount:width:density:)`;
    /// the smaller ones only hold people with 1+ nights together (no follows with no nights yet)
    /// and are drawn at `scale` (1 on the profile; the page after logging draws them smaller):
    /// - Two of you: you left of the middle, your closest one face right of it, a line between.
    /// - Your table: a small cluster (no ring drawn) from 60° left of the top, nearer and bigger for
    ///   more nights.
    /// - Your orbit: the same rings as your sky, a little smaller; only the ones with someone on them.
    /// `pad`: room around the faces (24 unless given). `height`: two of
    /// you only (150 × scale unless given).
    public static func layout(people input: [PeopleRow], tier: WebTier, width: Double, scale: Double = 1,
                              pad: Double? = nil, height: Double? = nil,
                              density: PeopleWebDensity = .standard, withYou: Bool = false) -> PeopleWebLayout {
        if tier == .sky {
            return layout(people: input, privateCount: 0, width: width, density: density)
        }
        let w = width.isFinite ? min(max(width, 0), 440) : 0
        let sc = scale.isFinite && scale > 0 ? scale : 1
        let everyone = PeopleList.ranked(tierPeople(input, withYou: withYou))
        if tier == .twoOfYou {
            let h = height ?? pairHeight * sc
            let c = CirclePoint(x: w / 2, y: h / 2 - 8 * sc)
            let you = CirclePoint(x: c.x - pairOffset * sc, y: c.y)
            let nodes = everyone.prefix(1).map {
                PeopleWebNode(id: $0.id, ring: .outer, center: CirclePoint(x: c.x + pairOffset * sc, y: c.y),
                              diameter: pairDiameter * sc, angle: 0)
            }
            return PeopleWebLayout(side: w, scale: sc, center: you, centerDiameter: centerDiameter * sc,
                                   ringRadii: [0, 0, 0], nodes: Array(nodes), bubbles: [],
                                   hiddenIds: everyone.dropFirst(1).map(\.id), tier: tier, height: h)
        }
        if tier == .orbit {
            let half = orbitReach * sc + (pad ?? 24)
            // A narrow screen draws the rings smaller rather than off its edges.
            let fit = min(sc, w / 2 / (orbitRadii[2] + bubbleDiameter / 2))
            return ringLayout(ordered(everyone), side: w, scale: fit, centre: CirclePoint(x: w / 2, y: half - 8),
                              radii: orbitRadii, density: density, tier: tier, height: 2 * half)
        }
        let half = (table.far + table.min / 2) * sc + (pad ?? 24)
        let c = CirclePoint(x: w / 2, y: half - 8)
        // As many as fit side by side; past that, "More" at the top opens the list.
        let cap = min(density.maxFaces, capacity(radius: table.near, widest: table.max))
        let needsMore = everyone.count > cap
        let shown = Array(everyone.prefix(needsMore ? max(0, cap - 1) : cap))
        let hidden = everyone.dropFirst(shown.count).map(\.id)
        let most = shown.first?.nightsTogether ?? 0
        let step = 360 / Double(max(shown.count + (needsMore ? 1 : 0), 1))
        func point(_ angle: Double, _ radius: Double) -> CirclePoint {
            let a = angle * .pi / 180
            return CirclePoint(x: c.x + radius * sc * cos(a), y: c.y + radius * sc * sin(a))
        }
        var bubbles: [PeopleWebBubble] = []
        if needsMore {
            bubbles.append(PeopleWebBubble(kind: .more, count: hidden.count, center: point(-90, table.far),
                                           diameter: bubbleDiameter * sc, angle: -90))
        }
        // Everyone at their own distance; they turn together, so they never meet.
        let nodes = shown.enumerated().map { i, p -> PeopleWebNode in
            let angle = needsMore ? -90 + step * Double(i + 1) : table.start + step * Double(i)
            let close = closeness(nights: p.nightsTogether, most: most)
            return PeopleWebNode(id: p.id, ring: .forCloseness(close),
                                 center: point(angle, table.far + (table.near - table.far) * close),
                                 diameter: (table.min + (table.max - table.min) * close) * sc, angle: angle)
        }
        return PeopleWebLayout(side: w, scale: sc, center: c, centerDiameter: centerDiameter * sc,
                               ringRadii: [0, 0, 0], nodes: nodes, bubbles: bubbles, hiddenIds: hidden,
                               tier: tier, height: 2 * half)
    }

    /// The most rings a tier draws: none for two of you or a table. Your orbit and your sky draw the
    /// ones with someone on them (`PeopleWebLayout.visibleRings`).
    public static func drawnRings(_ tier: WebTier) -> Int { tier >= .orbit ? 3 : 0 }
}

extension PeopleWebOrbit {
    /// Seconds per full turn for the smaller webs: 300 for a table, 240 for your orbit. Two of
    /// you stays still.
    public static let tablePeriod = 300.0
    public static let orbitPeriod = 240.0

    /// How far a ring has turned at `tier` after `t` seconds, in degrees, clockwise.
    public static func turn(ring: PeopleRing, tier: WebTier, at t: Double) -> Double {
        guard t.isFinite, t > 0 else { return 0 }
        switch tier {
        case .sky: return turn(ring: ring, at: t)
        case .orbit: return (360 * t / orbitPeriod).truncatingRemainder(dividingBy: 360)
        case .table: return (360 * t / tablePeriod).truncatingRemainder(dividingBy: 360)
        case .twoOfYou: return 0
        }
    }
}

// MARK: - After logging: the web under the rank

/// Someone on your nights, as this phone counts them: an account ("u:<id>") or a name not on Lore
/// ("n:<whoKey>").
public struct WebPerson: Equatable, Sendable {
    public let key: String
    /// "Sam": what the line says.
    public let name: String
    public let nights: Int
    public let lastDate: String?
    public let userId: String?
    public let avatarUrl: String?

    public init(key: String, name: String, nights: Int, lastDate: String? = nil, userId: String? = nil,
                avatarUrl: String? = nil) {
        self.key = key
        self.name = name
        self.nights = max(0, nights)
        self.lastDate = lastDate
        self.userId = userId
        self.avatarUrl = avatarUrl
    }

    /// As a web row.
    public var row: PeopleRow {
        PeopleRow(id: key, userId: userId, name: name, avatarUrl: avatarUrl,
                  kind: userId == nil ? .notOnLore : .lore, nightsTogether: nights, lastNightAt: lastDate)
    }
}

/// One of tonight's people, before counting.
public struct WebNightPerson: Equatable, Sendable {
    public let key: String
    public let name: String
    public let userId: String?
    public let avatarUrl: String?

    public init(key: String, name: String, userId: String? = nil, avatarUrl: String? = nil) {
        self.key = key
        self.name = name
        self.userId = userId
        self.avatarUrl = avatarUrl
    }

    /// An account tagged on the night.
    public static func account(_ f: SBFriend) -> WebNightPerson {
        WebNightPerson(key: "u:" + f.id.lowercased(), name: profileFirstWord(whoName(of: f)), userId: f.id,
                       avatarUrl: f.avatarUrl)
    }

    /// A name in the typed person (not on Lore).
    public static func name(_ name: String) -> WebNightPerson {
        WebNightPerson(key: "n:" + whoKey(name), name: profileFirstWord(name))
    }

    /// Everyone on a night: its tagged accounts, then the names not on Lore (`WhoPeople`).
    public static func everyone(person: String, tagged: [SBFriend]) -> [WebNightPerson] {
        let who = WhoPeople(person: person, tagged: tagged)
        return who.tagged.map { Self.account($0) } + who.pending.filter { !whoKey($0).isEmpty }.map { Self.name($0) }
    }
}

private func profileFirstWord(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.split(separator: " ").first.map(String.init) ?? t
}

public enum WebTally {
    /// Everyone on these nights with how many nights each was on, by key. Each person counts once
    /// a night.
    public static func people(_ nights: [(date: String, people: [WebNightPerson])]) -> [String: WebPerson] {
        var out: [String: WebPerson] = [:]
        for night in nights {
            var seen = Set<String>()
            for p in night.people where !p.key.isEmpty && seen.insert(p.key).inserted {
                let old = out[p.key]
                let last = [old?.lastDate, night.date].compactMap { $0 }.filter { !$0.isEmpty }.max()
                out[p.key] = WebPerson(key: p.key, name: old?.name ?? p.name, nights: (old?.nights ?? 0) + 1,
                                       lastDate: last, userId: old?.userId ?? p.userId,
                                       avatarUrl: old?.avatarUrl ?? p.avatarUrl)
            }
        }
        return out
    }

    /// Your nights on this phone, counted: who you tagged on each and the names not on Lore in
    /// its "with" text. `excluding`: a night to leave out (tonight, before it's counted).
    public static func people(evenings: [Evening], nightTags: [String: [NightTag]],
                              excluding: String? = nil) -> [String: WebPerson] {
        let skip = excluding?.lowercased()
        return people(evenings.filter { $0.id.lowercased() != skip }.map { ev in
            (date: ev.date, people: WebNightPerson.everyone(person: ev.person, tagged: (nightTags[ev.id] ?? []).map(\.friend)))
        })
    }

    /// `before` with tonight added.
    public static func adding(_ tonight: [WebNightPerson], date: String, to before: [String: WebPerson]) -> [String: WebPerson] {
        var out = before
        var seen = Set<String>()
        for p in tonight where !p.key.isEmpty && seen.insert(p.key).inserted {
            let old = out[p.key]
            let last = [old?.lastDate, date].compactMap { $0 }.filter { !$0.isEmpty }.max()
            out[p.key] = WebPerson(key: p.key, name: old?.name ?? p.name, nights: (old?.nights ?? 0) + 1,
                                   lastDate: last, userId: old?.userId ?? p.userId, avatarUrl: old?.avatarUrl ?? p.avatarUrl)
        }
        return out
    }
}

/// What the page after logging says under the rank. One line and one line under it at most.
public struct WebMoment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Tonight took the web to a new tier: the ring draws in.
        case newTier(WebTier)
        /// Someone new joined the web.
        case joined
        /// Someone moved to a closer ring (your orbit and your sky only).
        case movedCloser
        /// The same people again.
        case same
        /// Nobody else: no web, and where the night sits in your nights.
        case solo
    }

    public let kind: Kind
    public let title: String
    public let subtitle: String?
    /// The tier the web is drawn at before tonight, and after (never lower than before).
    public let tierBefore: WebTier
    public let tierAfter: WebTier
    /// Everyone on the web before tonight and after, closest first.
    public let peopleBefore: [WebPerson]
    public let peopleAfter: [WebPerson]
    /// Tonight's people (the only names on the small web), and who of them is new.
    public let tonightKeys: [String]
    public let joinedKeys: [String]

    /// Solo nights have no web.
    public var showsWeb: Bool { kind != .solo }
    /// A new tier gets the room and the 2-second draw; any other night keeps the web small.
    public var isUnlock: Bool { if case .newTier = kind { return true } else { return false } }
    /// The tier to keep as seen once this has shown.
    public var markTier: WebTier { tierAfter }

    /// Builds the moment. `before`: your people before tonight; `tonight`: who was there.
    /// Importing: nil, always (importers get one moment at the end, `WebImportMoment`).
    /// Priority: a new tier, then someone joined, then someone moved closer, then the same people.
    public static func make(before: [String: WebPerson], tonight rawTonight: [WebNightPerson], date: String,
                            thresholds: WebTierThresholds = .standard, seen: Int?,
                            importing: Bool = false) -> WebMoment? {
        guard !importing else { return nil }
        var keys = Set<String>()
        let tonight = rawTonight.filter { !$0.key.isEmpty && keys.insert($0.key).inserted }
        let after = WebTally.adding(tonight, date: date, to: before)
        let computedBefore = thresholds.tier(count: before.values.filter { $0.nights >= 1 }.count)
        let computedAfter = thresholds.tier(count: after.values.filter { $0.nights >= 1 }.count)
        let shownBefore = WebTierMark.shown(computed: computedBefore, seen: seen)
        let shownAfter = max(shownBefore, computedAfter)
        let unlock = WebTierMark.unlock(before: computedBefore, after: computedAfter, seen: seen)
        let joined = tonight.filter { before[$0.key] == nil }
        let returning = tonight.filter { before[$0.key] != nil }
        func closest(_ list: [WebNightPerson]) -> WebPerson? {
            list.compactMap { after[$0.key] }.enumerated()
                .max { a, b in a.element.nights != b.element.nights ? a.element.nights < b.element.nights : a.offset > b.offset }?
                .element
        }
        let names = { (list: [WebNightPerson]) in WebMomentCopy.names(list.map(\.name)) }

        // Who tonight took to a nearer ring than they were on.
        func movedIn() -> [WebNightPerson] {
            let old = PeopleWeb.rings(before.mapValues(\.nights), tier: shownAfter)
            let new = PeopleWeb.rings(after.mapValues(\.nights), tier: shownAfter)
            return returning.filter { p in
                guard let was = old[p.key], let now = new[p.key] else { return false }
                return now < was
            }
        }

        let kind: Kind
        let title: String
        var subtitle: String?
        if tonight.isEmpty {
            kind = .solo
            title = WebMomentCopy.soloTitle
            subtitle = WebMomentCopy.soloSubtitle
        } else if let unlock {
            kind = .newTier(unlock)
            title = unlock.arrivalLine ?? ""
            let others = ordered(before).map(\.name)
            subtitle = WebMomentCopy.unlockSubtitle(unlock, joined: names(joined), others: others)
        } else if !joined.isEmpty {
            kind = .joined
            title = "\(names(joined)) joined your web"
            subtitle = closest(returning).map { WebMomentCopy.youAnd($0.name, nights: $0.nights) }
        } else if shownAfter >= .orbit, let moved = closest(movedIn()) {
            kind = .movedCloser
            title = "\(moved.name) moved closer"
            subtitle = WebMomentCopy.youAnd(moved.name, nights: moved.nights)
        } else {
            kind = .same
            title = "Another one with \(names(tonight))"
            if tonight.count == 1, let p = after[tonight[0].key] {
                subtitle = PeopleListCopy.nightsTogether(p.nights)
            } else {
                subtitle = closest(tonight).map { WebMomentCopy.youAnd($0.name, nights: $0.nights) }
            }
        }
        return WebMoment(kind: kind, title: title, subtitle: subtitle, tierBefore: shownBefore, tierAfter: shownAfter,
                         peopleBefore: ordered(before), peopleAfter: ordered(after),
                         tonightKeys: tonight.map(\.key), joinedKeys: joined.map(\.key))
    }

    /// Closest first: most nights, then the latest night, then the name.
    public static func ordered(_ people: [String: WebPerson]) -> [WebPerson] {
        people.values.filter { $0.nights >= 1 }.sorted { a, b in
            if a.nights != b.nights { return a.nights > b.nights }
            if (a.lastDate ?? "") != (b.lastDate ?? "") { return (a.lastDate ?? "") > (b.lastDate ?? "") }
            if a.name != b.name { return a.name < b.name }
            return a.key < b.key
        }
    }
}

extension PeopleWebCopy {
    /// Under your own web on the profile: what being closer means.
    /// `privateCount`: the private ones, which a smaller web has no bubble for.
    public static func tierCaption(_ tier: WebTier, privateCount: Int = 0) -> String {
        // Two of you: one face, nothing to compare.
        let line = tier == .twoOfYou ? nil : "closer means more nights together"
        return [line, privateCount > 0 ? "and \(privateCount) private" : nil].compactMap { $0 }.joined(separator: "\n")
    }

    /// The small button beside the heading: the other way to see the same people. Yours and everyone
    /// else's profile say the same.
    public static func switchTitle(showsList: Bool) -> String { showsList ? webTitle : listTitle }
    public static func switchHint(showsList: Bool) -> String {
        showsList ? "Shows the same people as a web" : "Shows the same people as a list"
    }
}

public enum WebMomentCopy {
    public static let soloTitle = "A night of your own"
    public static let soloSubtitle = "Where it sits in your nights"

    /// "Sam", "Sam and Ben", "Sam, Ben and Ava", "Sam, Ben, Ava and 2 more".
    public static func names(_ list: [String]) -> String {
        let n = list.filter { !$0.isEmpty }
        switch n.count {
        case 0: return ""
        case 1: return n[0]
        case 2, 3: return n.dropLast().joined(separator: ", ") + " and " + n[n.count - 1]
        default: return n.prefix(3).joined(separator: ", ") + " and \(n.count - 3) more"
        }
    }

    /// "You and Sam: 12 nights".
    public static func youAnd(_ name: String, nights: Int) -> String {
        "You and \(name): \(PeopleListCopy.nights(nights))"
    }

    /// The line under a new tier's title.
    /// - Your table: "Jake joined you and Sam" (everyone already there), or "Jake and Ava joined you".
    /// - Your orbit: "Ben joined, and everyone found a place around you".
    /// - Your sky: "Noor joined. Closer to the middle means more nights together".
    public static func unlockSubtitle(_ tier: WebTier, joined: String, others: [String]) -> String? {
        guard !joined.isEmpty else { return nil }
        switch tier {
        case .twoOfYou: return nil
        case .table:
            return others.isEmpty ? "\(joined) joined you" : "\(joined) joined you and \(names(others))"
        case .orbit: return "\(joined) joined, and everyone found a place around you"
        case .sky: return "\(joined) joined. Closer to the middle means more nights together"
        }
    }
}

// MARK: - The rank, first

public enum RankMomentCopy {
    /// "saved · Sat, Dec 19" over the night's title.
    public static func savedLine(date: String) -> String {
        let day = RankFunCopy.savedDateLine(date: date, stopCount: 0)
        return day.isEmpty ? "saved" : "saved · \(day)"
    }

    /// "of your nights" under the big rank.
    public static let ofYourNights = "of your nights"

    /// What VoiceOver reads for the whole page: "Saved. WV Holiday Bar Crawl, number 2 of your
    /// nights, just under Summer Friday at Westlight. It's a table now. Jake joined you and Sam."
    public static func pageLabel(title: String, position: Int, justUnder: String?, moment: WebMoment?) -> String {
        var out = "Saved. \(title), number \(position) of your nights"
        if let justUnder { out += ", \(justUnder)" }
        out += "."
        if let moment {
            out += " \(moment.title)."
            if let sub = moment.subtitle { out += " \(sub)." }
        }
        return out
    }

    /// "just under Summer Friday at Westlight": the night ranked one above. Nil for a #1.
    public static func justUnder(_ title: String?) -> String? {
        guard let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return "just under \(t)"
    }

    /// "9.4 · just under Summer Friday at Westlight", the score first. Nil when there's neither.
    public static func detailLine(score: String?, justUnder: String?) -> String? {
        let parts = [score, justUnder].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The numbers the rank counts through into place: "#7, #6, … #2", at most `steps` before it,
    /// never past your number of nights. Just the rank when there's nothing to count.
    public static func countSteps(position: Int, total: Int, steps: Int = 5) -> [Int] {
        guard position >= 1 else { return [position] }
        let start = max(position, min(max(total, position), position + max(0, steps)))
        return Array(stride(from: start, through: position, by: -1))
    }

    /// A solo night's neighbours in your nights: the one above, this one, and the one below, as
    /// positions. Only ones that exist.
    public static func neighbours(position: Int, total: Int) -> [Int] {
        [position - 1, position, position + 1].filter { $0 >= 1 && $0 <= total }
    }
}

// MARK: - Importers

/// One moment after bringing in past nights: "Your web, from 40 nights". Skippable from the first
/// frame, no unlocks, and the tier is set directly.
public enum WebImportMoment {
    public static func title(nights: Int) -> String { "Your web, from \(PeopleListCopy.nights(nights))" }
    public static let kicker = "your nights, all in"
    public static let subtitle = "Everyone you\u{2019}ve been out with. Closer means more nights together."
    public static let topLabel = "your #1 so far"
    public static let skip = "Skip"
    public static let next = "Continue"

    /// Whether it shows: once, after at least one night came in, with someone on those nights.
    public static func shows(keptNights: Int, people: Int, alreadyShown: Bool) -> Bool {
        keptNights >= 1 && people >= 1 && !alreadyShown
    }
}
