import Foundation

/// When a screen showing night photos signs its links again.
///
/// Signed links stop working after an hour. A screen that stays open reloads them on a timer
/// (`SupabaseAPI.signedURLRefreshInterval`), and two things bring that reload forward:
/// - the sign call itself failed (offline, a server error), so the next try comes after
///   `retryAfterFailure` instead of the full interval;
/// - a photo on screen didn't load from its link (it ran out, or it couldn't be signed and isn't
///   on this phone). That reloads straight away, but no more than once per `minGapAfterImageFailure`,
///   so a photo that can never load (deleted) can't set off a loop of reloads.
public enum SignedLinkRefresh {
    /// How soon a screen tries again after its links couldn't be signed.
    public static let retryAfterFailure: TimeInterval = 60
    /// The least time between a screen's last load and a reload set off by a photo that didn't load.
    public static let minGapAfterImageFailure: TimeInterval = 60

    /// How long to wait before the next reload: the normal interval, or the short retry when
    /// signing failed during the last one.
    public static func nextReload(every interval: TimeInterval, signFailed: Bool,
                                  retry: TimeInterval = retryAfterFailure) -> TimeInterval {
        signFailed ? min(interval, retry) : interval
    }

    /// Whether a photo that didn't load should reload the screen's links now.
    public static func reloadsForFailedImage(lastLoadStarted: Date, now: Date,
                                             minGap: TimeInterval = minGapAfterImageFailure) -> Bool {
        now.timeIntervalSince(lastLoadStarted) >= minGap
    }

    /// Whether `url` is a night photo or share card link from our own project, signed or not,
    /// so signing it again could make it load. Anything else (an avatar, another host, a photo
    /// on the phone) isn't.
    public static func isResignable(_ url: String, base: String) -> Bool {
        guard url.hasPrefix(base + "/storage/v1/object/") else { return false }
        for bucket in StorageObjectRef.privateBuckets {
            for kind in ["sign", "public", "authenticated"] where url.hasPrefix("\(base)/storage/v1/object/\(kind)/\(bucket)/") {
                return true
            }
        }
        return false
    }
}

/// What signing a screen's photo links again gave: a new link for some, a refusal for others.
///
/// Storage refuses a photo that is gone, or that this person may no longer see (the night went
/// private, a block, an unfollow). Those come off the screen. A link nothing was said about (a
/// photo on the phone, a card that arrived meanwhile) stays as it is.
public struct SignedPhotoLinks: Equatable, Sendable {
    /// Old link -> new link.
    public let fresh: [String: String]
    /// Links Storage wouldn't sign again.
    public let refused: Set<String>

    public init(fresh: [String: String] = [:], refused: Set<String> = []) {
        self.fresh = fresh
        self.refused = refused
    }

    /// The answer for the links in `asked`. One of our own links (`SignedLinkRefresh.isResignable`)
    /// that has none in `fresh` was refused.
    public init(asked: [String], fresh: [String: String], base: String) {
        self.init(fresh: fresh, refused: Set(asked.filter {
            fresh[$0] == nil && SignedLinkRefresh.isResignable($0, base: base)
        }))
    }

    /// The link to show in place of `old`, or nil when the photo comes off.
    public func link(for old: String) -> String? {
        if let new = fresh[old] { return new }
        return refused.contains(old) ? nil : old
    }

    /// The same for a list, in order.
    public func links(for old: [String]) -> [String] { old.compactMap { link(for: $0) } }
}
