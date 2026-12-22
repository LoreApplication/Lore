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
    /// Counts `set` calls and saves that ended, so a `load` that started before one doesn't undo it.
    private var changes = 0
    /// One save at a time, the latest choice last, and a failed one back to what the server has.
    private var sync = LatestValueSync(true)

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
        sync.loaded(fresh)
        shown = sync.shown
        defaults.set(fresh, forKey: Self.cacheKey(uid))
    }

    /// Shows the change straight away and saves it. On a failure it goes back and the sentence to
    /// show is returned. Tapped again while a save is out, that save sends the newer choice when it
    /// ends: two at once could land in either order.
    @MainActor @discardableResult
    func set(_ value: Bool) async -> String? {
        guard let uid = currentUser() else { return ProfileShelf.saveFailed }
        switchTo(uid)
        guard value != shown else { return nil }
        changes += 1
        let first = sync.want(value)
        shown = sync.shown
        guard var sending = first else { return nil }
        while true {
            var saved = false
            do {
                _ = try await write(sending)
                saved = true
                defaults.set(sending, forKey: Self.cacheKey(uid))
            } catch { /* `finish` goes back to what the server has */ }
            // Another account's choice is on screen now: this one's is done with.
            guard currentUser() == uid, loadedFor == uid else { return saved ? nil : ProfileShelf.saveFailed }
            changes += 1
            let wanted = shown
            let next = sync.finish(saved: saved)
            shown = sync.shown
            guard let next else { return shown == wanted ? nil : ProfileShelf.saveFailed }
            sending = next
        }
    }

    @MainActor
    private func switchTo(_ uid: String) {
        guard loadedFor != uid else { return }
        sync = LatestValueSync((defaults.object(forKey: Self.cacheKey(uid)) as? Bool) ?? true)
        shown = sync.shown
        loadedFor = uid
    }

    #if DEBUG
    /// Screenshot screens only: nothing loads or saves.
    @MainActor
    func setForScreenshots(_ value: Bool) {
        sync = LatestValueSync(value)
        shown = value
        loadedFor = currentUser()
    }
    #endif
}
