import Foundation

// Growth flows A1 and E1 (Noah's picks, Dec 17; mockups "Lore growth flows"):
// - A1: logging a night ends on its share card. Rank, the reveal, "Who was there?" (or Skip),
//   then the card, with one Share button (the iPhone share sheet) and "Not now". The night is
//   saved either way; editing the card stays on the night, as before.
// - E1: a night of yours with nobody on it gets one quiet "Who was there? · Add people" row on
//   its card in Nights and on its page. No badge, no count, no reminder; it goes once anyone
//   is added.

/// A1: the share card as the add flow's last screen.
public enum ShareEnding {
    public static let title = "Share the night"
    public static let notNow = "Not now"
    public static let footnote = "The night is saved either way. Share it any time from the night."
    /// The one button: the iPhone share sheet with the card image (Instagram, Messages and Save
    /// Image are all in it).
    public static let share = "Share"

    /// "Saved · #2 of your nights" over the card. Just "Saved" for a first night and for the last
    /// of several, so the line never reads as a low grade (docs/emotion-guardrails.md, Reveal).
    public static func savedLine(position: Int, total: Int) -> String {
        guard total > 1, position >= 1, position < total else { return "Saved" }
        return "Saved · #\(position) of your nights"
    }

    /// Where the add flow goes next, from "Who was there?" on.
    public enum Step: Equatable {
        /// "Send the night to …": people not on Lore were added.
        case invite
        /// The share card (A1).
        case shareCard
        /// The flow closes, to Profile → Nights on the night just logged.
        case close
    }

    /// After "Who was there?", saved or skipped. `hasNight` is false only if the flow somehow has
    /// no logged night, which has no card to show.
    public static func afterWho(hasInvitees: Bool, hasNight: Bool) -> Step {
        if hasInvitees { return .invite }
        return hasNight ? .shareCard : .close
    }

    /// After the invite step.
    public static func afterInvite(hasNight: Bool) -> Step { hasNight ? .shareCard : .close }

    /// After the share card ("Not now", or after sharing): always the end.
    public static let afterShareCard: Step = .close

    /// Whether the reveal keeps its own "Share the card" link. Not when the card comes at the end
    /// anyway; yes when the reveal is the last screen (ranking a friend's night, "Rank it too").
    public static func revealOffersShareLink(asksWhoWasThere: Bool) -> Bool { !asksWhoWasThere }
}

/// E1: the quiet row on every night of yours: "Who was there? · Add people" with nobody on it,
/// "Anyone else? · Add people" once someone is (Dec 23: adding people is how friends find Lore).
public enum UntaggedNight {
    public static let title = "Who was there?"
    public static let moreTitle = "Anyone else?"
    public static let action = "Add people"

    public static func title(hasPeople: Bool) -> String { hasPeople ? moreTitle : title }

    /// True when nobody is on the night: no tagged account (night or stop) and no "with" text.
    public static func isUntagged(taggedCount: Int, person: String) -> Bool {
        taggedCount == 0 && person.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the row shows.
    /// - isOwnNight: only the night's owner sees it.
    /// - isFriendsNightCopy: your copy of a friend's night (someone tagged you): never.
    /// - tagsKnown: the server's tags for the night have been asked for (or it has none to ask
    ///   for), so the row never asks "Who was there?" on a tagged night while its tags load, and
    ///   its screen opens with everyone filled in.
    public static func showsAddPeopleRow(isOwnNight: Bool, isFriendsNightCopy: Bool, tagsKnown: Bool) -> Bool {
        isOwnNight && !isFriendsNightCopy && tagsKnown
    }
}
