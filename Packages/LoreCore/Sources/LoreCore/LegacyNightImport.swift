import Foundation

// One-time move of nights waiting in the two stores the outbox replaces, so nobody loses a night
// on the update:
//
// - `UnsentNightStore` (#252, on main until the outbox): Application Support/UnsentNights/
//   <account>/<night id>.json, with its photos beside it as <night id>-<n>.jpg.
// - `PendingWriteStore` (#171, on TestFlight builds of that branch only): Application Support/
//   PendingWrites/pending-<account>.json, holding ranked nights, held (not yet ranked) nights and
//   photos, with photo bytes under pending-photos/<account>/… and held-photos/<night>/….
//
// The shapes below are frozen copies of what those stores wrote: they never change, whatever the
// app's own types become. Each record is checked against its account before it is moved, a night
// already in the outbox is left as it is (so running again is harmless), and an old store's files
// are removed only after every one of its nights has been written to the outbox and read back.
// If anything can't be written, the old files stay and the import runs again at the next launch.

public enum LegacyNightImport {
    /// Written in the outbox's root once both old stores are empty.
    public static let doneMarker = "legacy-import-v1.done"

    public struct Report: Equatable {
        /// Nights put in the outbox this run.
        public var imported = 0
        /// Nights already there (an earlier run got that far).
        public var alreadyThere = 0
        /// Records that couldn't be read, or named another account than their folder. Left on disk.
        public var skipped = 0
        /// True once both old stores are gone and the marker is written.
        public var finished = false
        public init() {}
    }

    /// Runs the import unless it has finished before. `applicationSupport` holds the old stores'
    /// folders. `newId` makes photo ids for #252 photos, which had none.
    @discardableResult
    public static func runIfNeeded(applicationSupport: URL, into outbox: NightOutbox,
                                   newId: () -> String = { UUID().uuidString.lowercased() }) -> Report {
        let marker = outbox.root.appendingPathComponent(doneMarker)
        guard !FileManager.default.fileExists(atPath: marker.path) else {
            var r = Report()
            r.finished = true
            return r
        }
        var report = Report()
        let unsentOK = importUnsentNights(applicationSupport.appendingPathComponent("UnsentNights", isDirectory: true),
                                          into: outbox, report: &report, newId: newId)
        let pendingOK = importPendingWrites(applicationSupport.appendingPathComponent("PendingWrites", isDirectory: true),
                                           into: outbox, report: &report)
        if unsentOK && pendingOK {
            try? FileManager.default.createDirectory(at: outbox.root, withIntermediateDirectories: true)
            report.finished = FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
        return report
    }

    // MARK: - #252's UnsentNightStore

    struct UnsentTag: Decodable {
        let taggedUserId: String
        let stopIndex: Int?
    }

    struct UnsentRecord: Decodable {
        let version: Int
        let ownerId: String
        let evening: Evening
        let stops: [Venue]
        let highlights: [String]
        let bucket: Bucket?
        let rankIndex: Int?
        let stopRanks: [String: Int]
        let taggedFromNightId: String?
        let tags: [UnsentTag]
        let photoFiles: [String]
        let savedAt: Date
    }

    /// True when the folder is gone or fully imported (and then removed).
    static func importUnsentNights(_ folder: URL, into outbox: NightOutbox, report: inout Report,
                                   newId: () -> String) -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return true }
        var allMoved = true
        let accounts = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for account in accounts {
            let dir = folder.appendingPathComponent(account, isDirectory: true)
            var accountMoved = true
            let names = (try? files.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names where name.hasSuffix(".json") {
                guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                      let record = try? JSONDecoder().decode(UnsentRecord.self, from: data),
                      NightOutbox.safeName(record.ownerId) == account.lowercased() else {
                    // Not ours to move: left where it is, and the folder with it.
                    report.skipped += 1
                    accountMoved = false
                    continue
                }
                if outbox.night(record.evening.id, ownerId: record.ownerId) != nil {
                    report.alreadyThere += 1
                    removeMoved(record, named: name, in: dir)
                    continue
                }
                var photos: [OutboxPhoto] = []
                var photosOK = true
                for file in record.photoFiles where !file.contains("/") {
                    guard let bytes = try? Data(contentsOf: dir.appendingPathComponent(file)) else { continue }
                    let photo = OutboxPhoto(id: newId())
                    if outbox.writePhoto(bytes, photoId: photo.id, ownerId: record.ownerId) {
                        photos.append(photo)
                    } else {
                        photosOK = false
                    }
                }
                // Tags were kept by the stop's place in the night; the outbox keeps the stop's id.
                let tags = record.tags.compactMap { t -> OutboxTag? in
                    guard let i = t.stopIndex else { return OutboxTag(taggedUserId: t.taggedUserId, stopId: nil) }
                    return record.stops.indices.contains(i) ? OutboxTag(taggedUserId: t.taggedUserId, stopId: record.stops[i].id) : nil
                }
                let night = OutboxNight(ownerId: record.ownerId, evening: record.evening, stops: record.stops,
                                        highlights: record.highlights, bucket: record.bucket,
                                        rankIndex: record.rankIndex, stopRanks: record.stopRanks,
                                        taggedFromNightId: record.taggedFromNightId, tags: tags,
                                        photos: photos, createdAt: record.savedAt)
                if photosOK, outbox.save(night), outbox.night(night.id, ownerId: night.ownerId) != nil {
                    report.imported += 1
                    removeMoved(record, named: name, in: dir)
                } else {
                    accountMoved = false
                }
            }
            if accountMoved { try? files.removeItem(at: dir) } else { allMoved = false }
        }
        guard allMoved else { return false }
        removeIfEmpty(folder)
        return true
    }

