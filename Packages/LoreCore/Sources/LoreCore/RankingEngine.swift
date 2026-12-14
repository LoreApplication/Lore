import Foundation

/// One entry in a best-first ranking list. Lists are normally bucket-contiguous,
/// but the engine never regroups one that is not (see `bucketRange`).
public struct RankedItem: Equatable {
    public var id: String
    public var bucket: Bucket

    public init(id: String, bucket: Bucket) {
        self.id = id
        self.bucket = bucket
    }
}

/// What the ranking UI should show next.
public enum RankStep: Equatable {
    case needsChoice(newId: String, opponentId: String, comparisonIndex: Int)
    case placed(index: Int)
}

/// Pure value type that inserts one item into a ranked list by asking
/// pairwise questions, with skip, too-tough, and undo. No UI or network.
public struct RankingEngine {
    public private(set) var items: [RankedItem]
    public var config: RankingConfig

    /// State for the insert in progress.
    private struct Session: Equatable {
        var newId: String
        var bucket: Bucket
        /// The list exactly as it was before `beginInsert`.
        var itemsBefore: [RankedItem]
        /// Search window `[lo, hi)` into `items` (which excludes the new id while searching).
        var lo: Int
        var hi: Int
        var skipped: Set<Int> = []
        var opponentIndex: Int?
        var answers: Int = 0
        var hadDirectionalAnswer = false
        var placedAt: Int?
    }

    private struct Snapshot: Equatable {
        var session: Session
        var items: [RankedItem]
    }

    private var session: Session?
    private var history: [Snapshot] = []

    public var canUndo: Bool { session != nil }

    public var currentOpponentId: String? {
        guard let s = session, s.placedAt == nil, let o = s.opponentIndex, o < items.count else { return nil }
        return items[o].id
    }

    public init(items: [RankedItem] = [], config: RankingConfig = .standard) {
        self.items = items
        self.config = config
    }

    // MARK: Insert

    public mutating func beginInsert(id: String, bucket: Bucket) -> RankStep {
        history = []
        session = nil
        let before = items

        if let existing = items.firstIndex(where: { $0.id == id }) {
            if config.allowRerank == 0 {
                return .placed(index: existing)
            }
            items.remove(at: existing)
        }

        let (start, end) = Self.bucketRange(items, bucket)
        var s = Session(newId: id, bucket: bucket, itemsBefore: before, lo: start, hi: end)

        guard start < end, let first = pickOpponent(s) else {
            return place(&s, at: start)
        }

        s.opponentIndex = first
        session = s
        return question(s)
    }

    public mutating func newIsBetter() -> RankStep { answer(.better) }
    public mutating func opponentIsBetter() -> RankStep { answer(.worse) }
    public mutating func skip() -> RankStep { answer(.skip) }
    public mutating func tooTough() -> RankStep { answer(.tooTough) }

    /// Restores the previous comparison. Nil means "back out of this insert" (nothing left to undo).
    public mutating func undo() -> RankStep? {
        guard let s = session else { return nil }
        if let snap = history.popLast() {
            items = snap.items
            session = snap.session
            return question(snap.session)
        }
        items = s.itemsBefore
        session = nil
        return nil
    }

    // MARK: Internals

    private enum Answer { case better, worse, skip, tooTough }

    private mutating func answer(_ a: Answer) -> RankStep {
        guard var s = session, s.placedAt == nil, let opp = s.opponentIndex else { return idleStep() }
        history.append(Snapshot(session: s, items: items))
        s.answers += 1

        switch a {
        case .better:
            s.hi = opp
            s.hadDirectionalAnswer = true
        case .worse:
            s.lo = opp + 1
            s.hadDirectionalAnswer = true
        case .skip:
            s.skipped.insert(opp)
        case .tooTough:
            let index = config.tiePutsNewItemAhead == 1 ? opp : opp + 1
            return place(&s, at: index)
        }

        let next = pickOpponent(s)
        let capped = config.maxComparisonsPerInsert > 0 && s.answers >= config.maxComparisonsPerInsert
        if capped, next != nil, config.capPlacesInMiddle == 1 {
            return place(&s, at: Self.middleSlot(s.lo, s.hi))
        }
        if s.lo >= s.hi || next == nil || capped {
            return place(&s, at: s.hadDirectionalAnswer ? s.lo : s.hi)
        }
        s.opponentIndex = next
        session = s
        return question(s)
    }

    private mutating func place(_ s: inout Session, at index: Int) -> RankStep {
        let i = min(max(index, 0), items.count)
        items.insert(RankedItem(id: s.newId, bucket: s.bucket), at: i)
        s.placedAt = i
        session = s
        return .placed(index: i)
    }

    private func question(_ s: Session) -> RankStep {
        guard let o = s.opponentIndex, o < items.count else { return idleStep() }
        return .needsChoice(newId: s.newId, opponentId: items[o].id, comparisonIndex: s.answers)
    }

    private func idleStep() -> RankStep {
        guard let id = session?.newId, let i = items.firstIndex(where: { $0.id == id }) else {
            return .placed(index: 0)
        }
        return .placed(index: i)
    }

    /// Middle unskipped row of the new item's own bucket inside `[lo, hi)`.
    /// Rows of other buckets inside a non-contiguous span are never asked about.
    private func pickOpponent(_ s: Session) -> Int? {
        guard s.lo < s.hi else { return nil }
        let candidates = (s.lo..<s.hi).filter {
            $0 < items.count && items[$0].bucket == s.bucket && !s.skipped.contains($0)
        }
        guard !candidates.isEmpty else { return nil }
        return candidates[candidates.count / 2]
    }

