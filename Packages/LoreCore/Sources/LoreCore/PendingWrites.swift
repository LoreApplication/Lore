import Foundation

// Nights kept on the phone until the server has them.
//
// - `PendingNight`: a ranked night whose save hasn't been confirmed. It holds everything needed
//   to send the save again (night, stops, ranks, friend tags, the "Rank it too" link), and its id
//   is the night's own id, made on the phone, so sending it twice can't make a second night.
// - `HeldNight`: a night logged before the user's history loaded. It isn't ranked yet; it opens
//   as the one-screen log's draft once the history is in, and only once it is ranked does it
//   become a `PendingNight`.
//
// `PendingWriteStore` keeps both in one small JSON file per account in Application Support,
// written atomically, so they survive the app closing. Something is removed only after the
// server confirms it (or, for a held night, once it is ranked).

/// One stop of a pending night, with its rank. The fields match what `add_stop_with_rank`
/// (PR #112) takes, so each stop is sent through that call with its rank.
public struct PendingStop: Codable, Equatable {
    /// `stops.id`, made on the phone.
    public var id: String
    public var name: String
    public var category: Category
    public var subtype: String?
    public var area: String?
    /// Kept for the phone's own copy; the server doesn't store it.
    public var price: Int?
    public var highlight: Bool
    public var timeMinutes: Int?
    public var latitude: Double?
    public var longitude: Double?
    public var bucket: Bucket?
    /// 0-based place among the user's stops in `category`, best first. Nil without a bucket.
    public var categoryRank: Int?

    public init(id: String, name: String, category: Category, subtype: String? = nil,
                area: String? = nil, price: Int? = nil, highlight: Bool = false,
                timeMinutes: Int? = nil, latitude: Double? = nil, longitude: Double? = nil,
                bucket: Bucket? = nil, categoryRank: Int? = nil) {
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
        self.bucket = bucket
        self.categoryRank = categoryRank
    }
}

/// A Lore account tagged on a pending night. `stopId` is the stop's id (`PendingStop.id`), nil
/// for the whole night. Kept by id, not by position, so a tag stays on its stop when an edit
/// reorders the night before it is sent.
public struct PendingTag: Codable, Equatable, Hashable {
    public var taggedUserId: String
    public var stopId: String?

    public init(taggedUserId: String, stopId: String?) {
        self.taggedUserId = taggedUserId
        self.stopId = stopId
    }
}

/// A ranked night that hasn't been confirmed saved on the server.
public struct PendingNight: Codable, Equatable, Identifiable {
    /// `nights.id`, made on the phone. Also the key that stops a repeat from adding a second night.
    public let id: String
    /// The account that logged it. Only that account's sessions send it.
    public let ownerId: String
    public var title: String
    public var person: String
    public var date: String
    public var score: Double?
    public var bucket: Bucket?
    /// Place in the user's night list (0 = best).
    public var rankIndex: Int?
    /// Timeline order; the index is each stop's `sort_order`.
    public var stops: [PendingStop]
    /// Friend tags, including the ones picked on "Who was there?" after the reveal.
    public var tags: [PendingTag]
    /// The friend's night this one was ranked from ("Rank it too", PR #109), sent as
    /// `nights.tagged_from_night_id`. Nil for a night the user logged themselves.
    public var taggedFromNightId: String?
    /// When it was logged.
    public let createdAt: Date
    /// Sends that failed so far.
    public var attempts: Int
    public var lastError: String?
    /// Set on disk just before the first send. Once true, the night may be partly or wholly on
    /// the server even with no failure recorded (the app was closed mid-send), so the next send
    /// is treated as a repeat.
    public var sendStarted: Bool

    public init(id: String, ownerId: String, title: String, person: String, date: String,
                score: Double? = nil, bucket: Bucket? = nil, rankIndex: Int? = nil,
                stops: [PendingStop] = [], tags: [PendingTag] = [], taggedFromNightId: String? = nil,
                createdAt: Date, attempts: Int = 0, lastError: String? = nil, sendStarted: Bool = false) {
        self.id = id
        self.ownerId = ownerId
        self.title = title
        self.person = person
        self.date = date
        self.score = score.flatMap { $0.isFinite ? $0 : nil }
        self.bucket = bucket
        self.rankIndex = rankIndex
        self.stops = stops
        self.tags = tags
        self.taggedFromNightId = taggedFromNightId
        self.createdAt = createdAt
        self.attempts = attempts
        self.lastError = lastError
        self.sendStarted = sendStarted
    }

