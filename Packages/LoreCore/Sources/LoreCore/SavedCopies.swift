import Foundation

// What Lore keeps on the phone so it opens with something on screen, online or not: the last
// library, feed and friends' nights the server sent. A copy is only ever shown. Nothing here is
// sent to the server; what still has to be sent is in `NightOutbox`.

/// Copies on disk, one folder per account. Thread-safe; writes happen off the caller's thread.
///
/// Every file names its account and is only read back for it. `clear` takes every account's copies,
/// and a write that was on its way when it ran never lands.
public final class SavedCopies: @unchecked Sendable {
    /// Bump when a copy can't be decoded into the current types: older files then read as none.
    public static let version = 1

    private struct Envelope<Body: Codable>: Codable {
        let version: Int
        let ownerId: String
        let savedAt: Date
        var body: Body
    }

    public let root: URL
    private let lock = NSLock()
    /// Every read, change and write of a file, one at a time.
    private let queue = DispatchQueue(label: "lore.saved-copies", qos: .utility)
    private var generation = 0
    /// The newest unwritten copy of each file: several changes in a row make one write.
    private var waiting: [URL: () -> Data?] = [:]

    /// Application Support/SavedCopies.
    public static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("SavedCopies", isDirectory: true)
    }

    public init(root: URL) { self.root = root }

    private func file(_ name: String, _ ownerId: String) -> URL? {
        let owner = NightOutbox.safeName(ownerId)
        guard !owner.isEmpty else { return nil }
        return root.appendingPathComponent(owner, isDirectory: true).appendingPathComponent("\(name).json")
    }

    // MARK: Reading

    /// The account's copy, or nil: none, another account's, unreadable, or older than `maxAge` (then it goes).
    public func load<Body: Codable>(_ type: Body.Type, _ name: String, for ownerId: String,
                                    maxAge: TimeInterval? = nil, now: Date = Date()) -> Body? {
        guard let url = file(name, ownerId) else { return nil }
        flush()
        guard let found: Envelope<Body> = queue.sync(execute: { read(url, ownerId) }) else { return nil }
        if let maxAge, now.timeIntervalSince(found.savedAt) > maxAge {
            // Too old to show is too old to keep.
            queue.sync { _ = try? FileManager.default.removeItem(at: url) }
            return nil
        }
        return found.body
    }

    private func read<Body: Codable>(_ url: URL, _ ownerId: String) -> Envelope<Body>? {
        guard let data = try? Data(contentsOf: url),
              let found = try? JSONDecoder().decode(Envelope<Body>.self, from: data),
              found.version == Self.version,
              found.ownerId.caseInsensitiveCompare(ownerId) == .orderedSame else { return nil }
        return found
    }

    // MARK: Writing

    /// Keeps `body` over any copy before it. Returns at once.
    public func save<Body: Codable>(_ body: Body, _ name: String, for ownerId: String, now: Date = Date()) {
        guard let url = file(name, ownerId) else { return }
        let started = lock.withLock { () -> Int in
            waiting[url] = {
                try? JSONEncoder().encode(Envelope(version: Self.version, ownerId: ownerId, savedAt: now, body: body))
            }
            return generation
        }
        queue.async { [self] in
            let encode = lock.withLock { generation == started ? waiting.removeValue(forKey: url) : nil }
            guard let data = encode?() else { return }
            write(data, to: url, started: started)
        }
    }

    /// Changes a copy in place, keeping its age. Done when this returns.
    public func change<Body: Codable>(_ type: Body.Type, _ name: String, for ownerId: String,
                                      _ change: (inout Body) -> Void) {
        guard let url = file(name, ownerId) else { return }
        let started = lock.withLock { generation }
        flush()
        queue.sync {
            guard var found: Envelope<Body> = read(url, ownerId) else { return }
            change(&found.body)
            guard let data = try? JSONEncoder().encode(found) else { return }
            write(data, to: url, started: started)
        }
    }

    /// On `queue`. The lock is held through the write, so `clear` either stops it or removes it.
    private func write(_ data: Data, to url: URL, started: Int) {
        lock.withLock {
            guard generation == started else { return }
            do {
                try Self.makeFolder(url.deletingLastPathComponent(), in: root)
                try data.write(to: url, options: NightOutbox.writeOptions)
            } catch {
                // The older copy stays. The next change writes again.
            }
        }
    }

    /// Waits until everything saved so far is on disk.
    public func flush() { queue.sync {} }

    /// Every account's copies go, and nothing on its way is written.
    public func clear() {
        lock.withLock {
            generation += 1
            waiting = [:]
            Self.removeAll(at: root)
        }
    }

    // MARK: Folders

    /// Readable after the first unlock only, and left out of iCloud and computer backups.
    static func makeFolder(_ folder: URL, in root: URL) throws {
        let files = FileManager.default
        guard !files.fileExists(atPath: folder.path) else { return }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        for made in [root, folder] {
            try? files.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                     ofItemAtPath: made.path)
        }
        var top = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? top.setResourceValues(values)
        #endif
    }

    /// Deletes a folder. If it can't be removed, its files are emptied.
    static func removeAll(at root: URL) {
        let files = FileManager.default
        guard files.fileExists(atPath: root.path), (try? files.removeItem(at: root)) == nil else { return }
        let left = files.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = left?.nextObject() as? URL {
            if (try? files.removeItem(at: url)) == nil { try? Data().write(to: url) }
        }
    }
}

