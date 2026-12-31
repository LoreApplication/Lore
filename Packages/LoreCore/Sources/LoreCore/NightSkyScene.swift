import Foundation

// The sky over your night, as a picture: a small window onto the real sky over the night's last
// stop, drawn only behind the night's words, never on its photo (Noah, Dec 20: "Behind the text,
// not behind the photo"). Ported from the night-sky mockup (V4 "the print", card C1).
//
// The window is a sky chart, as you'd see it lying back and looking up: a stereographic
// projection with overhead toward the middle of the block, turned so the night's brightest thing
// (the Moon; if it's down, the brightest planet; else the best-known constellation) lands in the
// block's free corner (`NightSkySlot`). So the words always sit on sky, never on the ground, and
// every star is where it really was relative to the Moon. Nothing to tap, and nothing moves.

/// Which night page and share card the sky uses. One switch: Noah's final pick is pending
/// (V4 and C1 recommended; V2 and V3 are built and one value away).
public enum NightSkyVariant: String, CaseIterable, Equatable {
    /// V2 · sky header: a big sky up top with the name and the faces, then a shorter photo.
    case skyHeader
    /// V3 · sky card: a tall photo, then one rounded sky card with the name, score and faces.
    case skyCard
    /// V4 · the print: the photo as a print pinned to the night sky, the moon above it, the name
    /// under it.
    case print

    /// The night page's layout today.
    public static let current: NightSkyVariant = .print

    /// The moon's corner in this variant's sky block, in points from its top left (negative from
    /// the right or bottom), as the mockup places it.
    public var slot: NightSkySlot {
        switch self {
        case .skyHeader: return NightSkySlot(x: -50, y: 122)
        case .skyCard: return NightSkySlot(x: -44, y: 42)
        case .print: return NightSkySlot(x: 0.5, y: 32, xIsFraction: true)
        }
    }
}

/// Where the sky card (C1: the photo, then the name on the sky) aims its sky. The invite card draws
/// it too. Which card the app shares is `ShareCardStyle.standard`.
public enum NightSkyCardVariant {
    /// C1's moon sits low on the right, under the route.
    public static let c1Slot = NightSkySlot(x: -40, y: -70)
}

/// Where the hero (the Moon) sits in a sky block. Negative values count from the right or bottom
/// edge, as the mockup's `data-slot` does.
public struct NightSkySlot: Equatable {
    public var x: Double
    public var y: Double
    /// `x` is a fraction of the width (0.5 is the middle).
    public var xIsFraction: Bool

    public init(x: Double, y: Double, xIsFraction: Bool = false) {
        self.x = x
        self.y = y
        self.xIsFraction = xIsFraction
    }

    public func point(width: Double, height: Double) -> NightSkyPoint {
        let px = xIsFraction ? x * width : (x < 0 ? width + x : x)
        let py = y < 0 ? height + y : y
        return NightSkyPoint(x: px, y: py)
    }
}

public struct NightSkyPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A block of text on the sky (in the block's points): the sky is dimmed behind it.
public struct NightSkyPocket: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The soft rounded box drawn for this line: `pad` out at the sides, `0.6 * pad` above and
    /// below, with ends as round as the line is tall (the mockup's pockets).
    public func box(pad: Double) -> (x: Double, y: Double, width: Double, height: Double, radius: Double) {
        (x - pad, y - pad * 0.6, width + pad * 2, height + pad * 1.2, height / 2 + pad)
    }

    /// A block `lines` lines tall split into one pocket per line, as a browser draws them.
    public func lines(_ count: Int) -> [NightSkyPocket] {
        guard count > 1 else { return [self] }
        let h = height / Double(count)
        return (0..<count).map { NightSkyPocket(x: x, y: y + Double($0) * h, width: width, height: h) }
    }
}

