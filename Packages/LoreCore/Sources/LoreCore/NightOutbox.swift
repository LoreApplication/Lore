import Foundation

// The night outbox: one durable place on the phone for every new night the server doesn't have
// yet, with everything its first save writes (the night, its stops and ranks, friend tags and
// photos). It replaces both `UnsentNightStore` (#252) and #171's `PendingWriteStore`.
//
// - Every write has an id made on the phone: the night and its stops (`nights.id`, `stops.id`),
//   each photo (it names the Storage object), and each tag is keyed by (person, stop id). A
//   resend after a lost reply therefore lands on the same rows, and a 23505 reply from the server
//   means "already saved".
// - One JSON file per account, `accounts/<account>/outbox.json`, plus that account's photo bytes
//   in `accounts/<account>/photos/`. Every write replaces the whole file atomically (written to a
//   temporary file, then moved over the old one), so a crash leaves the old version or the new
//   one, never half a file. On iOS the files are protected until the phone is first unlocked.
// - The file says which schema it is (`schemaVersion`). A file from an older schema is migrated
//   when it is read (`NightOutbox.migrate`); one from a newer app, or one that can't be read, is
//   set aside under another name, never written over. A file that is there but can't be read
//   right now (file protection while the phone is locked, a brief disk error) is not "no nights":
//   nothing is written over it, and a change made meanwhile waits in memory and is written by
//   the next call that can read the file.
// - Each account reads only its own folder, and each record names its account, so a night is
//   never sent with another account's session. Log out keeps the folder (the night goes when that
//   account signs in again); delete account removes it.
// - Sending is the app's job (`AppModel`): oldest night first, one at a time. A failed send waits
//   `OutboxRetryPolicy`'s backoff (exponential, with jitter). Being offline, a timeout or a server
//   error never uses up a night's tries (`SendFailureKind.passing`). After `maxAttempts` refusals in a
//   row the night stops being retried on its own and is kept as a draft that stays visible in the
//   person's nights until they tap Try again. Nothing is ever dropped for failing.

// MARK: - What is kept

/// A Lore account tagged on a waiting night. `stopId` is the stop's own id (`stops.id`, made on
/// the phone), nil for the whole night. Kept by id, not by position, so a tag stays on its stop
/// when the night is reordered before it is sent (#119).
public struct OutboxTag: Codable, Equatable, Hashable {
    public var taggedUserId: String
    public var stopId: String?

    public init(taggedUserId: String, stopId: String?) {
        self.taggedUserId = taggedUserId
        self.stopId = stopId
    }
}

/// Who was at one stop of a waiting night ("New group from here"): the stop's whole list of Lore
/// accounts. Kept by the stop's id, so it stays on its stop when the night is reordered.
public struct OutboxStopPeople: Codable, Equatable {
    public var stopId: String
    public var userIds: [String]

    public init(stopId: String, userIds: [String]) {
        self.stopId = stopId
        self.userIds = userIds
    }
}

/// One photo of a waiting night. Its bytes are in the account's `photos` folder, named by `id`.
public struct OutboxPhoto: Codable, Equatable, Identifiable {
    /// Made on the phone. Names the file here and the object on the server, so uploading the same
    /// photo twice lands on the same object.
    public let id: String
    /// The stop it belongs to (`stops.id`), or nil for a photo of the whole night.
    public var stopId: String?
    /// The stop's name and place in the night when the photo was added (stop photos only).
    public var stopName: String?
    public var sortOrder: Int?
    /// Where the bytes landed, once they have: noted before the photo's row is added, so a try cut
    /// short in between looks for that row instead of adding a second one.
    public var uploadedURL: String?

    public init(id: String, stopId: String? = nil, stopName: String? = nil, sortOrder: Int? = nil,
                uploadedURL: String? = nil) {
        self.id = id
        self.stopId = stopId
        self.stopName = stopName
        self.sortOrder = sortOrder
        self.uploadedURL = uploadedURL
    }

    /// The file name of its bytes.
    public var fileName: String { "\(NightOutbox.safeName(id)).jpg" }
}

/// Whether a waiting night is still sent on its own.
public enum OutboxState: String, Codable, Equatable {
    /// Sent on the next trigger (launch, reconnect, foreground, the backoff timer, Try again).
    case waiting
    /// Refused `OutboxRetryPolicy.maxAttempts` times in a row, or never ranked (a held night from
    /// #171): kept in your nights as a draft, and sent only when you tap Try again.
    case draft
}

/// A new night the server doesn't have yet, as kept in the outbox.
public struct OutboxNight: Codable, Identifiable {
    /// The account that logged it. Only that account's session ever sends it.
    public let ownerId: String
    public var evening: Evening
    /// The night's stops, in timeline order. Their ids are the server's `stops.id`.
    public var stops: [Venue]
    public var highlights: [String]
    public var bucket: Bucket?
    /// The night's place in your rankings when it was kept.
    public var rankIndex: Int?
    /// Each ranked stop's place in its category, by stop id.
    public var stopRanks: [String: Int]
    public var taggedFromNightId: String?
    public var tags: [OutboxTag]
    public var photos: [OutboxPhoto]
    /// When it was logged. Nights are sent oldest first.
    public let createdAt: Date
    /// Failed sends in a row.
    public var attempts: Int
    public var lastError: String?
    /// The backoff: not sent on its own before this.
    public var nextAttemptAt: Date?
    public var state: OutboxState
    /// Kept as optional so files written before it existed still read (as false).
    private var savedOnServer: Bool?

    /// The night's row is on the server, but some of its other writes aren't yet: a friend tag
    /// whose write failed or whose stop isn't on the server yet, a stop that didn't save, or a
    /// night photo. What is left is sent again, quietly and with the backoff, through the same
    /// idempotent save; a night in this state never becomes a draft, because it isn't "saved
    /// only on this phone".
    public var nightSaved: Bool {
        get { savedOnServer ?? false }
        set { savedOnServer = newValue ? true : nil }
    }

    /// Refusals in a row (`SendFailureKind.refused`). Optional so older files still read (as 0).
    private var refusedCount: Int?

    /// Failed sends in a row that the server itself refused. Only these lead to a draft: an evening
    /// in a basement with no signal fails more than `maxAttempts` times without one.
    public var refusals: Int {
        get { refusedCount ?? 0 }
        set { refusedCount = newValue > 0 ? newValue : nil }
    }

