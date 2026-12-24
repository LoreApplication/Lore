import Foundation

// Empty states for a new account, and for one with nights but no friends on Lore yet (Dec 17).
// Each one is a single warm line and one next step, and the step is always something the app
// already does: log a night, or share your invite link. No guilt, no streaks, no counts
// (docs/emotion-guardrails.md).

/// The one next step an empty state offers.
public enum EmptyStateAction: String, Equatable, Sendable {
    /// The add flow, dated last night (Profile's and Lists' "Log last night").
    case logNight
    /// The share sheet with your invite link (Feed's and Profile's Invite).
    case inviteFriends

    /// The button's title. No arrows or exclamation points (docs/style-guide.md).
    public var buttonTitle: String {
        switch self {
        case .logNight: return "Log a night"
        case .inviteFriends: return "Invite friends"
        }
    }
}

/// One empty state: its line and its button.
public struct EmptyStateCopy: Equatable, Sendable {
    public let line: String
    public let action: EmptyStateAction

    public init(line: String, action: EmptyStateAction) {
        self.line = line
        self.action = action
    }

    public var buttonTitle: String { action.buttonTitle }
}

public enum EmptyStates {
    /// Your profile's Nights tab with no nights yet.
    public static let profileNights = EmptyStateCopy(
        line: "Every night you log lands here.", action: .logNight)

    /// Your profile's Gallery with no photos yet (no nights, or nights without photos).
    public static let profileGallery = EmptyStateCopy(
        line: "Add photos when you log a night and they show up here.", action: .logNight)

    /// Activity with nothing in it yet.
    public static let activity = EmptyStateCopy(
        line: "When friends react to your nights, comment or add you to one, it shows up here.", action: .inviteFriends)

    /// The feed while none of the people you follow has posted a night: above the Invite button.
    public static let feedInvite = EmptyStateCopy(
        line: "Invite the people you go out with to see their nights here.", action: .inviteFriends)
}

/// What the feed shows in place of friends' nights.
public enum FeedEmptyState: Equatable, Sendable {
    /// Friends' nights are there (or the feed is loading, or its load failed and says so).
    case none
    /// Following nobody: the first-run card. The example night only shows while you have no
    /// nights of your own; once you do, yours fill the feed instead.
    case firstRun(showsExample: Bool)
    /// Following someone, but no friend's night yet: one line over the Invite button, and your
    /// own nights (if any) under it.
    case invite
}

/// Which empty state the feed shows. `nightOwnerIds` are the owners of the nights loaded: the
/// people you follow and you (`FeedView.feedAuthors`), so a night whose owner you don't follow
/// is your own.
/// `hasMore`: the feed has more pages. A first page that is all your own nights doesn't mean no
/// friend has a night (theirs can be older, further down), so the invite line waits until the
/// feed has nothing more to load.
public func feedEmptyState(isLoading: Bool, loadFailed: Bool, followedIds: [String],
                           nightOwnerIds: [String?], hasMore: Bool = false) -> FeedEmptyState {
    if feedShowsFirstRun(isLoading: isLoading, loadFailed: loadFailed, followingCount: followedIds.count) {
        return .firstRun(showsExample: nightOwnerIds.isEmpty)
    }
    if isLoading || loadFailed { return .none }
    let followed = Set(followedIds.map { $0.lowercased() })
    let friendNights = nightOwnerIds.filter { followed.contains(($0 ?? "").lowercased()) }.count
    return friendNights == 0 && !hasMore ? .invite : .none
}
