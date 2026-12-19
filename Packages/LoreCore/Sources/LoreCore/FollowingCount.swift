import Foundation

/// The count beside "Following" on a friend's profile: "12 following", how many people they
/// follow (Ben, Dec 19 2026, #335 finding 178; docs/emotion-guardrails.md, Profile). Nil when it
/// isn't known (not loaded, or the server doesn't have the count yet) or is 0: nothing shows.
/// There is no label for how many people follow them, on purpose.
public func followingCountLabel(_ count: Int?) -> String? {
    guard let count, count > 0 else { return nil }
    return "\(count) following"
}
