import Foundation

// MARK: - First run's intro: 7 seconds, two beats
//
// Mockup: first-run-v3, step 0. Three nights land on a stack and deal out into a ranked list,
// #1 in the gradient. Then they fold into you, your rings draw, and your people drift into orbit.
// Everything here is a pure function of the time since it started, so a screenshot can hold any
// moment and tests can check the beats without a clock. The view is `FirstRunIntroView`.

/// CSS's `cubic-bezier(x1, y1, x2, y2)`, as the mockup's keyframes use it.
public struct CubicEase: Equatable, Sendable {
    public let x1, y1, x2, y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }

    public static let linear = CubicEase(0, 0, 1, 1)
    /// Goes a little past the end and comes back.
    public static let spring = CubicEase(0.3, 1.45, 0.5, 1)
    public static let out = CubicEase(0.2, 0.8, 0.2, 1)
    public static let fold = CubicEase(0.6, 0, 0.8, 0.3)
    public static let draw = CubicEase(0.5, 0, 0.2, 1)

    /// How far along (1 is there) at `x`, the share of the time gone, 0 to 1.
    public func callAsFunction(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        if self == .linear { return x }
        // The x curve only ever rises, so halving finds its parameter.
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if Self.axis(mid, x1, x2) < x { low = mid } else { high = mid }
        }
        return Self.axis((low + high) / 2, y1, y2)
    }

    private static func axis(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
}

/// One value over the intro: it starts at `start` and holds between moves.
public struct IntroTrack: Equatable, Sendable {
    public struct Move: Equatable, Sendable {
        /// Milliseconds since the intro started.
        public let from, to: Double
        public let value: Double
        public let ease: CubicEase

        public init(_ from: Double, _ to: Double, _ value: Double, _ ease: CubicEase = .out) {
            self.from = from; self.to = to; self.value = value; self.ease = ease
        }
    }

    public let start: Double
    /// In order, and never overlapping.
    public let moves: [Move]

    public init(_ start: Double, _ moves: [Move] = []) {
        self.start = start
        self.moves = moves
    }

    public func value(at ms: Double) -> Double {
        var value = start
        for move in moves {
            if ms <= move.from { return value }
            if ms < move.to {
                let p = move.ease((ms - move.from) / (move.to - move.from))
                return value + (move.value - value) * p
            }
            value = move.value
        }
        return value
    }
}

public enum FirstRunIntro {
    /// The whole intro, in milliseconds. The rings keep turning slowly after it.
    public static let duration: Double = 7000
    /// "Let's go" is up and can be tapped.
    public static let buttonReady: Double = 6100
    /// With Reduce Motion: the list fades to the orbit, and the button comes at the same point.
    public static let reducedSwap: Double = 3400
    public static let reducedButtonReady: Double = 5600

    // MARK: Words

    public static let action = "Let's go"
    /// A headline is two lines: the first in the wide face, the second in the serif italic.
    public static let ranked = ["Your nights,", "ranked."]
    public static let people = ["Your people,", "around you."]
    public static let voiceOver = "Your nights, ranked. Your people, around you."

    public struct Night: Equatable, Sendable {
        public let title: String
        public let line: String
        public let friends: [String]
        /// 1 is the best. Also the order they land in.
        public let rank: Int
    }

    public static let nights = [
        Night(title: "WV Holiday Bar Crawl", line: "Dec 13 · 4 stops", friends: ["Ben", "Jake"], rank: 1),
        Night(title: "Employees Only, late", line: "Dec 18 · 3 stops", friends: ["Sam"], rank: 2),
        Night(title: "Dante after work", line: "Nov 20 · 2 stops", friends: ["Ben", "Noah"], rank: 3),
    ]

    public struct Person: Equatable, Sendable {
        public let name: String
        /// 1 or 2: the inner ring is empty here, as in the mockup.
        public let ring: Int
        /// Degrees clockwise from three o'clock.
        public let angle: Double
        public let nights: Int
        /// The face's size.
        public var diameter: Double { min(54, 37 + 5 * Double(nights)) }
    }

