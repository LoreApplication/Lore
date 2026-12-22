import Foundation

// "+ Add to my night" and the morning's "You too? [Add]" (overlapping nights) write a friend's stop
// onto your night (`add_stop_to_my_night`, which makes the night if you have none). The tap shows
// the stop as added at once, and the write goes out after the Undo window. The #278 bug bash found
// two ways that write could be lost with the flag on:
// 1. A second Add within the Undo window called off the first one's write.
// 2. A write that failed after its sheet had closed only set state on that sheet: nobody saw it,
//    and nothing was kept to send again.
// `UndoWindowLedger` gives each Add its own Undo window, and `PendingStopAddStore` keeps every Add
// on this phone from the tap until the server has it.

// MARK: - Undo windows, one per write

/// Writes waiting out an Undo window, each on its own clock. Starting a second write never calls
/// off the first: only `cancel` (Undo) or starting the same key again does.
public struct UndoWindowLedger<Key: Hashable> {
    private var tickets: [Key: Int] = [:]
    private var lastTicket = 0

    public init() {}

    /// Starts the key's Undo window (again, if it was already waiting). Returns the ticket to pass
    /// to `isDue` once the window has passed.
    public mutating func start(_ key: Key) -> Int {
        lastTicket += 1
        tickets[key] = lastTicket
        return lastTicket
    }

    /// Undo: the key's write is called off. True if one was waiting.
    @discardableResult
    public mutating func cancel(_ key: Key) -> Bool {
        tickets.removeValue(forKey: key) != nil
    }

    /// The window has passed. True, and the key stops waiting, only if `ticket` is still the
    /// key's latest: not undone, and not started again since.
    public mutating func isDue(_ key: Key, ticket: Int) -> Bool {
        guard tickets[key] == ticket else { return false }
        tickets.removeValue(forKey: key)
        return true
    }

    /// Whether the key's write is waiting out its window.
    public func isWaiting(_ key: Key) -> Bool { tickets[key] != nil }

    /// How many writes are waiting.
    public var count: Int { tickets.count }
}

// MARK: - One write at a time

/// Runs async jobs one at a time, first come first served, from any thread, handing back each
/// job's value or error. A job that fails lets the next one go.
///
/// Every add of a friend's stop goes through one of these. `add_stop_to_my_night` finds your
/// night for the date or makes one, and its lock is per stop group, so two different stops sent
/// at once (two Adds whose Undo windows end together) each found no night and each made one: the
/// first add was split off onto a second night. One at a time, the second add finds the night the
/// first one made and joins it. Unlike `SerialTaskQueue`, it is safe from any thread and returns
/// the job's result.
public actor OneAtATime {
    private var running = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    private func enter() async {
        guard running else {
            running = true
            return
        }
        // `leave` hands the turn straight to the first waiter, so `running` stays true.
        await withCheckedContinuation { waiting.append($0) }
    }

    private func leave() {
        if waiting.isEmpty {
            running = false
        } else {
            waiting.removeFirst().resume()
        }
    }

    /// Waits for the jobs before it, then runs `job`.
    public nonisolated func run<T>(_ job: () async throws -> T) async throws -> T {
        await enter()
        do {
            let value = try await job()
            await leave()
            return value
        } catch {
            await leave()
            throw error
        }
    }
}

// MARK: - An add kept on this phone

/// One friend's stop to add to your night, kept on this phone from the tap until the server has
/// it. `add_stop_to_my_night` is idempotent per stop, so sending it again never adds it twice.
public struct PendingStopAdd: Codable, Equatable, Identifiable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    /// The account that tapped Add. Only that account's session ever sends it.
    public let ownerId: String
    /// The friend's night the stop is on.
    public let sourceNightId: String
    /// The stop id sent to `add_stop_to_my_night`.
    public let stopId: String
    /// "Bar Pisellino", for the banner.
    public let placeName: String
    /// The night's date (yyyy-MM-dd), when known.
    public let date: String
    public var keptAt: Date

    /// One record per stop and account.
    public var id: String { stopId.lowercased() }

    public init(ownerId: String, sourceNightId: String, stopId: String, placeName: String,
                date: String = "", keptAt: Date = Date()) {
        version = Self.currentVersion
        self.ownerId = ownerId
        self.sourceNightId = sourceNightId
        self.stopId = stopId
        self.placeName = placeName
        self.date = date
        self.keptAt = keptAt
    }
}

