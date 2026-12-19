import Foundation
import LoreCore

/// Whether your #1 night shows on your profile (Profile v2's shelf, LoreApp/Views/ProfileShelf.swift).
/// The server has the real copy (`users.show_top_night`, 20261217160000_profile_shelf.sql); this
/// phone keeps the last one per account, so the profile draws right away and offline, and so a
/// hide still sticks here while the server doesn't have the column yet.
final class TopNightVisibilityStore: ObservableObject {
    static let shared = TopNightVisibilityStore()

    @Published private(set) var shown = true

    /// Where it's read and written. Tests swap these.
    var fetch: () async throws -> Bool? = { try await SupabaseAPI.shared.fetchTopNightShown() }
    /// True when the server saved it; false when it has no such column yet (kept on the phone).
    var write: (Bool) async throws -> Bool = { try await SupabaseAPI.shared.setTopNightShown($0) }
    var currentUser: () -> String? = { SupabaseAPI.shared.userId }

    private let defaults: UserDefaults
    /// The account `shown` belongs to.
    private var loadedFor: String?
    /// Counts `set` calls, so a `load` that started before one doesn't undo it.
    private var changes = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func cacheKey(_ userId: String) -> String { "lore.topNightShown.\(userId.lowercased())" }

    /// This account's last known choice at once, then the server's.
    @MainActor
    func load() async {
        guard let uid = currentUser() else {
            shown = true
            loadedFor = nil
            return
        }
        switchTo(uid)
        let changesBefore = changes
        // A hide or show tapped while this was out wins: the older answer would bring the card
        // back over a choice the server already saved.
        guard let fresh = try? await fetch(), currentUser() == uid, changes == changesBefore else { return }
        shown = fresh
        defaults.set(fresh, forKey: Self.cacheKey(uid))
    }

    /// Shows the change straight away and saves it. On a failure it goes back and the sentence to
    /// show is returned.
    @MainActor @discardableResult
    func set(_ value: Bool) async -> String? {
        guard let uid = currentUser() else { return ProfileShelf.saveFailed }
        switchTo(uid)
        guard value != shown else { return nil }
        changes += 1
        shown = value
        do {
            _ = try await write(value)
            defaults.set(value, forKey: Self.cacheKey(uid))
            return nil
        } catch {
            if currentUser() == uid { shown = !value }
            return ProfileShelf.saveFailed
        }
    }

    @MainActor
    private func switchTo(_ uid: String) {
        guard loadedFor != uid else { return }
        shown = (defaults.object(forKey: Self.cacheKey(uid)) as? Bool) ?? true
        loadedFor = uid
    }

    #if DEBUG
    /// Screenshot screens only: nothing loads or saves.
    @MainActor
    func setForScreenshots(_ value: Bool) {
        shown = value
        loadedFor = currentUser()
    }
    #endif
}
