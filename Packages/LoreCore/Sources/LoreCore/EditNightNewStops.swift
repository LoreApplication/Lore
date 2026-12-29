import Foundation

// Stops added in Edit Night. Ben's rule: a stop is never saved without a rank. So Save holds
// each new stop on the phone (not in the app's database, not on the server) and Edit Night
// opens the stop rank sheet for it. Only when it is ranked is it added, locally and on the
// server, together with its rank in one call (`add_stop_with_rank`). If the user removes it
// instead, or the app closes first, nothing is ever saved for it.

/// Stop ids in `current` (Edit Night's stops at Save) that weren't on the night when the sheet
/// opened (`opened`), in `current`'s order. These are the stops the sheet added.
public func newStopIds(current: [String], opened: [String]) -> [String] {
    let before = Set(opened)
    return current.filter { !before.contains($0) }
}

/// A stop added in Edit Night, held on the phone after Save until it is ranked.
public struct UnsavedStop: Equatable, Identifiable {
    public let id: String
    public var name: String
    public var category: Category
    public var subtype: String?
    public var area: String?
    public var price: Int?
    public var highlight: Bool
    public var timeMinutes: Int?
    public var latitude: Double?
    public var longitude: Double?
    public var leftMinutes: Int?

    public init(id: String, name: String, category: Category, subtype: String? = nil,
                area: String? = nil, price: Int? = nil, highlight: Bool = false,
                timeMinutes: Int? = nil, latitude: Double? = nil, longitude: Double? = nil,
                leftMinutes: Int? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.price = price
        self.highlight = highlight
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.leftMinutes = leftMinutes
    }

    func venue(nightId: String, bucket: Bucket?) -> Venue {
        Venue(id: id, name: name, category: category, eveningId: nightId, bucket: bucket,
              subtype: subtype, area: area, price: price, timeMinutes: timeMinutes,
              latitude: latitude, longitude: longitude, leftMinutes: leftMinutes)
    }
}

/// Edit Night's new stops after Save. Each one waits here, unsaved, until the user ranks it
/// (`finishRanking`: then it is added with its rank) or removes it (`remove`: then nothing is
/// saved for it). Edit Night closes only when `isDone`.
public struct EditNightNewStops: Equatable {
    public let nightId: String
    /// Every stop id on the night at Save, new ones included, in timeline order. A stop's index
    /// here is its `sort_order`, so the stops saved at Save leave room for the new ones.
    public let timeline: [String]
    /// Stops still to rank, in timeline order.
    public private(set) var waiting: [UnsavedStop]
    /// Every new stop this was made with: waiting, handed off, or removed.
    private let all: Set<String>

    public init(nightId: String, timeline: [String], stops: [UnsavedStop]) {
        self.nightId = nightId
        self.timeline = timeline
        all = Set(stops.map { $0.id })
        var order: [String: Int] = [:]
        for (i, id) in timeline.enumerated() where order[id] == nil { order[id] = i }
        // Stable: a stop missing from the timeline goes last, in the order given.
        waiting = stops.enumerated().sorted { a, b in
            let ia = order[a.element.id] ?? Int.max, ib = order[b.element.id] ?? Int.max
            return ia != ib ? ia < ib : a.offset < b.offset
        }.map { $0.element }
    }

    /// True once every new stop is ranked (and handed off to be saved) or removed.
    public var isDone: Bool { waiting.isEmpty }

    /// True for a stop added in this Edit Night, whether it is still waiting or not. A stop
    /// that was already on the night is never new.
    public func isNew(_ id: String) -> Bool { all.contains(id) }

    /// The next stop to rank, or nil when none is left. If the night is no longer in `db`
    /// there is nowhere to put the stops, so they are all dropped, unsaved.
    public mutating func nextToRank(in db: AppDatabase) -> UnsavedStop? {
        guard db.evenings[nightId] != nil else {
            waiting = []
            return nil
        }
        return waiting.first
    }

