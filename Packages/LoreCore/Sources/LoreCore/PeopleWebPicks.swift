import Foundation

// The People web picks Ben and Noah approved (Dec 19, people-web v3 mockup):
//
// 1. A tap on a face opens a big card over the page; a tap off it closes it (the app's view).
// 2. The rings turn slowly, all clockwise, on every web (`PeopleWebOrbit`). Reduce Motion: still.
// 3. "You and Ben" lists your nights together newest first (`PeopleNightsOrder`).
// 5. Your own web puts the count under a face from 2 nights together ("Ben 12", `PeopleWebCopy.faceCount`).
// 6. Your closest ~15 (`PeopleWebDensity`, tunable in `algo_params`). One-night people fade as you
//    log more. Never a number for the size of a web, and nobody is ever faded to themselves.
// 7. A face with no profile photo shows a photo from your latest night together that has one
//    (`PeopleFacePhoto`), else the colour and initial.
//
// Also the bug from the 40-person web: names sat under their faces whatever was there, and ran
// into the next ring. `PeopleWebLabels` puts each name on a clear side, or steps it out.

// MARK: - Density

/// How full the web gets, and how one-night people fade. Read from `algo_params` (the
/// `people_web_*` rows, supabase/migrations/20261219120000_people_web_density.sql) so it can be
/// tuned without a release; `standard` until those rows are there or when they can't be read.
public struct PeopleWebDensity: Equatable, Sendable {
    /// At most this many faces on the web: your closest. Everyone else is behind "More".
    public let maxFaces: Int
    /// One-night people stay at full strength until you've logged this many nights...
    public let fadeStartNights: Int
    /// ...and are at `fadedOpacity` from this many on, in a straight line between.
    public let fadeEndNights: Int
    /// The faintest a one-night face gets. Never 0: they're still there and still tappable.
    public let fadedOpacity: Double

    public static let standard = PeopleWebDensity(maxFaces: 15, fadeStartNights: 10, fadeEndNights: 30,
                                                  fadedOpacity: 0.4)

    /// The `algo_params` keys, in the order the migration adds them.
    public static let maxFacesKey = "people_web_max_faces"
    public static let fadeStartKey = "people_web_fade_start_nights"
    public static let fadeEndKey = "people_web_fade_end_nights"
    public static let fadedOpacityKey = "people_web_faded_opacity"
    public static let keys = [maxFacesKey, fadeStartKey, fadeEndKey, fadedOpacityKey]

    /// Kept in a sane range whatever a row says: 5 to 40 faces, the fade ending after it starts,
    /// and a faded face no fainter than 0.15.
    public init(maxFaces: Int, fadeStartNights: Int, fadeEndNights: Int, fadedOpacity: Double) {
        self.maxFaces = min(40, max(5, maxFaces))
        let start = min(10_000, max(0, fadeStartNights))
        self.fadeStartNights = start
        self.fadeEndNights = max(start + 1, min(10_000, fadeEndNights))
        self.fadedOpacity = fadedOpacity.isFinite ? min(1, max(0.15, fadedOpacity)) : PeopleWebDensity.standardOpacity
    }

    private static let standardOpacity = 0.4

    /// From `algo_params` rows (key → value). A missing or unusable value keeps the standard one.
    public init(algoParams: [String: Double]) {
        let s = PeopleWebDensity.standard
        func int(_ key: String, _ fallback: Int) -> Int {
            // `Int` of a huge number crashes.
            guard let v = algoParams[key], v.isFinite, abs(v) < 1_000_000 else { return fallback }
            return Int(v.rounded())
        }
        let opacity = algoParams[PeopleWebDensity.fadedOpacityKey].flatMap { $0.isFinite ? $0 : nil } ?? s.fadedOpacity
        self.init(maxFaces: int(PeopleWebDensity.maxFacesKey, s.maxFaces),
                  fadeStartNights: int(PeopleWebDensity.fadeStartKey, s.fadeStartNights),
                  fadeEndNights: int(PeopleWebDensity.fadeEndKey, s.fadeEndNights),
                  fadedOpacity: opacity)
    }

