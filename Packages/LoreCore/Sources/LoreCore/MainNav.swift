import Foundation

/// The app's main tabs (the app calls them `AppTab`). Explore and Activity came with Explore v1
/// (`LaunchFlags.exploreTab`); Lists comes with Profile v2 (`LaunchFlags.profileV2`). Which of
/// them the bottom bar shows is `MainNav`'s call.
public enum MainTab: String, CaseIterable, Sendable {
    case feed, profile
    case explore, activity
    case lists
}

/// One slot of the bottom bar, left to right: a tab, or the "+" (log a night) in the middle.
public enum BottomBarSlot: Hashable, Sendable {
    case tab(MainTab)
    case add
}

/// The bottom bar and the Activity bell for a set of launch flags (pure, so it's tested here).
///
/// - Neither flag: Feed · + · Profile.
/// - `exploreTab` (main today): Feed · Explore · + · Activity · Profile.
/// - `profileV2` (Profile v2 spec, "Feed bell + bottom bar"): Feed · Explore · + · Lists · Profile.
///   Activity is no longer a tab; it opens from a bell at the top right of Feed.
public struct MainNav: Equatable, Sendable {
    public var exploreTab: Bool
    public var profileV2: Bool

    public init(exploreTab: Bool = LaunchFlags.exploreTab, profileV2: Bool = LaunchFlags.profileV2) {
        self.exploreTab = exploreTab
        self.profileV2 = profileV2
    }

    /// The bar, left to right.
    public var bar: [BottomBarSlot] {
        if profileV2 {
            return [.tab(.feed), .tab(.explore), .add, .tab(.lists), .tab(.profile)]
        }
        if exploreTab {
            return [.tab(.feed), .tab(.explore), .add, .tab(.activity), .tab(.profile)]
        }
        return [.tab(.feed), .add, .tab(.profile)]
    }

    /// The tabs the bar has, left to right.
    public var tabs: [MainTab] {
        bar.compactMap { slot -> MainTab? in
            if case .tab(let t) = slot { return t }
            return nil
        }
    }

    public func shows(_ tab: MainTab) -> Bool { tabs.contains(tab) }

    /// Profile v2: Activity opens from a bell at the top right of Feed.
    public var hasActivityBell: Bool { profileV2 }

    /// Activity is in the app at all (as a tab or as the bell), so its dot is worth loading.
    public var hasActivity: Bool { shows(.activity) || hasActivityBell }

    /// The tab to select when `tab` is asked for (a tap, a restored or saved tab, a route).
    /// A tab this bar doesn't have maps to one it does: Activity → Feed (its bell lives there),
    /// Lists → Profile (where spots and Want to try live without Profile v2), anything else → Feed.
    public func resolve(_ tab: MainTab) -> MainTab {
        if shows(tab) { return tab }
        switch tab {
        case .lists: return .profile
        default: return .feed
        }
    }

    /// A saved tab's raw value (for instance from before Profile v2) to the tab to show.
    /// Unknown or missing values land on Feed.
    public func restore(_ rawValue: String?) -> MainTab {
        resolve(rawValue.flatMap(MainTab.init(rawValue:)) ?? .feed)
    }

    /// Whether Activity (opened from the bell) is still open over Feed after a bar tap.
    /// Like a tab's navigation stack on iOS: tapping Feed while on Feed goes back to Feed's root;
    /// switching to another tab keeps Activity there for when you come back.
    public func activityOpenAfterTap(_ tapped: MainTab, from current: MainTab, activityOpen: Bool) -> Bool {
        guard hasActivityBell, activityOpen else { return false }
        return !(tapped == .feed && current == .feed)
    }

    /// The bell's VoiceOver label: "Activity", or "Activity, new activity" while its dot shows.
    public static func activityBellLabel(hasUnread: Bool) -> String {
        hasUnread ? "Activity, new activity" : "Activity"
    }
}