/// The sky's inks: the block stays a dark night sky in light mode too (like an inset), so these
/// never change with the phone's appearance.
public enum NightSkyInk {
    /// Under everything.
    public static let base: UInt32 = 0x17141E
    /// The sky's radial gradient, overhead to the horizon, at 0, 0.55, 0.85 and 1.
    public static let gradient: [(UInt32, Double)] = [(0x110E17, 0), (0x18131F, 0.55), (0x221A28, 0.85), (0x2C2030, 1)]
    /// The pastel city glow along the horizon, left to right.
    public static let horizon: [UInt32] = [0xF9A8C9, 0xFFCBA4, 0xCDB4F6]
    public static let horizonOpacity = 0.16
    public static let horizonWidth = 46.0
    public static let horizonBlur = 14.0
    /// Constellation hairlines.
    public static let line: UInt32 = 0xF3EEE6
    /// Planets.
    public static let planet: UInt32 = 0xFFE9CF
    /// The Moon's dark and lit sides.
    public static let moonDark: UInt32 = 0x2A2430
    public static let moonLit: UInt32 = 0xFCEBDC

    /// A star's colour: only the brightest (magnitude 1.2 or brighter) carry their tint.
    public static func star(_ tint: NightSkyTint) -> UInt32 {
        switch tint {
        case .blue: return 0xDCCFFB
        case .white: return 0xF6F1EA
        case .yellow: return 0xFFEBD0
        case .orange: return 0xFFD2B2
        case .red: return 0xFBBCD4
        }
    }

    // The words on the sky.
    /// The night's name.
    public static let title: UInt32 = 0xFBF7F1
    /// The date line and "your score".
    public static let date: UInt32 = 0xCFC6D6
    /// "with" before the names, on the night page.
    public static let with: UInt32 = 0xD6CEDC
    /// "with" on the card.
    public static let cardWith: UInt32 = 0xD2CAD8
    /// The route on the card.
    public static let route: UInt32 = 0xE2DAE2
    /// "sky over smalls · 1:20 am" and the card's "score".
    public static let caption: UInt32 = 0xC8BFCF
    /// The score's gradient (120°).
    public static let score: [UInt32] = [0xF9A8C9, 0xFFCBA4, 0xCDB4F6]
    /// The soft shadow under every word: rgb(12, 10, 14) at 55%.
    public static let textShadow: UInt32 = 0x0C0A0E
    public static let textShadowOpacity = 0.55

    /// Every word colour on the sky, for the contrast check.
    public static var words: [UInt32] { [title, date, with, cardWith, route, caption] + score }

    // The pockets behind the words.
    /// How much of the stars, lines and moon is taken away behind a word.
    public static let pocketCut = 0.72
    public static let pocketCutPad = 6.0
    /// The dark shade laid over the pocket.
    public static let pocketShade = 0.32
    public static let pocketShadePad = 8.0
    public static let pocketBlur = 7.0

    /// The brightest the sky gets behind a word: the horizon's lightest stop at full glow over the
    /// gradient's lightest stop, with a bright star's halo on top, then the pocket's cut and shade.
    /// (A star's dot is smaller than a letter's stroke, so it isn't counted.) Words must clear
    /// 4.5:1 against this.
    public static var brightestBehindWords: UInt32 {
        func mix(_ a: CardRGB, _ b: CardRGB, _ t: Double) -> CardRGB {
            CardRGB(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
        }
        var c = CardRGB(hex: gradient.last!.0)
        c = mix(c, CardRGB(hex: 0xFFCBA4), horizonOpacity)
        c = mix(c, CardRGB(hex: star(.white)), NightSkyScene.haloOpacity * (1 - pocketCut))
        c = mix(c, CardRGB(r: 0, g: 0, b: 0), pocketShade)
        let to8 = { (v: Double) in UInt32((min(1, max(0, v)) * 255).rounded()) }
        return to8(c.r) << 16 | to8(c.g) << 8 | to8(c.b)
    }
}

public struct NightSkyScene: Equatable {
    /// Points per radian at overhead (about 0.36° per point).
    public static let pointsPerRadian = 160.0
    /// How far outside the block a star may sit and still be drawn (its halo reaches in).
    public static let margin = 40.0
    /// A bright star's halo: radius times this, at `haloOpacity`.
    public static let haloScale = 3.6
    public static let haloOpacity = 0.3
    public static let moonRadius = 9.0

    public enum HeroKind: Equatable {
        case moon
        case planet(String)
        case figure(String)
        case overhead
    }

    public struct Line: Equatable {
        public var from: NightSkyPoint
        public var to: NightSkyPoint
        public var width: Double
        public var opacity: Double
    }

