import Foundation

// Loading, everywhere in Lore (Noah, Dec 23 2026: "something better than a classic loading screen,
// just for that split second"). The best loading screen is none, so for the first moment of a load
// nothing new shows. After that a night draws itself: a thin route from stop to stop. When it shows
// and for how long is `LoaderTiming`, the drawing is `RouteLoader`, and the app puts both on screen
// in LoreLoader.swift.

// MARK: - When

public enum LoaderTiming {
    /// A load shorter than this shows no loader at all.
    public static let quiet = 0.35
    /// Once it has shown, a loader stays at least this long, so it never blinks.
    public static let hold = 0.4
    /// How long into a load its line of words comes in.
    public static let wordsAfter = 2.0
    /// The loader or its words fading in.
    public static let arrives = 0.5
    /// The loader and what it was waiting for, cross-fading.
    public static let crossfade = 0.35

    /// How much longer a loader stays once the answer is in, `now` and `shownAt` in seconds on one
    /// clock. None when it never showed.
    public static func holdLeft(shownAt: Double?, now: Double) -> Double {
        guard let shownAt, shownAt.isFinite, now.isFinite else { return 0 }
        return min(hold, max(0, hold - max(0, now - shownAt)))
    }

    /// From the loader showing to its words.
    public static var wordsAfterShowing: Double { max(0, wordsAfter - quiet) }
}

/// The wordmark's period, lit once as Lore opens. It plays over a page that's already there, so
/// nothing waits for it.
public enum LaunchGlowSpec {
    public static let delay = 0.3
    public static let rise = 1.4
    public static let fall = 1.8

    public static func plays(hasPlayed: Bool, reduceMotion: Bool, still: Bool) -> Bool {
        !hasPlayed && !reduceMotion && !still
    }

    /// The period in the "lore." drawing (LoreWordmark.svg, 780.13 by 330.96): its width as a share
    /// of the wordmark's height. It sits in the bottom right corner, touching both edges.
    public static let period = 2 * 40.125 / 330.96
}

// MARK: - The curve through a route's stops

/// One leg of a route, from a stop to the next: a cubic curve.
public struct RouteLeg: Equatable, Sendable {
    public let from: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let to: CGPoint

    /// A gentle curve through every point.
    public static func through(_ points: [CGPoint]) -> [RouteLeg] {
        guard points.count > 1 else { return [] }
        let pull: CGFloat = 1.0 / 7.0
        return (0..<(points.count - 1)).map { i in
            let before = points[max(0, i - 1)], from = points[i]
            let to = points[i + 1], after = points[min(points.count - 1, i + 2)]
            let c1 = CGPoint(x: from.x + (to.x - before.x) * pull, y: from.y + (to.y - before.y) * pull)
            let c2 = CGPoint(x: to.x - (after.x - from.x) * pull, y: to.y - (after.y - from.y) * pull)
            return RouteLeg(from: from, control1: c1, control2: c2, to: to)
        }
    }

    /// The first `share` (0 to 1) of the leg, along the same curve.
    public func first(_ share: Double) -> RouteLeg {
        guard share < 1 else { return self }
        let t = CGFloat(max(0, share))
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        let a = mix(from, control1), b = mix(control1, control2), c = mix(control2, to)
        let d = mix(a, b), e = mix(b, c)
        return RouteLeg(from: from, control1: a, control2: d, to: mix(d, e))
    }
}

// MARK: - The drawing

/// A night drawing itself: a line travels from stop to stop, slowing into each, and the stop lights
/// softly as it's reached. Then the route rests, fades, and another begins.
public enum RouteLoader {
    /// The drawing's size, in points. Smaller where there's less room.
    public static let width = 216.0
    public static let height = 84.0
    /// Room around the stops for their glow.
    public static let margin = 14.0

    public static let lineWidth = 1.6
    /// A stop's dot, waiting and lit, and the glow round a lit one and round the line's head.
    public static let waitingDot = 2.4
    public static let litDot = 3.4
    public static let stopGlow = 11.0
    public static let headDot = 3.0
    public static let headGlow = 13.0
    /// A stop the line hasn't reached.
    public static let waiting = 0.28

    /// Each route's stops in a unit square, left to right.
    public static let routes: [[CGPoint]] = [
        [CGPoint(x: 0, y: 0.62), CGPoint(x: 0.27, y: 0.12), CGPoint(x: 0.56, y: 0.66), CGPoint(x: 0.78, y: 0.24), CGPoint(x: 1, y: 0.7)],
        [CGPoint(x: 0, y: 0.2), CGPoint(x: 0.3, y: 0.78), CGPoint(x: 0.64, y: 0.5), CGPoint(x: 1, y: 0.1)],
        [CGPoint(x: 0, y: 0.8), CGPoint(x: 0.22, y: 0.46), CGPoint(x: 0.5, y: 0.08), CGPoint(x: 0.72, y: 0.6), CGPoint(x: 1, y: 0.36)],
    ]