    public static let friends = [
        Person(name: "Ben", ring: 1, angle: -50, nights: 3),
        Person(name: "Jake", ring: 1, angle: 130, nights: 2),
        Person(name: "Sam", ring: 2, angle: -122, nights: 1),
        Person(name: "Noah", ring: 2, angle: -8, nights: 1),
        Person(name: "Dana", ring: 2, angle: 72, nights: 1),
        Person(name: "Ava", ring: 2, angle: 170, nights: 1),
    ]

    // MARK: Where things are, on the mockup's 393 x 852 canvas

    public static let stackTop: Double = 286
    public static let cardHeight: Double = 84
    public static let orbitTop: Double = 296
    public static let orbitSide: Double = 341
    public static var orbitCenter: Double { orbitSide / 2 }
    public static let ringRadii: [Double] = [62, 104, 142].map { $0 * orbitSide / 340 }

    /// The ranked rows, top to bottom.
    private static let rows: [Double] = [0, 96, 192]
    /// The stack: its front card, then the ones behind.
    private static let stack: [(y: Double, scale: Double)] = [(96, 1), (80, 0.94), (64, 0.88)]
    /// Where every card folds to: your face, measured from the top of the stack.
    private static var foldY: Double { orbitTop + orbitCenter - (stackTop + cardHeight / 2) }

    // MARK: Beat A: the nights

    public struct CardFrame: Equatable, Sendable {
        public let y, scale, degrees, opacity: Double
        /// How dimmed it is behind the cards in front.
        public let veil: Double
        /// Its rank number popping in, 0 to 1 (a little over on the way).
        public let badge: Double
    }

    private struct CardTracks {
        let y, scale, degrees, opacity, veil, badge: IntroTrack
    }

    private static let cardTracks: [CardTracks] = {
        typealias M = IntroTrack.Move
        let fold = M(3150, 3600, foldY, .fold), shrink = M(3150, 3600, 0.12, .fold), fade = M(3150, 3600, 0, .fold)
        return [
            CardTracks(
                y: IntroTrack(stack[0].y, [M(850, 1100, stack[1].y), M(1250, 1500, stack[2].y),
                                           M(1750, 2250, rows[0], .spring), fold]),
                scale: IntroTrack(0.5, [M(250, 700, 1, .spring), M(850, 1100, stack[1].scale),
                                        M(1250, 1500, stack[2].scale), M(1750, 2250, 1, .spring), shrink]),
                degrees: IntroTrack(0),
                opacity: IntroTrack(0, [M(250, 700, 1, .spring), fade]),
                veil: IntroTrack(0, [M(850, 1100, 0.55), M(1250, 1500, 0.8), M(1750, 2100, 0)]),
                badge: IntroTrack(0, [M(2300, 2680, 1, .spring)])),
            CardTracks(
                y: IntroTrack(560, [M(650, 1100, stack[0].y, .spring), M(1250, 1500, stack[1].y),
                                    M(1750, 2250, rows[1], .spring), fold]),
                scale: IntroTrack(1, [M(1250, 1500, stack[1].scale), M(1750, 2250, 1, .spring), shrink]),
                degrees: IntroTrack(-7, [M(650, 1100, 0, .spring)]),
                opacity: IntroTrack(0, [M(650, 1100, 1, .spring), fade]),
                veil: IntroTrack(0, [M(1250, 1500, 0.55), M(1750, 2100, 0)]),
                badge: IntroTrack(0, [M(2420, 2800, 1, .spring)])),
            CardTracks(
                y: IntroTrack(560, [M(1050, 1500, stack[0].y, .spring), M(1750, 2250, rows[2], .spring), fold]),
                scale: IntroTrack(1, [shrink]),
                degrees: IntroTrack(-7, [M(1050, 1500, 0, .spring)]),
                opacity: IntroTrack(0, [M(1050, 1500, 1, .spring), fade]),
                veil: IntroTrack(0),
                badge: IntroTrack(0, [M(2520, 2900, 1, .spring)])),
        ]
    }()

