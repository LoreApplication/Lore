import Foundation
import Combine
import LoreCore

// The server that Edit Night, Delete night and Leave this night write to. Tests swap in a fake.

/// The server writes Edit Night makes, and the first save of a newly logged night (`syncNight`),
/// which runs in the same queue. `SupabaseAPI` in the app; tests swap in a fake
/// (`AppModel.editNightServer`) so nothing goes over the network.
protocol EditNightServer {
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?) async throws -> [String]
    /// The same, saved as "Only me" from its first write when `onlyMe`: never public, even for a
    /// moment. Throws, and the night waits on the phone, when the server can't take it that way.
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?, onlyMe: Bool) async throws -> [String]
    /// Switches a saved night. Returns only once the server has said the row changed.
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws
    /// Nil when it can't tell.
    func nightIsPrivate(nightId: String) async -> Bool?
    func updateNight(id: String, title: String, person: String, date: String) async throws
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws
    /// The same, deleting only the stops in `removed`: one the server has that is in neither was
    /// added elsewhere, and stays.
    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws
    /// Takes the whole order every time. `SupabaseAPI` sends only the rows the server doesn't have.
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws
    func saveRankedNewStop(_ params: AddStopWithRankParams) async throws
    /// The night doesn't end at this stop any more: a new one comes after it.
    func clearStopEnd(stopId: String, nightId: String) async throws
    /// Marks matching open Want to Try rows done, as every other stop insert does.
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws
    /// After a night's save was sent again: brings the stops an earlier try left on the server up
    /// to date (`syncNight` adds stops, and never changes one already there). Never removes a stop.
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws
    /// What the server has for a night, to check a queued edit against (`EditConflict`). Nil when
    /// the night isn't there.
    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot?
}

extension SupabaseAPI: EditNightServer {}

extension EditNightServer {
    /// Tests' stand-ins that know nothing of Only me: a shared night saves as ever, an Only me one is
    /// refused, never saved shared.
    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?, onlyMe: Bool) async throws -> [String] {
        guard !onlyMe else { throw SupabaseAPI.Err.api("This server can't keep a night to Only me.") }
        return try await syncNight(id: id, title: title, person: person, date: date, score: score, bucket: bucket,
                                   rankIndex: rankIndex, stops: stops, taggedFromNightId: taggedFromNightId)
    }
    func setNightPrivate(nightId: String, _ isPrivate: Bool) async throws {
        throw SupabaseAPI.Err.api("This server can't switch a night to Only me.")
    }
    func nightIsPrivate(nightId: String) async -> Bool? { nil }
    /// Tests' stand-ins that don't look at what was removed.
    func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws {
        try await saveEditedStops(nightId: nightId, ordered: ordered)
    }
    /// Tests' stand-ins that keep no ends.
    func clearStopEnd(stopId: String, nightId: String) async throws {}
    /// Tests' stand-ins hold no stops from an earlier try.
    func refreshSavedStops(nightId: String, ordered: [SyncStop]) async throws {}
    /// Tests' stand-ins have no other device.
    func fetchEditedNight(nightId: String) async throws -> NightEditSnapshot? { nil }
}

/// Delete night and Leave this night (supabase/migrations/20261215171341_leave_delete_night.sql).
/// `SupabaseAPI` in the app; tests swap in a fake.
protocol NightExitServer {
    /// Deletes the signed-in user's own night and everything on it. Its files are removed by
    /// `removeDeletedNightFiles`, which the caller runs next.
    func deleteNight(id: String) async throws
    /// Removes the files of nights already deleted. Never throws: what is left is tried again.
    func removeDeletedNightFiles() async
    /// A night deleted here that the server couldn't be asked about: `removeDeletedNightFiles`
    /// deletes it, if it is there, on its next run.
    func deleteNightLater(id: String)
    /// Takes the signed-in user off someone else's night: their tags go, and their own night there
    /// stays but is no longer linked. Nothing but `rejoinNight` puts them back.
    func leaveNight(id: String) async throws
    /// Puts the signed-in user back on a night they left, with their tags and links as they were.
    /// False when they can't be: it is gone, private or blocked, or they were never on it. The
    /// server doesn't say which.
    func rejoinNight(id: String) async throws -> Bool
    /// The nights the signed-in user left and could rejoin now.
    func leftNights() async throws -> [LeftNightRow]
}

extension SupabaseAPI: NightExitServer {}

extension NightExitServer {
    /// Tests' stand-ins keep no list.
    func deleteNightLater(id: String) {}
}

enum NightExit: String {
    case delete, leave, rejoin

    /// Until the migration is applied.
    var notYet: String {
        switch self {
        case .delete: return "Deleting nights isn't switched on yet."
        case .leave: return "Leaving nights isn't switched on yet."
        case .rejoin: return "Rejoining nights isn't switched on yet."
        }
    }
}

/// The line shown when a night couldn't be deleted, left or rejoined. Pure, so it can be tested.
func nightExitFailureMessage(_ error: Error, _ exit: NightExit) -> String {
    if let e = error as? SupabaseAPI.Err, e.isMissingFunction { return exit.notYet }
    return plainMessage(error, fallback: "Couldn't \(exit.rawValue) this night. Try again.")
}

/// The friends' nights you left and could rejoin, for the screens that still show one.
@MainActor
final class LeftNightsStore: ObservableObject {
    static let shared = LeftNightsStore()

    @Published private(set) var nights = LeftNights()
    /// Goes up with every change made here, so a list asked for before one can't undo it.
    private var changes = 0

    /// Loads the list. Keeps what is here if the server can't say (offline, or the migration
    /// isn't applied yet).
    func refresh(server: NightExitServer = SupabaseAPI.shared) async {
        let before = changes
        guard let rows = try? await server.leftNights(), changes == before else { return }
        nights = LeftNights(rows: rows)
    }

    func left(_ nightId: String, copy: String?) {
        changes += 1
        nights.leave(nightId, copy: copy)
    }

    @discardableResult
    func rejoined(_ nightId: String) -> LeftNight? {
        changes += 1
        return nights.rejoin(nightId)
    }

    /// Log out and delete account: the next account to sign in here has left other nights.
    func removeAll() {
        changes += 1
        nights = LeftNights()
    }
}

/// Leaves a friend's night. Returns nil once the server has done it, or the line to show.
@MainActor
func leaveFriendsNight(id: String, server: NightExitServer = SupabaseAPI.shared) async -> String? {
    do {
        try await server.leaveNight(id: id)
    } catch {
        return nightExitFailureMessage(error, .leave)
    }
    // Your copy is an ordinary night of yours now, so nothing offers to compare it.
    let copy = RankedCopies.copy(of: id)
    LeftNightsStore.shared.left(id, copy: copy)
    if let copy { RankedCopies.forget(source: id, copy: copy) }
    return nil
}

/// Puts you back on a friend's night you left: Undo right after, Rejoin later. Returns nil once
/// the server has done it, or the line to show.
@MainActor
func rejoinFriendsNight(id: String, server: NightExitServer = SupabaseAPI.shared) async -> String? {
    do {
        guard try await server.rejoinNight(id: id) else { return "You can't rejoin this night right now." }
    } catch {
        return nightExitFailureMessage(error, .rejoin)
    }
    // Your own night is a copy of it again, so the two can be compared.
    if let copy = LeftNightsStore.shared.rejoined(id)?.copyIds.first {
        RankedCopies.record(source: id, copy: copy)
    }
    return nil
}