    /// Seconds: before the line sets off, along one leg, a stop lighting, the finished route
    /// resting, and a route fading in or out.
    static let lead = 0.4
    static let leg = 1.2
    static let lighting = 0.8
    static let rest = 1.2
    static let fade = 1.0

    /// What to draw at one moment.
    public struct Frame: Equatable, Sendable {
        /// Which of `routes`.
        public let route: Int
        /// How many legs are whole, and how much of the next is drawn (0 to 1).
        public let wholeLegs: Int
        public let share: Double
        /// How lit each stop is, 0 to 1.
        public let lit: [Double]
        /// The glowing dot at the line's head.
        public let head: Double
        /// The whole drawing's.
        public let opacity: Double
    }

    static func seconds(_ route: Int) -> Double {
        lead + Double(routes[route].count - 1) * leg + rest + fade
    }

    /// `time` seconds in. Nil is the still picture (Reduce Motion, tests, screenshots): the first
    /// route whole, every stop softly lit.
    public static func frame(at time: Double?) -> Frame {
        let finished = Frame(route: 0, wholeLegs: routes[0].count - 1, share: 0,
                             lit: routes[0].map { _ in 1 }, head: 0, opacity: 1)
        guard let time, time.isFinite else { return finished }
        let loop = routes.indices.reduce(0.0) { $0 + seconds($1) }
        var t = max(0, time).truncatingRemainder(dividingBy: loop)
        var route = 0
        while route < routes.count - 1, t >= seconds(route) {
            t -= seconds(route)
            route += 1
        }
        let legs = routes[route].count - 1
        let travelled = min(Double(legs), max(0, (t - lead) / leg))
        let whole = min(legs, Int(travelled))
        let lit = (0...legs).map { stop -> Double in
            // The first stop lights as the route appears, the rest as the line arrives.
            let reached = stop == 0 ? 0 : lead + Double(stop) * leg
            return ease((t - reached) / lighting)
        }
        // The head melts into the last stop as it lights.
        let arrives = lead + Double(legs) * leg
        let head = ease(t / lead) * (1 - ease((t - arrives) / lighting))
        let leaves = seconds(route) - fade
        return Frame(route: route, wholeLegs: whole, share: ease(travelled - Double(whole)), lit: lit,
                     head: head, opacity: ease(t / fade) * (1 - ease((t - leaves) / fade)))
    }

    /// A unit point in a page's drawing `width` by `height`, inside the margin.
    public static func place(_ point: CGPoint, width: Double, height: Double) -> CGPoint {
        RouteLoaderSize.page.place(point, width: width, height: height)
    }

    /// 0 to 1, starting and stopping gently.
    static func ease(_ x: Double) -> Double {
        let p = min(1, max(0, x))
        return p * p * (3 - 2 * p)
    }
}

// MARK: - Its sizes

/// The feed's drawing at the size of the wait: the same routes, colors, glow and travelling dot
/// (Noah, Dec 29 2026: every loading animation is the one in the feed). Only its size changes.
public struct RouteLoaderSize: Equatable, Sendable {
    public let width, height, margin: Double
    public let lineWidth, waitingDot, litDot, stopGlow, headDot, headGlow: Double
    /// How fast it goes against the page's: a small wait is a short one.
    public let speed: Double
    /// How far in it starts, so a short wait isn't over before anything shows.
    public let headStart: Double

    /// A page's.
    public static let page = RouteLoaderSize(
        width: RouteLoader.width, height: RouteLoader.height, margin: RouteLoader.margin, lineWidth: RouteLoader.lineWidth,
        waitingDot: RouteLoader.waitingDot, litDot: RouteLoader.litDot, stopGlow: RouteLoader.stopGlow,
        headDot: RouteLoader.headDot, headGlow: RouteLoader.headGlow, speed: 1, headStart: 0)
    /// On a line of its own: more of a list, a photo, a card.
    public static let line = RouteLoaderSize(
        width: 116, height: 46, margin: 8, lineWidth: 1.5, waitingDot: 1.9, litDot: 2.7, stopGlow: 7.5,
        headDot: 2.4, headGlow: 9, speed: 1.3, headStart: 0.5)
    /// Beside words, in a button or a search box: as tall as the system's spinner.
    public static let inline = RouteLoaderSize(
        width: 40, height: 20, margin: 3.5, lineWidth: 1.3, waitingDot: 1.3, litDot: 1.9, stopGlow: 4.5,
        headDot: 1.8, headGlow: 5.5, speed: 1.6, headStart: 0.5)

    /// The moment of the drawing `seconds` after the wait began.
    public func time(_ seconds: Double) -> Double { headStart + max(0, seconds) * speed }

    /// A unit point in this size, or in less room.
    public func place(_ point: CGPoint, width: Double, height: Double) -> CGPoint {
        CGPoint(x: margin + Double(point.x) * max(0, width - margin * 2),
                y: margin + Double(point.y) * max(0, height - margin * 2))
    }
}
