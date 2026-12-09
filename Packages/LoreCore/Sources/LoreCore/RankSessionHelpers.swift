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

/// Stops an Edit Night save added that still have no bucket, in the night's saved order.
/// `opened` is the night's stop ids when the sheet opened. A stop that was already on the
/// night is never returned, ranked or not, so a ranked stop is never ranked again.
public func addedStopsToRank(eveningId: String, opened: [String], db: AppDatabase) -> [String] {
    let before = Set(opened)
    return (db.evenings[eveningId]?.stopIds ?? []).filter { sid in
        guard !before.contains(sid), let v = db.items[sid] else { return false }
        return v.bucket == nil
    }
}

/// Weighted average of a night's stop scores. Starred stops count `highlightWeight`,
/// others `unhighlightedWeight`.
public func aggregateFor(_ eveningId: String, _ work: AppDatabase, config: RankingConfig = .standard) -> Double {
    guard let ev = work.evenings[eveningId] else { return 0 }
    let scores = venueScoresFor(work, config: config)
    return stopAverage(ev, scores: scores, highlights: work.highlights, config: config)
}
