import Foundation

/// Every number that changes how Lore ranks or scores a stop or a night.
/// Edit the numbers in this file only. Raising a number makes the thing
/// described in its comment count for more. Lowering it makes that thing count for less.
struct RankingConfig: Equatable {
    /// Highest score a Loved stop or night can receive. Raising it makes a favorite look better. Lowering it squeezes Loved toward Fine.
    var lovedHigh: Double = 10.0
    /// Lowest score a Loved stop or night can receive. Raising it lifts the bottom of Loved. Lowering it lets a weak Loved sit closer to Fine.
    var lovedLow: Double = 6.8
    /// Highest score in Fine. Raising it pushes the best Fine night toward Loved. Lowering it makes Fine start lower.
    var fineHigh: Double = 6.7
    /// Lowest score in Fine. Raising it shortens Fine. Lowering it lets Fine reach further down.
    var fineLow: Double = 3.4
    /// Highest score in Meh. Raising it makes the best Meh look closer to Fine. Lowering it makes Meh harsher.
    var mehHigh: Double = 3.3
    /// Lowest score in Meh. Raising it saves a floor under the worst night. Lowering it (including below 0, until the floor clamp) makes the worst night look worse.
    var mehLow: Double = 0.0
    /// Digits after the decimal on a saved score. Raising it shows finer gaps (8.25). Lowering it to 0 shows whole numbers (8).
    var scoreDecimalPlaces: Int = 1
    /// Where a bucket's only item sits between that bucket's low (0) and high (1). Raising it makes an uncompared Loved look closer to a 10. Lowering it parks a single item nearer the bottom of its bucket.
    var singleItemFractionFromLow: Double = 1.0
    /// Pairwise questions asked while inserting one item. 0 means no cap (about log2 of the list). Raising a positive cap allows more questions and a tighter slot. Lowering it finishes faster and may leave the new item a few places off.
    var maxComparisonsPerInsert: Int = 0
    /// Too-tough placement. 0 puts the new item just after the one you could not separate (that one stays ahead). 1 puts the new item just before it. Any other number is treated as 0.
    var tiePutsNewItemAhead: Int = 0
    /// How many ordinary stops a starred stop counts as in the night's "stops average" hint. Raising it makes starred stops dominate that hint. 1 treats a star like any other stop. 0 drops starred stops out of the hint.
    var highlightWeight: Double = 2
    /// Weight of a stop that is not starred, in that same hint. Raising it makes ordinary stops matter more. Lowering it toward 0 makes only starred stops move the hint.
    var unhighlightedWeight: Double = 1
    /// How much of the night's saved score comes from its stops instead of from the night's own ranking. 0 means the night is scored on its own. 1 means the night score is only the stop average. 0.5 is halfway between them.
    var nightScoreFromStopsWeight: Double = 0
    /// Extra bump for a newer night or stop. 0 means age does not change the score. Raising it makes recent nights score higher than older ones with the same rank.
    var recencyWeight: Double = 0
    /// Age in days at which the recency bump falls to nothing. Raising it lets older nights keep the bump longer. Lowering it means only the last few days get a bump. Ignored while recency weight is 0.
    var recencyFadeDays: Double = 365
    /// Extra bump from a friend signal. 0 means friends do not change scores. Raising it increases the score when a friend factor is supplied. The app currently supplies 0 for every row because that signal does not exist yet.
    var friendWeight: Double = 0
    /// Re-ranking something already in the list. 0 means starting a ranking for an id that is already ranked does nothing. 1 removes it and ranks it again in the bucket you pick.
    var allowRerank: Int = 0
    /// Lowest number a score is allowed to show, after weights. Raising it hides very low scores. Lowering it lets weights and Meh reach further down.
    var scoreFloor: Double = 0
    /// Highest number a score is allowed to show, after weights. Raising it lets a recency or friend bump go past 10. Lowering it caps even a perfect Loved score.
    var scoreCeiling: Double = 10

    static let standard = RankingConfig()

    func range(for bucket: Bucket) -> (low: Double, high: Double) {
        switch bucket {
        case .loved: return (lovedLow, lovedHigh)
        case .fine: return (fineLow, fineHigh)
        case .meh: return (mehLow, mehHigh)
        }
    }

    /// True when the numbers still describe three real buckets and safe weights.
    var isReasonable: Bool {
        lovedLow <= lovedHigh && fineLow <= fineHigh && mehLow <= mehHigh
            && (0...4).contains(scoreDecimalPlaces)
            && (0...1).contains(singleItemFractionFromLow)
            && maxComparisonsPerInsert >= 0
            && highlightWeight >= 0 && unhighlightedWeight >= 0
            && (0...1).contains(nightScoreFromStopsWeight)
            && recencyWeight >= 0 && friendWeight >= 0
            && scoreFloor < scoreCeiling
    }
}
