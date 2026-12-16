import Foundation

/// One row of Profile's "Get started" checklist for a new user.
public struct GetStartedStep: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case account, firstNight, follow, rank
    }

    public let kind: Kind
    public let title: String
    /// The line under the title, if any.
    public let detail: String?
    public let done: Bool
    /// How far along a counted step is, e.g. 1 of 3. Nil for a step with no count, and for
    /// the follow step while the following count is unknown.
    public let progress: Int?
    public let target: Int?

    public init(kind: Kind, title: String, detail: String?, done: Bool, progress: Int?, target: Int?) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.done = done
        self.progress = progress
        self.target = target
    }

    /// "N of M" on the trailing edge of an unfinished counted step. Done rows show a check instead.
    public var progressLabel: String? {
        guard !done, let progress, let target else { return nil }
        return "\(progress) of \(target)"
    }
}

/// The four checklist steps, in order: make your account (always done), log your first night,
/// follow `followTarget` people, rank `unlockAt` nights (the scores threshold).
///
/// - Parameters:
///   - nights: Nights the user has logged.
///   - rankedNights: Nights with a bucket, the same count that unlocks scores.
///   - following: People the user follows, or nil while unknown (not loaded, or failed).
///   - unlockAt: Ranked nights needed before scores show (`RankingConfig.minRankedBeforeScores`).
///   - followTarget: People to follow. Defaults to the friend leaderboard's threshold.
public func getStartedSteps(nights: Int, rankedNights: Int, following: Int?, unlockAt: Int,
                            followTarget: Int = ProfileUnlocks.leaderboardFollowing) -> [GetStartedStep] {
    let rankTarget = max(1, unlockAt)
    let followGoal = max(1, followTarget)
    return [
        GetStartedStep(kind: .account, title: "Make your account", detail: nil,
                       done: true, progress: nil, target: nil),
        GetStartedStep(kind: .firstNight, title: "Log your first night", detail: "It becomes your #1",
                       done: nights >= 1, progress: nil, target: nil),
        GetStartedStep(kind: .follow, title: "Follow \(followGoal) friends", detail: nil,
                       done: (following ?? 0) >= followGoal,
                       progress: following.map { min(max(0, $0), followGoal) }, target: followGoal),
        GetStartedStep(kind: .rank, title: "Rank \(rankTarget) nights", detail: "Then your scores show up",
                       done: rankedNights >= rankTarget,
                       progress: min(max(0, rankedNights), rankTarget), target: rankTarget),
    ]
}

/// True once every step is done. An unknown following count is never done.
public func getStartedAllDone(_ steps: [GetStartedStep]) -> Bool {
    steps.allSatisfy(\.done)
}

/// How many steps are done, for the "1 of 4" in the card header.
public func getStartedDoneCount(_ steps: [GetStartedStep]) -> Int {
    steps.filter(\.done).count
}

/// Whether Profile shows the card.
///
/// Hidden once dismissed (the user tapped Hide, or every step was done once; the app keeps
/// that flag so the card never comes back) and when every step is done. It also waits until
/// the counts are known: the user's library has loaded (`libraryLoaded`; before that, or
/// offline, nights and ranked nights read 0) and the following count has loaded (nil is
/// unknown, not 0). Otherwise an existing user sees the card flash in with "0 of 10", and an
/// offline one sees it with the wrong progress.
public func getStartedCardVisible(_ steps: [GetStartedStep], following: Int?, libraryLoaded: Bool,
                                  dismissed: Bool) -> Bool {
    if dismissed || !libraryLoaded || following == nil { return false }
    return !getStartedAllDone(steps)
}
