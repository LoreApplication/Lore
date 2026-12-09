import Foundation

// Pure helpers behind the ranking flow. `RankSession` itself (an ObservableObject that also
// holds UIKit photos) stays in the app, in LoreApp/RankSession.swift.

public struct RevealStopInfo {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let score: Double?
    public let highlight: Bool
    public let bucket: Bucket?

    public init(name: String, category: Category, subtype: String?, score: Double?,
                highlight: Bool, bucket: Bucket?) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.score = score
        self.highlight = highlight
        self.bucket = bucket
    }
}

/// Stops to show at the end of ranking. A night can still name a stop that was removed;
/// those ids are skipped instead of crashing.
public func revealStops(stopIds: [String], items: [String: Venue], highlights: Set<String>,
                        scores: [String: Double]) -> [RevealStopInfo] {
    stopIds.compactMap { sid in
        guard let v = items[sid] else { return nil }
        return RevealStopInfo(name: v.name, category: v.category, subtype: v.subtype,
                               score: scores[sid], highlight: highlights.contains(sid),
                               bucket: v.bucket)
    }
}

/// Names for the compare card. Missing stops are left off the card.
public func stopSummaryLines(stopIds: [String], items: [String: Venue],
                             highlights: Set<String>) -> [(name: String, category: Category, highlight: Bool)] {
    stopIds.compactMap { sid in
        guard let v = items[sid] else { return nil }
        return (v.name, v.category, highlights.contains(sid))
    }
}

/// Weighted average of a night's stop scores. Starred stops count `highlightWeight`,
/// others `unhighlightedWeight`.
public func aggregateFor(_ eveningId: String, _ work: AppDatabase, config: RankingConfig = .standard) -> Double {
    guard let ev = work.evenings[eveningId] else { return 0 }
    let scores = venueScoresFor(work, config: config)
    return stopAverage(ev, scores: scores, highlights: work.highlights, config: config)
}

// MARK: - Reveal: rank and climb

/// The night the new one moved past, shown under the reveal as "Was #N".
public struct RevealClimb: Equatable {
    /// Title of the night that is now right below the new one.
    public let title: String
    /// Where that night was before the new one went in (the new night's spot now).
    public let wasPosition: Int
    /// Where that night is now.
    public let nowPosition: Int

    public init(title: String, wasPosition: Int, nowPosition: Int) {
        self.title = title
        self.wasPosition = wasPosition
        self.nowPosition = nowPosition
    }
}

/// After a new night goes into `eveningRank` (best first), the night right below it held the
/// new night's position before. Nil when the new night is last (it passed nobody) or missing.
public func revealClimb(eveningRank: [String], newId: String, titles: [String: String]) -> RevealClimb? {
    guard let i = eveningRank.firstIndex(of: newId), i + 1 < eveningRank.count else { return nil }
    let title = (titles[eveningRank[i + 1]] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return RevealClimb(title: title.isEmpty ? "Untitled night" : title, wasPosition: i + 1, nowPosition: i + 2)
}

/// The line under the rank on the reveal. `position` is 1-based.
public func revealHeadline(position: Int, total: Int) -> String {
    if total <= 1 { return "Your first ranked night" }
    if position == 1 { return "Your new best night, out of \(total)" }
    return "#\(position) of your \(total) nights"
}

/// "Dec 6 · with Sam" above the reveal title. Either part is left out when empty.
public func revealSubtitle(dateLabel: String, person: String) -> String {
    let who = person.trimmingCharacters(in: .whitespacesAndNewlines)
    return [dateLabel, who.isEmpty ? "" : "with \(who)"].filter { !$0.isEmpty }.joined(separator: " · ")
}
