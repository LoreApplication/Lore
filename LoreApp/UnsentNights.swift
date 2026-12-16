import Foundation
import Network
import LoreCore

// A newly logged night is kept on this phone until the server has it, so a night logged
// offline survives a relaunch (#230 found it was lost). `AppModel` writes it here before the
// first save is sent, sends it again on reconnect, on coming to the foreground, after the next
// launch's library load and on the banner's Try again, and deletes it once it has landed.

// MARK: - A night waiting for the server

/// A new night as kept on disk until its first save lands: enough to put it back into the
/// library after a relaunch and to send it again. Its id was made on this phone (a UUID), so
/// sending it twice can't make a second night: the server's unique key catches the second insert
/// and `syncNight` turns it into an update.
struct UnsentNight: Codable {
    static let currentVersion = 1
    var version: Int
    /// The account that logged it. Only that account's session ever sends it.
    let ownerId: String
    var evening: Evening
    /// The night's stops, in timeline order.
    var stops: [Venue]
    var highlights: [String]
    var bucket: Bucket?
    /// The night's place in your rankings when it was kept.
    var rankIndex: Int?
    /// Each ranked stop's place in its category, by stop id.
    var stopRanks: [String: Int]
    let taggedFromNightId: String?
    /// Friends tagged in the add flow, for `NightTagQueue` after a relaunch.
    var tags: [PendingNightTag]
    /// The night's photos, beside this file.
    var photoFiles: [String]
    var savedAt: Date

    var nightId: String { evening.id }
}

/// What `UnsentNight` keeps of a night in `db`, or nil if the night isn't there.
func unsentNight(_ d: AppDatabase, nightId: String, ownerId: String, taggedFromNightId: String?,
                 tags: [PendingNightTag], photoFiles: [String], savedAt: Date = Date()) -> UnsentNight? {
    guard let ev = d.evenings[nightId] else { return nil }
    let stops = ev.stopIds.compactMap { d.items[$0] }
    var stopRanks: [String: Int] = [:]
    for v in stops where v.bucket != nil {
        if let i = d.catRanks[v.category]?.firstIndex(of: v.id) { stopRanks[v.id] = i }
    }
    return UnsentNight(version: UnsentNight.currentVersion, ownerId: ownerId, evening: ev, stops: stops,
                       highlights: ev.stopIds.filter { d.highlights.contains($0) },
                       bucket: d.eveningBucket[nightId],
                       rankIndex: d.eveningRank.firstIndex(of: nightId),
                       stopRanks: stopRanks, taggedFromNightId: taggedFromNightId, tags: tags,
                       photoFiles: photoFiles, savedAt: savedAt)
}

/// Puts a kept night back into `d`: the night, its stops, and both in their rankings near the
/// places they had (`bucketedInsertIndex`). Changes nothing already there.
func insertUnsentNight(_ night: UnsentNight, into d: inout AppDatabase) {
    let id = night.nightId
    guard d.evenings[id] == nil else { return }
    var ev = night.evening
    ev.stopIds = night.stops.map(\.id)
    d.evenings[id] = ev
    for v in night.stops {
        d.items[v.id] = v
        guard let b = v.bucket else { continue }
        var ids = d.catRanks[v.category] ?? []
        if !ids.contains(v.id) {
            let at = bucketedInsertIndex(preferred: night.stopRanks[v.id] ?? ids.count, bucket: b,
                                         in: ids.map { d.items[$0]?.bucket })
            ids.insert(v.id, at: at)
        }
        d.catRanks[v.category] = ids
    }
    for h in night.highlights { d.highlights.insert(h) }
    guard !d.eveningRank.contains(id) else { return }
    if let b = night.bucket {
        let at = bucketedInsertIndex(preferred: night.rankIndex ?? d.eveningRank.count, bucket: b,
                                     in: d.eveningRank.map { d.eveningBucket[$0] })
        d.eveningRank.insert(id, at: at)
        d.eveningBucket[id] = b
    } else {
        d.eveningRank.append(id)
    }
}

// MARK: - On disk