    private static func unit(_ v: Double) -> Double { min(1, max(0, v)) }

    /// Night `index` (as in `nights`) at `ms`.
    public static func card(_ index: Int, at ms: Double, reduceMotion: Bool = false) -> CardFrame {
        guard cardTracks.indices.contains(index) else {
            return CardFrame(y: 0, scale: 1, degrees: 0, opacity: 0, veil: 0, badge: 0)
        }
        if reduceMotion {
            // Nothing travels: the ranked list, as it ends up.
            return CardFrame(y: rows[index], scale: 1, degrees: 0, opacity: 1, veil: 0, badge: 1)
        }
        let t = cardTracks[index]
        return CardFrame(y: t.y.value(at: ms), scale: t.scale.value(at: ms), degrees: t.degrees.value(at: ms),
                         opacity: unit(t.opacity.value(at: ms)), veil: unit(t.veil.value(at: ms)),
                         badge: max(0, t.badge.value(at: ms)))
    }

    /// The light passing over #1's number: 0 to 1 across it, or nil when it isn't there.
    public static func shimmer(at ms: Double, reduceMotion: Bool = false) -> Double? {
        guard !reduceMotion, ms > 2600, ms < 3150 else { return nil }
        return (ms - 2600) / 550
    }

    private static let listFade = IntroTrack(0, [.init(200, 700, 1), .init(3000, 3400, 0, .fold)])
    private static let orbitFade = IntroTrack(0, [.init(3400, 3900, 1)])

    /// The whole list's opacity: it only fades as one with Reduce Motion.
    public static func listOpacity(at ms: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? unit(listFade.value(at: ms)) : 1
    }

    public static func orbitOpacity(at ms: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? unit(orbitFade.value(at: ms)) : 1
    }

    // MARK: Beat B: you, and your people

    public struct MeFrame: Equatable, Sendable {
        public let scale, opacity, glow: Double
    }

    private static let meScale = IntroTrack(0, [.init(3450, 3900, 1, .spring)])
    private static let glowTrack = IntroTrack(0, [.init(3500, 4200, 1)])

    public static func me(at ms: Double, reduceMotion: Bool = false) -> MeFrame {
        if reduceMotion { return MeFrame(scale: 1, opacity: 1, glow: 1) }
        let s = meScale.value(at: ms)
        return MeFrame(scale: max(0, s), opacity: unit(s), glow: unit(glowTrack.value(at: ms)))
    }

    /// Ring `index` drawing itself from the top (0 to 1), and its soft band filling in after.
    public static func ring(_ index: Int, at ms: Double, reduceMotion: Bool = false) -> (drawn: Double, band: Double) {
        if reduceMotion { return (1, 1) }
        let late = Double(index) * 140
        return (unit(IntroTrack(0, [.init(3600 + late, 4300 + late, 1, .draw)]).value(at: ms)),
                unit(IntroTrack(0, [.init(3800 + late, 4500 + late, 1)]).value(at: ms)))
    }

    /// When friend `index` starts drifting in, and when they're on their ring.
    public static func arrives(_ index: Int) -> (from: Double, to: Double) {
        let from = 3950 + Double(index) * 150
        return (from, from + 650)
    }

    public struct FriendFrame: Equatable, Sendable {
        /// From the middle of the orbit.
        public let x, y: Double
        public let scale, opacity: Double
    }

    /// How far a ring has turned: a quick settle during the intro, then a slow drift for as long
    /// as the page waits.
    public static func turn(ring: Int, at ms: Double) -> Double {
        let settle = ring == 1 ? 16.0 : 12.0, lap = ring == 1 ? 220_000.0 : 190_000.0
        if ms <= 4000 { return 0 }
        if ms <= duration { return settle * (ms - 4000) / 3000 }
        return settle + 360 * (ms - duration) / lap
    }

