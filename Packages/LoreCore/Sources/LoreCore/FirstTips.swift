import Foundation

// MARK: - First-open tips
//
// The first time someone new opens each main place, one small card says what it's for and the one
// thing to do there (Noah, Dec 27 2026: "so it feels like you have stuff to do"). One at a time, once
// ever, with no steps or progress. The views are in `FirstTipsViews`.

public enum FirstTip: String, CaseIterable, Codable, Sendable {
    case feed, lists, explore, you
    /// Logging a night.
    case log

    /// The tip for a tab. Activity explains itself while it's empty.
    public init?(tab: MainTab) {
        switch tab {
        case .feed: self = .feed
        case .lists: self = .lists
        case .explore: self = .explore
        case .profile: self = .you
        case .activity: return nil
        }
    }

    /// Two very short sentences at most: what it is, then the one thing to do. Each has to stay true
    /// of what Lore does: who sees a night is in docs/privacy-policy.md.
    public var line: String {
        switch self {
        case .feed: return "Your friends' nights show up here. Tap + to add yours."
        case .lists: return "The places you rank become top 10s here. Tap New list for a private one of your own."
        case .explore: return "Your friends' nights and places to try, never anyone's live location. Tap one to open it."
        case .you: return "Your nights and your people live here. Tap + to add a night."
        case .log: return "Add where you went, then rank it. Your followers can see it, unless you turn on Only me."
        }
    }
}

/// What's kept on the phone per account: whether it gets tips at all, and the ones it has had.
public struct FirstTipsRecord: Codable, Equatable, Sendable {
    /// Settled the first time Lore knows this account's nights, and never again: someone who has
    /// logged a night knows their way around.
    public let getsTips: Bool
    public private(set) var seen: Set<FirstTip> = []

    public init(nightCount: Int) { getsTips = nightCount == 0 }

    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.firstTips.\(id.lowercased())"
    }

    public mutating func markSeen(_ tip: FirstTip) { seen.insert(tip) }

    public func isDue(_ tip: FirstTip) -> Bool { getsTips && !seen.contains(tip) }
}

public enum FirstTips {
    /// The tip to show now, or nil. `record` is nil until this account's nights are known.
    ///
    /// Logging covers the tabs, so while it's open only its own tip can show. `covered`: something
    /// else is over the tabs. `feedIsFree`: the feed has loaded, and no card on it is asking about a
    /// night or a person. A tip held back by either is still due later.
    public static func showing(tab: MainTab, isLogging: Bool, covered: Bool, feedIsFree: Bool,
                               record: FirstTipsRecord?) -> FirstTip? {
        guard let record, let tip = place(tab: tab, isLogging: isLogging), record.isDue(tip) else { return nil }
        if isLogging { return tip }
        if covered || (tip == .feed && !feedIsFree) { return nil }
        return tip
    }

    /// Whose tip belongs to where they are now, due or not.
    public static func place(tab: MainTab, isLogging: Bool) -> FirstTip? {
        isLogging ? .log : FirstTip(tab: tab)
    }

    /// The feed is what they're looking at. It loads behind first run and other tabs too, and what's up
    /// there hasn't been seen, so it hasn't had its turn (`FeedExtras`).
    public static func feedIsInSight(tab: MainTab, isLogging: Bool, covered: Bool) -> Bool {
        !covered && place(tab: tab, isLogging: isLogging) == .feed
    }

    /// Whether the feed's tip can go up, given the card that's waiting at the top of the feed. The
    /// guide and the invitation to log a first night wait for it; anything about a real night or
    /// person goes first.
    public static func feedIsFree(isLoaded: Bool, topCard: FeedTopCard?, logCard: LogNightCard?) -> Bool {
        guard isLoaded else { return false }
        guard let topCard else { return true }
        switch topCard {
        case .newYears, .joined, .lastNight: return false
        case .logNight: return logCard == .firstNight
        case .tip, .guide, .week, .invite: return true
        }
    }
}
