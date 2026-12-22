import Foundation
import LoreCore

/// Your Hall of Fame (LoreCore `HallOfFame`): the nights you put in it, for the reveal's ask,
/// the night page's orb, your profile's shelf and your share card.
///
/// The server has the real copy (`nights.hall_of_fame_at`, 20261219200000_hall_of_fame_reactions.sql,
/// not applied yet). This phone keeps the last one per account, so everything draws at once and
/// offline, and a mark made on the reveal sticks even before the night has reached the server:
/// it waits in `pending` and goes up on the next `load()`. Nothing tapped is ever lost.
final class HallOfFameStore: ObservableObject {
    static let shared = HallOfFameStore()

    @Published private(set) var marks: [HallOfFameMark] = []

    /// Where it's read and written. Tests swap these.
    var fetch: () async -> [HallOfFameMark]? = { await SupabaseAPI.shared.fetchMyHallOfFame() }
    var write: (String, Bool) async throws -> HallOfFameWrite = {
        try await SupabaseAPI.shared.setHallOfFame(nightId: $0, $1)
    }
    var currentUser: () -> String? = { SupabaseAPI.shared.userId }
    /// The yearly limit (`HallOfFame.perYearLimit`; tests use a smaller one).
    var limit = HallOfFame.perYearLimit

    private let defaults: UserDefaults
    /// Night id (lowercased) → wanted state, for writes the server hasn't taken yet.
    private var pending: [String: Bool] = [:]
    private var loadedFor: String?
    /// Goes up with every change made here and every write that lands, so a list asked for before
    /// one can't undo it.
    private var changes = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private struct Saved: Codable {
        var marks: [HallOfFameMark]
        var pending: [String: Bool]
    }

    static func cacheKey(_ userId: String) -> String { "lore.hallOfFame.\(userId.lowercased())" }

    /// This account's marks as they stand (the ones kept on the phone until `load()` brings the
    /// server's), for the Jan 1 pack and the "On this day" push.
    @MainActor func currentMarks() -> [HallOfFameMark] {
        switchToCurrentUser()
        return marks
    }

    @MainActor func isMarked(_ nightId: String) -> Bool {
        switchToCurrentUser()
        return HallOfFame.isMarked(nightId, in: marks)
    }

    @MainActor func ask(nightId: String, day: String) -> HallOfFame.Ask {
        switchToCurrentUser()
        return HallOfFame.ask(nightId: nightId, day: day, marks: marks, limit: limit)
    }

    /// Puts the night in. Returns false when that year is full (the caller offers the swap).
    @MainActor @discardableResult
    func mark(nightId: String, day: String) async -> Bool {
        switchToCurrentUser()
        guard let next = HallOfFame.adding(HallOfFameMark(nightId: nightId, day: day), to: marks, limit: limit)
        else { return false }
        apply(next, pending: [(nightId, true)])
        return await push(nightId, true, undo: { HallOfFame.removing(nightId, from: $0) })
    }

    @MainActor func unmark(nightId: String) async {
        switchToCurrentUser()
        let removed = marks.first { $0.nightId.lowercased() == nightId.lowercased() }
        apply(HallOfFame.removing(nightId, from: marks), pending: [(nightId, false)])
        _ = await push(nightId, false, undo: { marks in removed.map { marks + [$0] } ?? marks })
    }

    /// Takes `out` out and puts `nightId` in, in one go.
    @MainActor @discardableResult
    func swap(out: String, for nightId: String, day: String) async -> Bool {
        switchToCurrentUser()
        guard let next = HallOfFame.swapping(out, for: HallOfFameMark(nightId: nightId, day: day), in: marks,
                                             limit: limit) else { return false }
        apply(next, pending: [(out, false), (nightId, true)])
        _ = await push(out, false, undo: { $0 })
        return await push(nightId, true, undo: { HallOfFame.removing(nightId, from: $0) })
    }

    /// This account's marks at once, then any waiting writes, then the server's list.
    @MainActor func load() async {
        switchToCurrentUser()
        guard let uid = currentUser() else { return }
        for (id, on) in pending.sorted(by: { $0.key < $1.key }) {
            _ = await push(id, on, undo: { $0 })
        }
        let before = changes
        guard let server = await fetch(), currentUser() == uid, changes == before else { return }
        var merged = server
        for (id, on) in pending {
            merged = HallOfFame.removing(id, from: merged)
            if on, let local = marks.first(where: { $0.nightId.lowercased() == id }) { merged.append(local) }
        }
        apply(merged, pending: [])
    }

    // MARK: Private

    /// Sends one change. A night not on the server yet (or a server without the column) keeps
    /// it waiting; a failed request keeps it waiting too. Only the server's "full" undoes it.
    @MainActor private func push(_ nightId: String, _ on: Bool, undo: ([HallOfFameMark]) -> [HallOfFameMark]) async -> Bool {
        let key = nightId.lowercased()
        let result: HallOfFameWrite
        do {
            result = try await write(nightId, on)
        } catch {
            return true
        }
        changes += 1
        switch result {
        case .saved:
            if pending[key] == on { pending[key] = nil; save() }
            return true
        case .notOnServer:
            return true
        case .full:
            pending[key] = nil
            apply(undo(marks), pending: [])
            return false
        }
    }

    @MainActor private func apply(_ next: [HallOfFameMark], pending changes: [(String, Bool)]) {
        marks = next
        self.changes += 1
        for (id, on) in changes { pending[id.lowercased()] = on }
        save()
    }

    @MainActor private func save() {
        guard let uid = loadedFor, let data = try? JSONEncoder().encode(Saved(marks: marks, pending: pending)) else { return }
        defaults.set(data, forKey: Self.cacheKey(uid))
    }

    @MainActor private func switchToCurrentUser() {
        let uid = currentUser()
        guard loadedFor != uid else { return }
        loadedFor = uid
        guard let uid, let data = defaults.data(forKey: Self.cacheKey(uid)),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            marks = []
            pending = [:]
            return
        }
        marks = saved.marks
        pending = saved.pending
    }

    #if DEBUG
    /// Screenshot screens only: these marks, nothing loads or saves.
    @MainActor func setForScreenshots(_ marks: [HallOfFameMark]) {
        loadedFor = currentUser()
        self.marks = marks
        pending = [:]
        fetch = { nil }
        write = { _, _ in .saved }
    }
    #endif
}
