import Foundation

// The group verdict: how everyone who was there ranked a night, revealed once two people have
// ranked it. Built from `compare_night` (`CompareSide`), so private copies stay anonymous exactly
// as Compare shows them. Mockup: mockups/lore/sheet-verdict.png.
//
// The rank rule is #205's (`SharedRank` on claude/overlap-backend): a person's place shows only
// inside their own top 5 (always for you); outside it the row just says "Ranked". `VerdictRank`
// is that rule for `CompareSide`; when #204/#205 land, it can read `SharedRank` instead.
//
// Copy only ever states positives and never counts who is missing ("3 of you" points at the
// fourth). Band labels are Ben's pick: Great night / Good night / Meh.

/// A person's place shows on the verdict only up to here (always for you).
public let verdictShownMax = 5

/// One person's rank as the verdict shows it.
public enum VerdictRank: Equatable {
    case position(Int)
    case ranked
    case notRanked

    public init(_ side: CompareSide) {
        if side.isAnonymous {
            self = .notRanked
        } else if let p = side.position, p >= 1, side.isMe || p <= verdictShownMax {
            self = .position(p)
        } else if side.hasRanked {
            self = .ranked
        } else {
            self = .notRanked
        }
    }

    /// "#2", "Ranked", or nil before they rank.
    public var label: String? {
        switch self {
        case .position(let p): return "#\(p)"
        case .ranked: return "Ranked"
        case .notRanked: return nil
        }
    }

    public var position: Int? {
        if case .position(let p) = self { return p }
        return nil
    }
}

/// Ben's band labels, wherever a band shows on the shared night and the verdict.
public func verdictBandLabel(_ bucket: Bucket) -> String {
    switch bucket {
    case .loved: return "Great night"
    case .fine: return "Good night"
    case .meh: return "Meh"
    }
}

/// One face on the verdict.
public struct GroupVerdictPerson: Equatable {
    /// "You", a first name, or "Someone else who was there".
    public let name: String
    public let isMe: Bool
    public let isAnonymous: Bool
    public let rank: VerdictRank
    /// "Great night", for someone who ranked it; nil otherwise.
    public let band: String?
}

/// Who the consensus speaks to: the reveal says "you", the share card says "us".
public enum VerdictVoice: Equatable {
    case you, us
}

public struct GroupVerdict: Equatable {
    /// You first, then friends in compare_night's order, then anyone whose copy is private.
    public let people: [GroupVerdictPerson]

    /// Named people (you included) who have ranked it.
    public var rankedCount: Int { named.filter { $0.rank != .notRanked }.count }
    /// Named people: everyone but private copies.
    public var namedCount: Int { named.count }
    /// Two or more have ranked it: the consensus shows.
    public var isRevealed: Bool { rankedCount >= 2 }
    /// Everyone named has ranked it.
    public var everyoneIn: Bool { rankedCount == namedCount }
    public var iHaveRanked: Bool { people.first(where: \.isMe).map { $0.rank != .notRanked } ?? false }
    /// First names of the friends who haven't ranked it yet (never you, never a private copy).
    public var waitingOn: [String] { named.filter { !$0.isMe && $0.rank == .notRanked }.map(\.name) }

    private var named: [GroupVerdictPerson] { people.filter { !$0.isAnonymous } }

    /// The one line: "Top 3 for all four of you", "#1 for both of you", "Top 5 for you, Sam and
    /// Ben", "A great night for all three of you", "Your #1. Sam's #2." Nil before the reveal and
    /// when nothing positive can be said. Uses only what the faces show.
    public func consensus(_ voice: VerdictVoice = .you) -> String? {
        guard isRevealed else { return nil }
        let ranked = named.filter { $0.rank != .notRanked }
        let group = groupPhrase(ranked, voice: voice)
        let shown = ranked.compactMap { p -> Int? in
            guard let pos = p.rank.position, pos <= verdictShownMax else { return nil }
            return pos
        }
        if shown.count == ranked.count, let worst = shown.max() {
            if worst == 1 { return "#1 for \(group)" }
            if worst <= 3 { return "Top 3 for \(group)" }
            return "Top 5 for \(group)"
        }
        if ranked.allSatisfy({ $0.band == verdictBandLabel(.loved) }) {
            return "A great night for \(group)"
        }
        let positives = ranked.compactMap { p -> String? in
            guard let pos = p.rank.position, pos <= verdictShownMax else { return nil }
            if p.isMe { return voice == .you ? "Your #\(pos)" : "My #\(pos)" }
            return "\(p.name)'s #\(pos)"
        }
        guard !positives.isEmpty else { return nil }
        return positives.prefix(3).joined(separator: ". ") + "."
    }