    /// From a PostgREST reply to `algo_params?key=in.(...)&select=key,value`: a JSON array of
    /// `{"key": ..., "value": ...}`, the value a number or a numeric string. Anything else:
    /// `standard`.
    public static func from(algoParamsResponse data: Data) -> PeopleWebDensity {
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
        return PeopleWebDensity(algoParams: params)
    }

    /// How strongly a face shows: 1, or less for someone with one night (or none yet) once the
    /// web's owner has logged `fadeStartNights`. Never faded: you, on someone else's web (nobody
    /// is faded to themselves), and anyone with 2 or more nights.
    public func opacity(for row: PeopleRow, loggedNights: Int) -> Double {
        if row.kind == .you || row.nightsTogether >= 2 { return 1 }
        let logged = max(0, loggedNights)
        guard logged > fadeStartNights else { return 1 }
        let t = min(1, Double(logged - fadeStartNights) / Double(fadeEndNights - fadeStartNights))
        return 1 - t * (1 - fadedOpacity)
    }
}

// MARK: - Orbit

/// The slow turn: one full turn takes 260 s on the inner ring, 220 on the middle and 190 on the
/// outer, all clockwise, on your web and on friends' webs alike (Ben and Noah's pick). Faces on
/// one ring never move relative to each other, so they never touch while turning.
public enum PeopleWebOrbit {
    /// Seconds per full turn, inner to outer.
    public static let periods: [Double] = [260, 220, 190]

    /// How far a ring has turned after `t` seconds, in degrees, 0 to 360. Positive is clockwise
    /// on screen (y grows downward). 0 for a bad or negative time.
    public static func turn(ring: PeopleRing, at t: Double) -> Double {
        guard t.isFinite, t > 0 else { return 0 }
        return (360 * t / periods[ring.rawValue]).truncatingRemainder(dividingBy: 360)
    }

    /// Whether the web turns at all: not with Reduce Motion, not in Low Power Mode, not with
    /// VoiceOver (it would move what's under the finger), and not while a card is open.
    public static func isTurning(reduceMotion: Bool, lowPower: Bool, voiceOver: Bool, cardOpen: Bool) -> Bool {
        !reduceMotion && !lowPower && !voiceOver && !cardOpen
    }
}

// MARK: - Names that keep clear

/// Which side of its face a name sits on.
public enum PeopleLabelSide: String, CaseIterable, Sendable {
    case below, above, right, left, belowLeft, belowRight, aboveLeft, aboveRight
}

/// A name to place: whose face, and how big the text is (the app measures it).
public struct PeopleLabelInput: Equatable, Sendable {
    public let id: String
    public let width: Double
    public let height: Double
    /// Two lines or a lock under the face ("Maya" over "Invite", a private account): a little
    /// more room below.
    public let roomy: Bool

    public init(id: String, width: Double, height: Double, roomy: Bool = false) {
        self.id = id
        self.width = max(0, width.isFinite ? width : 0)
        self.height = max(0, height.isFinite ? height : 0)
        self.roomy = roomy
    }
}

/// Where a name went: its centre, relative to its face's centre, and the side. `hidden`: nowhere
/// was clear this moment, so it steps out until there's room.
public struct PeopleLabelSpot: Equatable, Sendable {
    public let side: PeopleLabelSide
    public let dx: Double
    public let dy: Double
    public let hidden: Bool
}

/// An axis-aligned box, for names.
public struct PeopleRect: Equatable, Sendable {
    public let minX, minY, maxX, maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
    }

    public func intersects(_ o: PeopleRect) -> Bool {
        minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY
    }

    /// Whether a circle reaches into it.
    public func touches(_ c: CirclePoint, radius: Double) -> Bool {
        let nx = max(minX, min(c.x, maxX)), ny = max(minY, min(c.y, maxY))
        return ((nx - c.x) * (nx - c.x) + (ny - c.y) * (ny - c.y)).squareRoot() < radius
    }
}

