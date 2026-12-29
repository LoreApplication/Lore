import Foundation

/// Every number that changes how Lore ranks or scores a stop or a night.
/// Edit the numbers in this file only. Raising a number makes the thing
/// described in its comment count for more. Lowering it makes that thing count for less.
public struct RankingConfig: Equatable {
    /// Highest score a Loved stop or night can receive. Raising it makes a favorite look better. Lowering it squeezes Loved toward Fine.
    public var lovedHigh: Double = 10.0
    /// Lowest score a Loved stop or night can receive. Raising it lifts the bottom of Loved. Lowering it lets a weak Loved sit closer to Fine.
    public var lovedLow: Double = 6.8
    /// Highest score in Fine. Raising it pushes the best Fine night toward Loved. Lowering it makes Fine start lower.
    public var fineHigh: Double = 6.7
    /// Lowest score in Fine. Raising it shortens Fine. Lowering it lets Fine reach further down.
    public var fineLow: Double = 3.4
    /// Highest score in Meh. Raising it makes the best Meh look closer to Fine. Lowering it makes Meh harsher.
    public var mehHigh: Double = 3.3
    /// Lowest score in Meh. Raising it saves a floor under the worst night. Lowering it (including below 0, until the floor clamp) makes the worst night look worse.
    public var mehLow: Double = 0.0
    /// Digits after the decimal on a saved score. Raising it shows finer gaps (8.25). Lowering it to 0 shows whole numbers (8).
    public var scoreDecimalPlaces: Int = 1
    /// Where a bucket's only item sits between that bucket's low (0) and high (1). Raising it makes an uncompared Loved look closer to a 10. Lowering it parks a single item nearer the bottom of its bucket.
    public var singleItemFractionFromLow: Double = 1.0
    /// Pairwise questions asked while inserting one item. 0 means no cap (about log2 of the list). Raising a positive cap allows more questions and a tighter slot. Lowering it finishes faster and may leave the new item a few places off.
    public var maxComparisonsPerInsert: Int = 0
    /// The same cap for a suggested past night ("Add past nights"), which gets one gut take and then at most this many "Which was better?" questions. Five place it exactly among 31 nights with the same take; it was 2, which left favorites a few places off (Noah, Dec 28 2026). Lowering it gets through past nights faster. 0 means no cap.
    public var maxComparisonsPerImportedNight: Int = 5
    /// The most questions one Loved stop of a past night gets, so a favorite bar lands where it belongs. Its other stops go in the middle of their group, unasked. 0 asks about none.
    public var maxComparisonsPerImportedStop: Int = 5
    /// The most questions all of a past night's stops get together, shared out evenly.
    public var maxStopComparisonsPerImportedNight: Int = 8
    /// Where an item goes when a cap stops the questions early. 0 puts it in the best place its answers still allow. 1 puts it in the middle of the places they allow, so a night that beat only two others isn't called your best. Any other number is treated as 0. Past nights always use 1 (`forImportedNight`).
    public var capPlacesInMiddle: Int = 0
    /// Too-tough placement. 0 puts the new item just after the one you could not separate (that one stays ahead). 1 puts the new item just before it. Any other number is treated as 0.
    public var tiePutsNewItemAhead: Int = 0
    /// How many ordinary stops a starred stop counts as in the night's "stops average" hint. Raising it makes starred stops dominate that hint. 1 treats a star like any other stop. 0 drops starred stops out of the hint.
    public var highlightWeight: Double = 2
    /// Weight of a stop that is not starred, in that same hint. Raising it makes ordinary stops matter more. Lowering it toward 0 makes only starred stops move the hint.
    public var unhighlightedWeight: Double = 1
    /// How much of the night's saved score comes from its stops instead of from the night's own ranking. 0 means the night is scored on its own. 1 means the night score is only the stop average. 0.5 is halfway between them.
    public var nightScoreFromStopsWeight: Double = 0
    /// Extra bump for a newer night or stop. 0 means age does not change the score. Raising it makes recent nights score higher than older ones with the same rank.
    public var recencyWeight: Double = 0
    /// Age in days at which the recency bump falls to nothing. Raising it lets older nights keep the bump longer. Lowering it means only the last few days get a bump. Ignored while recency weight is 0.
    public var recencyFadeDays: Double = 365
    /// Extra bump from a friend signal. 0 means friends do not change scores. Raising it increases the score when a friend factor is supplied. The app currently supplies 0 for every row because that signal does not exist yet.
    public var friendWeight: Double = 0
    /// Re-rank switch. 1 means re-rank is on: you can pull a night or stop you already ranked
    /// out of its spot and rank it again (pick Loved / Fine / Meh, then compare it with the others).
    /// 0 turns re-rank off: the Re-rank buttons are hidden, and starting a ranking for something
    /// already in the list leaves it exactly where it is.
    public var allowRerank: Int = 1
    /// How many nights you must rank before night scores (like 8.4) appear, and separately how many
    /// stops before stop scores appear. Until then the app shows only the order (#1, #2…) and
    /// Loved / Fine / Meh. Raising it keeps numbers hidden longer. Lowering it shows them sooner.
    /// 0 shows scores right away. Scores are still worked out and saved while hidden.
    public var minRankedBeforeScores: Int = 10
    /// Lowest number a score is allowed to show, after weights. Raising it hides very low scores. Lowering it lets weights and Meh reach further down.
    public var scoreFloor: Double = 0
    /// Highest number a score is allowed to show, after weights. Raising it lets a recency or friend bump go past 10. Lowering it caps even a perfect Loved score.
    public var scoreCeiling: Double = 10