    /// The night `nightId` as it stands in `db`: details, stops in timeline order, and every
    /// rank (night and stops) read from the lists. Nil if the night isn't in `db`.
    public init?(nightId: String, in db: AppDatabase, ownerId: String, tags: [PendingTag],
                 taggedFromNightId: String? = nil, createdAt: Date, config: RankingConfig = .standard) {
        guard let ev = db.evenings[nightId] else { return nil }
        let bucket = db.eveningBucket[nightId]
        let stops: [PendingStop] = ev.stopIds.compactMap { sid in
            guard let v = db.items[sid] else { return nil }
            return PendingStop(id: sid, name: v.name, category: v.category, subtype: v.subtype,
                               area: v.area, price: v.price, highlight: db.highlights.contains(sid),
                               timeMinutes: v.timeMinutes, latitude: v.latitude, longitude: v.longitude,
                               bucket: v.bucket,
                               categoryRank: v.bucket == nil ? nil : db.catRanks[v.category]?.firstIndex(of: sid))
        }
        self.init(id: nightId, ownerId: ownerId, title: ev.title, person: ev.person, date: ev.date,
                  score: eveningScoresFor(db, config: config)[nightId], bucket: bucket,
                  rankIndex: bucket == nil ? nil : db.eveningRank.firstIndex(of: nightId),
                  stops: stops, tags: tags, taggedFromNightId: taggedFromNightId, createdAt: createdAt)
    }

    /// This night re-read from `db`, so an edit or re-rank made before it reached the server is
    /// what gets sent. Keeps the id, owner, tags, "Rank it too" link, time logged and send state.
    /// Unchanged if the night isn't in `db`.
    public func refreshed(from db: AppDatabase, config: RankingConfig = .standard) -> PendingNight {
        guard var fresh = PendingNight(nightId: id, in: db, ownerId: ownerId, tags: tags,
                                       taggedFromNightId: taggedFromNightId,
                                       createdAt: createdAt, config: config) else { return self }
        fresh.attempts = attempts
        fresh.lastError = lastError
        fresh.sendStarted = sendStarted
        return fresh
    }

    /// The tags with each stop tag's place in the night now (its `sort_order`). A tag whose
    /// stop was removed is left out.
    public var tagsBySortOrder: [(taggedUserId: String, stopIndex: Int?)] {
        tags.compactMap { tag in
            guard let sid = tag.stopId else { return (tag.taggedUserId, nil) }
            guard let i = stops.firstIndex(where: { $0.id == sid }) else { return nil }
            return (tag.taggedUserId, i)
        }
    }

    /// Tags here that `sent` didn't have: picked (on "Who was there?") while a send was out.
    public func tagsNotIn(_ sent: PendingNight) -> [PendingTag] {
        let already = Set(sent.tags)
        return tags.filter { !already.contains($0) }
    }

    /// Same title, person, date and stops (names, places, times, highlights, order) as `other`.
    /// Ranks and send state are not compared; rank positions are sent separately.
    public func sameDetails(as other: PendingNight) -> Bool {
        func unranked(_ stops: [PendingStop]) -> [PendingStop] {
            stops.map { s in
                var copy = s
                copy.bucket = nil
                copy.categoryRank = nil
                return copy
            }
        }
        return title == other.title && person == other.person && date == other.date
            && unranked(stops) == unranked(other.stops)
    }
}

/// One stop of a held (not yet ranked) night. Same fields as a stop on the one-screen log's
/// draft (`LogDraftStop`), so a held night is that draft plus its photos.
public struct HeldStop: Codable, Equatable {
    /// The draft's id (`StopDraft.tmpId`). Names its photos on disk.
    public var tmpId: String
    public var name: String
    public var category: Category
    public var highlight: Bool
    public var subtype: String?
    public var area: String?
    public var price: Int?
    public var timeMinutes: Int
    public var latitude: Double?
    public var longitude: Double?
    /// How many photos are kept for it.
    public var photoCount: Int