// MARK: - The library

/// Your nights as this phone last had them, for opening Lore before (or without) the server.
public struct SavedLibrary: Codable {
    private let evenings: [Evening]
    private let stops: [Venue]
    /// Each category's order, by its raw value.
    private let catRanks: [String: [String]]
    private let highlights: [String]
    private let eveningRank: [String]
    private let eveningBucket: [String: Bucket]

    /// Friend tags aren't kept: they come from the server on their own.
    public init(_ db: AppDatabase) {
        evenings = Array(db.evenings.values)
        stops = Array(db.items.values)
        catRanks = Dictionary(uniqueKeysWithValues: db.catRanks.map { ($0.key.rawValue, $0.value) })
        highlights = Array(db.highlights)
        eveningRank = db.eveningRank
        eveningBucket = db.eveningBucket
    }

    public var database: AppDatabase {
        var db = emptyDatabase()
        for e in evenings { db.evenings[e.id] = e }
        for v in stops { db.items[v.id] = v }
        for (raw, ids) in catRanks {
            if let c = Category(rawValue: raw) { db.catRanks[c] = ids }
        }
        db.highlights = Set(highlights)
        db.eveningRank = eveningRank
        db.eveningBucket = eveningBucket
        return db
    }

    /// The copy with what this phone hasn't sent yet on top: new nights, edits and rankings.
    /// For showing only.
    public func database(with kept: [OutboxNight], ranks: UnsentRanks?) -> AppDatabase {
        var db = database
        var putBack: [OutboxNight] = []
        for night in kept {
            if night.goesAsEdit, db.evenings[night.id] == nil { continue }
            if night.unsentEdits > 0 {
                night.replace(in: &db)
            } else if !night.goesAsEdit {
                let isNew = !db.eveningRank.contains(night.id)
                db.evenings[night.id] = nil
                night.insert(into: &db)
                if isNew { putBack.append(night) }
            }
        }
        OutboxNight.settleRanks(of: putBack, in: &db)
        ranks?.apply(to: &db)
        return db
    }
}

/// Where nights ranked against a saved copy go once the server's order is in.
///
/// Only those nights and their stops move. Everything else keeps the server's order exactly, so
/// the write that follows can't undo a re-rank made on another phone.
public enum SavedCopyRanks {
    /// `ids` are the nights that aren't on the server yet; `shown` is what they were ranked in.
    public static func place(_ ids: Set<String>, rankedIn shown: AppDatabase, into db: inout AppDatabase) {
        let buckets = db.eveningBucket
        db.eveningRank = place(ids, as: shown.eveningRank, into: db.eveningRank) { buckets[$0] }
        let stops = Set(ids.flatMap { db.evenings[$0]?.stopIds ?? [] })
        guard !stops.isEmpty else { return }
        let items = db.items
        for (category, order) in db.catRanks {
            db.catRanks[category] = place(stops, as: shown.catRanks[category] ?? [], into: order) { items[$0]?.bucket }
        }
    }

    /// Each of `ids` goes right under the nearest one above it that the new order has too, else right
    /// over the nearest one below, else last of its rating.
    static func place(_ ids: Set<String>, as shown: [String], into order: [String],
                      bucket: (String) -> Bucket?) -> [String] {
        let here = Set(order)
        var out = order.filter { !ids.contains($0) || bucket($0) == nil || !shown.contains($0) }
        for (i, id) in shown.enumerated() where ids.contains(id) && here.contains(id) {
            guard let b = bucket(id) else { continue }
            let at: Int
            if let above = shown[..<i].last(where: { out.contains($0) && bucket($0) != nil }) {
                at = (out.firstIndex(of: above) ?? 0) + 1
            } else if let below = shown[(i + 1)...].first(where: { out.contains($0) && bucket($0) != nil }) {
                at = out.firstIndex(of: below) ?? 0
            } else {
                at = out.count
            }
            out.insert(id, at: bucketedInsertIndex(preferred: at, bucket: b, in: out.map(bucket)))
        }
        return out
    }
}

// MARK: - Words

public enum OfflineCopy {
    /// Friends' nights older than this aren't shown from a copy.
    public static let friendsMaxAge: TimeInterval = 7 * 24 * 60 * 60

    /// The one quiet line while what's on screen may be old. Nil when there's nothing to say, which
    /// includes a refresh that is only on its way.
    public static func line(offline: Bool, refreshFailed: Bool, hasSaved: Bool, nightsWaiting: Int) -> String? {
        guard offline || (refreshFailed && hasSaved) else { return nil }
        let lead = offline ? "No connection." : "Couldn't refresh."
        if nightsWaiting == 1 { return "\(lead) Your new night is saved on this phone." }
        if nightsWaiting > 1 { return "\(lead) Your \(nightsWaiting) new nights are saved on this phone." }
        return hasSaved ? "\(lead) Showing your last update." : lead
    }

    /// Over Edit night and Re-rank while your nights are only a copy.
    public static let editingWaits = "This needs a connection. Lore changes a night only once it has your latest nights."
}
