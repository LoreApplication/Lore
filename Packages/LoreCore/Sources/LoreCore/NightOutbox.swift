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
//   set aside under another name, never written over.
// - Each account reads only its own folder, and each record names its account, so a night is
//   never sent with another account's session. Log out keeps the folder (the night goes when that
//   account signs in again); delete account removes it.
// - Sending is the app's job (`AppModel`): oldest night first, one at a time. A failed send waits
//   `OutboxRetryPolicy`'s backoff (exponential, with jitter). After `maxAttempts` failures in a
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
    /// Failed `OutboxRetryPolicy.maxAttempts` times in a row, or never ranked (a held night from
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
        return fresh
    }

    /// Puts the night back into `d`: the night, its stops, and both in their rankings near the
    /// places they had (`bucketedInsertIndex`). Changes nothing already there.
    public func insert(into d: inout AppDatabase) {
        guard d.evenings[id] == nil else { return }
        var ev = evening
        ev.stopIds = stops.map(\.id)
        d.evenings[id] = ev
        for v in stops {
            d.items[v.id] = v
            guard let b = v.bucket else { continue }
            var ids = d.catRanks[v.category] ?? []
            if !ids.contains(v.id) {
                let at = bucketedInsertIndex(preferred: stopRanks[v.id] ?? ids.count, bucket: b,
                                             in: ids.map { d.items[$0]?.bucket })
                ids.insert(v.id, at: at)
            }
            d.catRanks[v.category] = ids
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

    /// Adds tags not here yet (same person and stop).
    public mutating func addTags(_ more: [OutboxTag]) {
        for t in more where !tags.contains(t) { tags.append(t) }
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

    /// A send failed: counts it, keeps the reason and sets the next wait. Once the policy's cap is
    /// reached the night becomes a draft and isn't sent again until a tap. `random` is in 0..<1.
    public mutating func recordFailure(_ reason: String, at now: Date, policy: OutboxRetryPolicy = .standard,
                                       random: Double) {
        attempts += 1
        lastError = reason
        if policy.isExhausted(attempts: attempts) {
            state = .draft
            nextAttemptAt = nil
        } else {
            nextAttemptAt = now.addingTimeInterval(policy.delay(afterFailures: attempts, random: random))
        }
    }

    /// Try again: sent now, and the count starts over.
    public mutating func resetForRetry() {
        attempts = 0
        nextAttemptAt = nil
        state = .waiting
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
    /// Failures in a row after which the night is kept as a draft and only sent on a tap.
    public var maxAttempts: Int

    public static let standard = OutboxRetryPolicy(base: 5, cap: 15 * 60, maxAttempts: 8)
    /// The history load (#171): 2 s doubling to 5 minutes, and never given up on (nothing is
    /// ranked until it is in).
    public static let historyLoad = OutboxRetryPolicy(base: 2, cap: 5 * 60, maxAttempts: Int.max)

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

    func photoFolder(_ ownerId: String) -> URL? { accountFolder(ownerId)?.appendingPathComponent("photos", isDirectory: true) }

    // MARK: Reading

    /// The account's waiting nights, oldest first. A record naming another account is skipped.
    public func nights(for ownerId: String) -> [OutboxNight] {
        lock.withLock { readLocked(ownerId) }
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

    /// Adds the night, or replaces the one with the same id (keeping its place in line). False if
    /// it couldn't be written.
    @discardableResult
    public func save(_ night: OutboxNight) -> Bool {
        lock.withLock { () -> Bool in
            var nights = readLocked(night.ownerId)
            if let i = nights.firstIndex(where: { $0.id.lowercased() == night.id.lowercased() }) {
                nights[i] = night
            } else {
                nights.append(night)
            }
            return writeLocked(nights, ownerId: night.ownerId)
        }
    }

    /// Changes one waiting night in place. Returns it as saved, or nil if it isn't here.
    @discardableResult
    public func update(_ id: String, ownerId: String, _ change: (inout OutboxNight) -> Void) -> OutboxNight? {
        lock.withLock { () -> OutboxNight? in
            var nights = readLocked(ownerId)
            guard let i = nights.firstIndex(where: { $0.id.lowercased() == id.lowercased() }) else { return nil }
            change(&nights[i])
            return writeLocked(nights, ownerId: ownerId) ? nights[i] : nil
        }
    }

    /// Changes every waiting night of the account in one write.
    public func updateAll(ownerId: String, _ change: (inout OutboxNight) -> Void) {
        lock.withLock {
            var nights = readLocked(ownerId)
            guard !nights.isEmpty else { return }
            for i in nights.indices { change(&nights[i]) }
            _ = writeLocked(nights, ownerId: ownerId)
        }
    }

    /// One of the night's photos has reached the server (bytes and row): it leaves the record,
    /// then its file goes. Only that account's files are touched.
    public func dropPhoto(_ photoId: String, nightId: String, ownerId: String) {
        lock.withLock {
            var nights = readLocked(ownerId)
            guard let i = nights.firstIndex(where: { $0.id.lowercased() == nightId.lowercased() }),
                  let photo = nights[i].photos.first(where: { $0.id == photoId }) else { return }
            nights[i].photos.removeAll { $0.id == photoId }
            guard writeLocked(nights, ownerId: ownerId), let folder = photoFolder(ownerId) else { return }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(photo.fileName))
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
        lock.withLock {
            var nights = readLocked(ownerId)
            guard let i = nights.firstIndex(where: { $0.id.lowercased() == nightId.lowercased() }) else { return }
            let gone = nights.remove(at: i)
            guard writeLocked(nights, ownerId: ownerId), let folder = photoFolder(ownerId) else { return }
            for p in gone.photos { try? FileManager.default.removeItem(at: folder.appendingPathComponent(p.fileName)) }
        }
    }

    /// Delete account: everything kept for it.
    public func removeAll(ownerId: String) {
        guard let folder = accountFolder(ownerId) else { return }
        lock.withLock { _ = try? FileManager.default.removeItem(at: folder) }
    }

    /// Photo files no record names (a crash between writing a photo and its record), deleted.
    /// Only in this account's folder, and only when its file could be read.
    public func removeOrphanPhotos(ownerId: String) {
        guard let folder = photoFolder(ownerId) else { return }
        lock.withLock {
            guard let url = fileURL(ownerId), readable(url) else { return }
            let named = Set(readLocked(ownerId).flatMap { $0.photos.map(\.fileName) })
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            where !named.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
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

    /// No file, or a file of a schema this app reads.
    private func readable(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return !FileManager.default.fileExists(atPath: url.path) }
        return (try? Self.decode(data)) != nil
    }

    private func readLocked(_ ownerId: String) -> [OutboxNight] {
        guard let url = fileURL(ownerId), let data = try? Data(contentsOf: url) else { return [] }
        do {
            let body = try Self.decode(data)
            let owner = ownerId.lowercased()
            return body.nights.filter { $0.ownerId.lowercased() == owner }
        } catch {
            // Never written over: set aside under another name for a later app (or a person) to read.
            onError?(error, "NightOutbox.read")
            setAside(url)
            return []
        }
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

    private func setAside(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingLastPathComponent().appendingPathComponent("outbox.unreadable-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: aside)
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
