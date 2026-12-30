import Foundation

// One extra at a time in the feed (Noah and Ben, Dec 28 2026). People you might know, a popular
// night, a trending one, the day's row, Lore's picks and the setup tips used to sit between the
// nights together. Now one of them has the spot for as long as the feed is open.
//
// - Friends' nights first: the spot is after the 2nd night, or lower when you've already read on.
// - The next one comes the next time you open the feed, never in place of the one on screen. Put
//   away, or done with, its spot stays empty until then.
// - Following fewer than 3 people, only people you might know comes between the nights.
// - Everyone gets a turn: the one shown longest ago is next, and on a tie the order here decides. One
//   you never scrolled to keeps its turn.
//
// Not extras, so never part of this: the week's recap, the Thursday-to-Sunday idea at the top, "Out
// last night?", New Year's, offline and error lines, a night waiting to send, the first night's
// outline, On this day and "You're all caught up".
//
// Rules only; the app's side is LoreApp/Views/FeedMixViews.swift.

/// What can take the feed's one spot, in the order that settles a tie.
public enum FeedExtraKind: String, CaseIterable, Codable, Sendable {
    /// The guide's "Who do you go out with?" and "Want an idea for tonight?", or the feed's first-open
    /// tip. At the top, where the guide always is.
    case setup
    case people
    /// A friend's night, labelled and moved up to the spot.
    case popular
    case trending
    /// Your night as a card early in the week, another saved place to start from later on.
    case day
    case picks
}

/// Whether one has something to show now.
public enum FeedExtraState: Equatable, Sendable {
    /// Still being asked for: nothing behind it goes ahead, so the spot is never filled and refilled.
    case waiting
    case nothing
    case ready
}

/// Whose turn it is, kept on the phone per account.
public struct FeedExtraTurns: Codable, Equatable, Sendable {
    /// The turn each was last on screen, counting up from 1.
    private var last: [String: Int] = [:]

    public init() {}

    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "feed.extras.\(id.lowercased())"
    }

    /// The one shown longest ago first; never shown counts as longest.
    public var order: [FeedExtraKind] {
        FeedExtraKind.allCases.enumerated()
            .sorted { (last[$0.element.rawValue] ?? 0, $0.offset) < (last[$1.element.rawValue] ?? 0, $1.offset) }
            .map(\.element)
    }

    /// Whose turn it is. Nil while the first in line is still loading, or when nobody has anything.
    /// `waited`: long enough, so whoever is still loading is passed over (and keeps its turn).
    public func next(_ states: [FeedExtraKind: FeedExtraState], waited: Bool = false) -> FeedExtraKind? {
        for kind in order {
            switch states[kind] ?? .nothing {
            case .ready: return kind
            case .waiting: if !waited { return nil }
            case .nothing: continue
            }
        }
        return nil
    }

    /// It came on screen.
    public mutating func shown(_ kind: FeedExtraKind) {
        last[kind.rawValue] = (last.values.max() ?? 0) + 1
    }
}

/// The extra in the feed now, and where.
public struct FeedExtra: Equatable {
    public enum Content: Equatable {
        /// Drawn at the top, not among the nights.
        case setup
        /// Who the row shows, by id.
        case people([String])
        /// The friend's night labelled "Popular with your friends".
        case popular(String)
        /// An unnamed route from the server (`hot_routes`): places, never people.
        case trending(ExploreRoute)
        case day
        case picks
    }

    public let content: Content
    /// It comes after this many nights, or at the end of a shorter feed.
    public let after: Int

    public init(_ content: Content, after: Int = FeedExtras.spot) {
        self.content = content
        self.after = after
    }

    public var kind: FeedExtraKind {
        switch content {
        case .setup: return .setup
        case .people: return .people
        case .popular: return .popular
        case .trending: return .trending
        case .day: return .day
        case .picks: return .picks
        }
    }

    /// Its row among the nights. The setup tips are at the top, and a popular night is a night.
    public var item: WeekFeedItem? {
        switch content {
        case .setup, .popular: return nil
        case .people: return .people
        case .trending: return .trending
        case .day: return .dayRow
        case .picks: return .picks
        }
    }
}

public enum FeedExtras {
    /// After this many nights.
    public static let spot = 2
    /// "On this day" stays out of a feed shorter than this when an extra is in it.
    public static let nightsForTwo = 5
    /// Following fewer people than this, who to follow is the only extra between the nights.
    public static let followsForAll = 3

    /// Leaves out what this account is too new for. The setup tips are above the nights, not between them.
    public static func allowed(_ states: [FeedExtraKind: FeedExtraState], following: Int) -> [FeedExtraKind: FeedExtraState] {
        following >= followsForAll ? states : states.filter { $0.key == .people || $0.key == .setup }
    }

    /// How long the first in line may keep the others waiting.
    public static let patience: TimeInterval = 6
    /// Away this long, coming back is opening the feed again.
    public static let awayTime: TimeInterval = 30 * 60

    /// Where an extra may join: `reached` is how many nights down the feed has been read, and nothing
    /// joins above that. Nil at the end of a feed that has been read to it: the end is on screen, and
    /// would be pushed away.
    public static func place(reached: Int, nights: Int, finished: Bool) -> Int? {
        if finished, reached >= nights, nights > spot { return nil }
        return max(spot, reached)
    }

    /// Whether coming back to the feed starts it again. Only from its top (`atTop`): further down,
    /// changing the spot would move what you're looking at.
    public static func startsAgain(away: TimeInterval, atTop: Bool) -> Bool { atTop && away >= awayTime }
}

extension GuideQuestion {
    /// Setting up, not asking about a real night.
    public var isSetup: Bool {
        switch self {
        case .plan, .people: return true
        case .foundNights, .lastNight, .weekend: return false
        }
    }
}
