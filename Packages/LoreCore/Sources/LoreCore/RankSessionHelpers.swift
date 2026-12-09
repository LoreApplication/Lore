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

/// Words on the re-rank sheet (`RerankView`).
/// `firstRank`: the item has no bucket yet, so it's being ranked, not re-ranked.
/// `mustRank`: the sheet Edit Night opens after Save for a stop it just added. It has no close
/// button; the stop gets ranked, or the sheet's "Remove this stop" drops it.
/// `position` is the item's place now ("#3 of 12 in Dinner"); nil when it has none.
public struct RerankCopy: Equatable {
    public let title: String
    public let subtitle: String
    public let hint: String
    /// Tag on the item's card in the comparisons.
    public let newTag: String

    public init(isNight: Bool, firstRank: Bool, mustRank: Bool, position: String?, nightTitle: String) {
        let what = isNight ? "night" : "stop"
        title = firstRank ? "Rank this \(what)" : "Re-rank this \(what)"

        let place = position.map { "Now \($0)" } ?? (firstRank ? "Not ranked yet" : nil)
        let from = isNight || nightTitle.isEmpty ? nil : "from \(nightTitle)"
        let parts = [place, from].compactMap { $0 }
        subtitle = parts.isEmpty ? "Rank this \(what) again" : parts.joined(separator: " · ")

        let pick = "Pick a bucket, then compare it with the others in it."
        if mustRank {
            hint = "\(pick) If you didn't mean to add this stop, remove it below."
        } else if firstRank {
            hint = pick
        } else {
            hint = "\(pick) Close to keep it where it is."
        }

        newTag = firstRank ? "new" : "re-rank"
    }
}

/// Weighted average of a night's stop scores. Starred stops count `highlightWeight`,
/// others `unhighlightedWeight`.
public func aggregateFor(_ eveningId: String, _ work: AppDatabase, config: RankingConfig = .standard) -> Double {
    guard let ev = work.evenings[eveningId] else { return 0 }
    let scores = venueScoresFor(work, config: config)
    return stopAverage(ev, scores: scores, highlights: work.highlights, config: config)
}
