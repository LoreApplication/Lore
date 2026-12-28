import Foundation

/// Which photo a link is for, whatever its signature: the bucket and path in our own Storage. A new
/// signed link for the same photo has the same key. Files there never change under a path.
public struct PhotoCacheKey: Hashable, Sendable {
    /// The account whose folder it is in.
    public let owner: String
    /// "night-photos/<owner>/<night>/<file>.jpg".
    public let path: String

    static let buckets = ["night-photos", "night-cards", "avatars", VenueInfo.bucket]

    /// Nil for anything that isn't a file in our own project.
    public init?(url: String, base: String) {
        for bucket in Self.buckets where url.contains("/\(bucket)/") {
            guard url.contains("://"), let path = StorageObjectRef.ownedPath(url, bucket: bucket, base: base) else { continue }
            self.init(bucket: bucket, path: path)
            return
        }
        return nil
    }

    public init?(bucket: String, path: String) {
        guard let first = path.split(separator: "/").first else { return nil }
        owner = NightOutbox.safeName(String(first))
        self.path = "\(bucket)/\(path)"
        guard !owner.isEmpty, fileName.utf8.count <= 240 else { return nil }
    }

    var fileName: String { path.replacingOccurrences(of: "/", with: "_") }
}

/// Photos already downloaded, by `PhotoCacheKey`, one folder per account and inside it one per person
/// whose photos they are. Over `maxBytes`, the ones not looked at for longest go first. Thread-safe.
public final class PhotoDiskCache: @unchecked Sendable {
    /// One photo on disk.
    private struct Entry: Codable {
        var size: Int
        var seen: Date
    }

    public let root: URL
    private let maxBytes: Int
    private let lock = NSLock()
    /// What's on disk, by path under `root`. Nil until read. Kept in a file of its own rather than read
    /// from the files' dates, which Apple asks apps to declare.
    private var entries: [String: Entry]?
    private var changes = 0
    private var generation = 0

    /// Caches/LorePhotos: iOS may empty it when the phone is full, and never backs it up.
    public static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LorePhotos", isDirectory: true)
    }

    public init(root: URL, maxBytes: Int = 200 * 1024 * 1024) {
        self.root = root
        self.maxBytes = maxBytes
    }

    /// Taken before a download and handed to `store`: a photo that arrives after `clear` isn't kept.
    public var turn: Int { lock.withLock { generation } }

    private func folder(_ owner: String, _ account: String) -> String? {
        let name = NightOutbox.safeName(account)
        return name.isEmpty || owner.isEmpty ? nil : "\(name)/\(owner)/"
    }

    private func file(_ key: PhotoCacheKey, _ account: String) -> String? {
        folder(key.owner, account).map { $0 + key.fileName }
    }

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    public func data(for key: PhotoCacheKey, account: String, now: Date = Date()) -> Data? {
        guard let path = file(key, account) else { return nil }
        return lock.withLock {
            guard let data = try? Data(contentsOf: url(path)), !data.isEmpty else { return nil }
            var all = loaded()
            all[path] = Entry(size: data.count, seen: now)
            keep(all)
            return data
        }
    }

    public func store(_ data: Data, for key: PhotoCacheKey, account: String, turn: Int, now: Date = Date()) {
        guard !data.isEmpty, data.count <= maxBytes / 4, let path = file(key, account) else { return }
        lock.withLock {
            guard turn == generation else { return }
            var all = loaded()
            do {
                try SavedCopies.makeFolder(url(path).deletingLastPathComponent(), in: root)
                try data.write(to: url(path), options: NightOutbox.writeOptions)
            } catch { return }
            all[path] = Entry(size: data.count, seen: now)
            var total = all.values.reduce(0) { $0 + $1.size }
            if total > maxBytes {
                // Down to four fifths, so it isn't done again for every photo.
                for (old, entry) in all.sorted(by: { $0.value.seen < $1.value.seen }) where total > maxBytes / 5 * 4 {
                    try? FileManager.default.removeItem(at: url(old))
                    all[old] = nil
                    total -= entry.size
                }
                changes = Self.changesBeforeWriting
            }
            keep(all)
        }
    }

    /// Storage said this person may not see these any more, or they are gone.
    public func remove(_ keys: [PhotoCacheKey], account: String) {
        let paths = Set(keys.compactMap { file($0, account) })
        remove { paths.contains($0) }
    }

    /// Every photo in this person's own folder: blocked or unfollowed.
    public func removePerson(_ id: String, account: String) {
        guard let folder = folder(NightOutbox.safeName(id), account) else { return }
        remove { $0.hasPrefix(folder) }
    }

    private func remove(_ goes: (String) -> Bool) {
        lock.withLock {
            var all = loaded()
            for path in all.keys.filter(goes) {
                try? FileManager.default.removeItem(at: url(path))
                all[path] = nil
            }
            keep(all)
        }
    }

    public func clear() {
        lock.withLock {
            generation += 1
            entries = nil
            changes = 0
            SavedCopies.removeAll(at: root)
        }
    }

    // MARK: What's on disk (with the lock held)

    private static let indexName = "seen.json"
    /// The list is written once in a while: a photo it misses is found again, and counts as old.
    private static let changesBeforeWriting = 20

    private func loaded() -> [String: Entry] {
        if let entries { return entries }
        let listed = (try? Data(contentsOf: url(Self.indexName)))
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        var all: [String: Entry] = [:]
        let files = FileManager.default
        for account in (try? files.contentsOfDirectory(atPath: root.path)) ?? [] {
            for owner in (try? files.contentsOfDirectory(atPath: url(account).path)) ?? [] {
                for name in (try? files.contentsOfDirectory(atPath: url("\(account)/\(owner)").path)) ?? [] {
                    let path = "\(account)/\(owner)/\(name)"
                    all[path] = listed[path] ?? Entry(size: Self.size(of: url(path)), seen: .distantPast)
                }
            }
        }
        return all
    }

    private static func size(of url: URL) -> Int {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        return Int((try? handle.seekToEnd()) ?? 0)
    }

    private func keep(_ all: [String: Entry]) {
        entries = all
        changes += 1
        guard changes >= Self.changesBeforeWriting, !all.isEmpty else { return }
        changes = 0
        try? JSONEncoder().encode(all).write(to: url(Self.indexName), options: NightOutbox.writeOptions)
    }
}
