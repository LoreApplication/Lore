import Foundation

// Engagement: the relevance feed's local tidy-up, hint cards, "Were you out?", Stayed in and
// suggested follows. The server ranks and builds everything (ALGORITHMS.md, Dec 12); these are
// the small pure rules the phone applies on top, so they can be tested without the app.

// MARK: - Relevance feed

/// Never more than this many nights in a row by the same person (Ben's pick, Dec 13: "never more
/// than 2 in a row", over "at most 2 in the top 10"). The server's `ranked_feed` applies the same
/// rule (`lore_private.feed_author_spread`, `algo_params.feed_max_run`).
public let feedSpreadMaxRun = 2

/// The order to show a page of nights in, as indices into `authors` (one author id per night, in
/// the order the server sent them), or nil when nothing moves. The page is walked in order; a
/// night that would make more than `maxRun` in a row by one person waits, and the next night by
/// someone else goes first. Everything else keeps its order and nothing is dropped. Only when no
/// one else is left on the page does a longer run stay. `previous` is the authors of the nights
/// already on screen above this page (oldest first), so a run that started on the last page counts
/// too. A page the server already spread comes back nil, so it's never re-sorted. Author ids are
/// compared case-insensitively.
public func feedAuthorSpread(_ authors: [String], maxRun: Int = feedSpreadMaxRun,
                             after previous: [String] = []) -> [Int]? {
    guard maxRun > 0, !authors.isEmpty else { return nil }
    let keys = authors.map { $0.lowercased() }
    // The run the page starts in: the last author on screen and how many in a row they have.
    var runBy: String? = previous.last?.lowercased()
    var runLength = 0
    if let last = runBy {
        for author in previous.reversed() {
            guard author.lowercased() == last else { break }
            runLength += 1
        }
    }
    var used = [Bool](repeating: false, count: keys.count)
    var order: [Int] = []
    order.reserveCapacity(keys.count)
    var first = 0
    for _ in keys.indices {
        while used[first] { first += 1 }
        var pick = first
        if runLength >= maxRun, keys[pick] == runBy {
            var i = pick + 1
            while i < keys.count, used[i] || keys[i] == runBy { i += 1 }
            if i < keys.count { pick = i }
        }
        used[pick] = true
        order.append(pick)
        if keys[pick] == runBy {
            runLength += 1
        } else {
            runBy = keys[pick]
            runLength = 1
        }
    }
    return order == Array(keys.indices) ? nil : order
}

/// The longest run of nights in a row by one person (case-insensitive). 0 for an empty feed.
public func feedLongestAuthorRun(_ authors: [String]) -> Int {
    var longest = 0
    var current = 0
    var last: String?
    for author in authors.map({ $0.lowercased() }) {
        current = author == last ? current + 1 : 1
        last = author
        longest = max(longest, current)
    }
    return longest
}

// MARK: - Hint cards

/// The kinds of card `get_my_hints` sends. Server values are snake case; the British spellings
/// the first contract used are accepted too.
public enum HintKind: String, CaseIterable, Sendable {
    case friendsOut = "friends_out"
    case trend
    case newNeighborhood = "new_neighborhood"
    case friendsFavorite = "friends_favorite"
    case popular

    public init?(serverValue: String) {
        switch serverValue.lowercased() {
        case "friends_out": self = .friendsOut
        case "trend": self = .trend
        case "new_neighborhood", "new_neighbourhood": self = .newNeighborhood
        case "friends_favorite", "friends_favourite": self = .friendsFavorite
        case "popular": self = .popular
        default: return nil
        }
    }

    /// Built from everyone's anonymous nights. Turning off "Include my nights in anonymous
    /// trends" hides these too (reciprocity). Friends' favorites come from nights the person can
    /// already see, so they stay.
    public var isAnonymousTrend: Bool { self == .trend || self == .newNeighborhood || self == .popular }

    /// Trend cards proper; the cold-start cards only show when none of these is left.
    public var isRisingTrend: Bool { self == .trend || self == .newNeighborhood }
}

/// A hint as the placement rules see it: a stable id (for dismissals) and its kind.
public struct HintCandidate: Equatable, Sendable {
    public let id: String
    public let kind: HintKind
    public init(id: String, kind: HintKind) {
        self.id = id
        self.kind = kind
    }
}