    /// Every setting at its default (the numbers above).
    public init() {}

    public static let standard = RankingConfig()

    /// These settings for ranking a suggested past night: its own cap, and the middle of what's left.
    public var forImportedNight: RankingConfig {
        var config = self
        config.maxComparisonsPerInsert = maxComparisonsPerImportedNight
        config.capPlacesInMiddle = 1
        return config
    }

    /// These settings for one stop of a past night, with `left` questions for it and the `stops - 1`
    /// after it.
    public func forImportedStop(left: Int, stops: Int) -> RankingConfig {
        var config = forImportedNight
        config.maxComparisonsPerInsert = max(1, min(maxComparisonsPerImportedStop, evenShare(of: left, among: stops)))
        return config
    }

    public func range(for bucket: Bucket) -> (low: Double, high: Double) {
        switch bucket {
        case .loved: return (lovedLow, lovedHigh)
        case .fine: return (fineLow, fineHigh)
        case .meh: return (mehLow, mehHigh)
        }
    }

    /// True when the numbers still describe three real buckets and safe weights.
    public var isReasonable: Bool {
        lovedLow <= lovedHigh && fineLow <= fineHigh && mehLow <= mehHigh
            && (0...4).contains(scoreDecimalPlaces)
            && (0...1).contains(singleItemFractionFromLow)
            && maxComparisonsPerInsert >= 0 && maxComparisonsPerImportedNight >= 0
            && highlightWeight >= 0 && unhighlightedWeight >= 0
            && (0...1).contains(nightScoreFromStopsWeight)
            && recencyWeight >= 0 && friendWeight >= 0
            && scoreFloor < scoreCeiling
    }
}

/// What the next of `count` gets of `total`, rounded up, so the first ones never use up what the last
/// ones need.
func evenShare(of total: Int, among count: Int) -> Int { (max(0, total) + max(1, count) - 1) / max(1, count) }

/// The one rule for showing numeric scores: a list (nights, or stops) shows numbers once it
/// holds at least `minRankedBeforeScores` ranked items. Pure, so it is unit-tested directly.
public func scoresAreVisible(rankedCount: Int, config: RankingConfig = .standard) -> Bool {
    rankedCount >= config.minRankedBeforeScores
}

/// How many more items must be ranked before `scoresAreVisible` turns true (0 once it is).
public func rankedNeededForScores(rankedCount: Int, config: RankingConfig = .standard) -> Int {
    max(0, config.minRankedBeforeScores - rankedCount)
}