    /// Edits not on the server yet, counted. Optional so older files still read (as 0).
    private var editsNotSent: Int?

    /// How many Edit Night saves of a night already on the server didn't reach it. Counted, not a
    /// flag, so a resend that ends after another edit failed can tell there is more to send.
    public var unsentEdits: Int {
        get { editsNotSent ?? 0 }
        set { editsNotSent = newValue > 0 ? newValue : nil }
    }

    /// The stops those edits took off the night. Optional so older files still read (as none).
    private var stopsRemovedByEdit: [String]?

    /// Stop ids the unsent edits removed. Only these may go from the server's copy: a stop it has
    /// that is in neither list was added since (a friend's stop, another phone) and stays.
    public var removedStopIds: Set<String> { Set((stopsRemovedByEdit ?? []).map { $0.lowercased() }) }

    /// Kept only because an edit didn't reach the server: the night itself was saved long ago.
    /// Optional so older files still read (as false).
    private var keptForEdit: Bool?

    /// True for a record that holds nothing but an edit (`forEdit`, `markOnlyEditsLeft`). It is sent as an
    /// edit, never as a new night: a night deleted on another phone must not come back.
    public var isOnlyAnEdit: Bool { keptForEdit == true && tags.isEmpty && photos.isEmpty && stopPeople.isEmpty }

    /// Like `isOnlyAnEdit`, but it may hold friend tags too (a name linked to a friend on a night
    /// that was saved long ago), or someone to take off (`keptForUntag`). Also never sent as a new
    /// night: its tags go on their own. The library has the night, so without an unsent edit the kept
    /// copy never goes over it, and a night gone from the library stays gone.
    public var goesAsEdit: Bool { (keptForEdit == true || keptForUntag == true) && photos.isEmpty }

    /// Kept for an edit, a tag, who was at a stop or someone to take off, and all of it has landed:
    /// nothing is left to send. Someone still to take off (`untags`) is something left.
    public var isDone: Bool { (isOnlyAnEdit || isOnlyUntags) && unsentEdits == 0 && untags.isEmpty }

    // MARK: Conflicts with another device (`EditConflict`)

    /// The night as it was before the oldest unsent edit: what the server had. Nil in records
    /// written before this existed, which send as they always did.
    public private(set) var editBase: NightEditSnapshot?

    /// Versions this phone has tried to send since `editBase`, oldest first. The server having one
    /// of these means a try landed, not that someone else changed the night.
    private var editSent: [NightEditSnapshot]?
    public var editSentVersions: [NightEditSnapshot] { editSent ?? [] }

    /// The server's version that a queued edit would overwrite. While set, the edit is held: it is
    /// never sent until the person chooses (`resolveConflict`).
    public private(set) var editConflict: NightEditSnapshot?

    public var isHeldForConflict: Bool { editConflict != nil && unsentEdits > 0 }

    // MARK: Who was at each stop

    /// Optional so older files still read (as none).
    private var peopleAtStops: [OutboxStopPeople]?

    /// Who was at each stop, still to send once the night's stops are on the server. A stop taken
    /// off the night since is left out.
    public var stopPeople: [OutboxStopPeople] {
        let have = Set(stops.map { $0.id.lowercased() })
        return (peopleAtStops ?? []).filter { have.contains($0.stopId.lowercased()) }
    }

    /// Keeps who was at these stops. Each replaces what was kept for its stop.
    public mutating func setStopPeople(_ people: [OutboxStopPeople]) {
        let ids = Set(people.map { $0.stopId.lowercased() })
        let all = (peopleAtStops ?? []).filter { !ids.contains($0.stopId.lowercased()) } + people
        peopleAtStops = all.isEmpty ? nil : all
    }

    /// Someone just added to the night is at every stop, so at the ones still waiting to be sent too.
    public mutating func joinStopPeople(_ userIds: [String]) {
        peopleAtStops = peopleAtStops?.map { p in
            let here = Set(p.userIds.map { $0.lowercased() })
            return OutboxStopPeople(stopId: p.stopId, userIds: p.userIds + userIds.filter { !here.contains($0.lowercased()) })
        }
    }

    /// These reached the server, or a newer write is on its way. A list changed since stays.
    public mutating func stopPeopleLanded(_ sent: [OutboxStopPeople]) {
        let left = (peopleAtStops ?? []).filter { !sent.contains($0) }
        peopleAtStops = left.isEmpty ? nil : left
    }

    // MARK: Its neighbors in your rankings

    /// The nights (or stops) ranked nearest to it, nearest first.
    struct Neighbors: Codable, Equatable {
        var above: [String]
        var below: [String]

        static let most = 20

        /// Nil when `id` has no rating or no place.
        init?(of id: String, in order: [String], isRanked: (String) -> Bool) {
            guard isRanked(id), let i = order.firstIndex(of: id) else { return nil }
            above = Array(order[..<i].reversed().lazy.filter(isRanked).prefix(Self.most))
            below = Array(order[(i + 1)...].lazy.filter(isRanked).prefix(Self.most))
        }
    }

    /// Who it was ranked between, so it can be placed in a library that has changed since. `rankIndex`
    /// alone is a place in a list that may be gone. Optional so older files still read (as none).
    private var nightNeighbors: Neighbors?
    /// The same for each ranked stop, by stop id.
    private var stopNeighbors: [String: Neighbors]?

    /// Puts nights that just went back into `d` by the ones they were ranked between, best first. Nothing
    /// else moves. A record from before neighbors were kept stays where it is.
    public static func placeByNeighbors(_ nights: [OutboxNight], in d: inout AppDatabase) {
        let buckets = d.eveningBucket
        let ranked = nights.filter { $0.nightNeighbors != nil && buckets[$0.id] != nil && d.eveningRank.contains($0.id) }
        let moving = Set(ranked.map(\.id))
        var order = d.eveningRank.filter { !moving.contains($0) }
        for n in bestFirst(ranked, by: { $0.rankIndex }) {
            guard let beside = n.nightNeighbors else { continue }
            SavedCopyRanks.insert(n.id, above: beside.above, below: beside.below, into: &order) { buckets[$0] }
        }
        d.eveningRank = order

        let items = d.items
        var stops: [Category: [(id: String, beside: Neighbors, place: Int?)]] = [:]
        for n in nights {
            for (id, beside) in n.stopNeighbors ?? [:] {
                guard let v = items[id], v.bucket != nil, d.catRanks[v.category]?.contains(id) == true else { continue }
                stops[v.category, default: []].append((id: id, beside: beside, place: n.stopRanks[id]))
            }
        }
        for (category, group) in stops {
            let moving = Set(group.map(\.id))
            var order = (d.catRanks[category] ?? []).filter { !moving.contains($0) }
            for s in bestFirst(group.sorted { $0.id < $1.id }, by: { $0.place }) {
                SavedCopyRanks.insert(s.id, above: s.beside.above, below: s.beside.below, into: &order) { items[$0]?.bucket }
            }
            d.catRanks[category] = order
        }
    }