/// A stable id for one hint on one day: the same card sent again on the same day has the same
/// id, so dismissing it keeps it gone.
public func hintId(kind: HintKind, placeName: String?, neighborhood: String?, nightDate: String?) -> String {
    func norm(_ s: String?) -> String {
        (s ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    return [kind.rawValue, norm(placeName), norm(neighborhood), norm(nightDate)].joined(separator: "|")
}

/// Which hints the feed shows: `lead` sits at the very top (the friends-went-out card), and
/// `inline` go between nights (at most two place cards).
public struct FeedHintPick: Equatable, Sendable {
    public var lead: String?
    public var inline: [String]
    public init(lead: String? = nil, inline: [String] = []) {
        self.lead = lead
        self.inline = inline
    }
}

/// Picks the hints to show, in the server's order:
/// - dismissed ones (today) are left out;
/// - with anonymous trends off, trend, new-neighborhood and popular cards are left out;
/// - the friends-went-out card leads, unless "Were you out?" is showing (never both) or none of
///   last night's nights are loaded (tapping it would open nothing);
/// - place cards: rising trends first; the cold-start cards (friends' favorites, then popular)
///   only when no rising trend is left. At most `maxInline`.
public func pickFeedHints(_ hints: [HintCandidate], dismissed: Set<String>, trendsOn: Bool,
                          wereYouOutShowing: Bool, lastNightLoaded: Bool,
                          maxInline: Int = 2) -> FeedHintPick {
    let open = hints.filter { !dismissed.contains($0.id) && (trendsOn || !$0.kind.isAnonymousTrend) }
    var pick = FeedHintPick()
    if !wereYouOutShowing, lastNightLoaded {
        pick.lead = open.first(where: { $0.kind == .friendsOut })?.id
    }
    let rising = open.filter { $0.kind.isRisingTrend }
    let cold = open.filter { $0.kind == .friendsFavorite } + open.filter { $0.kind == .popular }
    pick.inline = Array((rising.isEmpty ? cold : rising).prefix(maxInline).map(\.id))
    return pick
}

/// Where the feed's extra cards go, by night index (0 is the first night card).
public struct FeedLayout: Equatable, Sendable {
    /// Inline hint index → the night it follows. Nil key: none.
    public var hintAfterNight: [Int: Int]
    /// An inline hint shown at the top, when there are no nights to put it after.
    public var hintAtTop: Int?
    /// The People-you-might-know row follows this night; nil keeps it above the nights.
    public var suggestionsAfterNight: Int?

    public init(hintAfterNight: [Int: Int] = [:], hintAtTop: Int? = nil, suggestionsAfterNight: Int? = nil) {
        self.hintAfterNight = hintAfterNight
        self.hintAtTop = hintAtTop
        self.suggestionsAfterNight = suggestionsAfterNight
    }
}

/// Lays out the feed's cards (mockup sheet-feed and the brief):
/// - the lead (friends went out, or "Were you out?") is above the first night;
/// - the first place card follows the first night;
/// - the People-you-might-know row follows the second night;
/// - the second place card follows the ninth night, about 8 nights further down. With 5 to 8
///   nights it follows the last one; with fewer it isn't shown.
/// So two extra cards are never next to each other. With no nights, one place card shows at the
/// top, and only when there is no lead.
public func feedLayout(nightCount: Int, inlineHints: Int, hasLead: Bool) -> FeedLayout {
    var layout = FeedLayout()
    if nightCount >= 2 { layout.suggestionsAfterNight = 1 }
    guard inlineHints > 0 else { return layout }
    if nightCount == 0 {
        if !hasLead { layout.hintAtTop = 0 }
        return layout
    }
    layout.hintAfterNight[0] = 0
    if inlineHints > 1, nightCount >= 5 {
        layout.hintAfterNight[min(8, nightCount - 1)] = 1
    }
    return layout
}

/// "×" on a hint, remembered for that day only, per signed-in user. Pure: the app keeps `keys` in
/// UserDefaults (the ShareNudge pattern) and drops other days' keys with `pruned(today:)`.
public struct HintDismissals: Equatable, Sendable {
    public private(set) var keys: Set<String>

    public init(keys: Set<String> = []) { self.keys = keys }

    public static func key(userId: String, day: String, hintId: String) -> String {
        "\(userId.lowercased())|\(day)|\(hintId)"
    }

    public func isDismissed(userId: String, day: String, hintId: String) -> Bool {
        keys.contains(Self.key(userId: userId, day: day, hintId: hintId))
    }

    /// The hint ids `userId` dismissed on `day`.
    public func dismissedIds(userId: String, day: String) -> Set<String> {
        let prefix = "\(userId.lowercased())|\(day)|"
        return Set(keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    public mutating func dismiss(userId: String, day: String, hintId: String) {
        keys.insert(Self.key(userId: userId, day: day, hintId: hintId))
    }

    /// Only `today`'s keys: a dismissal is for one day.
    public func pruned(today: String) -> HintDismissals {
        HintDismissals(keys: keys.filter { $0.split(separator: "|", omittingEmptySubsequences: false).dropFirst().first == Substring(today) })
    }
}

// MARK: - Copy

/// The friends'-nights hint card's line. Warm and about their stories: never "went out" next to
/// a question about you, never a name, never a count (docs/emotion-guardrails.md, Feed).
public func friendsOutHintTitle(friendCount: Int) -> String {
    friendCount == 1 ? "A fresh story from last night" : "Fresh stories from last night"
}

/// Under it: what a tap does.
public func friendsOutHintSubtitle(friendCount: Int) -> String {
    friendCount == 1 ? "Tap to see their night" : "Tap to see their nights"
}

/// "Were you out?" card: the question, then a warm line. About you only: no friends, no count.
public let wereYouOutTitle = "Were you out last night?"
public let wereYouOutLine = "Every kind of night counts."

/// "Saturday morning" over the card: today's weekday and part of the day.
public func promptDayLabel(now: Date, calendar: Calendar) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = "EEEE"
    let hour = calendar.component(.hour, from: now)
    let part = hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening"
    return "\(f.string(from: now)) \(part)"
}

/// The words on a place card.
public struct TrendCardText: Equatable, Sendable {
    /// "Trending in the West Village", over the headline, with the kind's icon.
    public let overline: String
    /// The venue, or the neighborhood when the venue can't be named.
    public let headline: String
    public let line: String
    /// Under the hairline: where the card comes from.
    public let source: String
    /// False when only the neighborhood shows: nothing to save to Want to try.
    public let namesVenue: Bool
}

/// A venue is named only when at least this many people went (ALGORITHMS.md, `trend_venue_min_people`).
public let trendVenueMinPeople = 5

/// How many strangers loved a place, never as an exact number (emotion audit Dec 13, P3;
/// docs/emotion-guardrails.md: counts are bucketed 10+, 20+). Under 10 it's just "Loved lately".
public func lovedLatelyLine(count: Int?) -> String {
    guard let count else { return "Loved lately" }
    if count >= 20 { return "20+ people loved it lately" }
    if count >= 10 { return "10+ people loved it lately" }
    return "Loved lately"
}

/// Builds a place card's words. Anonymous trends name the venue only at `trendVenueMinPeople` or
/// more; below that (or with no venue) the card names the neighborhood and says "A few people".
/// Cards built from strangers' nights (trends, new neighborhoods, popular) never show an exact
/// count: their line is the bucketed `lovedLatelyLine`, whatever the server's subtitle says.
/// Friends' favorites come from nights the person can already see, so they keep the server's line.
public func trendCardText(kind: HintKind, title: String, subtitle: String, placeName: String?,
                          neighborhood: String?, count: Int?) -> TrendCardText {
    let area = neighborhood?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let venue = placeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let serverTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let serverLine = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)

    let defaultOverline: String
    switch kind {
    case .trend, .friendsOut: defaultOverline = area.isEmpty ? "Trending near you" : "Trending in \(area)"
    case .newNeighborhood: defaultOverline = "New neighborhood for you"
    case .friendsFavorite: defaultOverline = "Your friends' favorites"
    case .popular: defaultOverline = "Popular on Lore this month"
    }
    let source: String
    switch kind {
    case .friendsFavorite: source = "From your friends' nights"
    case .popular: source = "From public nights on Lore"
    default: source = "From anonymous nights on Lore"
    }

    let guarded = kind.isRisingTrend
    let underVenueBar = guarded && (count.map { $0 < trendVenueMinPeople } ?? false)
    if venue.isEmpty || underVenueBar {
        return TrendCardText(overline: serverTitle.isEmpty ? defaultOverline : serverTitle,
                             headline: area.isEmpty ? "Near you" : area,
                             line: "A few people loved a spot there lately",
                             source: source, namesVenue: false)
    }
    let line: String
    if kind.isAnonymousTrend {
        line = lovedLatelyLine(count: count)
    } else if !serverLine.isEmpty {
        line = serverLine
    } else {
        line = lovedLatelyLine(count: count)
    }
    return TrendCardText(overline: serverTitle.isEmpty ? defaultOverline : serverTitle,
                         headline: venue, line: line, source: source, namesVenue: true)
}

// MARK: - One morning prompt a day

/// What may ask about last night this morning: the 11:00 "Out last night?" reminder, the morning
/// debrief cover, or the feed's "Were you out?" card.
public enum MorningPrompt: String, Equatable, Sendable {
    case none
    case reminder
    case debrief
    case wereYouOut
}

/// Everything the arbitration needs to know about last night and today.
public struct MorningPromptState: Equatable, Sendable {
    /// Last night (yyyy-MM-dd, the evening).
    public var nightDate: String
    /// A night is already logged for it.
    public var nightLogged: Bool
    /// "Stayed in" was saved for it.
    public var stayedIn: Bool
    /// The night some prompt already asked about and got an answer for (the debrief's
    /// `debriefShownNight`, which "Were you out?" also records).
    public var answeredNight: String?
    /// The location debrief ("Looks like you were at …") applies to `nightDate` right now.
    public var debriefVisitApplies: Bool
    /// The prompt that already showed today, if any.
    public var shownToday: MorningPrompt
    /// The 11:00 reminder for `nightDate` already went off.
    public var reminderDelivered: Bool
    /// The server offers "Were you out?" (enough visible friend nights).
    public var wereYouOutOffered: Bool

    public init(nightDate: String, nightLogged: Bool = false, stayedIn: Bool = false,
                answeredNight: String? = nil, debriefVisitApplies: Bool = false,
                shownToday: MorningPrompt = .none, reminderDelivered: Bool = false,
                wereYouOutOffered: Bool = false) {
        self.nightDate = nightDate
        self.nightLogged = nightLogged
        self.stayedIn = stayedIn
        self.answeredNight = answeredNight
        self.debriefVisitApplies = debriefVisitApplies
        self.shownToday = shownToday
        self.reminderDelivered = reminderDelivered
        self.wereYouOutOffered = wereYouOutOffered
    }
}

/// The one prompt that may ask about last night now (ALGORITHMS.md §4, "One per day"):
/// 1. Logged, stayed in, or already answered anywhere: nothing asks.
/// 2. The location debrief applies: it wins.
/// 3. A prompt already showed today: it keeps the day; nothing else asks.
/// 4. The reminder already went off: it was today's ask.
/// 5. Otherwise "Were you out?" when the server offers it.
public func morningPrompt(_ s: MorningPromptState) -> MorningPrompt {
    if s.nightLogged || s.stayedIn || s.answeredNight == s.nightDate { return .none }
    if s.debriefVisitApplies { return .debrief }
    if s.shownToday != .none { return s.shownToday }
    if s.reminderDelivered { return .reminder }
    return s.wereYouOutOffered ? .wereYouOut : .none
}

/// How "Were you out?" was answered. Every answer records the night as answered, so neither the
/// reminder nor the debrief asks about it again.
public enum WereYouOutAnswer: String, CaseIterable, Sendable {
    case out
    case stayedIn = "stayed_in"
    case notThisTime = "not_this_time"
}

// MARK: - Stayed in

/// What kind of night in. Private: never posted, never on a card, never in a public count.
public enum NightInKind: String, CaseIterable, Sendable {
    case movieTV = "movie_tv"
    case cooked
    case takeout
    case games
    case friendsOver = "friends_over"
    case earlyNight = "early_night"

    public var emoji: String {
        switch self {
        case .movieTV: return "🎬"
        case .cooked: return "🍝"
        case .takeout: return "🥡"
        case .games: return "🎮"
        case .friendsOver: return "👯"
        case .earlyNight: return "😴"
        }
    }

    public var label: String {
        switch self {
        case .movieTV: return "Movie/TV"
        case .cooked: return "Cooked"
        case .takeout: return "Takeout"
        case .games: return "Games"
        case .friendsOver: return "Friends over"
        case .earlyNight: return "Early night"
        }
    }
}

/// The confirmation after saving a night in.
public struct StayedInConfirmation: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let detail: String?
}

/// "Recharged. Nights in count too." No streak here: it shows only on the reveal, and a night in
/// is never framed as saving one (docs/emotion-guardrails.md, Streak).
public func stayedInConfirmation() -> StayedInConfirmation {
    StayedInConfirmation(title: "Recharged.", subtitle: "Nights in count too.", detail: nil)
}

/// "Only you can see this."
public let stayedInPrivateLine = "Only you can see this."

// MARK: - Suggested follows

/// Suggestion tiers, strongest first (ALGORITHMS.md §5).
public enum SuggestionTier: Int, Comparable, Sendable {
    case outTogether = 0
    case outWithFriends = 1
    case mutuals = 2
    case contacts = 3

    public static func < (a: SuggestionTier, b: SuggestionTier) -> Bool { a.rawValue < b.rawValue }

    /// The server's tier name. Unknown or missing: by mutual count.
    public init(server: String?, mutualCount: Int) {
        switch server?.lowercased() {
        case "out_together", "together", "tagged": self = .outTogether
        case "out_with_friends", "out_with", "friends_out": self = .outWithFriends
        case "mutual", "mutuals": self = mutualCount > 0 ? .mutuals : .contacts
        case "contact", "contacts": self = mutualCount > 0 ? .mutuals : .contacts
        default: self = mutualCount > 0 ? .mutuals : .contacts
        }
    }
}

/// One row from `get_suggested_follows`, as the merge sees it.
public struct SuggestionInput: Equatable, Sendable {
    public let userId: String
    public let tier: String?
    public let mutualCount: Int
    public let score: Double
    public let reason: String?
    public init(userId: String, tier: String?, mutualCount: Int, score: Double, reason: String?) {
        self.userId = userId
        self.tier = tier
        self.mutualCount = mutualCount
        self.score = score
        self.reason = reason
    }
}

/// One card in the merged list.
public struct MergedSuggestion: Equatable, Sendable {
    public let userId: String
    public let tier: SuggestionTier
    public let reason: String
    public let inContacts: Bool
}

public let suggestionContactsReason = "In your contacts"

/// "1 mutual friend" / "14 mutual friends".
public func mutualFriendsLine(_ n: Int) -> String { n == 1 ? "1 mutual friend" : "\(n) mutual friends" }

/// Merges the server's suggestions with contact matches (`match_contacts`):
/// - out together, then out with your friends, in the server's order (score, then as sent);
/// - then everyone with mutual friends, by mutual count; a contact with mutuals is placed here by
///   its count, and its line says "· In your contacts";
/// - last, contacts with no mutuals, in contact order ("In your contacts").
/// Blocked people and duplicates are left out.
public func mergeSuggestions(server: [SuggestionInput], contactIds: [String],
                             blocked: Set<String> = []) -> [MergedSuggestion] {
    let blockedKeys = Set(blocked.map { $0.lowercased() })
    let contactKeys = Set(contactIds.map { $0.lowercased() })
    struct Row { let order: Int; let input: SuggestionInput?; let userId: String; let tier: SuggestionTier; let inContacts: Bool }
    var rows: [Row] = []
    var seen = Set<String>()
    for (i, s) in server.enumerated() {
        let key = s.userId.lowercased()
        guard !blockedKeys.contains(key), seen.insert(key).inserted else { continue }
        rows.append(Row(order: i, input: s, userId: s.userId,
                        tier: SuggestionTier(server: s.tier, mutualCount: s.mutualCount),
                        inContacts: contactKeys.contains(key)))
    }
    for (j, id) in contactIds.enumerated() {
        let key = id.lowercased()
        guard !blockedKeys.contains(key), seen.insert(key).inserted else { continue }
        rows.append(Row(order: server.count + j, input: nil, userId: id, tier: .contacts, inContacts: true))
    }
    let sorted = rows.sorted { a, b in
        if a.tier != b.tier { return a.tier < b.tier }
        if a.tier == .mutuals {
            let ma = a.input?.mutualCount ?? 0, mb = b.input?.mutualCount ?? 0
            if ma != mb { return ma > mb }
        }
        if a.tier != .contacts {
            let sa = a.input?.score ?? 0, sb = b.input?.score ?? 0
            if sa != sb { return sa > sb }
        }
        return a.order < b.order
    }
    return sorted.map { row in
        MergedSuggestion(userId: row.userId, tier: row.tier,
                         reason: suggestionReason(row.input, tier: row.tier, inContacts: row.inContacts),
                         inContacts: row.inContacts)
    }
}

/// The card's reason line: the server's words when it sent some, else one built from the tier.
/// A contact that isn't in the contacts tier adds "· In your contacts".
public func suggestionReason(_ input: SuggestionInput?, tier: SuggestionTier, inContacts: Bool) -> String {
    let sent = input?.reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    var line: String
    if !sent.isEmpty {
        line = sent
    } else {
        switch tier {
        case .outTogether: line = "You were out together"
        case .outWithFriends: line = "Out with your friends"
        case .mutuals: line = mutualFriendsLine(max(input?.mutualCount ?? 1, 1))
        case .contacts: line = suggestionContactsReason
        }
    }
    if inContacts, tier != .contacts, !line.localizedCaseInsensitiveContains("contacts") {
        line += " · \(suggestionContactsReason)"
    }
    return line
}

// MARK: - Feature flags

/// The engagement additions, off until Noah and Ben decide (Dec 12). With every flag off the feed
/// is the current feed, in relevance order, with the better suggestions. The app reads
/// `FeatureFlags.current`, which is `shipped` except for DEBUG screenshots.
public struct FeatureFlags: Equatable, Sendable {
    /// Friends-went-out and place cards in the feed.
    public var hintCards: Bool
    /// The "Were you out?" card.
    public var wereYouOut: Bool
    /// The Stayed-in sheet (from "Were you out?" and the add flow).
    public var stayedIn: Bool
    /// Settings → Privacy → Data and privacy → Anonymous trends (the opt-out switch, #267).
    public var anonymousTrends: Bool

    public init(hintCards: Bool, wereYouOut: Bool, stayedIn: Bool, anonymousTrends: Bool) {
        self.hintCards = hintCards
        self.wereYouOut = wereYouOut
        self.stayedIn = stayedIn
        self.anonymousTrends = anonymousTrends
    }

    /// What ships: the feed additions off; the Anonymous trends switch on (Ben: it launches Dec 17,
    /// and Explore's trends are on by default, so the way to turn them off has to be there).
    public static let shipped = FeatureFlags(hintCards: false, wereYouOut: false, stayedIn: false,
                                             anonymousTrends: true)
    /// Every addition on (DEBUG screenshots).
    public static let allOn = FeatureFlags(hintCards: true, wereYouOut: true, stayedIn: true, anonymousTrends: true)
}

// MARK: - Engagement core (#201, main): models and helpers for its RPCs

// Models and pure helpers for the engagement core RPCs: the relevance-ranked feed,
// suggested follows and "Who was there?" suggestions
// (supabase/migrations/20261213235415_engagement_core.sql). The server applies every
// privacy rule; these types only read what it sends.

// MARK: - Suggested follows (`suggested_follows`)

/// One `suggested_follows(p_limit)` row. Tier 1 out together / tagged you, 2 out with your
/// friends, 3 mutual friends, 4 contacts (merged on the phone, see `mergingContactMatches`).
public struct SuggestedFollow: Decodable, Equatable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let tier: Int
    public let reason: String
    public let mutualCount: Int
    public let score: Double

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                tier: Int, reason: String, mutualCount: Int = 0, score: Double = 0) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.tier = tier
        self.reason = reason
        self.mutualCount = mutualCount
        self.score = score
    }

    enum CodingKeys: String, CodingKey {
        case username, tier, reason, score
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case mutualCount = "mutual_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        tier = try c.decode(Int.self, forKey: .tier)
        reason = try c.decode(String.self, forKey: .reason)
        mutualCount = try c.decodeIfPresent(Int.self, forKey: .mutualCount) ?? 0
        score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
    }
}

