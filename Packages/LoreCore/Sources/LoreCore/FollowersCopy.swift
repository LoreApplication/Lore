import Foundation

/// The words around who follows you, and removing one of them without blocking them (Noah, Dec 24
/// 2026). Names only, never a count (docs/emotion-guardrails.md).
public enum FollowersCopy {
    public static let followingTab = "Following"
    public static let followersTab = "Followers"
    public static let empty = "People who follow you show up here."
    public static let loadFailed = "Couldn't load who follows you."

    /// On a row, and the button that says yes.
    public static let remove = "Remove"
    /// On someone's profile, in the ••• menu.
    public static let menuItem = "Remove follower"

    public static func question(name: String) -> String { "\(remove) \(name)?" }

    /// What happens, true for the caller's own account. On a private account a night they're tagged
    /// on goes too (`private_accounts_hide_nights`); on a public one it stays. `isPrivate` nil: the
    /// setting couldn't be read, so both are said.
    public static func message(isPrivate: Bool?) -> String {
        switch isPrivate {
        case .some(false):
            return "They won't be told. They'll stop seeing your nights, unless they're on them. They can follow you again."
        case .some(true):
            return "They won't be told. They'll stop seeing your nights, even ones they're on. They'd have to ask to follow you again."
        case .none:
            return "They won't be told, and they'll stop seeing your nights. They can follow you again, or ask to if your account is private."
        }
    }

    public static func failedTitle(name: String) -> String { "Couldn't remove \(name)" }
    public static let failedMessage = "They still follow you. Try again."
    /// For VoiceOver, once the row is gone.
    public static func removed(name: String) -> String { "\(name) removed" }
}