/// Puts each name under its face when that's clear; if not above, beside or on a diagonal, and it
/// keeps the side it had while it can. With no room anywhere it steps out for a moment. No name
/// touches another name, a face, a bubble, a lock or the middle.
public enum PeopleWebLabels {
    /// The box a name takes on `side` of a face.
    public static func rect(for label: PeopleLabelInput, side: PeopleLabelSide, center: CirclePoint,
                            diameter d: Double, scale: Double, hasBadge: Bool) -> (PeopleRect, Double, Double) {
        let w = label.width, h = label.height
        let low = (label.roomy ? 14 : 8) * scale
        let dg = d / 2 * 0.78 + 4
        let offset: (x: Double, y: Double)
        switch side {
        case .below: offset = (0, d / 2 + low + h / 2)
        case .above: offset = (0, -(d / 2 + 5 + h / 2))
        case .right: offset = (d / 2 + 7 + w / 2 + (hasBadge ? 8 : 0), -1)
        case .left: offset = (-(d / 2 + 7 + w / 2), -1)
        case .belowRight: offset = (dg + w / 2 - 6, dg + h / 2 - 2)
        case .belowLeft: offset = (-(dg + w / 2 - 6), dg + h / 2 - 2)
        case .aboveRight: offset = (dg + w / 2 - 6, -(dg + h / 2 - 2))
        case .aboveLeft: offset = (-(dg + w / 2 - 6), -(dg + h / 2 - 2))
        }
        let dx = offset.x, dy = offset.y
        let r = PeopleRect(minX: center.x + dx - w / 2 - 1.5, minY: center.y + dy - h / 2 - 1,
                           maxX: center.x + dx + w / 2 + 1.5, maxY: center.y + dy + h / 2 + 1)
        return (r, dx, dy)
    }

    /// The order names are placed in: inner ring first, bigger faces first.
    static let tryOrder: [PeopleLabelSide] = [.below, .above, .right, .left, .belowLeft, .belowRight,
                                              .aboveLeft, .aboveRight]

    /// The id of the "private" caption under a friend's "+3 private" bubble, as a label.
    public static let privateCaptionId = "people.private"

