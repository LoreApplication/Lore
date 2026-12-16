import Foundation

// Showdown B (Noah, Dec 14): after the ranking of a new night, one cross-category moment,
// "Which stop made the night?". Spots are ranked per category, so a mixed night (drinks, then
// dinner) gets no showdown; this lets every stop on the night face the others once, for fun.
//
// The pick is the night's best stop. It is stored as the stop's highlight, the model nights
// already have (`AppDatabase.highlights`, the `stops.highlight` column), so it needs no new
// column. It never touches a rank, a bucket or a list. A night with fewer than 2 stops skips it,
// and it can always be skipped.

public enum BestStopOfNight {
    /// The moment needs a choice between stops: a night with one stop (or none) skips it.
    public static let minimumStops = 2

    public static func isOffered(stopCount: Int) -> Bool { stopCount >= minimumStops }

    /// The highlights after picking `pick` as the best stop of a night whose stops are
    /// `nightStopIds`: that stop alone among the night's stops. Other nights' highlights stay as
    /// they were. A pick that isn't one of the night's stops changes nothing.
    public static func highlights(_ highlights: Set<String>, picking pick: String,
                                  nightStopIds: [String]) -> Set<String> {
        guard nightStopIds.contains(pick) else { return highlights }
        var out = highlights.subtracting(nightStopIds)
        out.insert(pick)
        return out
    }
}
