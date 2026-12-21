import Foundation

// Launch 1.1, item 12: every main screen loads and sits empty the same way: one short line and a
// small animated mark of its own. The words and the marks' geometry are here, so they are tested;
// the app draws them (`ScreenStateMark`, `ScreenLoading`, `ScreenEmpty` in EmptyStateViews.swift).
// No counts, no guilt and no hurry (docs/emotion-guardrails.md).

/// A screen, or a part of one, that can be loading or empty.
public enum StateScreen: String, CaseIterable, Equatable, Sendable {
    case explore, activity, night, nights, gallery, lists, saved, people, profile, leaderboard, search, requests, map

    public var mark: StateMarkKind {
        switch self {
        case .explore: return .glow
        case .activity: return .ripple
        case .night, .nights: return .route
        case .gallery: return .tiles
        case .lists, .leaderboard: return .bars
        case .saved, .map: return .pin
        case .people, .profile, .search, .requests: return .orbit
        }
    }

    /// Under the mark while the screen loads.
    public var loadingLine: String {
        switch self {
        case .explore: return "Loading the map."
        case .activity: return "Loading your activity."
        case .night: return "Loading this night."
        case .nights: return "Loading nights."
        case .gallery: return "Loading photos."
        case .lists: return "Loading your lists."
        case .saved: return "Loading your places."
        case .people: return "Loading your people."
        case .profile: return "Loading this profile."
        case .leaderboard: return "Loading the leaderboard."
        case .search: return "Looking."
        case .requests: return "Loading requests."
        case .map: return "Loading places."
        }
    }

    /// Under the mark when there is nothing here, for the screens with no next step of their own.
    /// (`EmptyStates` has the ones with a button.)
    public var emptyLine: String {
        switch self {
        case .explore: return "Nights show up here as people log them."
        case .activity: return EmptyStates.activity.line
        case .night, .nights: return EmptyStates.profileNights.line
        case .gallery: return EmptyStates.profileGallery.line
        case .lists: return "A list is a good place to keep a few favorites."
        case .saved: return "Tap Save on a friend's night and the place lands here."
        case .people, .profile: return "Your web grows from the nights you log."
        case .leaderboard: return "Follow a few friends and their nights show up here."
        case .search: return "Nothing matches that."
        case .requests: return "People who ask to follow you show up here."
        case .map: return "Places you log show up here."
        }
    }
}

/// The mark's drawing: each is a few plain shapes from the screen it stands for.
public enum StateMarkKind: String, CaseIterable, Equatable, Sendable {
    /// Explore: a glow over a neighbourhood, and its ring.
    case glow
    /// Activity: a dot, and rings going out from it.
    case ripple
    /// Nights: three stops on a line, lighting up in turn.
    case route
    /// Gallery: four photos, one brighter at a time.
    case tiles
    /// Lists: three rows, drawn out in turn.
    case bars
    /// Places: a pin that settles onto its shadow.
    case pin
    /// People: you, and faces going round.
    case orbit
}

/// One shape of a mark, in a unit square (0 to 1, y down).
public struct StateMarkShape: Equatable, Sendable {
    public enum Form: Equatable, Sendable {
        case dot
        case ring
        /// A rounded bar or tile `width` by `height`.
        case box
    }

    public var form: Form
    /// The centre.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// 0 to 1.
    public var opacity: Double
    /// Which of the three pastels it takes (0 pink, 1 peach, 2 lilac).
    public var tint: Int

    public init(_ form: Form, x: Double, y: Double, width: Double, height: Double? = nil,
                opacity: Double, tint: Int) {
        self.form = form
        self.x = x
        self.y = y
        self.width = width
        self.height = height ?? width
        self.opacity = opacity
        self.tint = tint
    }
}

public enum StateMarkSpec {
    /// The mark's side, in points.
    public static let size = 56.0
    /// One loop of every mark, in seconds: slow, so it reads as calm rather than busy.
    public static let period = 2.4
    /// The dimmest any shape's own opacity gets while it waits its turn.
    public static let dim = 0.35

