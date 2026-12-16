import Foundation

// "Rank it too" copies: which of your nights you ranked from a friend's night.
// The server (`nights.tagged_from_night_id` on your own nights) is the source of truth.
// The app keeps a cache (original night id -> your copy's id) so the right button shows
// before anything loads.

/// One of your nights as loaded from the server, with the friend's night it was ranked from.
public struct RankedCopyLink: Equatable {
    public let nightId: String
    /// Nil for your own nights, and for copies whose original was deleted (the FK sets it to null).
    public let taggedFromNightId: String?

    public init(nightId: String, taggedFromNightId: String?) {
        self.nightId = nightId
        self.taggedFromNightId = taggedFromNightId
    }
}

/// The cache rebuilt from the server: original night id -> your copy's id, all lowercased.
/// - `serverNights`: every night of yours the server returned, oldest first. When two copies
///   link to the same original, the one already cached wins, else the oldest.
/// - `cached`: the cache as it was.
/// - `keepCopies`: copies saved, or still saving, in this run. The fetch may predate them,
///   so their cached links are kept. Every other cached link the server doesn't confirm is
///   dropped (a copy deleted elsewhere, or one that never saved).
public func refreshedRankedCopies(cached: [String: String], serverNights: [RankedCopyLink],
                                  keepCopies: Set<String> = []) -> [String: String] {
    let cache = Dictionary(cached.map { ($0.key.lowercased(), $0.value.lowercased()) },
                           uniquingKeysWith: { first, _ in first })
    let keep = Set(keepCopies.map { $0.lowercased() })
    let serverIds = Set(serverNights.map { $0.nightId.lowercased() })
    var out: [String: String] = [:]
    for night in serverNights {
        guard let source = night.taggedFromNightId?.lowercased(), !source.isEmpty else { continue }
        let copy = night.nightId.lowercased()
        if out[source] == nil || cache[source] == copy { out[source] = copy }
    }
    for (source, copy) in cache where out[source] == nil && keep.contains(copy) && !serverIds.contains(copy) {
        out[source] = copy
    }
    return out
}

/// What `compare_night` said about your copy of a friend's night.
public enum RankTooLookup: Equatable {
    /// The server returned your copy.
    case found(copyId: String)
    /// The server answered, and you have no copy there.
    case notFound
    /// The call failed (offline, server error): unknown.
    case failed
}

/// What "Rank it too" does.
public enum RankTooAction: Equatable {
    /// You already ranked it: open the comparison.
    case compare
    /// Rank it as your own night.
    case rank
    /// Couldn't tell whether you already ranked it. Opening a new ranking could make a
    /// duplicate copy, so say so instead.
    case cantCheck
}

/// `knownCopy` is your copy from the cache, which load fills from the server.
public func rankTooAction(lookup: RankTooLookup, knownCopy: String?) -> RankTooAction {
    switch lookup {
    case .found: return .compare
    case .notFound: return knownCopy == nil ? .rank : .compare
    case .failed: return knownCopy == nil ? .cantCheck : .compare
    }
}

/// Shown when "Rank it too" can't check for an existing copy.
public let rankTooCantCheckMessage = "Couldn't check if you've ranked this yet. Try again."