    /// A night the outbox has now: its own files go straight away. One unreadable record keeps the
    /// folder, and the nights beside it used to come over again at the next launch, after they had
    /// been sent.
    private static func removeMoved(_ record: UnsentRecord, named name: String, in dir: URL) {
        let files = FileManager.default
        // The record first: photos left behind are named by nothing.
        try? files.removeItem(at: dir.appendingPathComponent(name))
        for file in record.photoFiles where !file.contains("/") {
            try? files.removeItem(at: dir.appendingPathComponent(file))
        }
    }

    /// The same for #171's one file per account: the nights that moved are taken out of it.
    private static func removeMoved(nights: Set<String>, held: Set<String>, from url: URL) {
        guard !nights.isEmpty || !held.isEmpty, let data = try? Data(contentsOf: url),
              var body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        for (key, moved) in [("nights", nights), ("held", held)] {
            guard let all = body[key] as? [[String: Any]] else { continue }
            body[key] = all.filter { night in (night["id"] as? String).map { !moved.contains($0) } ?? true }
        }
        guard let left = try? JSONSerialization.data(withJSONObject: body) else { return }
        try? left.write(to: url, options: .atomic)
    }

    /// Removes a folder only when nothing is left in it (empty subfolders aside).
    static func removeIfEmpty(_ folder: URL) {
        let files = FileManager.default
        let left = (files.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? []
        let anyFile = left.contains { path in
            var isDir: ObjCBool = false
            return files.fileExists(atPath: folder.appendingPathComponent(path).path, isDirectory: &isDir) && !isDir.boolValue
        }
        if !anyFile { try? files.removeItem(at: folder) }
    }

    // MARK: - #171's PendingWriteStore

    struct PendingStop: Decodable {
        let id: String
        let name: String
        let category: Category
        let subtype: String?
        let area: String?
        let price: Int?
        let highlight: Bool
        let timeMinutes: Int?
        let latitude: Double?
        let longitude: Double?
        let bucket: Bucket?
        let categoryRank: Int?
    }

    struct PendingTag: Decodable {
        let taggedUserId: String
        let stopId: String?
    }

    struct PendingNight: Decodable {
        let id: String
        let ownerId: String
        let title: String
        let person: String
        let date: String
        let bucket: Bucket?
        let rankIndex: Int?
        let stops: [PendingStop]
        let tags: [PendingTag]
        let taggedFromNightId: String?
        let createdAt: Date
    }

    struct HeldStop: Decodable {
        let tmpId: String
        let name: String
        let category: Category
        let highlight: Bool
        let subtype: String?
        let area: String?
        let price: Int?
        let timeMinutes: Int
        let latitude: Double?
        let longitude: Double?
        let photoCount: Int
    }

    struct HeldNight: Decodable {
        let id: String
        let ownerId: String
        let title: String
        let person: String
        let date: String
        let stops: [HeldStop]
        let taggedFromNightId: String?
        let createdAt: Date
    }

    struct PendingPhoto: Decodable {
        let id: String
        let nightId: String
        let stopId: String?
        let stopName: String?
        let sortOrder: Int?
        let url: String?
    }

    struct PendingFile: Decodable {
        let nights: [PendingNight]
        let held: [HeldNight]
        let photos: [PendingPhoto]?
    }

    /// #171's own file-name rule (it differs from the outbox's: it keeps case, and swaps other
    /// characters for "_").
    static func pendingSafeName(_ s: String) -> String {
        String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" })
    }

    static func importPendingWrites(_ folder: URL, into outbox: NightOutbox, report: inout Report) -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return true }
        var allMoved = true
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix("pending-") && name.hasSuffix(".json") {
            let fileAccount = String(name.dropFirst("pending-".count).dropLast(".json".count))
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let body = try? JSONDecoder().decode(PendingFile.self, from: data) else {
                report.skipped += 1
                allMoved = false
                continue
            }
            var fileMoved = true
            var movedNights = Set<String>()
            var movedHeld = Set<String>()
            let photoRoot = folder.appendingPathComponent("pending-photos", isDirectory: true)
                .appendingPathComponent(fileAccount, isDirectory: true)
            for n in body.nights {
                guard pendingSafeName(n.ownerId) == fileAccount else {
                    report.skipped += 1
                    fileMoved = false
                    continue
                }
                if outbox.night(n.id, ownerId: n.ownerId) != nil {
                    report.alreadyThere += 1
                    movedNights.insert(n.id)
                    continue
                }
                var photos: [OutboxPhoto] = []
                var photosOK = true
                for p in body.photos ?? [] where p.nightId == n.id {
                    let path = "\(pendingSafeName(p.nightId))/\(p.stopId.map(pendingSafeName) ?? "night")/\(pendingSafeName(p.id)).jpg"
                    guard let bytes = try? Data(contentsOf: photoRoot.appendingPathComponent(path)) else { continue }
                    if outbox.writePhoto(bytes, photoId: p.id, ownerId: n.ownerId) {
                        photos.append(OutboxPhoto(id: p.id, stopId: p.stopId, stopName: p.stopName,
                                                  sortOrder: p.sortOrder, uploadedURL: p.url))
                    } else {
                        photosOK = false
                    }
                }
                let stops = n.stops.map { s in
                    Venue(id: s.id, name: s.name, category: s.category, eveningId: n.id, bucket: s.bucket,
                          subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                          latitude: s.latitude, longitude: s.longitude)
                }
                var stopRanks: [String: Int] = [:]
                for s in n.stops { if let r = s.categoryRank, s.bucket != nil { stopRanks[s.id] = r } }
                let night = OutboxNight(
                    ownerId: n.ownerId,
                    evening: Evening(id: n.id, title: n.title, person: n.person, date: n.date,
                                     stopIds: stops.map(\.id), loggedAt: n.createdAt),
                    stops: stops, highlights: n.stops.filter(\.highlight).map(\.id),
                    bucket: n.bucket, rankIndex: n.rankIndex, stopRanks: stopRanks,
                    taggedFromNightId: n.taggedFromNightId,
                    tags: n.tags.map { OutboxTag(taggedUserId: $0.taggedUserId, stopId: $0.stopId) },
                    photos: photos, createdAt: n.createdAt)
                if photosOK, outbox.save(night), outbox.night(night.id, ownerId: night.ownerId) != nil {
                    report.imported += 1
                    movedNights.insert(n.id)
                } else {
                    fileMoved = false
                }
            }
            // A held night was logged before the history loaded and never ranked. It comes over as
            // a draft: back in your nights, unranked, sent when you tap Try again.
            let heldRoot = folder.appendingPathComponent("held-photos", isDirectory: true)
            for h in body.held {
                guard pendingSafeName(h.ownerId) == fileAccount else {
                    report.skipped += 1
                    fileMoved = false
                    continue
                }
                if outbox.night(h.id, ownerId: h.ownerId) != nil {
                    report.alreadyThere += 1
                    movedHeld.insert(h.id)
                    continue
                }
                var photos: [OutboxPhoto] = []
                var photosOK = true
                for (order, s) in h.stops.enumerated() {
                    for i in 0..<max(0, s.photoCount) {
                        let url = heldRoot.appendingPathComponent(pendingSafeName(h.id), isDirectory: true)
                            .appendingPathComponent("\(pendingSafeName(s.tmpId))-\(i).jpg")
                        guard let bytes = try? Data(contentsOf: url) else { continue }
                        let photo = OutboxPhoto(id: "\(NightOutbox.safeName(h.id))-\(NightOutbox.safeName(s.tmpId))-\(i)",
                                                stopId: s.tmpId, stopName: s.name, sortOrder: order)
                        if outbox.writePhoto(bytes, photoId: photo.id, ownerId: h.ownerId) {
                            photos.append(photo)
                        } else {
                            photosOK = false
                        }
                    }
                }
                let stops = h.stops.map { s in
                    Venue(id: s.tmpId, name: s.name, category: s.category, eveningId: h.id, bucket: nil,
                          subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                          latitude: s.latitude, longitude: s.longitude)
                }
                let night = OutboxNight(
                    ownerId: h.ownerId,
                    evening: Evening(id: h.id, title: h.title, person: h.person, date: h.date,
                                     stopIds: stops.map(\.id), loggedAt: h.createdAt),
                    stops: stops, highlights: h.stops.filter(\.highlight).map(\.tmpId),
                    taggedFromNightId: h.taggedFromNightId, photos: photos, createdAt: h.createdAt,
                    state: .draft)
                if photosOK, outbox.save(night), outbox.night(night.id, ownerId: night.ownerId) != nil {
                    report.imported += 1
                    movedHeld.insert(h.id)
                } else {
                    fileMoved = false
                }
            }
            if fileMoved {
                // The record first: if the app stops here, the photos left behind are named by nothing.
                try? files.removeItem(at: folder.appendingPathComponent(name))
                try? files.removeItem(at: photoRoot)
                for h in body.held {
                    try? files.removeItem(at: heldRoot.appendingPathComponent(pendingSafeName(h.id), isDirectory: true))
                }
                removeIfEmpty(heldRoot)
                removeIfEmpty(folder.appendingPathComponent("pending-photos", isDirectory: true))
            } else {
                removeMoved(nights: movedNights, held: movedHeld, from: folder.appendingPathComponent(name))
                allMoved = false
            }
        }
        guard allMoved else { return false }
        // A file #171 set aside as unreadable stays, and the folder with it.
        removeIfEmpty(folder)
        return true
    }
}