    public init(tmpId: String, name: String, category: Category, highlight: Bool = false,
                subtype: String? = nil, area: String? = nil, price: Int? = nil,
                timeMinutes: Int, latitude: Double? = nil, longitude: Double? = nil,
                photoCount: Int = 0) {
        self.tmpId = tmpId
        self.name = name
        self.category = category
        self.highlight = highlight
        self.subtype = subtype
        self.area = area
        self.price = price
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.photoCount = photoCount
    }
}

/// A night logged before the user's history loaded, waiting to be ranked. Friend tags aren't
/// kept here: "Who was there?" comes after the reveal (PR #107), so they are picked once the
/// night is ranked, and go on its `PendingNight`.
public struct HeldNight: Codable, Equatable, Identifiable {
    /// The id the night gets once ranked (`nights.id`).
    public let id: String
    public let ownerId: String
    public var title: String
    public var person: String
    public var date: String
    public var stops: [HeldStop]
    /// "Rank it too" (PR #109): the friend's night it is a copy of. Nil for the user's own night.
    public var taggedFromNightId: String?
    public let createdAt: Date

    public init(id: String, ownerId: String, title: String, person: String, date: String,
                stops: [HeldStop], taggedFromNightId: String? = nil, createdAt: Date) {
        self.id = id
        self.ownerId = ownerId
        self.title = title
        self.person = person
        self.date = date
        self.stops = stops
        self.taggedFromNightId = taggedFromNightId
        self.createdAt = createdAt
    }
}

/// Pending and held nights for one account, on disk.
///
/// The file is `pending-<ownerId>.json` in `directory`; a held night's photos sit in
/// `held-photos/<night id>/`. Each change rewrites the file atomically, so a crash mid-write
/// leaves the previous version, never half a file. With no directory (tests, or no account)
/// everything stays in memory. Use it from one thread (the app uses the main thread).
public final class PendingWriteStore {
    private struct FileBody: Codable {
        var version: Int = 1
        var nights: [PendingNight]
        var held: [HeldNight]
    }

    public let ownerId: String
    public let fileURL: URL?
    private let photoFolder: URL?
    private var memoryPhotos: [String: [Data]] = [:]

    /// Ready to send, oldest first.
    public private(set) var nights: [PendingNight] = []
    /// Waiting to be ranked, oldest first.
    public private(set) var held: [HeldNight] = []
    /// Called when the file couldn't be written. What's in memory is still kept for this run.
    public var onWriteError: ((Error) -> Void)? = nil