    /// `[start, end)` of a bucket's span. Never reorders anything.
    /// - Bucket present: from its first row through its last row. In a bucket-contiguous
    ///   list that is exactly the bucket's block; otherwise rows of other buckets inside
    ///   the span stay where they are.
    /// - Bucket absent: an empty range just after the last row of any better bucket
    ///   (index 0 when there is none).
    public static func bucketRange(_ items: [RankedItem], _ bucket: Bucket) -> (Int, Int) {
        if let first = items.firstIndex(where: { $0.bucket == bucket }),
           let last = items.lastIndex(where: { $0.bucket == bucket }) {
            return (first, last + 1)
        }
        let start = (items.lastIndex(where: { $0.bucket.rank < bucket.rank }) ?? -1) + 1
        return (start, start)
    }

    /// The middle place in `[lo, hi)`. With an odd number of rows there are two, and the lower one
    /// is used, so the row already there stays ahead.
    public static func middleSlot(_ lo: Int, _ hi: Int) -> Int { (lo + hi + 1) / 2 }

    /// Writes the engine's order back into a full list that may also hold ids the
    /// engine never saw (unranked rows). Every id other than `newId` keeps its place;
    /// `newId` goes just before its successor in `ranked` (or just after its predecessor,
    /// or first when it is the only ranked id). If the ranked order is unchanged, `full`
    /// is returned as is.
    public static func mergeRanked(into full: [String], ranked: [String], newId: String) -> [String] {
        let rankedSet = Set(ranked)
        if full.filter({ rankedSet.contains($0) }) == ranked { return full }
        guard let k = ranked.firstIndex(of: newId) else { return full }
        var out = full.filter { $0 != newId }
        if k + 1 < ranked.count, let at = out.firstIndex(of: ranked[k + 1]) {
            out.insert(newId, at: at)
        } else if k > 0, let prev = out.firstIndex(of: ranked[k - 1]) {
            out.insert(newId, at: prev + 1)
        } else {
            out.insert(newId, at: 0)
        }
        return out
    }

    // MARK: Scores

    /// Rounds to `scoreDecimalPlaces`, then clamps into `scoreFloor...scoreCeiling`.
    public static func finalize(_ raw: Double, config: RankingConfig = .standard) -> Double {
        let places = max(0, config.scoreDecimalPlaces)
        let m = pow(10.0, Double(places))
        var v = (raw * m).rounded() / m
        let lo = Swift.min(config.scoreFloor, config.scoreCeiling)
        let hi = Swift.max(config.scoreFloor, config.scoreCeiling)
        v = Swift.min(Swift.max(v, lo), hi)
        return v
    }

    /// Rounds only (no floor or ceiling). Used for averages shown as hints.
    public static func roundScore(_ raw: Double, config: RankingConfig = .standard) -> Double {
        let m = pow(10.0, Double(max(0, config.scoreDecimalPlaces)))
        return (raw * m).rounded() / m
    }

    /// Items are best-first and grouped by bucket. Returns id -> score.
    public static func scores(items: [RankedItem], config: RankingConfig = .standard,
                       recencyFactor: [String: Double] = [:],
                       friendFactor: [String: Double] = [:]) -> [String: Double] {
        var counts: [Bucket: Int] = [:]
        for it in items { counts[it.bucket, default: 0] += 1 }
        var seen: [Bucket: Int] = [:]
        var out: [String: Double] = [:]
        for it in items {
            let (low, high) = config.range(for: it.bucket)
            let count = counts[it.bucket] ?? 1
            let index = seen[it.bucket] ?? 0
            seen[it.bucket] = index + 1

            var raw: Double
            if count <= 1 {
                raw = low + (high - low) * config.singleItemFractionFromLow
            } else {
                raw = high - (high - low) * (Double(index) / Double(count - 1))
            }
            raw = Swift.min(Swift.max(raw, Swift.min(low, high)), Swift.max(low, high))
            raw *= (1 + config.recencyWeight * (recencyFactor[it.id] ?? 0))
            raw *= (1 + config.friendWeight * (friendFactor[it.id] ?? 0))
            out[it.id] = finalize(raw, config: config)
        }
        return out
    }

    /// 1 for today, falling linearly to 0 at `recencyFadeDays`. Unparseable dates return 0.
    public static func recencyFactor(for dateString: String, now: Date = Date(),
                              config: RankingConfig = .standard) -> Double {
        guard config.recencyFadeDays > 0 else { return 0 }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: dateString) else { return 0 }
        let ageDays = max(0, now.timeIntervalSince(date) / 86_400)
        return max(0, 1 - ageDays / config.recencyFadeDays)
    }

    /// Mixes the night's ranked score with its stop average.
    public static func blendedNightScore(ranked: Double, stopAverage: Double,
                                  config: RankingConfig = .standard) -> Double {
        let w = Swift.min(Swift.max(config.nightScoreFromStopsWeight, 0), 1)
        return finalize((1 - w) * ranked + w * stopAverage, config: config)
    }
}

/// True when a server error says a ranking column (`bucket`, `rank_index`,
/// `category_rank`) is missing, i.e. the migration has not been applied.
public func isMissingRankingColumn(_ message: String) -> Bool {
    let m = message.lowercased()
    let mentionsRankingColumn = ["bucket", "rank_index", "category_rank"].contains { m.contains($0) }
    let mentionsSchema = ["column", "schema cache", "pgrst204"].contains { m.contains($0) }
    return mentionsRankingColumn && mentionsSchema
}