    /// Every name's spot on `layout` (as it is this moment), and the private bubble's caption's
    /// (`privateCaptionId`). `locked`: faces with a lock on them. `previous`: the sides names had
    /// last time, kept while they're clear. `height`: the drawn height (the square plus room for
    /// names under the lowest faces).
    public static func place(_ labels: [PeopleLabelInput], on layout: PeopleWebLayout, locked: Set<String>,
                             turning: Bool, height: Double,
                             previous: [String: PeopleLabelSide] = [:]) -> [String: PeopleLabelSpot] {
        let scale = layout.scale
        func badge(_ center: CirclePoint, _ d: Double) -> CirclePoint {
            PeopleWeb.badgeCenter(center: center, diameter: d, scale: scale, webCenter: layout.center, turning: turning)
        }
        let badgeR = PeopleWeb.badgeDiameter * scale / 2 + 2.5
        var circles: [(id: String, c: CirclePoint, r: Double)] = [("center", layout.center, layout.centerDiameter / 2 + 3)]
        // What gets a name: every face, and the private bubble.
        var targets: [(id: String, ring: PeopleRing, center: CirclePoint, diameter: Double, badge: Bool)] = []
        for n in layout.nodes {
            let isLocked = locked.contains(n.id)
            circles.append((n.id, n.center, n.diameter / 2 + 2.5))
            if isLocked { circles.append((n.id, badge(n.center, n.diameter), badgeR)) }
            targets.append((n.id, n.ring, n.center, n.diameter, isLocked))
        }
        for b in layout.bubbles {
            let id = b.kind == .privateAccounts ? privateCaptionId : "bubble.more"
            circles.append((id, b.center, b.diameter / 2 + 2.5))
            if b.kind == .privateAccounts {
                circles.append((id, badge(b.center, b.diameter), badgeR))
                targets.append((id, .outer, b.center, b.diameter, true))
            }
        }

        let byId = Dictionary(labels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = targets.filter { byId[$0.id] != nil }.sorted { a, b in
            if a.ring != b.ring { return a.ring < b.ring }
            if a.diameter != b.diameter { return a.diameter > b.diameter }
            return a.id < b.id
        }
        var placed: [PeopleRect] = []
        var out: [String: PeopleLabelSpot] = [:]
        for target in order {
            guard let label = byId[target.id] else { continue }
            var sides = tryOrder
            if let kept = previous[target.id], let i = sides.firstIndex(of: kept) {
                sides.remove(at: i)
                sides.insert(kept, at: 0)
            }
            var pick: PeopleLabelSpot?
            var fallback: PeopleLabelSpot?
            for side in sides {
                let (r, dx, dy) = rect(for: label, side: side, center: target.center, diameter: target.diameter,
                                       scale: scale, hasBadge: target.badge)
                let hitsCircle = circles.contains { $0.id != target.id && r.touches($0.c, radius: $0.r) }
                let hitsName = placed.contains { $0.intersects(r) }
                let outside = r.minX < -4 || r.maxX > layout.side + 4 || r.minY < 0 || r.maxY > height
                if !hitsCircle && !hitsName && !outside {
                    pick = PeopleLabelSpot(side: side, dx: dx, dy: dy, hidden: false)
                    placed.append(r)
                    break
                }
                if fallback == nil { fallback = PeopleLabelSpot(side: side, dx: dx, dy: dy, hidden: true) }
            }
            out[target.id] = pick ?? fallback
        }
        return out
    }
}

// MARK: - Faces without a profile photo

/// One night a face could take its photo from.
public struct PeopleNightPhoto: Equatable, Sendable {
    public let nightId: String
    /// "yyyy-MM-dd".
    public let date: String
    public let title: String
    /// The night's cover (its first photo, cover first). Nil: no photos.
    public let photoURL: String?

    public init(nightId: String, date: String, title: String = "", photoURL: String?) {
        self.nightId = nightId
        self.date = date
        self.title = title
        let url = photoURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.photoURL = (url?.isEmpty ?? true) ? nil : url
    }
}

/// What a face shows.
public enum PeopleFace: Equatable, Sendable {
    /// Their profile photo.
    case avatar(String)
    /// No profile photo: a photo from your latest night together that has one, in a circle.
    case nightPhoto(url: String, nightId: String)
    /// Neither: their colour and initial (a dashed face for someone not on Lore).
    case initial
}

public enum PeopleFacePhoto {
    /// Their profile photo when they have one. Else, for someone on Lore (or you, on someone
    /// else's web), the cover of the latest night together that has a photo. Never for a private
    /// account you don't follow or someone not on Lore: they keep their lock or dashed face.
    public static func face(for row: PeopleRow, nights: [PeopleNightPhoto]) -> PeopleFace {
        if let url = row.avatarUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            return .avatar(url)
        }
        guard row.kind == .lore || row.kind == .you else { return .initial }
        guard let night = latestWithPhoto(nights), let url = night.photoURL else { return .initial }
        return .nightPhoto(url: url, nightId: night.nightId)
    }

    /// The newest night (by date, then the order given) with a photo.
    public static func latestWithPhoto(_ nights: [PeopleNightPhoto]) -> PeopleNightPhoto? {
        newest(nights.filter { $0.photoURL != nil })
    }

    /// The newest night, by date, then the order given.
    public static func newest(_ nights: [PeopleNightPhoto]) -> PeopleNightPhoto? {
        PeopleNightsOrder.newestFirst(nights, date: { $0.date }).first
    }