    public static func friend(_ index: Int, at ms: Double, reduceMotion: Bool = false) -> FriendFrame {
        let f = friends[index], r = ringRadii[f.ring]
        if reduceMotion {
            let a = f.angle * .pi / 180
            return FriendFrame(x: cos(a) * r, y: sin(a) * r, scale: 1, opacity: 1)
        }
        let when = arrives(index)
        let p = IntroTrack(0, [.init(when.from, when.to, 1, .spring)]).value(at: ms)
        let a = (f.angle + turn(ring: f.ring, at: ms)) * .pi / 180
        // They come in from 150 points further out along their own line.
        let out = r + 150 * (1 - p)
        return FriendFrame(x: cos(a) * out, y: sin(a) * out, scale: 0.4 + 0.6 * p, opacity: unit(p))
    }

    // MARK: The headline

    /// One line of the headline as it's drawn: what's settled, and the glyphs still turning.
    static let glyphs = Array("#%&*+=<>?/|~^abcdefhknorsuvxz0123456789")

    /// Both headline lines at `ms`: the first beat, a quick scramble, the second.
    public static func headline(at ms: Double, reduceMotion: Bool = false) -> [String] {
        if reduceMotion { return ms < reducedSwap ? ranked : people }
        if ms < 120 { return ranked }
        if ms < 520 { return scramble(from: nil, to: ranked, progress: (ms - 120) / 400, at: ms) }
        if ms < 3350 { return ranked }
        if ms < 3800 { return scramble(from: ranked, to: people, progress: (ms - 3350) / 450, at: ms) }
        return people
    }

    static func scramble(from: [String]?, to: [String], progress: Double, at ms: Double) -> [String] {
        to.enumerated().map { line, target in
            let new = Array(target), old = from.map { Array($0[line]) }
            let count = max(new.count, old?.count ?? 0)
            let settled = Int((progress * Double(count + 6)).rounded(.down)) - line * 3
            var out = ""
            for i in 0..<count {
                let a: Character? = i < new.count ? new[i] : nil
                if i < settled {
                    if let a { out.append(a) }
                    continue
                }
                let b: Character? = old.map { i < $0.count ? $0[i] : nil } ?? a
                if b == " " || (a == " " && old == nil) {
                    out.append(" ")
                } else if i > settled + 5, old != nil, let b {
                    out.append(b)
                } else {
                    out.append(glyphs[(i * 7 + line * 13 + Int(ms / 45) * 31) % glyphs.count])
                }
            }
            return out
        }
    }

    private static let headlineIn = IntroTrack(0, [.init(60, 420, 1)])
    private static let buttonIn = IntroTrack(0, [.init(6100, 6550, 1)])
    private static let reducedButtonIn = IntroTrack(0, [.init(5600, 6000, 1)])

    /// 0 to 1 as the headline rises in.
    public static func headlineShown(at ms: Double) -> Double { unit(headlineIn.value(at: ms)) }
    /// 0 to 1 as "Let's go" rises in.
    public static func buttonShown(at ms: Double, reduceMotion: Bool = false) -> Double {
        unit((reduceMotion ? reducedButtonIn : buttonIn).value(at: ms))
    }

    // MARK: Haptics

    public enum Beat: Equatable, Sendable {
        /// A night landing on the stack.
        case cardLanded
        /// #1 getting its number.
        case ranked
        /// A friend reaching their ring.
        case faceLanded
    }

    /// Every tap you feel, in order. With Reduce Motion only #1's, as nothing else lands.
    public static func beats(reduceMotion: Bool = false) -> [(ms: Double, beat: Beat)] {
        if reduceMotion { return [(900, .ranked)] }
        var all: [(ms: Double, beat: Beat)] = [(700, .cardLanded), (1100, .cardLanded), (1500, .cardLanded),
                                               (2300, .ranked)]
        for i in friends.indices { all.append((ms: arrives(i).from + 325, beat: .faceLanded)) }
        return all
    }

    // MARK: Who sees it

    /// A phone that has never had an account and hasn't watched it. Someone who comes back to
    /// log in goes straight to the form.
    public static func shows(hasHadAccount: Bool, watched: Bool) -> Bool {
        !hasHadAccount && !watched
    }
}
