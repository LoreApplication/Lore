import Foundation

// - The page after ranking (Dec 29 2026): the night over its photo, where it came among your nights,
//   each place with its rank, then Share this night and Done. It replaced a stop after every place, the
//   reveal and the share card at the end. "Who was there?" is a row on it.
// - E1: a night of yours with nobody on it gets one quiet "Who was there? · Add people" row on
//   its card in Nights and on its page. No badge, no count, no reminder; it goes once anyone
//   is added.

/// The words of the page after ranking.
public enum ShareEnding {
    public static let share = "Share this night"
    /// The row to "Who was there?": that, until someone is on the night. `faces`: its photos have at least two faces in
    /// them (`FacesAsk`).
    public static func who(person: String, faces: Bool = false) -> String {
        let nobody = UntaggedNight.isUntagged(taggedCount: 0, person: person)
        return faces && nobody ? FacesAsk.lead : UntaggedNight.title(hasPeople: !nobody)
    }

    /// Under it: who joined the plan you sent for this evening, or what the row does.
    public static func whoSub(joinedPlan names: [String], faces: Bool = false) -> String {
        guard !names.isEmpty else { return faces ? FacesAsk.question : UntaggedNight.action }
        let shown = names.count > 3 ? Array(names.prefix(2)) + ["\(names.count - 2) more"] : names
        return "\(WhoQuick.andList(shown)) joined your plan"
    }

    /// Under the row that sends the night to the people on it who aren't on Lore.
    public static func sendSub(_ names: [String]) -> String {
        names.count == 1 ? "Isn\u{2019}t on Lore yet" : "Aren\u{2019}t on Lore yet"
    }

    /// Whether the page's Done opens "Who was there?" first: once a night at most, and only when it has
    /// someone to ask about. Never for a night added on the one page, which had it.
    /// - offered: the page has the row (not an Only me night, nor a friend's you ranked).
    /// - opened: it has been opened since this night was ranked.
    /// - onNight: how many people are on the night.
    /// - joinersWaiting: someone joined your plan and isn't on the night yet, or that couldn't be read.
    public static func doneAsksWho(offered: Bool, opened: Bool, onNight: Int, joinersWaiting: Bool) -> Bool {
        offered && !opened && (onNight == 0 || joinersWaiting)
    }

    /// What the page leads with.
    public struct Headline: Equatable, Sendable {
        /// "#2". Nil when the rank wouldn't flatter the night: the words stand alone.
        public let rank: String?
        public let words: String
        /// One quiet line under it, if any.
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
    /// - estimated: a past night, placed after a few questions: "~#12".
    public static func headline(position: Int, total: Int, bucket: Bucket?, passed: String? = nil,
                                estimated: Bool = false) -> Headline {
        if total <= 1 { return Headline(rank: nil, words: "Your first night", lines: ["It's in your lore now"]) }
        if RevealTier.of(bucket: bucket) == .meh {
            return Headline(rank: nil, words: "Still a story", lines: ["It's in your lore now"])
        }
        guard position >= 1, position < total else {
            return Headline(rank: nil, words: "It's in your lore now")
        }
        let below = passed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Headline(rank: RankFunCopy.rankText(position: position, estimated: estimated),
                        words: position == 1 && !estimated ? "your best night yet" : "of all your nights",
                        lines: below.isEmpty || estimated ? [] : ["Just ahead of \(below)"])
    }

    /// "Earned tonight: Night owl · silver".
    public static func earned(_ badge: String) -> String { "Earned tonight: \(badge)" }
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