    /// The mark's shapes `time` seconds in. Nil is the still frame (Reduce Motion, tests,
    /// screenshots): every shape in its place and lit.
    public static func shapes(_ kind: StateMarkKind, time: Double?) -> [StateMarkShape] {
        let t = time.map { phase($0) }
        switch kind {
        case .glow:
            let breath = t.map { wave($0) } ?? 1
            return [StateMarkShape(.dot, x: 0.5, y: 0.5, width: 0.62 + 0.16 * breath, opacity: 0.22, tint: 0),
                    StateMarkShape(.ring, x: 0.5, y: 0.5, width: 0.62 + 0.16 * breath, opacity: 0.4 + 0.2 * breath, tint: 2),
                    StateMarkShape(.dot, x: 0.5, y: 0.5, width: 0.2, opacity: 1, tint: 1)]
        case .ripple:
            let rings = [0.0, 0.5].map { offset -> StateMarkShape in
                let p = t.map { phase(($0 + offset) * period) } ?? (offset == 0 ? 0.45 : 0.85)
                return StateMarkShape(.ring, x: 0.5, y: 0.5, width: 0.2 + 0.72 * p,
                                      opacity: t == nil ? 0.6 - offset * 0.4 : 0.7 * (1 - p), tint: offset == 0 ? 0 : 2)
            }
            return rings + [StateMarkShape(.dot, x: 0.5, y: 0.5, width: 0.2, opacity: 1, tint: 1)]
        case .route:
            let spots = [(0.16, 0.68), (0.5, 0.32), (0.84, 0.62)]
            return spots.enumerated().map { i, p in
                StateMarkShape(.dot, x: p.0, y: p.1, width: 0.2, opacity: lit(i, of: 3, t), tint: i)
            }
        case .tiles:
            let spots = [(0.3, 0.3), (0.7, 0.3), (0.7, 0.7), (0.3, 0.7)]
            return spots.enumerated().map { i, p in
                StateMarkShape(.box, x: p.0, y: p.1, width: 0.32, opacity: lit(i, of: 4, t), tint: i % 3)
            }
        case .bars:
            return [0.86, 0.64, 0.74].enumerated().map { i, full in
                let length = t == nil ? full : full * (0.55 + 0.45 * lit(i, of: 3, t))
                return StateMarkShape(.box, x: 0.07 + length / 2, y: 0.26 + Double(i) * 0.24, width: length, height: 0.12,
                                      opacity: lit(i, of: 3, t), tint: i)
            }
        case .pin:
            let lift = t.map { 1 - wave($0) } ?? 0
            return [StateMarkShape(.box, x: 0.5, y: 0.84, width: 0.36 - 0.12 * lift, height: 0.07, opacity: 0.4 - 0.12 * lift, tint: 2),
                    StateMarkShape(.box, x: 0.5, y: 0.62 - 0.08 * lift, width: 0.07, height: 0.32, opacity: 0.9, tint: 1),
                    StateMarkShape(.dot, x: 0.5, y: 0.34 - 0.08 * lift, width: 0.36, opacity: 1, tint: 0)]
        case .orbit:
            let turn = (t ?? 0) * 2 * .pi
            let faces = (0..<3).map { i -> StateMarkShape in
                let a = turn + Double(i) * 2 * .pi / 3 - .pi / 2
                return StateMarkShape(.dot, x: 0.5 + 0.38 * cos(a), y: 0.5 + 0.38 * sin(a), width: 0.17, opacity: 0.9, tint: i)
            }
            return [StateMarkShape(.ring, x: 0.5, y: 0.5, width: 0.76, opacity: 0.35, tint: 2),
                    StateMarkShape(.dot, x: 0.5, y: 0.5, width: 0.26, opacity: 1, tint: 1)] + faces
        }
    }

    /// `time` as 0 to 1 through the loop.
    static func phase(_ time: Double) -> Double {
        guard time.isFinite else { return 0 }
        let p = (time / period).truncatingRemainder(dividingBy: 1)
        return p < 0 ? p + 1 : p
    }

    /// Up and back once a loop, 0 to 1.
    private static func wave(_ p: Double) -> Double { 0.5 - 0.5 * cos(p * 2 * .pi) }

    /// How lit shape `i` of `n` is: each peaks in its turn and fades to `dim`.
    private static func lit(_ i: Int, of n: Int, _ p: Double?) -> Double {
        guard let p else { return 1 }
        return dim + (1 - dim) * wave(phase((p - Double(i) / Double(n) + 0.5) * period))
    }
}