    /// "all four of you" / "both of us" when everyone has ranked; otherwise the people who have,
    /// by name ("you, Sam and Ben" / "Sam, Ben and me"), so nobody is counted as missing.
    private func groupPhrase(_ ranked: [GroupVerdictPerson], voice: VerdictVoice) -> String {
        let pronoun = voice == .you ? "you" : "us"
        if everyoneIn {
            return namedCount == 2 ? "both of \(pronoun)" : "all \(numberWord(namedCount)) of \(pronoun)"
        }
        let others = ranked.filter { !$0.isMe }.map(\.name)
        let hasMe = ranked.contains(where: \.isMe)
        switch voice {
        case .you: return joinedNames((hasMe ? ["you"] : []) + others)
        case .us: return joinedNames(others + (hasMe ? ["me"] : []))
        }
    }
}

/// The verdict for a night, or nil when you weren't with anyone (no named friend on it) or your
/// own side isn't there.
public func groupVerdict(_ sides: [CompareSide]) -> GroupVerdict? {
    guard sides.contains(where: \.isMe), sides.contains(where: { !$0.isMe && !$0.isAnonymous }) else { return nil }
    let me = sides.filter(\.isMe).prefix(1)
    let friends = sides.filter { !$0.isMe && !$0.isAnonymous }
    let hidden = sides.filter { !$0.isMe && $0.isAnonymous }
    let people = (Array(me) + friends + hidden).map { side -> GroupVerdictPerson in
        let name = side.isAnonymous ? compareAnonymousName : (side.isMe ? "You" : firstWord(side.name))
        return GroupVerdictPerson(name: name, isMe: side.isMe, isAnonymous: side.isAnonymous,
                                  rank: VerdictRank(side),
                                  band: side.isAnonymous ? nil : side.bucket.map(verdictBandLabel))
    }
    return GroupVerdict(people: people)
}

// MARK: - Waiting and the nudge

/// "Waiting on Sam and Maya" before the reveal (fewer than two have ranked it). Nil once it's
/// revealed or when nobody else is left.
public func verdictWaitingLine(_ verdict: GroupVerdict) -> String? {
    guard !verdict.isRevealed, !verdict.waitingOn.isEmpty else { return nil }
    return "Waiting on \(nudgeNames(verdict.waitingOn))"
}

/// Whether the Nudge button shows: you've ranked it, someone named hasn't, the server says a nudge
/// would reach someone (`nudgeable`: not ranked, not nudged yet, not muted), and you haven't sent
/// one from this page. At most one nudge per person per night, whoever sends it.
public func verdictShowsNudge(_ verdict: GroupVerdict, nudgeable: Int, sent: Bool) -> Bool {
    verdict.iHaveRanked && !verdict.waitingOn.isEmpty && nudgeable > 0 && !sent
}

/// "Sam", "Sam and Maya", "Sam, Maya and Ben", "Sam, Maya and 2 others".
public func nudgeNames(_ names: [String]) -> String {
    guard names.count > 3 else { return joinedNames(names) }
    let rest = names.count - 2
    return joinedNames(Array(names.prefix(2)) + ["\(rest) others"])
}

/// The sheet's title: "Nudge Sam and Maya?"
public func verdictNudgeTitle(_ names: [String]) -> String {
    "Nudge \(nudgeNames(names))?"
}

/// What they'll see: the same words push-notify's `nudgeAlert` sends.
public func verdictNudgePreview(nightTitle: String, rankedNames: [String]) -> (title: String, body: String) {
    let title = nightTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let names = joinedNames(rankedNames.map(firstWord).filter { !$0.isEmpty }.prefix(3).map { $0 })
    return (title: "\(title.isEmpty ? "Your night" : title)'s verdict is waiting on you",
            body: names.isEmpty ? "Where does it land for you?" : "\(names) ranked it. Where does it land for you?")
}

// MARK: - The reveal's heading

/// The reveal's title.
public let groupVerdictTitle = "The verdict is in"

/// The small line above it: "HALLOWEEN · SAT, OCT 31".
public func groupVerdictEyebrow(nightTitle: String, nightDate: String, locale: Locale = .current) -> String {
    let title = nightTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let day = formatDateLabelWeekday(nightDate, locale: locale)
    return [title, day].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ").uppercased(with: locale)
}

/// The two lines under the preview.
public let verdictNudgeRules = [
    "One nudge per person per night. Nobody else sees who was nudged.",
    "Anyone can mute nudges, for one night or for all of them.",
]