    /// What the rank sheet works on: `db` with the waiting stop `id` added, unranked, at the end
    /// of its category list and at its place on the night. The app's own database is not
    /// changed. Nil when `id` isn't waiting or the night isn't in `db`.
    public func rankingDatabase(for id: String, from db: AppDatabase) -> AppDatabase? {
        guard let stop = waiting.first(where: { $0.id == id }),
              let night = db.evenings[nightId] else { return nil }
        var work = db
        work.items[id] = stop.venue(nightId: nightId, bucket: nil)
        var list = (work.catRanks[stop.category] ?? []).filter { $0 != id }
        list.append(id)
        work.catRanks[stop.category] = list
        if stop.highlight { work.highlights.insert(id) } else { work.highlights.remove(id) }
        work.evenings[nightId]?.stopIds = placing(id, in: night.stopIds)
        return work
    }

    /// The user finished ranking the waiting stop `id`. `ranked` is the rank sheet's copy of
    /// the database. Returns `db` with the stop added and ranked, plus the one call that saves it
    /// with its rank, and stops waiting on it.
    /// Returns nil and changes nothing when `ranked` gives the stop no bucket or no place in its
    /// category (so it is never sent unranked), when `id` isn't waiting (removed, or already
    /// handed off), or when the night is gone from `db`.
    public mutating func finishRanking(_ id: String, ranked: AppDatabase,
                                       into db: AppDatabase) -> (db: AppDatabase, params: AddStopWithRankParams)? {
        guard let stop = waiting.first(where: { $0.id == id }),
              let night = db.evenings[nightId],
              let bucket = ranked.items[id]?.bucket,
              let rankedList = ranked.catRanks[stop.category] else { return nil }
        var next = db
        next.items[id] = stop.venue(nightId: nightId, bucket: bucket)
        // The category's new order from the sheet. Ids no longer in `db` are left out.
        var list = rankedList.filter { next.items[$0] != nil }
        // The library landed while the sheet was up: only this stop's place comes from it.
        let isOld = ranked.libraryStamp != db.libraryStamp
        if isOld {
            let items = next.items
            list = SavedCopyRanks.place([id], as: rankedList, into: (db.catRanks[stop.category] ?? []).filter { $0 != id } + [id]) {
                items[$0]?.bucket
            }
        }
        guard let categoryRank = list.firstIndex(of: id) else { return nil }
        next.catRanks[stop.category] = list
        // Same as a re-rank: the comparisons' buckets for the rest of that category.
        for sid in list where sid != id && !isOld {
            if let b = ranked.items[sid]?.bucket { next.items[sid]?.bucket = b }
        }
        if stop.highlight { next.highlights.insert(id) } else { next.highlights.remove(id) }
        next.evenings[nightId]?.stopIds = placing(id, in: night.stopIds)

        let params = AddStopWithRankParams(
            nightId: nightId, stopId: id, name: stop.name, category: stop.category,
            subtype: stop.subtype, area: stop.area, highlight: stop.highlight,
            sortOrder: timeline.firstIndex(of: id), timeMinutes: stop.timeMinutes,
            latitude: stop.latitude, longitude: stop.longitude,
            bucket: bucket, categoryRank: categoryRank, leftMinutes: stop.leftMinutes)
        waiting.removeAll { $0.id == id }
        return (next, params)
    }

    /// "Remove this stop": the stop stops waiting and nothing is ever saved for it.
    public mutating func remove(_ id: String) {
        waiting.removeAll { $0.id == id }
    }

    /// `current` (the night's stop ids) with `id` added at its place on the timeline. Ids the
    /// timeline doesn't know keep their order after the ones it does.
    private func placing(_ id: String, in current: [String]) -> [String] {
        let wanted = Set(current).union([id])
        var seen = Set<String>()
        var out: [String] = []
        for sid in timeline where wanted.contains(sid) && seen.insert(sid).inserted { out.append(sid) }
        for sid in current + [id] where seen.insert(sid).inserted { out.append(sid) }
        return out
    }
}