    /// Nights grouped by who was on them (lowercased account ids), from nights you can open: your
    /// own nights and who you tagged, or a friend's posted nights and who they tagged. `photos`
    /// is each night's photos, cover first.
    public static func nightsByPerson(_ nights: [(id: String, date: String, title: String, tagged: [String])],
                                      photos: [String: [String]]) -> [String: [PeopleNightPhoto]] {
        var out: [String: [PeopleNightPhoto]] = [:]
        for night in nights {
            let photo = PeopleNightPhoto(nightId: night.id, date: night.date, title: night.title,
                                         photoURL: photos[night.id]?.first)
            var seen = Set<String>()
            for person in night.tagged {
                let key = person.lowercased()
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                out[key, default: []].append(photo)
            }
        }
        return out
    }
}

// MARK: - Nights together, newest first

public enum PeopleNightsOrder {
    /// Newest first by date ("yyyy-MM-dd", anything after the day ignored); nights with no date
    /// last; the same date keeps the order given. "You and Ben" lists your nights this way, so
    /// its first row is the night the card calls the latest.
    public static func newestFirst<T>(_ items: [T], date: (T) -> String) -> [T] {
        items.enumerated().sorted { a, b in
            let da = String(date(a.element).prefix(10)), db = String(date(b.element).prefix(10))
            if da.isEmpty != db.isEmpty { return !da.isEmpty }
            if da != db { return da > db }
            return a.offset < b.offset
        }.map(\.element)
    }
}

// MARK: - Words

extension PeopleWebCopy {
    /// Nights together needed before your own web shows the count under a face ("Ben 12").
    public static let countMinNights = 2

    /// The count under a face, or nil. Only on your own web, only from 2 nights together, and
    /// never for someone not on Lore (their face says Invite).
    public static func faceCount(_ row: PeopleRow, isOwn: Bool) -> Int? {
        guard isOwn, row.kind == .lore || row.kind == .privateAccount,
              row.nightsTogether >= countMinNights else { return nil }
        return row.nightsTogether
    }

    /// The name under a face: "Ben", "You", or "Ben 12" on your own web.
    public static func faceLabel(_ row: PeopleRow, isOwn: Bool) -> String {
        let name = row.kind == .you ? "You" : row.firstName
        return faceCount(row, isOwn: isOwn).map { "\(name) \($0)" } ?? name
    }

    /// Under a not-on-Lore face: "Invite", or "invited" once an invite is out (the mockup's
    /// "Rae · invited").
    public static func inviteLine(_ row: PeopleRow) -> String { row.invited ? "invited" : invite }

    /// The card's buttons.
    public static let viewProfile = "View full profile"
    public static let seeNights = "See nights"
    public static let invite = "Invite"
    public static let closeCard = "Close"

    /// Under the card's photo: "From WV Holiday Bar Crawl · Dec 12". Nil without a title or date.
    public static func photoCaption(_ night: PeopleNightPhoto) -> String? {
        let title = night.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = shortDate(night.date)
        switch (title.isEmpty ? nil : title, date) {
        case let (t?, d?): return "From \(t) · \(d)"
        case let (t?, nil): return "From \(t)"
        case let (nil, d?): return "From \(d)"
        default: return nil
        }
    }
}

// MARK: - Ring names

/// Each ring's name ("5+ nights", "2–4 nights", "1 night") sits flat on its own band, as near
/// straight up as it's clear of faces and names (the people-web v3 mockup's `ringLabelSpots`).
/// While the web turns it stays put and fades when a face or a name passes over it. A ring with
/// no clear spot goes in the key under the web instead.
public enum PeopleWebRingLabels {
    public static let words = ["5+ nights", "2\u{2013}4 nights", "1 night"]
    /// The mockup's size for a ring's name (DM Mono 9.5): about 6.2 pt a character, 13 tall.
    public static func width(_ word: String) -> Double { Double(word.count) * 6.2 + 6 }
    public static let height = 13.0

