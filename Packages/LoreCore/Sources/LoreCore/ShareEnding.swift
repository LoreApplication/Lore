import Foundation

// Growth flows A1 and E1 (Noah's picks, Dec 17; mockups "Lore growth flows"):
// - A1: logging a night ends on its share card. Rank, the reveal, "Who was there?" (or Skip),
//   then the night's own page: its rank and what moved, the card, a small Share (the iPhone share
//   sheet) and one big Done (Dec 23: most nights stay in Lore). Editing the card stays on the
//   night, as before.
// - E1: a night of yours with nobody on it gets one quiet "Who was there? · Add people" row on
//   its card in Nights and on its page. No badge, no count, no reminder; it goes once anyone
//   is added.

/// A1: the add flow's last screen: the night, its card, Share and Done.
public enum ShareEnding {
    /// The small button: the iPhone share sheet with the card image (Instagram, Messages and Save
    /// Image are all in it).
    public static let share = "Share"
    /// The small button back to "Who was there?": that, until someone is on the night.
    public static func who(person: String) -> String {
        UntaggedNight.title(hasPeople: !UntaggedNight.isUntagged(taggedCount: 0, person: person))
    }

    /// What the page leads with.
    public struct Headline: Equatable, Sendable {
        /// "#2", big. Nil when the rank wouldn't flatter the night: the words stand alone.
        public let rank: String?
        public let words: String
        /// What moved: two short lines at most.
        public let lines: [String]

        public init(rank: String?, words: String, lines: [String] = []) {
            self.rank = rank
            self.words = words
            self.lines = lines
        }

        /// As VoiceOver reads it.
        public var spoken: String {
            ([[rank, words].compactMap { $0 }.joined(separator: " ")] + lines).joined(separator: ", ")
        }
    }

    /// The night's rank and what moved. A meh night, and one that came last, lead with the night and
    /// never a rank (docs/emotion-guardrails.md, Reveal).
    /// - passed: the night now right below this one (`RevealClimb.title`).
    /// - moment: one more thing tonight changed ("You're up to 5 nights with Ava").
    public static func headline(position: Int, total: Int, bucket: Bucket?, passed: String? = nil,
                                moment: String? = nil) -> Headline {
        let extra = [moment].compactMap { $0 }
        if total <= 1 { return Headline(rank: nil, words: "Your first night", lines: ["It's in your lore now"] + extra) }
        if RevealTier.of(bucket: bucket) == .meh {
            return Headline(rank: nil, words: "Still a story", lines: ["It's in your lore now"] + extra)
        }
        guard position >= 1, position < total else {
            return Headline(rank: nil, words: "It's in your lore now", lines: extra)
        }
        let below = passed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Headline(rank: "#\(position)", words: position == 1 ? "your best night yet" : "of your nights",
                        lines: (below.isEmpty ? [] : ["Just ahead of \(below)"]) + extra)
    }

    /// "Earned tonight: Night owl · silver".
    public static func earned(_ badge: String) -> String { "Earned tonight: \(badge)" }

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

    /// After the share card (Done, or after sharing): always the end.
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