/// New nights not yet on the server, one folder per account in Application Support/UnsentNights:
/// `<night id>.json` (an `UnsentNight`) and its photos as `<night id>-<n>.jpg`. An account only
/// ever reads its own folder, so one account's night is never sent with another's session. Log
/// out keeps the folder (the night goes when that account signs in again); delete account
/// removes it.
final class UnsentNightStore: @unchecked Sendable {
    static let shared = UnsentNightStore(
        folder: (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                 ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("UnsentNights", isDirectory: true))

    let folder: URL
    private let lock = NSLock()

    init(folder: URL) {
        self.folder = folder
    }

    /// A file or folder name made only of letters, digits and "-" (ids are UUIDs).
    private static func safe(_ s: String) -> String {
        String(s.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
    }

    private func accountFolder(_ ownerId: String) -> URL? {
        let name = Self.safe(ownerId)
        return name.isEmpty ? nil : folder.appendingPathComponent(name, isDirectory: true)
    }

    private func recordURL(_ nightId: String, ownerId: String) -> URL? {
        let name = Self.safe(nightId)
        guard !name.isEmpty else { return nil }
        return accountFolder(ownerId)?.appendingPathComponent("\(name).json")
    }

    /// Writes the night's photos (once, when it is first kept). Returns one file name per photo,
    /// in order, or nil for a photo that couldn't be written.
    func writePhotos(_ photos: [Data], nightId: String, ownerId: String) -> [String?] {
        guard !photos.isEmpty, let dir = accountFolder(ownerId) else { return photos.map { _ in nil } }
        return lock.withLock { () -> [String?] in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var files: [String?] = []
            for (i, data) in photos.enumerated() {
                let file = "\(Self.safe(nightId))-\(i).jpg"
                do {
                    try data.write(to: dir.appendingPathComponent(file), options: .atomic)
                    files.append(file)
                } catch {
                    ErrorReporter.shared.report(error, source: "UnsentNightStore.writePhotos")
                    files.append(nil)
                }
            }
            return files
        }
    }

    /// Saves (or replaces) the night's record. False if it couldn't be written.
    @discardableResult
    func save(_ night: UnsentNight) -> Bool {
        guard let dir = accountFolder(night.ownerId),
              let url = recordURL(night.nightId, ownerId: night.ownerId) else { return false }
        return lock.withLock { () -> Bool in
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try JSONEncoder().encode(night).write(to: url, options: .atomic)
                return true
            } catch {
                ErrorReporter.shared.report(error, source: "UnsentNightStore.save")
                return false
            }
        }
    }

    func night(_ nightId: String, ownerId: String) -> UnsentNight? {
        guard let url = recordURL(nightId, ownerId: ownerId) else { return nil }
        return lock.withLock { () -> UnsentNight? in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(UnsentNight.self, from: $0) }
        }
    }

    /// The account's kept nights, oldest first. A record that can't be read, or that names
    /// another account, is skipped.
    func nights(for ownerId: String) -> [UnsentNight] {
        guard let dir = accountFolder(ownerId) else { return [] }
        let owner = ownerId.lowercased()
        return lock.withLock { () -> [UnsentNight] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            return names.filter { $0.hasSuffix(".json") }.compactMap { name in
                (try? Data(contentsOf: dir.appendingPathComponent(name)))
                    .flatMap { try? JSONDecoder().decode(UnsentNight.self, from: $0) }
            }
            .filter { $0.ownerId.lowercased() == owner && $0.version == UnsentNight.currentVersion }
            .sorted { $0.savedAt < $1.savedAt }
        }
    }

    func photos(of night: UnsentNight) -> [Data] {
        keptPhotos(of: night).map(\.data)
    }

    /// The night's photos still to send, each with its file name (for `dropPhoto`). A file
    /// that can't be read is skipped.
    func keptPhotos(of night: UnsentNight) -> [(file: String, data: Data)] {
        guard let dir = accountFolder(night.ownerId) else { return [] }
        return lock.withLock { () -> [(file: String, data: Data)] in
            night.photoFiles.compactMap { file in
                (try? Data(contentsOf: dir.appendingPathComponent(file))).map { (file, $0) }
            }
        }
    }