    /// A round mark: a star or planet, or a glow around one.
    public struct Disc: Equatable {
        public enum Fill: Equatable {
            /// A flat colour (0xRRGGBB).
            case solid(UInt32)
            /// White fading out: 42% at the middle, 12% at a quarter, gone at the rim.
            case soft
            /// The Moon's (or hero planet's) big pastel glow.
            case moonGlow
            /// The bright corona just around the Moon.
            case moonCorona
        }
        public var center: NightSkyPoint
        public var radius: Double
        public var fill: Fill
        public var opacity: Double
    }

    public struct Moon: Equatable {
        public var center: NightSkyPoint
        public var radius: Double
        /// Which way the lit limb faces on the block, degrees (0 is +x, 90 is +y, down).
        public var limbAngle: Double
        public var litFraction: Double
    }

    public let width: Double
    public let height: Double
    /// Overhead, on the block (often outside it).
    public let zenith: NightSkyPoint
    /// The horizon's radius around `zenith`.
    public let horizonRadius: Double
    public let hero: HeroKind
    /// The night's best-known constellation up, drawn a little brighter.
    public let highlighted: String?
    public let lines: [Line]
    /// Halos, in drawing order (stars' then planets').
    public let halos: [Disc]
    /// Stars, then planets.
    public let dots: [Disc]
    public let moon: Moon?

    public static func == (a: NightSkyScene, b: NightSkyScene) -> Bool {
        a.width == b.width && a.height == b.height && a.zenith == b.zenith && a.lines == b.lines
            && a.halos == b.halos && a.dots == b.dots && a.moon == b.moon && a.hero == b.hero
    }

    /// Projects `sky` into a `width` x `height` block with its hero at `slot`. `moonRadius` is how
    /// big the Moon is drawn, when it's up.
    public init(sky: NightSkySnapshot, width: Double, height: Double, slot: NightSkySlot,
                moonRadius: Double = NightSkyScene.moonRadius) {
        self.width = width
        self.height = height
        let hero = NightSkyScene.hero(sky)
        self.hero = hero.kind
        let figures = NightSkyScene.figuresUp(sky)
        let highlighted = figures.first?.name
        self.highlighted = highlighted

        let s = slot.point(width: width, height: height)
        let rr = { (alt: Double) in 2 * NightSkyScene.pointsPerRadian * tan((90 - alt) * degree / 2) }
        var dx = s.x - width / 2, dy = s.y - height / 2
        let n = (dx * dx + dy * dy).squareRoot()
        if n > 0 { dx /= n; dy /= n } else { dx = 0; dy = -1 }
        let phi0 = atan2(dy, dx)
        let rm = rr(hero.position.altitude)
        let z = NightSkyPoint(x: s.x - dx * rm, y: s.y - dy * rm)
        zenith = z
        horizonRadius = rr(0)
        let heroAz = hero.position.azimuth
        func at(_ p: SkyPosition) -> NightSkyPoint? {
            if p.altitude < -5 { return nil }
            let r = rr(p.altitude), ph = phi0 - (p.azimuth - heroAz) * degree
            return NightSkyPoint(x: z.x + r * cos(ph), y: z.y + r * sin(ph))
        }
        let m = NightSkyScene.margin
        func inBlock(_ q: NightSkyPoint?) -> Bool {
            guard let q else { return false }
            return q.x > -m && q.x < width + m && q.y > -m && q.y < height + m
        }

        var points: [String: NightSkyPoint] = [:]
        for (key, pos) in sky.stars where pos.altitude > -2 {
            if let q = at(pos) { points[key] = q }
        }

        var lines: [Line] = []
        for figure in NightSkyCatalog.figures {
            let on = figure.name == highlighted
            for (a, b) in figure.segments {
                guard let pa = sky.stars[a], let pb = sky.stars[b], pa.altitude > 0, pb.altitude > 0,
                      let qa = points[a], let qb = points[b], inBlock(qa) || inBlock(qb) else { continue }
                lines.append(Line(from: qa, to: qb, width: on ? 0.65 : 0.5, opacity: on ? 0.34 : 0.16))
            }
        }

        var halos: [Disc] = [], dots: [Disc] = []
        for star in NightSkyCatalog.stars {
            guard let pos = sky.stars[star.key], pos.altitude > 0, let q = points[star.key], inBlock(q) else { continue }
            let mag = star.magnitude
            let r = NightSkyScene.starRadius(mag)
            let ink = NightSkyInk.star(mag <= 1.2 ? star.tint : .white)
            if mag <= 1.2 {
                halos.append(Disc(center: q, radius: r * NightSkyScene.haloScale, fill: .solid(ink),
                                  opacity: NightSkyScene.haloOpacity))
            }
            dots.append(Disc(center: q, radius: r, fill: .solid(ink), opacity: NightSkyScene.starOpacity(mag)))
        }
        for planet in sky.planets where planet.position.altitude > 0 && planet.magnitude <= 1.6 {
            guard let q = at(planet.position), inBlock(q) else { continue }
            let big = hero.kind == .planet(planet.name)
            let r = big ? 3.0 : 1.7
            halos.append(Disc(center: q, radius: r * (big ? 9 : 4), fill: big ? .moonGlow : .soft,
                              opacity: big ? 1 : 0.34))
            if big { halos.append(Disc(center: q, radius: r * 3.2, fill: .moonCorona, opacity: 1)) }
            dots.append(Disc(center: q, radius: r, fill: .solid(NightSkyInk.planet), opacity: 1))
        }
        self.lines = lines
        self.halos = halos
        self.dots = dots

        if sky.moon.position.altitude > 0, let q = at(sky.moon.position) {
            // The lit limb faces the Sun: a small step from the Moon toward the Sun, projected.
            let mv = vector(sky.moon.position), sv = vector(sky.sun)
            let dd = mv.0 * sv.0 + mv.1 * sv.1 + mv.2 * sv.2
            let dir = (sv.0 - dd * mv.0, sv.1 - dd * mv.1, sv.2 - dd * mv.2)
            let step = position((mv.0 + 0.03 * dir.0, mv.1 + 0.03 * dir.1, mv.2 + 0.03 * dir.2))
            var angle = 0.0
            if let q2 = at(step) { angle = atan2(q2.y - q.y, q2.x - q.x) / degree }
            moon = Moon(center: q, radius: moonRadius, limbAngle: angle,
                        litFraction: sky.moon.litFraction)
        } else {
            moon = nil
        }
    }