    /// What a ring's name must keep clear of: every face and bubble (4 pt round it) and every
    /// shown name.
    static func blockers(_ layout: PeopleWebLayout, names: [String: PeopleLabelSpot],
                         labels: [PeopleLabelInput], locked: Set<String>)
        -> (discs: [(c: CirclePoint, r: Double)], rects: [PeopleRect]) {
        var discs = layout.nodes.map { (c: $0.center, r: $0.diameter / 2 + 4) }
        discs += layout.bubbles.map { (c: $0.center, r: $0.diameter / 2 + 4) }
        let byId = Dictionary(labels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var rects: [PeopleRect] = []
        for node in layout.nodes {
            guard let spot = names[node.id], !spot.hidden, let input = byId[node.id] else { continue }
            rects.append(PeopleWebLabels.rect(for: input, side: spot.side, center: node.center,
                                              diameter: node.diameter, scale: layout.scale,
                                              hasBadge: locked.contains(node.id)).0)
        }
        return (discs, rects)
    }

    /// The box a ring's name takes, centred on `point`.
    public static func rect(ring: Int, at point: CirclePoint) -> PeopleRect {
        let w = width(words[ring]), h = height
        return PeopleRect(minX: point.x - w / 2, minY: point.y - h / 2, maxX: point.x + w / 2, maxY: point.y + h / 2)
    }

    /// Where each ring's name goes on the still web, or nil when no stretch of its band is clear.
    public static func spots(on layout: PeopleWebLayout, names: [String: PeopleLabelSpot],
                             labels: [PeopleLabelInput], locked: Set<String> = []) -> [CirclePoint?] {
        let (discs, rects) = blockers(layout, names: names, labels: labels, locked: locked)
        func hits(_ x: Double, _ y: Double) -> Bool {
            let p = CirclePoint(x: x, y: y)
            if discs.contains(where: { p.distance(to: $0.c) < $0.r + 3 }) { return true }
            return rects.contains { x > $0.minX - 3 && x < $0.maxX + 3 && y > $0.minY - 3 && y < $0.maxY + 3 }
        }
        return layout.ringRadii.indices.map { i -> CirclePoint? in
            guard i < words.count else { return nil }
            let r = layout.ringRadii[i], w = width(words[i])
            for k in 0...180 {
                for a in (k == 0 ? [-90.0] : [-90.0 - Double(k), -90.0 + Double(k)]) {
                    let rad = a * .pi / 180
                    let x = layout.center.x + r * cos(rad), y = layout.center.y + r * sin(rad)
                    var clear = true
                    for u in stride(from: -0.5, through: 0.5, by: 0.25) where clear {
                        for v in [-0.5, 0, 0.5] where clear {
                            if hits(x + u * w, y + v * height) { clear = false }
                        }
                    }
                    if clear { return CirclePoint(x: x, y: y) }
                }
            }
            return nil
        }
    }

    /// Whether a face, a bubble or a name is over a ring's name this moment (it fades out).
    public static func isCovered(ring: Int, at point: CirclePoint, on layout: PeopleWebLayout,
                                 names: [String: PeopleLabelSpot], labels: [PeopleLabelInput],
                                 locked: Set<String> = []) -> Bool {
        let box = rect(ring: ring, at: point)
        let (discs, rects) = blockers(layout, names: names, labels: labels, locked: locked)
        return discs.contains { box.touches($0.c, radius: $0.r) } || rects.contains { $0.intersects(box) }
    }

    /// The rings the key under the web names: the ones with no spot on the web.
    public static func keyRings(_ spots: [CirclePoint?]) -> [Int] {
        spots.indices.filter { spots[$0] == nil }
    }
}

// MARK: - A friend's profile: your shared web first (people-core pick 2)

/// Someone on one of your nights together.
public struct PeopleSharedPerson: Equatable, Sendable {
    public let id: String
    public let name: String
    public let username: String
    public let avatarUrl: String?

    public init(id: String, name: String, username: String = "", avatarUrl: String? = nil) {
        self.id = id
        self.name = name
        self.username = username
        self.avatarUrl = avatarUrl
    }
}

/// One of your nights with a friend, and who was on it (as tagged).
public struct PeopleSharedNight: Equatable, Sendable {
    public let id: String
    public let people: [PeopleSharedPerson]