    /// One of the night's photos has reached the server: it goes from the disk and the record at
    /// once, so a relaunch before the night's record is removed can't upload it a second time
    /// (each upload adds a `night_photos` row). The file goes first: a record naming a file that
    /// is gone just skips it (`keptPhotos`). Only that night's own photo files are touched.
    func dropPhoto(_ file: String, nightId: String, ownerId: String) {
        let prefix = Self.safe(nightId)
        guard !prefix.isEmpty, file.hasPrefix("\(prefix)-"), file.hasSuffix(".jpg"), !file.contains("/"),
              let dir = accountFolder(ownerId), let url = recordURL(nightId, ownerId: ownerId) else { return }
        lock.withLock { () -> Void in
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
            guard var night = (try? Data(contentsOf: url)).flatMap({ try? JSONDecoder().decode(UnsentNight.self, from: $0) }),
                  night.photoFiles.contains(file) else { return }
            night.photoFiles.removeAll { $0 == file }
            do {
                try JSONEncoder().encode(night).write(to: url, options: .atomic)
            } catch {
                ErrorReporter.shared.report(error, source: "UnsentNightStore.dropPhoto")
            }
        }
    }

    /// The night has landed: deletes its record and photos.
    func remove(_ nightId: String, ownerId: String) {
        guard let dir = accountFolder(ownerId) else { return }
        let prefix = Self.safe(nightId)
        guard !prefix.isEmpty else { return }
        lock.withLock { () -> Void in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names where name == "\(prefix).json" || (name.hasPrefix("\(prefix)-") && name.hasSuffix(".jpg")) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }

    /// Delete account: everything kept for it.
    func removeAll(ownerId: String) {
        guard let dir = accountFolder(ownerId) else { return }
        lock.withLock { _ = try? FileManager.default.removeItem(at: dir) }
    }
}

// MARK: - Back online

/// Says when the connection comes back, so nights kept on the phone are sent without a tap.
/// Two signals: iOS's network path turning usable again, and the first answer from the server
/// after a request failed for want of a connection (which also catches a connection that was up
/// but going nowhere). Either posts `cameBack` on the main queue.
final class ConnectionWatch: @unchecked Sendable {
    static let shared = ConnectionWatch()
    static let cameBack = Notification.Name("LoreConnectionCameBack")

    private let lock = NSLock()
    private var offline = false
    private var monitor: NWPathMonitor?
    private let post: () -> Void

    init(post: @escaping () -> Void = {
        DispatchQueue.main.async { NotificationCenter.default.post(name: ConnectionWatch.cameBack, object: nil) }
    }) {
        self.post = post
    }

    /// Errors that mean the request never reached the server.
    static func isConnectionError(_ error: Error) -> Bool {
        guard let e = error as? URLError else { return false }
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
             .timedOut, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .callIsActive:
            return true
        default:
            return false
        }
    }

    /// A request failed. Only a connection error counts.
    func requestFailed(_ error: Error) {
        guard Self.isConnectionError(error) else { return }
        lock.withLock { offline = true }
    }

    /// The server answered (any status). The first answer after a connection error posts.
    func requestAnswered() {
        let was = lock.withLock { () -> Bool in
            let w = offline
            offline = false
            return w
        }
        if was { post() }
    }

    func pathChanged(satisfied: Bool) {
        if satisfied { requestAnswered() } else { lock.withLock { offline = true } }
    }

    /// Starts watching iOS's network path. Calling it again does nothing.
    func start() {
        let m: NWPathMonitor? = lock.withLock { () -> NWPathMonitor? in
            guard monitor == nil else { return nil }
            let m = NWPathMonitor()
            monitor = m
            return m
        }
        guard let m else { return }
        m.pathUpdateHandler = { [weak self] path in self?.pathChanged(satisfied: path.status == .satisfied) }
        m.start(queue: DispatchQueue(label: "lore.connection-watch"))
    }
}