    /// Application Support/PendingWrites.
    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PendingWrites", isDirectory: true)
    }

    public static func fileURL(directory: URL, ownerId: String) -> URL {
        directory.appendingPathComponent("pending-\(safeName(ownerId)).json")
    }

    /// Reads what an earlier run left for `ownerId`. A file that can't be read is set aside
    /// (renamed `.unreadable`) rather than written over, and the store starts empty.
    public init(directory: URL?, ownerId: String) {
        self.ownerId = ownerId
        guard let directory = directory else {
            fileURL = nil
            photoFolder = nil
            removalsAtOpen = 0
            return
        }
        let url = Self.fileURL(directory: directory, ownerId: ownerId)
        fileURL = url
        removalsAtOpen = Self.removalCount(url)
        photoFolder = directory.appendingPathComponent("held-photos", isDirectory: true)
        guard let data = try? Data(contentsOf: url) else { return }
        if let body = try? JSONDecoder().decode(FileBody.self, from: data) {
            nights = body.nights.filter { $0.ownerId == ownerId }
            held = body.held.filter { $0.ownerId == ownerId }
        } else {
            let aside = url.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    // MARK: Pending nights

    /// Nil once the account's file was cleared (`removeAll`), so a send in flight stops there.
    public func pendingNight(id: String) -> PendingNight? {
        closedForGood()
        return nights.first { $0.id == id }
    }

    /// Adds the night, or replaces the one with the same id (keeping its place in line).
    public func save(_ night: PendingNight) {
        guard !closedForGood() else { return }
        if let i = nights.firstIndex(where: { $0.id == night.id }) {
            nights[i] = night
        } else {
            nights.append(night)
        }
        persist()
    }

    /// Replaces several at once, with one write. Ids not already here are ignored.
    public func update(_ changed: [PendingNight]) {
        var dirty = false
        for night in changed {
            guard let i = nights.firstIndex(where: { $0.id == night.id }), nights[i] != night else { continue }
            nights[i] = night
            dirty = true
        }
        if dirty { persist() }
    }

    /// Notes, on disk, that a send is about to start, before any request goes out.
    public func markSendStarted(id: String) {
        guard let i = nights.firstIndex(where: { $0.id == id }), !nights[i].sendStarted else { return }
        nights[i].sendStarted = true
        persist()
    }

    /// Counts a failed send and keeps the reason.
    public func recordFailure(id: String, reason: String) {
        guard let i = nights.firstIndex(where: { $0.id == id }) else { return }
        nights[i].attempts += 1
        nights[i].lastError = reason
        persist()
    }

    /// The server confirmed it: forget it.
    public func removeNight(id: String) {
        guard nights.contains(where: { $0.id == id }) else { return }
        nights.removeAll { $0.id == id }
        persist()
    }

    // MARK: Held nights

    public func heldNight(id: String) -> HeldNight? { held.first { $0.id == id } }

    /// Keeps a night that can't be ranked yet, with its photos (JPEG bytes by `HeldStop.tmpId`).
    /// Holding the same id again replaces it and its photos.
    public func hold(_ night: HeldNight, photos: [String: [Data]] = [:]) {
        guard !closedForGood() else { return }
        var night = night
        removeHeldPhotos(nightId: night.id)
        for i in night.stops.indices {
            let jpegs = photos[night.stops[i].tmpId] ?? []
            night.stops[i].photoCount = writePhotos(jpegs, nightId: night.id, tmpId: night.stops[i].tmpId)
        }
        if let i = held.firstIndex(where: { $0.id == night.id }) {
            held[i] = night
        } else {
            held.append(night)
        }
        persist()
    }

    /// Replaces a held night's details and stops and keeps the photos it already has, so typing on
    /// the log screen doesn't write every photo again. A new stop starts with none: call `hold` when
    /// photos change. Ignored if the night isn't held.
    public func updateHeld(_ night: HeldNight) {
        guard !closedForGood(), let i = held.firstIndex(where: { $0.id == night.id }) else { return }
        var night = night
        for s in night.stops.indices {
            night.stops[s].photoCount = held[i].stops.first { $0.tmpId == night.stops[s].tmpId }?.photoCount ?? 0
        }
        guard night != held[i] else { return }
        held[i] = night
        persist()
    }

    /// The photos kept for one stop of a held night, in order.
    public func heldPhotos(nightId: String, tmpId: String) -> [Data] {
        guard let stop = heldNight(id: nightId)?.stops.first(where: { $0.tmpId == tmpId }) else { return [] }
        guard let folder = photoFolder else { return memoryPhotos[photoKey(nightId, tmpId)] ?? [] }
        return (0..<stop.photoCount).compactMap { i in
            try? Data(contentsOf: photoURL(folder, nightId: nightId, tmpId: tmpId, index: i))
        }
    }

    /// The night was ranked (or thrown away): forget it and its photos.
    public func removeHeld(id: String) {
        removeHeldPhotos(nightId: id)
        guard held.contains(where: { $0.id == id }) else { return }
        held.removeAll { $0.id == id }
        persist()
    }

    // MARK: Account

    /// How many times each file was cleared in this run (logged out, or the account was deleted).
    /// A store opened before the last clear (a send was in flight) empties itself and never writes
    /// the file back; one opened after it, by logging back in, works as usual.
    private static let removalsLock = NSLock()
    private static var removals: [String: Int] = [:]
    private static func removalCount(_ url: URL) -> Int {
        removalsLock.withLock { removals[url.standardizedFileURL.path] ?? 0 }
    }
    /// `removalCount` of this store's file when it was opened.
    private let removalsAtOpen: Int

    /// True once `removeAll` ran for this store's file. Empties what's in memory too.
    @discardableResult
    private func closedForGood() -> Bool {
        guard let url = fileURL else { return false }
        let closed = Self.removalCount(url) != removalsAtOpen
        if closed {
            nights = []
            held = []
            memoryPhotos = [:]
        }
        return closed
    }

    /// Deletes everything kept for `ownerId` in `directory` (logged out, or the account was
    /// deleted). Stores still open on that file stop writing it.
    public static func removeAll(directory: URL, ownerId: String) {
        let url = fileURL(directory: directory, ownerId: ownerId)
        removalsLock.withLock { removals[url.standardizedFileURL.path, default: 0] += 1 }
        let held = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode(FileBody.self, from: $0) }?.held ?? []
        let photos = directory.appendingPathComponent("held-photos", isDirectory: true)
        for night in held {
            try? FileManager.default.removeItem(at: photos.appendingPathComponent(safeName(night.id), isDirectory: true))
        }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.appendingPathExtension("unreadable"))
    }

    // MARK: Disk

    private func persist() {
        guard let url = fileURL, !closedForGood() else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(FileBody(nights: nights, held: held))
            try data.write(to: url, options: .atomic)
        } catch {
            onWriteError?(error)
        }
    }

    private func photoKey(_ nightId: String, _ tmpId: String) -> String { "\(nightId)/\(tmpId)" }

    private func photoURL(_ folder: URL, nightId: String, tmpId: String, index: Int) -> URL {
        folder.appendingPathComponent(Self.safeName(nightId), isDirectory: true)
            .appendingPathComponent("\(Self.safeName(tmpId))-\(index).jpg")
    }

    /// Writes one stop's photos and returns how many were kept.
    private func writePhotos(_ jpegs: [Data], nightId: String, tmpId: String) -> Int {
        guard !jpegs.isEmpty else { return 0 }
        guard let folder = photoFolder else {
            memoryPhotos[photoKey(nightId, tmpId)] = jpegs
            return jpegs.count
        }
        let dir = folder.appendingPathComponent(Self.safeName(nightId), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, jpeg) in jpegs.enumerated() {
                try jpeg.write(to: photoURL(folder, nightId: nightId, tmpId: tmpId, index: i), options: .atomic)
            }
            return jpegs.count
        } catch {
            onWriteError?(error)
            return 0
        }
    }

    private func removeHeldPhotos(nightId: String) {
        memoryPhotos = memoryPhotos.filter { !$0.key.hasPrefix("\(nightId)/") }
        guard let folder = photoFolder else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.safeName(nightId), isDirectory: true))
    }

    /// Ids here are uuids; anything else is reduced to letters, digits and dashes so it can't
    /// leave the folder.
    private static func safeName(_ s: String) -> String {
        String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" })
    }
}

