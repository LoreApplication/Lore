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
    /// Nights with a write out. A tap meanwhile only changes `pending`; the write out sends it next.
    private var sending: Set<String> = []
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
        return await push(nightId, true)
    }

    @MainActor func unmark(nightId: String) async {
        switchToCurrentUser()
        apply(HallOfFame.removing(nightId, from: marks), pending: [(nightId, false)])
        _ = await push(nightId, false)
    }

    /// The night was deleted: its mark goes, and so does one waiting to be sent, so it doesn't use up
    /// one of its year's spots. Nothing is sent: on the server the mark went with the night.
    @MainActor func forget(nightId: String) {
        switchToCurrentUser()
        let key = nightId.lowercased()
        guard pending[key] != nil || HallOfFame.isMarked(nightId, in: marks) else { return }
        pending[key] = nil
        apply(HallOfFame.removing(nightId, from: marks), pending: [])
    }

    /// The night's date was changed: its mark counts for the new date's year, here at once as on the
    /// server. Without this, New Year's Eve logged as January 1 and put right stayed out of its own
    /// year's pack, and still used up one of the new year's spots.
    @MainActor func dateChanged(nightId: String, day: String) {
        switchToCurrentUser()
        guard let i = marks.firstIndex(where: { $0.nightId.lowercased() == nightId.lowercased() }),
              marks[i].day != day else { return }
        var next = marks
        next[i] = HallOfFameMark(nightId: marks[i].nightId, day: day)
        apply(next, pending: [])
    }

    /// "Take out" on the swap list. True when that made room: the night went in. A year can hold more
    /// than the limit (a night's date was changed into it), and then one more has to go first: `out`
    /// is taken out all the same and the list stays up.
    @MainActor
    func takeOut(_ out: String, toFit nightId: String, day: String, then: @escaping (Bool) -> Void = { _ in }) -> Bool {
        switchToCurrentUser()
        guard HallOfFame.swapping(out, for: HallOfFameMark(nightId: nightId, day: day), in: marks, limit: limit) != nil else {
            Task { await unmark(nightId: out) }
            return false
        }
        Task { then(await swap(out: out, for: nightId, day: day)) }
        return true
    }

    /// Takes `out` out and puts `nightId` in, in one go.
    @MainActor @discardableResult
    func swap(out: String, for nightId: String, day: String) async -> Bool {
        switchToCurrentUser()
        guard let next = HallOfFame.swapping(out, for: HallOfFameMark(nightId: nightId, day: day), in: marks,
                                             limit: limit) else { return false }
        apply(next, pending: [(out, false), (nightId, true)])
        _ = await push(out, false)
        // Still in on the server (offline, say): the year is full there, and the new one would be
        // refused and taken back off. Both wait, and `load` sends the removal first.
        guard pending[out.lowercased()] == nil else { return true }
        return await push(nightId, true)
    }

    /// This account's marks at once, then any waiting writes, then the server's list.
    @MainActor func load() async {
        switchToCurrentUser()
        guard let uid = currentUser() else { return }
        for (id, on) in removalsFirst(pending) {
            guard currentUser() == uid, loadedFor == uid else { return }
            // An add waits for a removal that hasn't gone: its year may only be full because of it.
            if on, pending.values.contains(false) { break }
            guard pending[id] == on else { continue }
            _ = await push(id, on)
        }
        let before = changes
        guard let server = await fetch(), currentUser() == uid, loadedFor == uid, changes == before else { return }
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
    @MainActor private func push(_ nightId: String, _ on: Bool) async -> Bool {
        let key = nightId.lowercased()
        let uid = loadedFor
        // One write per night at a time: two could land in either order.
        guard sending.insert(key).inserted else { return true }
        defer { sending.remove(key) }
        var on = on
        while true {
            let result: HallOfFameWrite
            do {
                result = try await write(nightId, on)
            } catch {
                return true
            }
            // Someone else signed in meanwhile: what waits here is theirs now. This one still waits
            // in its own account's copy, and goes again with its next load.
            guard loadedFor == uid, currentUser() == uid else { return true }
            changes += 1
            switch result {
            case .saved:
                if pending[key] == on { pending[key] = nil; save() }
                // Changed while this was out: the newest goes now.
                guard let newer = pending[key] else { return true }
                on = newer
            case .notOnServer:
                // Nothing there to take out of it.
                if !on, pending[key] == false { pending[key] = nil; save() }
                return true
            case .full:
                let stillWanted = pending[key] != false
                pending[key] = nil
                guard stillWanted else { save(); return true }
                apply(HallOfFame.removing(nightId, from: marks), pending: [])
                return false
            }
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
