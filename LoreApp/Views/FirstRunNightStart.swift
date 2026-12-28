import Foundation
import LoreCore

// The night first, for someone a friend's night brought (LoreCore's `NightFirst`): what this phone keeps
// about it, and the look that decides whether there's a night to open. RootView does the opening.

/// First run got under way for this account on this phone, and the friend's night it began with, if any.
/// Kept, so closing Lore at the night, or partway through the steps, goes on with the steps.
struct FirstRunBegan {
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }
    private var key: String? { userId().map { "lore.firstRunBegan.\($0.lowercased())" } }

    var hasBegun: Bool { key.map { defaults.object(forKey: $0) != nil } ?? false }
    /// The night they saw first, "yyyy-MM-dd".
    var seenNight: String? {
        key.flatMap { defaults.string(forKey: $0) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `night`: the date of the friend's night that's up. Nil: the steps are up. Never takes a date back.
    func begin(night: String? = nil) {
        guard let key, night != nil || !hasBegun else { return }
        defaults.set(night ?? "", forKey: key)
    }
}

/// Whether the night a link asked for can be opened now.
enum FirstRunNightLook: Equatable {
    case there(date: String)
    /// The server answered, and there's nothing they may see.
    case gone
    /// No answer, or none in time.
    case couldNotAsk

    static func at(_ id: String, wait: UInt64 = 5_000_000_000,
                   fetch: @escaping @Sendable (String) async throws -> LinkedNight? = {
                       try await SupabaseAPI.shared.fetchLinkedNight(id: $0)
                   }) async -> FirstRunNightLook {
        await withTaskGroup(of: FirstRunNightLook.self) { group in
            group.addTask {
                do {
                    guard let night = try await fetch(id) else { return .gone }
                    return .there(date: night.date)
                } catch { return .couldNotAsk }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: wait)
                return .couldNotAsk
            }
            let first = await group.next() ?? .couldNotAsk
            group.cancelAll()
            return first
        }
    }
}