    // MARK: Untag tracking

    /// Friends taken off the night whose tags may still be on the server. Optional so older files
    /// still read (as none).
    private var takenOff: [String]?

    /// Friends taken off on "Who was there?" after an earlier save tagged them. Kept until the
    /// server has dropped their tags, so closing the app or losing the connection can't leave them
    /// on the night.
    public var untags: [String] { takenOff ?? [] }

    /// Kept only to take someone off: the night itself was saved before. Optional so older files
    /// still read (as false).
    private var keptForUntag: Bool?

    /// True for a record that holds nothing but people to take off. It is sent as an update, never
    /// as a new night: a night deleted on another phone must not come back.
    public var isOnlyUntags: Bool { keptForUntag == true && tags.isEmpty && photos.isEmpty && stopPeople.isEmpty }

    public var id: String { evening.id }

    public init(ownerId: String, evening: Evening, stops: [Venue], highlights: [String] = [],
                bucket: Bucket? = nil, rankIndex: Int? = nil, stopRanks: [String: Int] = [:],
                taggedFromNightId: String? = nil, tags: [OutboxTag] = [], photos: [OutboxPhoto] = [],
                createdAt: Date, attempts: Int = 0, lastError: String? = nil,
                nextAttemptAt: Date? = nil, state: OutboxState = .waiting) {
        self.ownerId = ownerId
        self.evening = evening
        self.stops = stops
        self.highlights = highlights
        self.bucket = bucket
        self.rankIndex = rankIndex
        self.stopRanks = stopRanks
        self.taggedFromNightId = taggedFromNightId
        self.tags = tags
        self.photos = photos
        self.createdAt = createdAt
        self.attempts = attempts
        self.lastError = lastError
        self.nextAttemptAt = nextAttemptAt
        self.state = state
    }

    /// The night `nightId` as it stands in `db`, or nil if it isn't there.
    public init?(nightId: String, in db: AppDatabase, ownerId: String, taggedFromNightId: String? = nil,
                 tags: [OutboxTag] = [], photos: [OutboxPhoto] = [], createdAt: Date) {
        guard let ev = db.evenings[nightId] else { return nil }
        let stops = ev.stopIds.compactMap { db.items[$0] }
        var stopRanks: [String: Int] = [:]
        for v in stops where v.bucket != nil {
            if let i = db.catRanks[v.category]?.firstIndex(of: v.id) { stopRanks[v.id] = i }
        }
        self.init(ownerId: ownerId, evening: ev, stops: stops,
                  highlights: ev.stopIds.filter { db.highlights.contains($0) },
                  bucket: db.eveningBucket[nightId],
                  rankIndex: db.eveningRank.firstIndex(of: nightId),
                  stopRanks: stopRanks, taggedFromNightId: taggedFromNightId, tags: tags,
                  photos: photos, createdAt: createdAt)
        nightNeighbors = Neighbors(of: nightId, in: db.eveningRank) { db.eveningBucket[$0] != nil }
        var beside: [String: Neighbors] = [:]
        for v in stops {
            beside[v.id] = Neighbors(of: v.id, in: db.catRanks[v.category] ?? []) { db.items[$0]?.bucket != nil }
        }
        stopNeighbors = beside.isEmpty ? nil : beside
    }

    /// This night re-read from `db` (an Edit Night, a re-rank, who was there), keeping its id,
    /// account, tags, photos, time logged and send state. Unchanged if the night isn't in `db`.
    public func refreshed(from db: AppDatabase) -> OutboxNight {
        guard var fresh = OutboxNight(nightId: id, in: db, ownerId: ownerId,
                                      taggedFromNightId: taggedFromNightId, tags: tags,
                                      photos: photos, createdAt: createdAt) else { return self }
        fresh.attempts = attempts
        fresh.lastError = lastError
        fresh.nextAttemptAt = nextAttemptAt
        fresh.state = state
        fresh.nightSaved = nightSaved
        fresh.refusals = refusals
        fresh.unsentEdits = unsentEdits
        fresh.stopsRemovedByEdit = stopsRemovedByEdit
        fresh.keptForEdit = keptForEdit
        fresh.editBase = editBase
        fresh.editSent = editSent
        fresh.editConflict = editConflict
        fresh.takenOff = takenOff
        fresh.keptForUntag = keptForUntag
        fresh.peopleAtStops = peopleAtStops
        return fresh
    }

    /// Puts the night into `d` as this record has it, over the server's older copy: an edit that
    /// hasn't been sent is newer than the library that just loaded. Stops the edit removed go, and
    /// a highlight it took off stays off. A stop the server has that this record never knew stays,
    /// after the stop it followed. Places in the rankings are kept where they still fit.
    public func replace(in d: inout AppDatabase) {
        let mine = Set(stops.map(\.id))
        let removed = removedStopIds
        var order = stops.map(\.id)
        var before: String? = nil
        for sid in d.evenings[id]?.stopIds ?? [] {
            if mine.contains(sid) {
                d.highlights.remove(sid)
                before = sid
            } else if removed.contains(sid.lowercased()) || d.items[sid] == nil {
                if let v = d.items[sid] { d.catRanks[v.category]?.removeAll { $0 == sid } }
                d.items[sid] = nil
                d.highlights.remove(sid)
            } else {
                let at = before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                order.insert(sid, at: at)
                before = sid
            }
        }
        // A stop whose category the edit changed leaves its old category's ranking.
        for v in stops {
            if let old = d.items[v.id], old.category != v.category { d.catRanks[old.category]?.removeAll { $0 == v.id } }
        }
        d.evenings[id] = nil
        insert(into: &d)
        d.evenings[id]?.stopIds = order
    }