    /// A star's dot radius for its magnitude.
    public static func starRadius(_ magnitude: Double) -> Double { max(0.6, 0.55 + (4.4 - magnitude) * 0.34) }

    /// A star's dot opacity for its magnitude.
    public static func starOpacity(_ magnitude: Double) -> Double {
        magnitude <= 1 ? 1 : magnitude <= 2 ? 0.92 : magnitude <= 3 ? 0.78 : 0.58
    }

    // MARK: What's up

    /// The constellations mostly up (60% of their stars, centre 10° up or more), best known first.
    public static let fame = ["Orion", "Big Dipper", "Scorpius", "Cygnus", "Cassiopeia", "Leo", "Gemini", "Taurus",
                              "Lyra", "Pegasus", "Canis Major", "Sagittarius", "Aquila", "Bootes", "Perseus", "Auriga",
                              "Little Dipper", "Corona Borealis", "Hercules", "Virgo", "Andromeda", "Cepheus",
                              "Canis Minor"]

    public static func figuresUp(_ sky: NightSkySnapshot) -> [(name: String, position: SkyPosition)] {
        var out: [(name: String, position: SkyPosition, rank: Int)] = []
        for figure in NightSkyCatalog.figures {
            var keys: [String] = [], seen: Set<String> = []
            for (a, b) in figure.segments {
                if seen.insert(a).inserted { keys.append(a) }
                if seen.insert(b).inserted { keys.append(b) }
            }
            let up = keys.filter { (sky.stars[$0]?.altitude ?? -90) > 0 }
            guard !keys.isEmpty, Double(up.count) / Double(keys.count) >= 0.6 else { continue }
            var v = (0.0, 0.0, 0.0)
            for k in up {
                guard let p = sky.stars[k] else { continue }
                let h = vector(p)
                v = (v.0 + h.0, v.1 + h.1, v.2 + h.2)
            }
            let c = position(v)
            guard c.altitude > 10 else { continue }
            out.append((name: figure.name, position: c, rank: fame.firstIndex(of: figure.name) ?? fame.count))
        }
        return out.sorted { $0.rank < $1.rank }.map { (name: $0.name, position: $0.position) }
    }