    public init(id: String, people: [PeopleSharedPerson]) {
        self.id = id
        self.people = people
    }
}

/// A friend's profile leads with "N nights together" and your shared web: the two of you in the
/// middle, and around you the people who came along on those nights, closer for more (counted on
/// those nights). No nights yet: the two of you a little apart, and the people you both go out
/// with on the middle ring.
public enum PeopleSharedWeb {
    /// The two faces in the middle, at the reference width: each 40, overlapping by 11 down and
    /// across, or 35 either side of the middle (with a dotted line between) when you have no
    /// nights together yet. The middle's tap target is 68.
    public static let pairFaceDiameter = 40.0
    public static let pairOffset = 11.0
    public static let apartOffset = 35.0
    public static let pairDiameter = 68.0
    /// No nights yet: the people you both go out with sit on the middle ring at this size.
    public static let apartFaceDiameter = 40.0
    /// The shared web is drawn 340 wide on the mockups' 393 pt phone.
    public static let drawnSide = 340.0

    /// The people on your nights together (never you or the friend), each counted once a night,
    /// as Lore rows for the web. The same night given twice counts once.
    public static func people(on nights: [PeopleSharedNight], me: String?, friend: String) -> [PeopleRow] {
        let skip = Set([me?.lowercased(), friend.lowercased()].compactMap { $0 })
        var counts: [String: Int] = [:]
        var who: [String: PeopleSharedPerson] = [:]
        var seenNights = Set<String>()
        for night in nights where seenNights.insert(night.id.lowercased()).inserted {
            var onThisNight = Set<String>()
            for p in night.people {
                let key = p.id.lowercased()
                guard !key.isEmpty, !skip.contains(key), onThisNight.insert(key).inserted else { continue }
                counts[key, default: 0] += 1
                if who[key] == nil || (who[key]?.name.isEmpty ?? true) { who[key] = p }
            }
        }
        return counts.compactMap { key, n -> PeopleRow? in
            guard let p = who[key] else { return nil }
            let name = p.name.trimmingCharacters(in: .whitespaces).isEmpty ? (p.username.isEmpty ? "Someone" : p.username) : p.name
            return PeopleRow(id: p.id, userId: p.id, username: p.username, name: name, avatarUrl: p.avatarUrl,
                             kind: .lore, nightsTogether: n)
        }
        .sorted { a, b in a.nightsTogether != b.nightsTogether ? a.nightsTogether > b.nightsTogether : a.name < b.name }
    }

    /// No nights together yet: the people you both go out with, evenly round the middle ring at
    /// 40 (from the middle ring's start), as many as fit with their names. No counts.
    public static func apartLayout(people input: [PeopleRow], width: Double) -> PeopleWebLayout {
        let side = width.isFinite ? min(max(width, 0), 440) : 0
        let scale = side / PeopleWeb.referenceSide
        let centre = CirclePoint(x: side / 2, y: side / 2)
        let radii = PeopleWeb.ringRadii.map { $0 * scale }
        let people = PeopleList.ranked(input, keepsNoNights: true)
        let shown = Array(people.prefix(PeopleWeb.capacity(ring: .middle, widest: apartFaceDiameter)))
        let step = 360 / Double(max(shown.count, 1))
        let nodes = shown.enumerated().map { i, p -> PeopleWebNode in
            let angle = PeopleWeb.startAngles[PeopleRing.middle.rawValue] + step * Double(i)
            let a = angle * .pi / 180
            return PeopleWebNode(id: p.id, ring: .middle,
                                 center: CirclePoint(x: centre.x + radii[1] * cos(a), y: centre.y + radii[1] * sin(a)),
                                 diameter: apartFaceDiameter * scale, angle: angle)
        }
        return PeopleWebLayout(side: side, scale: scale, center: centre, centerDiameter: pairDiameter * scale,
                               ringRadii: radii, nodes: nodes, bubbles: [], hiddenIds: people.dropFirst(shown.count).map(\.id))
    }

