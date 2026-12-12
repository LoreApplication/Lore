import Foundation

// Retrying server work that failed because the phone was offline or the server was slow:
// loading the user's history, and saving nights that didn't reach the server.
// `AppModel` (RootView.swift) drives both with a `RetryLoop`.

/// Whether the signed-in user's nights have come back from the server. Kept apart from
/// "the list is empty": a new account has no nights and is `loaded`, while a phone that is
/// offline at launch has no nights yet and is not. Nothing is ranked until this is `loaded`,
/// so a night is never placed against a list that is missing the user's history.
public enum HistoryLoadState: Equatable {
    /// No load has been tried yet.
    case notLoaded
    /// A load is on its way.
    case loading
    /// The server answered. The local list now holds the user's history.
    case loaded
    /// The last load failed. `attempts` is how many in a row have failed.
    case failed(attempts: Int)

    public var isLoaded: Bool { self == .loaded }
}

/// How long to wait before the next try after `failures` failed tries in a row: `base`,
/// doubling each time, never more than `cap`. No randomness, so tests can check the exact waits.
public struct RetryBackoff: Equatable {
    public let base: TimeInterval
    public let cap: TimeInterval

    public init(base: TimeInterval = 2, cap: TimeInterval = 300) {
        self.base = max(0, base)
        self.cap = max(self.base, cap)
    }

    /// 2, 4, 8, … seconds with the defaults, then 300 seconds from the ninth failure on.
    public func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        // 2^20 is already far past any sensible cap; stop doubling there so it can't overflow.
        let doublings = min(failures - 1, 20)
        return min(cap, base * pow(2, Double(doublings)))
    }
}

/// Runs `attempt` until it reports success, waiting `backoff` between failed tries.
///
/// - `kick()` starts it, or, if it is already running, makes it try again right away: it ends a
///   wait early, and if a try is in flight it runs one more as soon as that one finishes. A kick
///   also starts the backoff over, since it means something changed (the phone reconnected, the
///   app came back to the front, there is new work).
/// - It never runs two tries at once, and it stops once a try succeeds, so it can't spin.
/// - `sleep` is how it waits. The app passes `Task.sleep`; tests pass a fake so nothing waits on
///   a real clock. A wait that throws (cancelled by `kick`) just ends early.
///
/// Its state is only touched on the main actor (every method that reads or changes it is
/// `@MainActor`); it can be created anywhere.
public final class RetryLoop {
    public typealias Sleep = (TimeInterval) async throws -> Void

    private let backoff: RetryBackoff
    private let sleep: Sleep
    private let attempt: () async -> Bool
    private var task: Task<Void, Never>? = nil
    private var wait: Task<Void, Error>? = nil
    private var again = false

    /// Failed tries in a row since the last success or kick.
    public private(set) var failures = 0
    /// Every try so far. For tests.
    public private(set) var attempts = 0
    /// Each wait asked for, in seconds, in order. For tests.
    public private(set) var waits: [TimeInterval] = []

    public init(backoff: RetryBackoff = RetryBackoff(),
                sleep: @escaping Sleep = RetryLoop.taskSleep,
                attempt: @escaping () async -> Bool) {
        self.backoff = backoff
        self.sleep = sleep
        self.attempt = attempt
    }

    /// The real wait.
    public static func taskSleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    @MainActor public var isRunning: Bool { task != nil }

    @MainActor public func kick() {
        failures = 0
        if task != nil {
            again = true
            wait?.cancel()
            return
        }
        task = Task { await self.run() }
    }

    /// Returns once the loop has stopped (its last try succeeded). For tests.
    @MainActor public func untilIdle() async {
        while let running = task { await running.value }
    }

    /// Returns once the try asked for by the last `kick()` has finished, whether it worked or not:
    /// when the loop stops, or when it starts waiting for the next try. Returns at once if nothing
    /// is running or it is only waiting. A caller can await one load without sitting out the backoff.
    @MainActor public func untilTried() async {
        guard task != nil, wait == nil || again else { return }
        await withCheckedContinuation { tried.append($0) }
    }

    private var tried: [CheckedContinuation<Void, Never>] = []

    @MainActor private func finishTry() {
        let waiting = tried
        tried = []
        waiting.forEach { $0.resume() }
    }

    @MainActor private func run() async {
        defer { finishTry() }
        while true {
            again = false
            attempts += 1
            if await attempt() {
                failures = 0
                if again { continue }
                break
            }
            failures += 1
            if again { continue }
            finishTry()
            let seconds = backoff.delay(afterFailures: failures)
            waits.append(seconds)
            let sleep = self.sleep
            let pause = Task { try await sleep(seconds) }
            wait = pause
            _ = await pause.result
            wait = nil
        }
        task = nil
    }
}

/// Turns the network's on/off reports into "the phone just came back online" moments.
/// The first report only sets the starting point: being online at launch is not a reconnect.
public struct ConnectivityTracker: Equatable {
    public private(set) var isOnline: Bool? = nil

    public init() {}

    /// Records a report. True only when it goes from offline to online.
    public mutating func update(online: Bool) -> Bool {
        defer { isOnline = online }
        return online && isOnline == false
    }
}
