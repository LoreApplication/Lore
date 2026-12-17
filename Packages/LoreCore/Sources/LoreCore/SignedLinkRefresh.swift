import Foundation

/// When a screen showing night photos signs its links again.
///
/// Signed links stop working after an hour. A screen that stays open reloads them on a timer
/// (`SupabaseAPI.signedURLRefreshInterval`), and two things bring that reload forward:
/// - the sign call itself failed (offline, a server error), so the next try comes after
///   `retryAfterFailure` instead of the full interval;
/// - a photo on screen didn't load from its link (it ran out, or the bucket refused a public
///   link). That reloads straight away, but no more than once per `minGapAfterImageFailure`,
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

    /// Whether `url` is a night photo or share card link from our own project, signed or public,
    /// so signing it again could make it load. Anything else (an avatar, another host, a photo
    /// on the phone) isn't.
    public static func isResignable(_ url: String, base: String) -> Bool {
        guard url.hasPrefix(base + "/storage/v1/object/") else { return false }
        for bucket in ["night-photos", "night-cards"] {
            for kind in ["sign", "public"] where url.hasPrefix("\(base)/storage/v1/object/\(kind)/\(bucket)/") {
                return true
            }
        }
        return false
    }
}