    /// Puts the night back into `d`: the night, its stops, and both in their rankings near the
    /// places they had (`bucketedInsertIndex`). Changes nothing already there.
    public func insert(into d: inout AppDatabase) {
        guard d.evenings[id] == nil else { return }
        var ev = evening
        ev.stopIds = stops.map(\.id)
        d.evenings[id] = ev
        for v in stops { d.items[v.id] = v }
        // Best first: each stop's place counts the night's better stops in the same list, so those
        // have to be back before it. In night order, a #1 logged after a #2 pushed the #2 down.
        for v in Self.bestFirst(stops, by: { stopRanks[$0.id] }) {
            guard let b = v.bucket else { continue }
            var ids = d.catRanks[v.category] ?? []
            if !ids.contains(v.id) {
                let at = bucketedInsertIndex(preferred: stopRanks[v.id] ?? ids.count, bucket: b,
                                             in: ids.map { d.items[$0]?.bucket })
                ids.insert(v.id, at: at)
            }
            d.catRanks[v.category] = ids
        }
        // A stop with no rank goes last in its list, as it does in a library that loads.
        for v in stops where v.bucket == nil && d.catRanks[v.category]?.contains(v.id) != true {
            d.catRanks[v.category, default: []].append(v.id)
        }
        for h in highlights { d.highlights.insert(h) }
        guard !d.eveningRank.contains(id) else { return }
        if let b = bucket {
            let at = bucketedInsertIndex(preferred: rankIndex ?? d.eveningRank.count, bucket: b,
                                         in: d.eveningRank.map { d.eveningBucket[$0] })
            d.eveningRank.insert(id, at: at)
            d.eveningBucket[id] = b
        } else {
            d.eveningRank.append(id)
        }
    }

    /// `items` by their kept place, best first. Same place: the later one goes back in last, on top.
    /// No place: at the end.
    private static func bestFirst<T>(_ items: [T], by place: (T) -> Int?) -> [T] {
        // In steps: as one chain the compiler gives up on it.
        let places: [Int] = items.map { place($0) ?? Int.max }
        let order: [Int] = items.indices.sorted { (a: Int, b: Int) -> Bool in
            if places[a] != places[b] { return places[a] < places[b] }
            return a < b
        }
        return order.map { items[$0] }
    }

    /// Several nights that just went back into `d` (`insert`), each in the place it had. Their
    /// records say where each stood with all of them there (the app keeps every waiting record up to
    /// date), so they go back best first. One after another in the order they were logged, the first
    /// was placed without the ones above it and ended up too low. `nights` oldest first.
    public static func settleRanks(of nights: [OutboxNight], in d: inout AppDatabase) {
        let back = nights.filter { d.evenings[$0.id] != nil }
        guard back.count > 1 else { return }

        let ranked = back.filter { $0.bucket != nil && $0.rankIndex != nil && d.eveningRank.contains($0.id) }
        let moving = Set(ranked.map(\.id))
        var order = d.eveningRank.filter { !moving.contains($0) }
        for n in bestFirst(ranked, by: { $0.rankIndex }) {
            guard let bucket = n.bucket, let place = n.rankIndex else { continue }
            order.insert(n.id, at: bucketedInsertIndex(preferred: place, bucket: bucket,
                                                       in: order.map { d.eveningBucket[$0] }))
        }
        d.eveningRank = order

        let stops: [(venue: Venue, bucket: Bucket, place: Int)] = back.flatMap { n in
            n.stops.compactMap { v -> (venue: Venue, bucket: Bucket, place: Int)? in
                guard let bucket = v.bucket, let place = n.stopRanks[v.id] else { return nil }
                return (venue: v, bucket: bucket, place: place)
            }
        }
        for (category, group) in Dictionary(grouping: stops, by: { $0.venue.category }) {
            guard let list = d.catRanks[category] else { continue }
            let here = group.filter { list.contains($0.venue.id) }
            let ids = Set(here.map { $0.venue.id })
            var order = list.filter { !ids.contains($0) }
            for s in bestFirst(here, by: { $0.place }) {
                order.insert(s.venue.id, at: bucketedInsertIndex(preferred: s.place, bucket: s.bucket,
                                                                 in: order.map { d.items[$0]?.bucket }))
            }
            d.catRanks[category] = order
        }
    }

    /// Adds tags not here yet (same person and stop). Someone taken off since stays off: a tag that
    /// failed to send before they were must not bring them back (`putBack` does).
    public mutating func addTags(_ more: [OutboxTag]) {
        let gone = Set(untags.map { $0.lowercased() })
        for t in more where !tags.contains(t) && !gone.contains(t.taggedUserId.lowercased()) { tags.append(t) }
    }

    /// Takes friends off the night: their tags here are not sent, and any on the server are dropped
    /// by the next send (`untagsLanded`).
    public mutating func takeOff(_ friendIds: [String]) {
        let gone = Set(friendIds.map { $0.lowercased() })
        tags.removeAll { gone.contains($0.taggedUserId.lowercased()) }
        peopleAtStops = peopleAtStops?.map { p in
            OutboxStopPeople(stopId: p.stopId, userIds: p.userIds.filter { !gone.contains($0.lowercased()) })
        }
        setUntags(Set(untags.map { $0.lowercased() }).union(gone))
    }

    /// Friends taken off and then added again are not taken off.
    public mutating func putBack(_ friendIds: [String]) {
        setUntags(Set(untags.map { $0.lowercased() }).subtracting(friendIds.map { $0.lowercased() }))
    }

    /// The server dropped these friends' tags.
    public mutating func untagsLanded(_ friendIds: [String]) { putBack(friendIds) }

    private mutating func setUntags(_ ids: Set<String>) {
        takenOff = ids.isEmpty ? nil : ids.sorted()
    }

    /// The record for taking someone off a night the outbox no longer holds: on the server already,
    /// so nothing else is left to send. Nil if the night isn't in `db`.
    public static func forUntag(nightId: String, in db: AppDatabase, ownerId: String, now: Date) -> OutboxNight? {
        guard var night = OutboxNight(nightId: nightId, in: db, ownerId: ownerId, createdAt: now) else { return nil }
        night.nightSaved = true
        night.keptForUntag = true
        return night
    }

