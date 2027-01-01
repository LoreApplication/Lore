import Foundation
import LoreCore

// Friend tags waiting to be sent.

// `SBFriend` (a followed account) lives in LoreCore (Models.swift), next to `NightTag`.

/// A `night_tags` row with the tagged account embedded.
struct SBNightTagRow: Decodable {
    let nightId: String
    let stopId: String?
    /// Who is tagged, always there. `tagged` (the `users` embed) is null for anyone but you:
    /// `users` RLS returns only your own row, so the name comes from `public_profiles`.
    var taggedUserId: String? = nil
    var tagged: SBFriend?
    enum CodingKeys: String, CodingKey {
        case tagged
        case nightId = "night_id"
        case stopId = "stop_id"
        case taggedUserId = "tagged_user_id"
    }
}

/// A friend tag waiting for its night to reach the server. `stopIndex` is the
/// stop's position in the night (its `sort_order`), nil for the whole night.
/// `stopId`, when known, is the stop's own id (made on the phone, the same as `stops.id`): the tag
/// goes to that stop even if the server still has the stops in an older order (#119).
struct PendingNightTag: Codable, Equatable {
    let taggedUserId: String
    let stopIndex: Int?
    var stopId: String? = nil

    /// On one stop rather than the whole night. Sent only after the night's stops.
    var isStopTag: Bool { stopIndex != nil || stopId != nil }
}

/// What `SupabaseAPI.sendNightTags` did with a batch of tags.
struct NightTagSendResult {
    /// The banner line when some didn't save (nil when none failed). A tag waiting for its stop
    /// to reach the server is not a failure and has no line.
    var failureLine: String? = nil
    /// Tags still to send: ones that failed, and ones whose stop isn't on the server yet.
    var left: [PendingNightTag] = []
}

/// Tags the add flow stages for a night just before `AppModel.commit`.
/// `syncNight` takes them once it has inserted that night.
final class NightTagQueue {
    static let shared = NightTagQueue()
    private init() {}

    private let lock = NSLock()
    private var pending: [String: [PendingNightTag]] = [:]

    func stage(_ tags: [PendingNightTag], nightId: String) {
        lock.lock(); defer { lock.unlock() }
        pending[nightId] = tags.isEmpty ? nil : tags
    }

    func take(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return pending.removeValue(forKey: nightId) ?? []
    }

    /// Puts back the tags of a night whose own row didn't save, keeping any staged since, for the
    /// night's next try to take.
    func requeue(_ tags: [PendingNightTag], nightId: String) {
        guard !tags.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var all = pending[nightId] ?? []
        for t in tags where !all.contains(t) { all.append(t) }
        pending[nightId] = all
    }

    /// Tags of a night that did save which didn't land with it (a failed write, or a stop not on
    /// the server yet). `syncNight` leaves them here; `AppModel` takes them (`takeLeft`) into the
    /// night's outbox record, which sends them again with the backoff.
    private var left: [String: [PendingNightTag]] = [:]

    func keepLeft(_ tags: [PendingNightTag], nightId: String) {
        guard !tags.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var all = left[nightId] ?? []
        for t in tags where !all.contains(t) { all.append(t) }
        left[nightId] = all
    }

    func takeLeft(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return left.removeValue(forKey: nightId) ?? []
    }

    /// Someone taken off the night: their tags waiting here are never sent.
    func drop(friendIds: [String], nightId: String) {
        let gone = Set(friendIds.map { $0.lowercased() })
        lock.lock(); defer { lock.unlock() }
        pending[nightId]?.removeAll { gone.contains($0.taggedUserId.lowercased()) }
        left[nightId]?.removeAll { gone.contains($0.taggedUserId.lowercased()) }
    }

    /// The night's staged tags, left in place (kept with a night that hasn't reached the server).
    func peek(nightId: String) -> [PendingNightTag] {
        lock.lock(); defer { lock.unlock() }
        return pending[nightId] ?? []
    }
}