/// The line under "Log out of Lore?" when some nights are only on this phone (waiting for the
/// server, or held to be ranked): log out deletes them. Nil when there are none.
public func logOutNightsWarning(count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1
        ? "1 night is saved only on this phone. Logging out deletes it."
        : "\(count) nights are saved only on this phone. Logging out deletes them."
}

/// The user's history from the server, with the nights this phone still has to send put back in.
///
/// Starts from `server` (the server is right about everything it has) and adds each pending night
/// it doesn't have, at the place the user ranked it: the night at its `rankIndex` in the night
/// list, each ranked stop at its `categoryRank` in its category. A pending night the server
/// already has (the save landed but the reply was lost, or only the night row landed) is not
/// added again; only stops the server is missing are filled in. Nothing ends up in a list twice.
/// For such a night the phone's details win (title, person, date, its stops and their order):
/// an edit to a pending night is only ever sent with the night itself, so the server's copy can
/// be older, and the send that follows brings the server up to the phone's copy. Ranks stay the
/// server's. Friend tags the phone has for a pending night (in `local`) are kept.
public func mergeLibrary(server: AppDatabase, local: AppDatabase, pending: [PendingNight]) -> AppDatabase {
    var out = server
    for c in Category.allCases where out.catRanks[c] == nil { out.catRanks[c] = [] }

    var newNights: [PendingNight] = []
    var newStops: [PendingStop] = []
    for night in pending {
        if let have = out.evenings[night.id] {
            // Edited on the phone after an earlier send landed. Keeping the server's copy here
            // would lose the edit for good: the send re-reads the night from this database.
            out.evenings[night.id]?.title = night.title
            out.evenings[night.id]?.person = night.person
            out.evenings[night.id]?.date = night.date
            let phoneOrder = night.stops.map { $0.id }
            let onPhone = Set(phoneOrder)
            // Stops removed on the phone since; the send deletes them on the server too.
            for sid in have.stopIds where !onPhone.contains(sid) {
                if let v = out.items[sid] { out.catRanks[v.category]?.removeAll { $0 == sid } }
                out.items[sid] = nil
                out.highlights.remove(sid)
            }
            for s in night.stops where out.items[s.id] != nil {
                // The fields Edit night changes; the server's rank is kept.
                out.items[s.id]?.name = s.name
                out.items[s.id]?.category = s.category
                out.items[s.id]?.subtype = s.subtype
                out.items[s.id]?.area = s.area
                out.items[s.id]?.price = s.price
                out.items[s.id]?.timeMinutes = s.timeMinutes
                if !s.highlight { out.highlights.remove(s.id) }
            }
            let missing = night.stops.filter { out.items[$0.id] == nil }
            for s in missing { out.items[s.id] = venue(s, nightId: night.id) }
            newStops += missing
            // The phone's order is the timeline.
            out.evenings[night.id]?.stopIds = phoneOrder
            if out.eveningBucket[night.id] == nil, let b = night.bucket {
                // Saved without its rank (rank columns missing at the time): use the phone's.
                out.eveningBucket[night.id] = b
                out.eveningRank.removeAll { $0 == night.id }
                let at = min(night.rankIndex ?? out.eveningRank.count, out.eveningRank.count)
                out.eveningRank.insert(night.id, at: at)
            }
        } else {
            newNights.append(night)
            for s in night.stops where out.items[s.id] == nil {
                out.items[s.id] = venue(s, nightId: night.id)
                newStops.append(s)
            }
        }
        for s in night.stops where s.highlight { out.highlights.insert(s.id) }
        if out.nightTags[night.id] == nil, let tags = local.nightTags[night.id] {
            out.nightTags[night.id] = tags
        }
    }

    // Inserting in rank order rebuilds the phone's list exactly when the server holds the rest.
    let byRank = newNights.sorted { ($0.rankIndex ?? Int.max, $0.createdAt) < ($1.rankIndex ?? Int.max, $1.createdAt) }
    for night in byRank {
        out.evenings[night.id] = Evening(id: night.id, title: night.title, person: night.person,
                                         date: night.date, stopIds: night.stops.map { $0.id },
                                         loggedAt: night.createdAt)
        if let b = night.bucket { out.eveningBucket[night.id] = b }
        out.eveningRank.removeAll { $0 == night.id }
        let at = min(night.rankIndex ?? out.eveningRank.count, out.eveningRank.count)
        out.eveningRank.insert(night.id, at: at)
    }

    let stopsByRank = newStops.sorted { ($0.categoryRank ?? Int.max) < ($1.categoryRank ?? Int.max) }
    for s in stopsByRank {
        var list = (out.catRanks[s.category] ?? []).filter { $0 != s.id }
        let at = min(s.bucket == nil ? list.count : (s.categoryRank ?? list.count), list.count)
        list.insert(s.id, at: at)
        out.catRanks[s.category] = list
    }
    return out
}

private func venue(_ s: PendingStop, nightId: String) -> Venue {
    Venue(id: s.id, name: s.name, category: s.category, eveningId: nightId, bucket: s.bucket,
          subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
          latitude: s.latitude, longitude: s.longitude)
}