    /// The bright planets up (5° or more, magnitude 1.6 or brighter), brightest first.
    public static func planetsUp(_ sky: NightSkySnapshot) -> [NightSkyPlanet] {
        sky.planets.filter { $0.position.altitude > 5 && $0.magnitude < 1.6 }.sorted { $0.magnitude < $1.magnitude }
    }

    /// What the block is aimed at.
    public static func hero(_ sky: NightSkySnapshot) -> (kind: HeroKind, position: SkyPosition) {
        if sky.moon.position.altitude > 0 { return (.moon, sky.moon.position) }
        if let p = planetsUp(sky).first { return (.planet(p.name), p.position) }
        if let f = figuresUp(sky).first { return (.figure(f.name), f.position) }
        return (.overhead, SkyPosition(altitude: 89, azimuth: 180))
    }

    // MARK: The Moon's shape

    /// The lit part of the Moon, lit limb toward +x, centred on 0: the lit half-disc, then the
    /// terminator (half an ellipse of half-width |1 - 2k| r) back. Nil when it's new (nothing
    /// lit); a whole circle when it's full. `segments` points per half.
    public static func moonLitOutline(radius r: Double, litFraction: Double, segments: Int = 32) -> [NightSkyPoint]? {
        let k = min(1, max(0, litFraction))
        if k <= 0.005 { return nil }
        let steps = max(4, segments)
        if k >= 0.995 {
            return (0..<(steps * 2)).map { i in
                let t = Double(i) / Double(steps * 2) * 2 * Double.pi
                return NightSkyPoint(x: r * cos(t), y: r * sin(t))
            }
        }
        let rx = abs(1 - 2 * k) * r
        // Gibbous: the terminator bulges away from the lit side; crescent: toward it.
        let side = k > 0.5 ? -1.0 : 1.0
        var out: [NightSkyPoint] = []
        for i in 0...steps {
            let t = -Double.pi / 2 + Double(i) / Double(steps) * Double.pi
            out.append(NightSkyPoint(x: r * cos(t), y: r * sin(t)))
        }
        for i in 1..<steps {
            let t = Double.pi / 2 - Double(i) / Double(steps) * Double.pi
            out.append(NightSkyPoint(x: side * rx * cos(t), y: r * sin(t)))
        }
        return out
    }
}

// MARK: - The words

/// The sky in words, for VoiceOver and the card's caption.
public enum NightSkyWords {
    /// "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion." What VoiceOver reads after the
    /// night's name. With the Moon down, the brightest planet takes the constellation's place.
    public static func voiceOver(_ sky: NightSkySnapshot, stopName: String, time: String) -> String {
        let up = sky.moon.position.altitude > 0
        let planet = NightSkyScene.planetsUp(sky).first?.name
        let figure = NightSkyScene.figuresUp(sky).first.map { shownName($0.name) }
        let star = !up && planet != nil ? planet : figure ?? planet
        let moon = up ? sky.moon.phaseName + " moon" : "no moon yet"
        let lead = stopName.isEmpty ? "Sky at \(time)" : "Sky over \(stopName) at \(time)"
        return "\(lead): \(moon)\(star.map { ", " + $0 } ?? "")."
    }

    /// "sky over smalls · 1:20 am": the card's line next to the wordmark.
    public static func caption(stopName: String, time: String) -> String {
        let place = stopName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let when = time.lowercased()
        return place.isEmpty ? "sky at \(when)" : "sky over \(place) · \(when)"
    }

    /// The card's route: "Bar Pisellino → Employees Only → Smalls", or "Westlight, 10:30 PM" for a
    /// one-stop night. Nil with no stops.
    public static func cardRoute(_ stops: [(name: String, minutes: Int?)]) -> String? {
        let named = stops.map { (name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines), minutes: $0.minutes) }
            .filter { !$0.name.isEmpty }
        guard let first = named.first else { return nil }
        if named.count == 1 { return first.minutes.map { "\(first.name), \(clockLabel($0))" } ?? first.name }
        return named.map(\.name).joined(separator: " \u{2192} ")
    }

