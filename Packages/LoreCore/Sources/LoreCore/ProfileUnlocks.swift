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
/// load); the leaderboard stays hidden while it is unknown.
public func profileUnlocks(nightsThisYear: Int, followingCount: Int?) -> ProfileUnlocks {
    ProfileUnlocks(
        yearInReview: nightsThisYear >= ProfileUnlocks.yearInReviewNights,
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