    /// A tag of the whole night landed, or was undone.
    public mutating func removeNightTag(_ userId: String) {
        tags.removeAll { $0.stopId == nil && $0.taggedUserId.caseInsensitiveCompare(userId) == .orderedSame }
    }

    /// Each tag with its stop's place in the night now (its `sort_order`), for the send. A tag
    /// whose stop was removed since is left out.
    public var tagsWithStopIndex: [(tag: OutboxTag, stopIndex: Int?)] {
        tags.compactMap { t in
            guard let sid = t.stopId else { return (t, nil) }
            guard let i = stops.firstIndex(where: { $0.id == sid }) else { return nil }
            return (t, i)
        }
    }

    public var nightPhotos: [OutboxPhoto] { photos.filter { $0.stopId == nil } }
    public var stopPhotos: [OutboxPhoto] { photos.filter { $0.stopId != nil } }

    // MARK: Sending

    /// Whether a trigger that isn't a tap (the backoff timer) may send it now.
    public func isDue(at now: Date) -> Bool {
        state == .waiting && (nextAttemptAt.map { $0 <= now } ?? true)
    }

    /// A send failed: counts it, keeps the reason and sets the next wait. Once the server has refused
    /// it as often as the policy allows, the night becomes a draft and isn't sent again until a tap.
    /// A `passing` failure (offline, a timeout, a 5xx) only lengthens the wait: however long the
    /// phone is offline, the night still goes by itself on reconnect. `random` is in 0..<1.
    /// With no policy given, a night not on the server yet uses `.standard`, and one that is
    /// (`nightSaved`) uses `.savedNightLeftovers`, which never gives up.
    public mutating func recordFailure(_ reason: String, at now: Date, policy: OutboxRetryPolicy? = nil,
                                       kind: SendFailureKind = .refused, random: Double) {
        let policy = policy ?? (nightSaved ? .savedNightLeftovers : .standard)
        attempts += 1
        if kind == .refused { refusals += 1 }
        lastError = reason
        if policy.isExhausted(attempts: refusals) {
            state = .draft
            nextAttemptAt = nil
        } else {
            nextAttemptAt = now.addingTimeInterval(policy.delay(afterFailures: attempts, random: random))
        }
    }

    /// Try again: sent now, and the count starts over.
    public mutating func resetForRetry() {
        attempts = 0
        refusals = 0
        nextAttemptAt = nil
        state = .waiting
    }

    /// The night's row reached the server, with `tagsLeft` (and whatever photos are still in
    /// `photos`) not there yet. The count starts over for what is left, and it is never a draft.
    public mutating func markNightSaved(tagsLeft: [OutboxTag]) {
        nightSaved = true
        tags = []
        addTags(tagsLeft)
        resetForRetry()
    }

    /// An Edit Night save of this night didn't reach the server. `removed` are the stops it took
    /// off. The record already follows every edit (`refreshed`); the night goes again as it stands.
    /// `base` is the night before this edit. Only the oldest unsent edit's is kept.
    public mutating func editFailed(removed: [String] = [], base: NightEditSnapshot? = nil) {
        // Kept to take someone off, and now for an edit too: it isn't done when they're off.
        if keptForUntag == true {
            keptForUntag = nil
            keptForEdit = true
        }
        if unsentEdits == 0 {
            editBase = base
            editSent = nil
            editConflict = nil
        }
        unsentEdits += 1
        let all = removedStopIds.union(removed.map { $0.lowercased() })
        stopsRemovedByEdit = all.isEmpty ? nil : all.sorted()
    }

    /// A send that carried `count` unsent edits landed. One that failed meanwhile is still to send.
    public mutating func editsLanded(_ count: Int) {
        unsentEdits = max(0, unsentEdits - count)
        if unsentEdits == 0 {
            stopsRemovedByEdit = nil
            forgetEditHistory()
        }
    }

    private mutating func forgetEditHistory() {
        editBase = nil
        editSent = nil
        editConflict = nil
    }

    /// `version` is about to be sent, or was tried.
    public mutating func noteSentVersion(_ version: NightEditSnapshot) {
        guard editBase != nil, !editSentVersions.contains(version) else { return }
        editSent = Array((editSentVersions + [version]).suffix(8))
    }

    /// Whether `server` has a change the unsent edit would overwrite.
    public func queuedEditDecision(mine: NightEditSnapshot, server: NightEditSnapshot?) -> QueuedEditDecision {
        guard unsentEdits > 0 else { return .send }
        // A night whose first save left something behind may still be missing stops.
        return EditConflict.decide(base: editBase, sent: editSentVersions, mine: mine, server: server,
                                   stopsMayBeMissing: keptForEdit != true)
    }

    /// Holds the unsent edit: `server` is the version it would have overwritten. It waits for the
    /// person, not the backoff.
    public mutating func holdForConflict(_ server: NightEditSnapshot) {
        guard unsentEdits > 0 else { return }
        editConflict = server
        nextAttemptAt = nil
    }

    /// The person's choice for a held edit.
    ///
    /// Keep mine: it can be sent. The version they were shown becomes its starting point, so only a
    /// change made after that holds it again.
    /// Keep newer: the edit is dropped. Friend tags and photos still to send stay.
    public mutating func resolveConflict(_ choice: EditConflictChoice) {
        guard let shown = editConflict else { return }
        switch choice {
        case .keepMine:
            editBase = shown
            editSent = nil
            editConflict = nil
            attempts = 0
            refusals = 0
            nextAttemptAt = nil
        case .keepNewer:
            dropEdit()
        }
    }

    /// Forgets the unsent edit, without sending it.
    public mutating func dropEdit() {
        unsentEdits = 0
        stopsRemovedByEdit = nil
        forgetEditHistory()
    }

    /// The night's first save landed with everything but an edit made meanwhile: only that is left.
    public mutating func markOnlyEditsLeft() {
        markNightSaved(tagsLeft: [])
        keptForEdit = true
    }

    /// The record for an edit of a night the outbox doesn't hold: long on the server, so nothing
    /// but the edit is left to send. Nil if the night isn't in `db`.
    public static func forEdit(nightId: String, in db: AppDatabase, ownerId: String, now: Date) -> OutboxNight? {
        guard var night = OutboxNight(nightId: nightId, in: db, ownerId: ownerId, createdAt: now) else { return nil }
        night.nightSaved = true
        night.keptForEdit = true
        return night
    }
}