/// "1 mutual friend" / "14 mutual friends"; nil for 0.
public func mutualFriendsText(_ count: Int) -> String? {
    guard count >= 1 else { return nil }
    return count == 1 ? "1 mutual friend" : "\(count) mutual friends"
}

/// A `match_contacts` hit to merge into suggested follows (tier 4). The server keeps no contact
/// store, so contacts are merged on the phone.
public struct ContactMatch: Equatable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let mutualCount: Int

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                mutualCount: Int = 0) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.mutualCount = mutualCount
    }
}

/// Server suggestions with contact matches merged in (ALGORITHMS.md section 5):
/// - a contact the server already suggests keeps its place and gets " · In your contacts";
/// - other contacts go at the bottom as tier 4, ranked by mutual count (most first), reason
///   "N mutual friends · In your contacts" or "In your contacts";
/// - `excluding` (the user, people they follow or asked to follow, blocked accounts) and
///   duplicates never appear.
public func mergingContactMatches(_ suggestions: [SuggestedFollow], contacts: [ContactMatch],
                                  excluding: Set<String> = [], limit: Int = 50) -> [SuggestedFollow] {
    let skip = Set(excluding.map { $0.lowercased() })
    let contactIds = Set(contacts.map { $0.userId.lowercased() })
    var seen = Set<String>()
    var out: [SuggestedFollow] = []
    for s in suggestions {
        let key = s.userId.lowercased()
        guard !skip.contains(key), seen.insert(key).inserted else { continue }
        guard contactIds.contains(key) else { out.append(s); continue }
        out.append(SuggestedFollow(userId: s.userId, username: s.username, displayName: s.displayName,
                                   avatarUrl: s.avatarUrl, tier: s.tier,
                                   reason: s.reason + " · In your contacts",
                                   mutualCount: s.mutualCount, score: s.score))
    }
    let extra = contacts
        .filter { !skip.contains($0.userId.lowercased()) && !seen.contains($0.userId.lowercased()) }
        .enumerated()
        .sorted { a, b in
            a.element.mutualCount != b.element.mutualCount ? a.element.mutualCount > b.element.mutualCount
                                                           : a.offset < b.offset
        }
        .map { $0.element }
    for c in extra {
        guard seen.insert(c.userId.lowercased()).inserted else { continue }
        let reason = mutualFriendsText(c.mutualCount).map { "\($0) · In your contacts" } ?? "In your contacts"
        out.append(SuggestedFollow(userId: c.userId, username: c.username, displayName: c.displayName,
                                   avatarUrl: c.avatarUrl, tier: 4, reason: reason,
                                   mutualCount: c.mutualCount, score: Double(c.mutualCount)))
    }
    return Array(out.prefix(max(limit, 0)))
}

// MARK: - Who was there (`who_was_there_suggestions`)

/// One `who_was_there_suggestions(p_with, p_limit)` row: "Out 6×", "with Sam" or "Mutual".
public struct WhoWasThereSuggestion: Decodable, Equatable, Identifiable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    public let reason: String
    public let score: Double

    public var id: String { userId }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                reason: String, score: Double = 0) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.reason = reason
        self.score = score
    }

    enum CodingKeys: String, CodingKey {
        case username, reason, score
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        reason = try c.decode(String.self, forKey: .reason)
        score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
    }
}

// MARK: - Ranked feed (`ranked_feed`)

/// The ranking column of a `ranked_feed` row. The row's other columns are the app's feed night
/// (SBNight), decoded separately from the same body.
public struct RankedFeedScore: Decodable, Equatable {
    public let id: String
    public let feedScore: Double

    public init(id: String, feedScore: Double) {
        self.id = id
        self.feedScore = feedScore
    }

    enum CodingKeys: String, CodingKey {
        case id
        case feedScore = "feed_score"
    }
}