    /// The card's date line: "sat, dec 19 · west village" (the neighbourhood when known).
    public static func cardDateLine(date: String, area: String?, locale: Locale = .current) -> String {
        let day = date.isEmpty ? "" : formatDateLabelWeekday(date, locale: locale)
        let place = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return [day, place].filter { !$0.isEmpty }.joined(separator: nightMetaSeparator).lowercased()
    }

    /// "Boötes", for the catalog's "Bootes".
    public static func shownName(_ figure: String) -> String { figure == "Bootes" ? "Boötes" : figure }
}

// MARK: - The night's place and time

/// The place and moment a night's sky is drawn for: its last stop (in timeline order) with a
/// place, at that stop's time on the night. A stop after midnight (before 7 AM) is on the next
/// calendar day.
public struct NightSkyMoment: Equatable {
    public var place: NightSkyPlace
    public var time: Date
    /// The stop the sky is over ("Smalls"), for the card's caption and VoiceOver.
    public var stopName: String
    /// The stop's time of day in minutes after midnight.
    public var minutes: Int

    public init(place: NightSkyPlace, time: Date, stopName: String, minutes: Int) {
        self.place = place
        self.time = time
        self.stopName = stopName
        self.minutes = minutes
    }

    /// The time a stop with no time gets: 11 PM.
    public static let defaultMinutes = 23 * 60

    /// `date` is the night's "yyyy-MM-dd"; `stops` are in any order, each with its name, time and
    /// place when known. Nil when the date can't be read. A night none of whose stops has a place
    /// gets New York's sky, over its last stop. Times are the place's own (`timeZone` for tests): a
    /// night in London is London's 11 PM, wherever the phone is now.
    public static func of(date: String, stops: [(name: String, minutes: Int?, latitude: Double?, longitude: Double?)],
                          timeZone: TimeZone? = nil) -> NightSkyMoment? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let ordered = stops.enumerated().sorted {
            let a = nightTimelineKey($0.element.minutes ?? defaultMinutes)
            let b = nightTimelineKey($1.element.minutes ?? defaultMinutes)
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element)
        let placed = ordered.last { $0.latitude != nil && $0.longitude != nil }
        let stop = placed ?? ordered.last
        let minutes = stop?.minutes ?? defaultMinutes
        let place: NightSkyPlace
        if let lat = placed?.latitude, let lon = placed?.longitude, abs(lat) <= 90, abs(lon) <= 180 {
            place = NightSkyPlace(latitude: lat, longitude: lon)
        } else {
            place = .newYork
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone ?? localTimeZone(latitude: place.latitude, longitude: place.longitude)
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
        c.hour = (minutes / 60) % 24; c.minute = minutes % 60
        guard var time = calendar.date(from: c) else { return nil }
        if nightTimelineKey(minutes) >= 24 * 60, let next = calendar.date(byAdding: .day, value: 1, to: time) {
            time = next
        }
        return NightSkyMoment(place: place, time: time, stopName: stop?.name ?? "", minutes: minutes)
    }

    /// The same, only when a stop's real place is known: no stand-in city, so a picture that leaves
    /// the app never has a moon that wasn't up.
    public static func known(date: String, stops: [(name: String, minutes: Int?, latitude: Double?, longitude: Double?)],
                             timeZone: TimeZone? = nil) -> NightSkyMoment? {
        let placed = stops.filter { stop in
            guard let lat = stop.latitude, let lon = stop.longitude else { return false }
            return ImportSpot(latitude: lat, longitude: lon).isReal
        }
        return placed.isEmpty ? nil : of(date: date, stops: placed, timeZone: timeZone)
    }

    /// The sky at this moment.
    public var sky: NightSkySnapshot { NightSkySnapshot(place: place, time: time) }
}

// MARK: - Vectors

private func vector(_ p: SkyPosition) -> (Double, Double, Double) {
    (cosd(p.altitude) * cosd(p.azimuth), cosd(p.altitude) * sind(p.azimuth), sind(p.altitude))
}

private func position(_ v: (Double, Double, Double)) -> SkyPosition {
    let n = (v.0 * v.0 + v.1 * v.1 + v.2 * v.2).squareRoot()
    guard n > 0 else { return SkyPosition(altitude: -90, azimuth: 0) }
    return SkyPosition(altitude: asind(v.2 / n), azimuth: rev(atan2d(v.1, v.0)))
}