// MARK: - Backoff

/// How long a failed send waits before it is tried again on its own, and when it stops.
///
/// The wait doubles with each failure in a row (`base`, 2×, 4×, …, never over `cap`), and "equal
/// jitter" picks a point in its upper half, so phones that went offline together don't all retry
/// at the same moment, and no retry comes sooner than half the wait.
public struct OutboxRetryPolicy: Equatable {
    public var base: TimeInterval
    public var cap: TimeInterval
    /// Refusals in a row after which the night is kept as a draft and only sent on a tap.
    public var maxAttempts: Int

    public static let standard = OutboxRetryPolicy(base: 5, cap: 15 * 60, maxAttempts: 8)
    /// The history load (#171): 2 s doubling to 5 minutes, and never given up on (nothing is
    /// ranked until it is in).
    public static let historyLoad = OutboxRetryPolicy(base: 2, cap: 5 * 60, maxAttempts: Int.max)
    /// What is left of a night already on the server (`OutboxNight.nightSaved`): the same waits
    /// as `.standard`, but never given up on, so a tag or photo is never dropped and the night is
    /// never shown as "saved only on this phone".
    public static let savedNightLeftovers = OutboxRetryPolicy(base: 5, cap: 15 * 60, maxAttempts: Int.max)

    public init(base: TimeInterval, cap: TimeInterval, maxAttempts: Int) {
        self.base = max(0, base)
        self.cap = max(self.base, cap)
        self.maxAttempts = max(1, maxAttempts)
    }

    /// The wait before the next try after `failures` failures in a row. `random` is in 0..<1
    /// (tests pass fixed values; the app passes `Double.random(in: 0..<1)`).
    public func delay(afterFailures failures: Int, random: Double) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let doublings = min(failures - 1, 30)
        let full = min(cap, base * pow(2, Double(doublings)))
        let r = min(max(random, 0), 1)
        return full / 2 + full / 2 * r
    }

    public func isExhausted(attempts: Int) -> Bool { attempts >= maxAttempts }
}

/// True when a server reply is Postgres's 23505 (unique violation). Every row a new night's first
/// save writes has an id made on the phone (or, for tags, a unique key), so on a resend this can
/// only mean the row landed on an earlier try: it counts as saved.
public func isAlreadySavedCode(_ code: String?) -> Bool { code == "23505" }

// MARK: - The store

/// The outbox on disk. Thread-safe; every call reads or writes the file under a lock.
/// What `NightOutbox.writeNewPhotos` wrote.
public struct WrittenPhotos: Equatable, Sendable {
    /// Whose folder they are in.
    public let ownerId: String
    /// One per photo given, in order, written or not.
    public let ids: [String]
    /// The ids whose file is on disk.
    public let written: Set<String>
}

public final class NightOutbox: @unchecked Sendable {
    /// The schema this app writes. Bump it with a new case in `migrate` when a record changes in a
    /// way old files can't be decoded into.
    public static let schemaVersion = 1

    /// The file: its schema version, its account, and the nights, oldest first.
    struct FileBody: Codable {
        var schemaVersion: Int
        var ownerId: String
        var nights: [OutboxNight]
    }

    private struct Header: Decodable { let schemaVersion: Int? }

    public let root: URL
    private let lock = NSLock()
    /// Called with a write or read error and where it happened (the app reports it).
    public var onError: ((Error, String) -> Void)?
    /// Reads a file's bytes. Tests swap in one that fails, as iOS does while the phone is locked
    /// before its first unlock (file protection) or on a brief disk error.
    var readData: (URL) throws -> Data = { try Data(contentsOf: $0) }
    /// Changes that couldn't be written because the account's file was there but couldn't be read
    /// (or the write failed), by account folder, oldest first. Each call that can read the file
    /// again applies them, in order, before anything else and writes them out. Never dropped
    /// in favour of an empty list: that would write over every other waiting night.
    private var pending: [String: [(inout [OutboxNight]) -> Void]] = [:]

