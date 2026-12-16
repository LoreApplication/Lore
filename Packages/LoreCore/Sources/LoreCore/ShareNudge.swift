import Foundation

// "Make yours public?": a gentle prompt on your own private copy of a night friends tagged
// you in, when the others who were there shared theirs. Product decision, Dec 10.

/// The prompt's line, or nil to show nothing.
/// - myCopyIsPrivate: this night is your own copy of a friend's night, and it's private.
/// - dismissed: you tapped "Not now" on this night before.
/// - othersShared: other tagged friends whose copies you can see (not you, not the owner).
/// - othersPrivate: other friends whose copies are private too (anonymous rows).
/// Shown only when at least one other tagged friend shared theirs. "Everyone else" only when
/// nobody else kept theirs private, so the line is never untrue.
public func shareNudgeMessage(myCopyIsPrivate: Bool, dismissed: Bool,
                              othersShared: Int, othersPrivate: Int) -> String? {
    guard myCopyIsPrivate, !dismissed, othersShared > 0 else { return nil }
    return othersPrivate == 0
        ? "Everyone else shared this night. Make yours public?"
        : "Others who were there shared this night. Make yours public?"
}

/// The button that makes the night public.
public let shareNudgeAction = "Make it public"
/// The button that hides the prompt for good on this night.
public let shareNudgeDismiss = "Not now"

/// Remembers "Not now" per night and per user, so a second account on the phone still
/// sees its own prompt. Pure: the app keeps `keys` in UserDefaults.
public struct ShareNudgeDismissals: Equatable {
    public private(set) var keys: Set<String>

    public init(keys: Set<String> = []) { self.keys = keys }

    public static func key(userId: String, nightId: String) -> String {
        "\(userId.lowercased())|\(nightId.lowercased())"
    }

    public func isDismissed(userId: String, nightId: String) -> Bool {
        keys.contains(Self.key(userId: userId, nightId: nightId))
    }

    public mutating func dismiss(userId: String, nightId: String) {
        keys.insert(Self.key(userId: userId, nightId: nightId))
    }
}