/// The banner line for an add whose every try failed: "Bar Pisellino didn't save to your night."
/// followed by the reason ("No connection. Try again."). The banner's Try again sends it again.
public func stopAddFailureLine(placeName: String, reason: String) -> String {
    let place = placeName.trimmingCharacters(in: .whitespacesAndNewlines)
    let lead = place.isEmpty ? "A stop didn't save to your night." : "\(place) didn't save to your night."
    let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    return why.isEmpty ? lead : "\(lead) \(why)"
}

/// Which kept adds a retry sends: the account's own, oldest first, leaving out any a screen is
/// handling now (in its Undo window or on its way), so one add never goes out twice at once.
public func stopAddsToRetry(_ kept: [PendingStopAdd], ownerId: String, busy: Set<String>) -> [PendingStopAdd] {
    let owner = ownerId.lowercased()
    return kept
        .filter { $0.ownerId.lowercased() == owner && !busy.contains($0.id) }
        .sorted { $0.keptAt < $1.keptAt }
}

// MARK: - On disk

/// Adds not yet on the server, one file per account: `<folder>/<account>/adds.json`, a list of
/// `PendingStopAdd`. Each change rewrites the file atomically (a crash leaves the old file or the
/// new one). An account only ever reads its own file, and a record that names another account is
/// skipped. Log out keeps the file (the adds go when that account signs in again); delete account
/// removes it.
///
/// Separate from the store for unsaved new nights (`UnsentNightStore`, or #280's `NightOutbox`):
/// an add is a server-side copy of a friend's stop, not a night logged on this phone, so it works
/// the same whichever of those stores the app has.
public final class PendingStopAddStore: @unchecked Sendable {
    public let folder: URL
    private let lock = NSLock()

    public init(folder: URL) {
        self.folder = folder
    }

    /// A folder name made only of letters, digits and "-" (account ids are UUIDs).
    private static func safe(_ s: String) -> String {
        String(s.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
    }

    private func fileURL(_ ownerId: String) -> URL? {
        let name = Self.safe(ownerId)
        guard !name.isEmpty else { return nil }
        return folder.appendingPathComponent(name, isDirectory: true).appendingPathComponent("adds.json")
    }

    /// Reads a file's bytes. Tests swap in one that fails, as iOS does before the first unlock.
    var readData: (URL) throws -> Data = { try Data(contentsOf: $0) }

    /// The file's adds: none when there is no file or it isn't ours to read (not JSON). Throws when
    /// it is there but can't be read now (file protection, a brief disk error): that is "unknown",
    /// never "none", so a change must not be written over it.
    private func read(_ url: URL, ownerId: String) throws -> [PendingStopAdd] {
        let data: Data
        do {
            data = try readData(url)
        } catch {
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            throw error
        }
        guard let all = try? JSONDecoder().decode([PendingStopAdd].self, from: data) else { return [] }
        let owner = ownerId.lowercased()
        return all.filter { $0.ownerId.lowercased() == owner && $0.version == PendingStopAdd.currentVersion }
    }

    private func write(_ adds: [PendingStopAdd], to url: URL) throws {
        if adds.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(adds).write(to: url, options: .atomic)
    }

    /// Keeps the add (replacing one for the same stop, which keeps its place in line). Throws if
    /// it couldn't be written, or the ones already there couldn't be read (they stay as they are).
    public func keep(_ add: PendingStopAdd) throws {
        guard let url = fileURL(add.ownerId) else { throw CocoaError(.fileWriteInvalidFileName) }
        try lock.withLock {
            var adds = try read(url, ownerId: add.ownerId)
            if let i = adds.firstIndex(where: { $0.id == add.id }) {
                var kept = add
                kept.keptAt = adds[i].keptAt
                adds[i] = kept
            } else {
                adds.append(add)
            }
            try write(adds, to: url)
        }
    }

    /// The account's kept adds, oldest first.
    public func adds(for ownerId: String) -> [PendingStopAdd] {
        guard let url = fileURL(ownerId) else { return [] }
        return lock.withLock { ((try? read(url, ownerId: ownerId)) ?? []).sorted { $0.keptAt < $1.keptAt } }
    }

    /// The add has landed, or was undone. Throws if the file couldn't be rewritten.
    public func remove(stopId: String, ownerId: String) throws {
        guard let url = fileURL(ownerId) else { return }
        let id = stopId.lowercased()
        try lock.withLock {
            let adds = try read(url, ownerId: ownerId)
            guard adds.contains(where: { $0.id == id }) else { return }
            try write(adds.filter { $0.id != id }, to: url)
        }
    }

    /// Delete account: everything kept for it.
    public func removeAll(ownerId: String) {
        guard let url = fileURL(ownerId) else { return }
        lock.withLock { _ = try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }
}