    /// Application Support/NightOutbox.
    public static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("NightOutbox", isDirectory: true)
    }

    public init(root: URL) {
        self.root = root
    }

    // MARK: Paths

    /// Ids are UUIDs; anything else is cut down to letters, digits and "-" (lowercased), so it
    /// can't leave its folder.
    public static func safeName(_ s: String) -> String {
        String(s.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
    }

    func accountFolder(_ ownerId: String) -> URL? {
        let name = Self.safeName(ownerId)
        return name.isEmpty ? nil : root.appendingPathComponent("accounts", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    func fileURL(_ ownerId: String) -> URL? { accountFolder(ownerId)?.appendingPathComponent("outbox.json") }

    func ranksURL(_ ownerId: String) -> URL? { accountFolder(ownerId)?.appendingPathComponent("ranks.json") }

    func photoFolder(_ ownerId: String) -> URL? { accountFolder(ownerId)?.appendingPathComponent("photos", isDirectory: true) }

    // MARK: Reading

    /// The account's waiting nights, oldest first. A record naming another account is skipped.
    /// Empty while the file is there but can't be read (nothing is written then; see `pending`).
    public func nights(for ownerId: String) -> [OutboxNight] {
        lock.withLock { loadLocked(ownerId) ?? [] }
    }

    /// Whether changes for the account are waiting to be written (its file couldn't be read).
    public func hasPendingChanges(for ownerId: String) -> Bool {
        lock.withLock { !(pending[Self.safeName(ownerId)] ?? []).isEmpty }
    }

    public func night(_ id: String, ownerId: String) -> OutboxNight? {
        nights(for: ownerId).first { $0.id.lowercased() == id.lowercased() }
    }

    public func count(for ownerId: String) -> Int { nights(for: ownerId).count }

    /// A photo's bytes, or nil if its file is gone.
    public func photoData(_ photo: OutboxPhoto, ownerId: String) -> Data? {
        guard let folder = photoFolder(ownerId) else { return nil }
        return lock.withLock { try? Data(contentsOf: folder.appendingPathComponent(photo.fileName)) }
    }

    // MARK: Writing

    /// Keeps a photo's bytes. Call it before saving the record that names the photo, so a record
    /// never names a file that isn't there. False if it couldn't be written.
    @discardableResult
    public func writePhoto(_ data: Data, photoId: String, ownerId: String) -> Bool {
        guard let folder = photoFolder(ownerId), !Self.safeName(photoId).isEmpty else { return false }
        return lock.withLock { () -> Bool in
            do {
                try makeFolder(folder)
                try data.write(to: folder.appendingPathComponent(OutboxPhoto(id: photoId).fileName),
                               options: Self.writeOptions)
                return true
            } catch {
                onError?(error, "NightOutbox.writePhoto")
                return false
            }
        }
    }

    /// `writePhoto` for a new night's photos, off the caller's thread. Each gets a new id. No
    /// record names them yet, so save the night before anything can run `removeOrphanPhotos`.
    public func writeNewPhotos(_ photos: [Data], ownerId: String) async -> WrittenPhotos {
        await Task.detached(priority: .userInitiated) { [self] in
            var ids: [String] = []
            var written = Set<String>()
            for data in photos {
                let id = UUID().uuidString.lowercased()
                ids.append(id)
                if writePhoto(data, photoId: id, ownerId: ownerId) { written.insert(id) }
            }
            return WrittenPhotos(ownerId: ownerId, ids: ids, written: written)
        }.value
    }

    /// Adds the night, or replaces the one with the same id (keeping its place in line). False if
    /// it isn't on disk yet: if the file was there but couldn't be read, or the write failed, the
    /// change is kept (`pending`) and written by the next call that can read the file.
    @discardableResult
    public func save(_ night: OutboxNight) -> Bool {
        let id = night.id.lowercased()
        return lock.withLock { () -> Bool in
            changeLocked(night.ownerId) { nights in
                if let i = nights.firstIndex(where: { $0.id.lowercased() == id }) {
                    nights[i] = night
                } else {
                    nights.append(night)
                }
            }
        }
    }

    /// Changes one waiting night in place. Returns it as saved, or nil if it isn't here or isn't
    /// on disk yet (then the change waits in `pending`, as `save` explains). With `creating`, a
    /// night that isn't here is added as that record first, then changed.
    @discardableResult
    public func update(_ id: String, ownerId: String, creating make: OutboxNight? = nil,
                       _ change: @escaping (inout OutboxNight) -> Void) -> OutboxNight? {
        let key = id.lowercased()
        return lock.withLock { () -> OutboxNight? in
            var result: OutboxNight?
            let written = changeLocked(ownerId) { nights in
                if nights.firstIndex(where: { $0.id.lowercased() == key }) == nil, let make { nights.append(make) }
                guard let i = nights.firstIndex(where: { $0.id.lowercased() == key }) else { return }
                change(&nights[i])
                result = nights[i]
            }
            return written ? result : nil
        }
    }

    /// Changes every waiting night of the account in one write.
    public func updateAll(ownerId: String, _ change: @escaping (inout OutboxNight) -> Void) {
        lock.withLock {
            _ = changeLocked(ownerId) { nights in
                for i in nights.indices { change(&nights[i]) }
            }
        }
    }

    /// One of the night's photos has reached the server (bytes and row): it leaves the record,
    /// then its file goes. Only that account's files are touched. If the record can't be
    /// written now, the file stays (an orphan sweep takes it once the record no longer names it).
    public func dropPhoto(_ photoId: String, nightId: String, ownerId: String) {
        let key = nightId.lowercased()
        lock.withLock {
            var file: String?
            let written = changeLocked(ownerId) { nights in
                guard let i = nights.firstIndex(where: { $0.id.lowercased() == key }),
                      let photo = nights[i].photos.first(where: { $0.id == photoId }) else { return }
                nights[i].photos.removeAll { $0.id == photoId }
                file = photo.fileName
            }
            guard written, let file, let folder = photoFolder(ownerId) else { return }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    /// Drops a photo id from whichever of the account's nights names it (a stop photo that the
    /// upload queue finished).
    public func dropPhoto(_ photoId: String, ownerId: String) {
        guard let night = nights(for: ownerId).first(where: { $0.photos.contains { $0.id == photoId } }) else { return }
        dropPhoto(photoId, nightId: night.id, ownerId: ownerId)
    }

    /// The night reached the server, or was deleted: its record goes, then its photo files.
    public func remove(_ nightId: String, ownerId: String) {
        let key = nightId.lowercased()
        lock.withLock {
            var gone: OutboxNight?
            let written = changeLocked(ownerId) { nights in
                guard let i = nights.firstIndex(where: { $0.id.lowercased() == key }) else { return }
                gone = nights.remove(at: i)
            }
            guard written, let gone, let folder = photoFolder(ownerId) else { return }
            for p in gone.photos { try? FileManager.default.removeItem(at: folder.appendingPathComponent(p.fileName)) }
        }
    }

    /// Delete account: everything kept for it, and any change still waiting to be written.
    public func removeAll(ownerId: String) {
        guard let folder = accountFolder(ownerId) else { return }
        lock.withLock {
            pending[Self.safeName(ownerId)] = nil
            _ = try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Photo files no record names (a crash between writing a photo and its record), deleted.
    /// Only in this account's folder, and only when its file could be read and has nothing
    /// waiting to be written (a waiting change may name a photo the file doesn't yet).
    public func removeOrphanPhotos(ownerId: String) {
        guard let folder = photoFolder(ownerId) else { return }
        lock.withLock {
            guard let nights = loadLocked(ownerId), (pending[Self.safeName(ownerId)] ?? []).isEmpty else { return }
            // A file that couldn't be read was set aside, and its photos are named only in it.
            guard !hasFileSetAside(ownerId) else { return }
            let named = Set(nights.flatMap { $0.photos.map(\.fileName) })
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            where !named.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    // MARK: Edits held for a conflict

    /// The account's nights whose edit waits for the person to choose, oldest first.
    public func heldEdits(for ownerId: String) -> [OutboxNight] {
        nights(for: ownerId).filter(\.isHeldForConflict)
    }

    /// Log out and account switch: held edits are dropped. A record with nothing else to send goes.
    public func removeHeldEdits(ownerId: String) {
        for night in heldEdits(for: ownerId) {
            let after = update(night.id, ownerId: ownerId) { $0.dropEdit() }
            if after?.isDone == true { remove(night.id, ownerId: ownerId) }
        }
    }

    // MARK: Rankings not on the server yet

    /// Keeps the account's rankings, over any kept before. False if they couldn't be written.
    @discardableResult
    public func saveRanks(_ ranks: UnsentRanks) -> Bool {
        guard let folder = accountFolder(ranks.ownerId), let url = ranksURL(ranks.ownerId) else { return false }
        return lock.withLock { () -> Bool in
            do {
                try makeFolder(folder)
                try JSONEncoder().encode(ranks).write(to: url, options: Self.writeOptions)
                return true
            } catch {
                onError?(error, "NightOutbox.saveRanks")
                return false
            }
        }
    }

    /// The account's rankings still to send, or nil. One that can't be read now stays where it is.
    public func ranks(for ownerId: String) -> UnsentRanks? {
        guard let url = ranksURL(ownerId) else { return nil }
        return lock.withLock { () -> UnsentRanks? in
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            do {
                let ranks = try JSONDecoder().decode(UnsentRanks.self, from: readData(url))
                return ranks.ownerId.caseInsensitiveCompare(ownerId) == .orderedSame ? ranks : nil
            } catch {
                onError?(error, "NightOutbox.ranks")
                return nil
            }
        }
    }

    /// The account's rankings reached the server.
    public func removeRanks(ownerId: String) {
        guard let url = ranksURL(ownerId) else { return }
        lock.withLock { _ = try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Disk (call with the lock held)

    static var writeOptions: Data.WritingOptions {
        #if os(iOS) || os(watchOS) || os(tvOS)
        // Readable after the first unlock, so a retry in the background still works.
        return [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        return [.atomic]
        #endif
    }

    private func makeFolder(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS) || os(tvOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                               ofItemAtPath: folder.path)
        #endif
    }

    /// The account's nights on disk: empty if it has no file, nil if the file is there but
    /// couldn't be read now (iOS file protection while the phone is locked, a brief disk error).
    /// Nil means "unknown", never "none": nothing may be written over that file.
    private func readLocked(_ ownerId: String) -> [OutboxNight]? {
        guard let url = fileURL(ownerId) else { return [] }
        let data: Data
        do {
            data = try readData(url)
        } catch {
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            onError?(error, "NightOutbox.read")
            return nil
        }
        do {
            let body = try Self.decode(data)
            let owner = ownerId.lowercased()
            return body.nights.filter { $0.ownerId.lowercased() == owner }
        } catch {
            // Never written over: set aside under another name for a later app (or a person) to
            // read. If it can't be moved, it is still there, so it counts as unreadable.
            onError?(error, "NightOutbox.read")
            return setAside(url) ? [] : nil
        }
    }

    /// `readLocked` with the account's waiting changes applied and written out first. Nil while
    /// the file can't be read.
    private func loadLocked(_ ownerId: String) -> [OutboxNight]? {
        let key = Self.safeName(ownerId)
        guard var nights = readLocked(ownerId) else { return nil }
        let waiting = pending[key] ?? []
        guard !waiting.isEmpty else { return nights }
        for change in waiting { change(&nights) }
        if writeLocked(nights, ownerId: ownerId) { pending[key] = nil }
        return nights
    }

    /// Reads the account's nights, applies `change`, and writes them. If the file is there but
    /// can't be read, or the write fails, nothing is written over it: the change waits in
    /// `pending`, behind any already there, for the next call that can read the file. True only
    /// if it is on disk now.
    private func changeLocked(_ ownerId: String, _ change: @escaping (inout [OutboxNight]) -> Void) -> Bool {
        let key = Self.safeName(ownerId)
        guard !key.isEmpty else { return false }
        let waiting = (pending[key] ?? []) + [change]
        guard var nights = readLocked(ownerId) else {
            pending[key] = waiting
            return false
        }
        for c in waiting { c(&nights) }
        guard writeLocked(nights, ownerId: ownerId) else {
            pending[key] = waiting
            return false
        }
        pending[key] = nil
        return true
    }

    private func writeLocked(_ nights: [OutboxNight], ownerId: String) -> Bool {
        guard let folder = accountFolder(ownerId), let url = fileURL(ownerId) else { return false }
        do {
            try makeFolder(folder)
            let sorted = nights.enumerated().sorted { a, b in
                a.element.createdAt != b.element.createdAt ? a.element.createdAt < b.element.createdAt : a.offset < b.offset
            }.map(\.element)
            let body = FileBody(schemaVersion: Self.schemaVersion, ownerId: ownerId, nights: sorted)
            try JSONEncoder().encode(body).write(to: url, options: Self.writeOptions)
            return true
        } catch {
            onError?(error, "NightOutbox.write")
            return false
        }
    }

    private static let setAsidePrefix = "outbox.unreadable-"

    private func hasFileSetAside(_ ownerId: String) -> Bool {
        guard let folder = accountFolder(ownerId) else { return false }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasPrefix(Self.setAsidePrefix) }
    }

    /// False if the file couldn't be moved (it is still where it was).
    private func setAside(_ url: URL) -> Bool {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingLastPathComponent().appendingPathComponent("\(Self.setAsidePrefix)\(stamp).json")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return true
        } catch {
            onError?(error, "NightOutbox.setAside")
            return !FileManager.default.fileExists(atPath: url.path)
        }
    }

    // MARK: Schema

    public enum SchemaError: Error, Equatable {
        /// Written by a newer app. Set aside, not read.
        case newer(Int)
        /// No version, or not JSON.
        case unreadable
    }

    /// Decodes a file of any schema this app knows, migrating older ones to the current one.
    static func decode(_ data: Data) throws -> FileBody {
        guard let header = try? JSONDecoder().decode(Header.self, from: data),
              let version = header.schemaVersion else { throw SchemaError.unreadable }
        if version > schemaVersion { throw SchemaError.newer(version) }
        return try migrate(data, from: version)
    }

    /// Where a new schema plugs in: decode the old shape and convert it, one version at a time.
    /// Version 1 is the first, so today this only decodes it.
    static func migrate(_ data: Data, from version: Int) throws -> FileBody {
        switch version {
        case 1:
            return try JSONDecoder().decode(FileBody.self, from: data)
        default:
            throw SchemaError.unreadable
        }
    }
}