    /// Where your face and theirs go, from the middle: up-left and down-right, overlapping; or
    /// side by side, apart.
    public static func pairCenters(center: CirclePoint, scale: Double, apart: Bool) -> (you: CirclePoint, them: CirclePoint) {
        let off = (apart ? apartOffset : pairOffset) * scale
        let offY = apart ? 0 : off
        return (CirclePoint(x: center.x - off, y: center.y - offY), CirclePoint(x: center.x + off, y: center.y + offY))
    }
}

public enum PeopleSharedCopy {
    /// "you & sam", or "you & dana · no nights yet" (DM Mono, lowercase).
    public static func kicker(friendFirstName: String, nights: Int) -> String {
        let base = "you & \(friendFirstName.lowercased())"
        return nights > 0 ? base : base + " · no nights yet"
    }

    /// The same line before the nights have loaded: it doesn't say there are none.
    public static func waitingKicker(friendFirstName: String) -> String { kicker(friendFirstName: friendFirstName, nights: 1) }

    public static let loading = "Finding your nights together."
    public static let failed = "Couldn't load your nights together."

    /// "12 nights together", "1 night together".
    public static func title(nights: Int) -> String { PeopleListCopy.nightsTogether(nights) }

    /// "Ben", "Ben and Jake", "Ben, Jake and Ava"; past three, "Ben, Jake, Ava and more".
    public static func andList(_ names: [String]) -> String {
        let n = names.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        switch n.count {
        case 0: return ""
        case 1: return n[0]
        case 2: return "\(n[0]) and \(n[1])"
        case 3: return "\(n[0]), \(n[1]) and \(n[2])"
        default: return "\(n[0]), \(n[1]), \(n[2]) and more"
        }
    }

    /// No nights yet, with people in common: "You both go out with Ben and Jake". With nobody in
    /// common: "No nights together yet".
    public static func zeroTitle(mutualFirstNames: [String]) -> String {
        let list = andList(mutualFirstNames)
        return list.isEmpty ? PeopleListCopy.noNightsTogetherYet : "You both go out with \(list)"
    }

    /// Under the web with no nights yet.
    public static func zeroBody(friendFirstName: String) -> String {
        "Your nights with \(friendFirstName) will show up here."
    }

    /// The button with no nights yet: opens Log with them already tagged.
    public static func logWith(friendFirstName: String) -> String { "Log a night with \(friendFirstName)" }

    /// Your one night: "Dec 19 · your first with Jules".
    public static func firstWith(friendFirstName: String, date: String?) -> String {
        let first = "your first with \(friendFirstName)"
        return PeopleWebCopy.shortDate(date).map { "\($0) · \(first)" } ?? first
    }

    public static let seeAll = "See all"

    /// What VoiceOver reads for a face on the shared web: "Ben, 6 nights with you and Sam"; with
    /// no nights yet, just the name.
    public static func accessibilityLabel(_ row: PeopleRow, friendFirstName: String, apart: Bool) -> String {
        apart ? row.name : "\(row.name), \(PeopleListCopy.nights(row.nightsTogether)) with you and \(friendFirstName)"
    }

    /// The middle: "You and Sam, 12 nights together" or "You and Dana, no nights together yet".
    public static func centerLabel(friendFirstName: String, nights: Int) -> String {
        "You and \(friendFirstName), " + (nights > 0 ? PeopleListCopy.nightsTogether(nights) : "no nights together yet")
    }

    /// A night on the film strip: "WV Holiday Bar Crawl, Dec 19, you scored it 9.1".
    public static func tileLabel(title: String, date: String?, score: String?) -> String {
        var parts = [title.isEmpty ? "A night out" : title]
        if let d = PeopleWebCopy.shortDate(date) { parts.append(d) }
        if let score { parts.append("you scored it \(score)") }
        return parts.joined(separator: ", ")
    }

    /// "Sam’s top nights".
    public static func topNightsTitle(friendFirstName: String) -> String { "\(friendFirstName)\u{2019}s top nights" }
}
