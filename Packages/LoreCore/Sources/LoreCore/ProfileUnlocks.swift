import Foundation

/// Which Profile entries have been earned. A feature shows once there is enough behind it
/// to be worth opening: an empty Year in review makes the app feel empty. Entries that
/// aren't earned are hidden, with no "locked" placeholder. (The friend leaderboard was cut
/// on Dec 12: see docs/emotion-guardrails.md, Profile.)
public struct ProfileUnlocks: Equatable, Sendable {
    /// Nights dated in one year (`yearInReviewUnlockNights`) needed before its entry shows.
    public static let yearInReviewNights = 10

    public let yearInReview: Bool

    public init(yearInReview: Bool) {
        self.yearInReview = yearInReview
    }
}

/// What Profile shows.
public func profileUnlocks(nightsThisYear: Int) -> ProfileUnlocks {
    ProfileUnlocks(yearInReview: nightsThisYear >= ProfileUnlocks.yearInReviewNights)
}

/// The night count that unlocks Year in review: the most nights dated in any one year
/// (`nightYears` holds each dated night's year). Once a year has reached the threshold the
/// entry stays, so logging the first night of January doesn't hide last year's review.
public func yearInReviewUnlockNights(nightYears: [Int]) -> Int {
    var perYear: [Int: Int] = [:]
    for year in nightYears { perYear[year, default: 0] += 1 }
    return perYear.values.max() ?? 0
}
