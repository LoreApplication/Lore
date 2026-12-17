import Foundation

/// What a launch `release_device_token` call (#298-10) is known to have done on the server.
///
/// It deletes a push-token row by the token alone. A sign-in can register that same token for the
/// account that just signed in, so a release that runs on the server *after* that register deletes
/// the new row, and the phone gets no pushes (#298 B1). Cancelling the request on the phone
/// doesn't recall it: once it has left the phone, the server may still run it. Only a reply from
/// the server says it is over.
public enum TokenReleaseOutcome: Equatable, Sendable {
    /// The server ran it and answered (2xx): the row, if there was one, is gone, and nothing more
    /// will happen.
    case released
    /// The server answered with an error that means it ran nothing and never will (a 4xx such as
    /// PGRST202, function not found). The row is still there.
    case refused
    /// It never left the phone (cancelled before it was sent).
    case notSent
    /// No reply that settles it: no answer at all (offline, timed out, cancelled while out), a
    /// 408, or a 5xx a gateway may send while the database is still working. It may still run on
    /// the server, and land after a later register.
    case unknown

    /// The outcome for a request that was sent, from the HTTP status of its reply. `status` is nil
    /// when no reply came.
    public init(replyStatus status: Int?) {
        guard let status else { self = .unknown; return }
        switch status {
        case 200..<300: self = .released
        case 408: self = .unknown
        case 400..<500: self = .refused
        default: self = .unknown
        }
    }

    /// True when the server may still delete the row after this.
    public var mayLandLater: Bool { self == .unknown }
}

/// The rule that closes the server side of #298 B1: a register that may have reached the server
/// before a release in doubt could still land is sent again once that release can no longer land.
/// `register_device_token` is an upsert, so sending it twice is harmless.
///
/// Times are seconds of system uptime (`ProcessInfo.systemUptime`), never the wall clock: a phone
/// clock that is set back or forward can't shorten the wait. Uptime doesn't count time the phone
/// sleeps, so on a phone that slept the real wait is only ever longer, which is the safe side.
public enum LateTokenRelease {
    /// How long after the phone stops waiting for a release it is still treated as possibly landing.
    /// Once a request has left the phone it reaches the database within seconds or not at all; 30 s
    /// is well past that, and the cost of being generous is one extra upsert.
    public static let settle: TimeInterval = 30

    /// When a release the phone stopped waiting for at `stoppedAt` can no longer land, with an
    /// earlier deadline (`current`) kept if it is later.
    public static func deadline(stoppedWaitingAt stoppedAt: TimeInterval, settle: TimeInterval = settle,
                                current: TimeInterval?) -> TimeInterval {
        max(current ?? -.infinity, stoppedAt + settle)
    }

    /// True when a register that started at `startedAt` and succeeded must be sent again at
    /// `deadline`: the release may have landed after it. A register that started at or after the
    /// deadline came after any late release, so it stands.
    public static func needsSecondRegister(registerStartedAt startedAt: TimeInterval,
                                           deadline: TimeInterval?) -> Bool {
        guard let deadline else { return false }
        return startedAt < deadline
    }
}
