import Foundation

// Opening a night from anywhere (the feed, a link, a push, Activity): is it one of yours, and is
// your own side of a friend's night still waiting to be ranked.

public extension AppDatabase {
    /// This night as your library has it, or nil when it isn't one of yours. Links and pushes carry
    /// ids in either case.
    func ownNightId(_ id: String?) -> String? {
        guard let id else { return nil }
        if evenings[id] != nil { return id }
        let lower = id.lowercased()
        return evenings[lower] != nil ? lower : nil
    }
}

/// Your own copy of a friend's night, after "Add your side".
public enum YourSide {
    /// Whether you've ranked it. A copy your library doesn't have yet counts as ranked, so nothing
    /// is offered twice while your nights load.
    public static func isRanked(copy: String?, in db: AppDatabase) -> Bool {
        guard let copy else { return false }
        guard let id = db.ownNightId(copy) else { return true }
        return db.eveningBucket[id] != nil
    }

    /// Your copy when it's in your library and not ranked: the night to rank now.
    public static func toRank(copy: String?, in db: AppDatabase) -> String? {
        guard let id = db.ownNightId(copy), db.eveningBucket[id] == nil else { return nil }
        return id
    }

    /// Whether "Rank it" shows once your stops are added. `copy` is nil until the server has said
    /// which night they went on: it's a new night, unless you have one on that date already.
    public static func offersRank(copy: String?, nightDate: String, in db: AppDatabase) -> Bool {
        if let copy { return db.ownNightId(copy) == nil || toRank(copy: copy, in: db) != nil }
        return !db.evenings.values.contains { $0.date.prefix(10) == nightDate.prefix(10) }
    }
}
