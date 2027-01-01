import Foundation

/// Which Profile entries have been earned. A feature shows once there is enough behind it
/// to be worth opening: an empty Year in review or a one-friend leaderboard makes the app
/// feel empty. Entries that aren't earned are hidden, with no "locked" placeholder.
public struct ProfileUnlocks: Equatable, Sendable {
    /// Nights dated in one year (`yearInReviewUnlockNights`) needed before its entry shows.
    public static let yearInReviewNights = 10
    /// People the user follows needed before the friend leaderboard entry shows.
    public static let leaderboardFollowing = 3

    public let yearInReview: Bool
    public let leaderboard: Bool

    public init(yearInReview: Bool, leaderboard: Bool) {
        self.yearInReview = yearInReview
        self.leaderboard = leaderboard
    }
}

/// What Profile shows. `followingCount` is nil until it has loaded (or when it couldn't
/// load); the leaderboard stays hidden while it is unknown. `hasYearPack`: Year in review holds
/// your Jan 1 pack (`JanFirstPack.reviewYear`). It's the only way back to the pack, so it shows
/// then however few nights there are.
public func profileUnlocks(nightsThisYear: Int, followingCount: Int?, hasYearPack: Bool = false) -> ProfileUnlocks {
    ProfileUnlocks(
        yearInReview: hasYearPack || nightsThisYear >= ProfileUnlocks.yearInReviewNights,
        leaderboard: (followingCount ?? 0) >= ProfileUnlocks.leaderboardFollowing
    )
}

/// The night count that unlocks Year in review: the most nights dated in any one year
/// (`nightYears` holds each dated night's year). Once a year has reached the threshold the
/// entry stays, so logging the first night of January doesn't hide last year's review.
public func yearInReviewUnlockNights(nightYears: [Int]) -> Int {
    var perYear: [Int: Int] = [:]
    for year in nightYears { perYear[year, default: 0] += 1 }
    return perYear.values.max() ?? 0
}

/// Where Year in review opens from once it is unlocked. Its longest-streak tile is one of the
/// three places the weekly streak shows (with the weekly recap and the profile; Ben, Dec 17), so
/// it must be reachable in the build people get.
public enum YearInReviewEntry: Equatable, Sendable {
    /// The card under the streak in Profile v2's header.
    case profileHeader
    /// The old tabbed profile's Stats tab.
    case statsTab
}

/// Nil only for the old one-page profile (neither v2 nor tabs), which has no entry. Profile v2
/// had none either until the launch bug bash: the Stats tab's card was the only way in, and v2
/// has no Stats tab, so Year in review couldn't be opened in the launch build.
public func yearInReviewEntry(profileV2: Bool, tabsShown: Bool) -> YearInReviewEntry? {
    if profileV2 { return .profileHeader }
    return tabsShown ? .statsTab : nil
}
