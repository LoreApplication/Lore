import Foundation

/// The accounts the signed-in user has blocked, for views to watch.
///
/// `SupabaseAPI` keeps the same ids in UserDefaults, which is what its queries filter with.
/// This publishes them, so a feed or a list on screen can drop a blocked account's rows the
/// moment the block is saved. The database enforces blocks by itself (see
/// supabase/migrations/20261208091000_report_block.sql); nothing here is a security check.
@MainActor
final class BlockList: ObservableObject {
    static let shared = BlockList()

    /// Lowercased user ids.
    @Published private(set) var ids: Set<String>

    private init() {
        ids = SupabaseAPI.shared.blockedIds
    }

    func contains(_ userId: String?) -> Bool {
        guard let userId else { return false }
        return ids.contains(userId.lowercased())
    }

    /// Reloads the list from the server. On a failure (offline, or the migration isn't applied
    /// yet) the last known list stays.
    func refresh() async {
        // The saved list first: it was cleared at log out, so another account's blocks
        // never carry over while the request is in flight.
        sync()
        _ = try? await SupabaseAPI.shared.fetchBlockedIds()
        sync()
    }

    /// The blocked accounts with their names and avatars, newest block first, for the
    /// Blocked people list. Publishes the ids it learns on the way.
    func loadUsers() async throws -> [SBProfile] {
        let users = try await SupabaseAPI.shared.fetchBlockedUsers()
        sync()
        return users
    }

    /// Blocks an account, then publishes the new list. Throws one plain sentence on failure.
    func block(_ userId: String) async throws {
        try await SupabaseAPI.shared.blockUser(userId)
        sync()
        // The server drops their follow request with the block: whoever lists requests reads them again.
        NotificationCenter.default.post(name: SupabaseAPI.followRequestsChanged, object: nil)
    }

    func unblock(_ userId: String) async throws {
        try await SupabaseAPI.shared.unblockUser(userId)
        sync()
    }

    private func sync() {
        let saved = SupabaseAPI.shared.blockedIds
        guard saved != ids else { return }
        ids = saved
        ExplorePhotoIndex.shared.removePhotos(addedBy: saved)
    }
}
