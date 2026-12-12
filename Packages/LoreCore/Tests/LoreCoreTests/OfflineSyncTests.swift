import XCTest
@testable import LoreCore

/// Retry timing for the history load and for nights waiting to reach the server.
/// No test waits on a real clock: every `sleep` is a fake. Ported from PR #119.
@MainActor
final class OfflineSyncTests: XCTestCase {

    // MARK: HistoryLoadState

    func testOnlyLoadedCountsAsLoaded() {
        XCTAssertTrue(HistoryLoadState.loaded.isLoaded)
        XCTAssertFalse(HistoryLoadState.notLoaded.isLoaded)
        XCTAssertFalse(HistoryLoadState.loading.isLoaded)
        XCTAssertFalse(HistoryLoadState.failed(attempts: 3).isLoaded)
    }

    // MARK: RetryBackoff

    func testBackoffDoublesFromBaseAndStopsAtTheCap() {
        let b = RetryBackoff(base: 2, cap: 300)
        XCTAssertEqual(b.delay(afterFailures: 0), 0)
        XCTAssertEqual((1...9).map { b.delay(afterFailures: $0) }, [2, 4, 8, 16, 32, 64, 128, 256, 300])
        XCTAssertEqual(b.delay(afterFailures: 10_000), 300, "a long outage stays at the cap and can't overflow")
    }

    // MARK: RetryLoop

    func testFailedTriesWaitLongerEachTimeThenStopOnSuccess() async {
        var results = [false, false, false, false, false, true]
        let loop = RetryLoop(backoff: RetryBackoff(base: 1, cap: 10), sleep: { _ in }) {
            results.removeFirst()
        }
        loop.kick()
        await loop.untilIdle()
        XCTAssertEqual(loop.attempts, 6)
        XCTAssertEqual(loop.waits, [1, 2, 4, 8, 10])
        XCTAssertFalse(loop.isRunning)
        XCTAssertEqual(loop.failures, 0)
    }

    func testASuccessfulTryDoesNotRunAgain() async {
        let loop = RetryLoop(sleep: { _ in XCTFail("no wait after a success") }) { true }
        loop.kick()
        await loop.untilIdle()
        XCTAssertEqual(loop.attempts, 1)
        XCTAssertEqual(loop.waits, [])
    }

    /// Reconnecting mid-wait: the try runs now instead of after the rest of the wait.
    func testKickDuringAWaitTriesAgainRightAway() async {
        var results = [false, true]
        // A wait that only ends when cancelled (or after a minute, which would fail the test's timing).
        let loop = RetryLoop(backoff: RetryBackoff(base: 60, cap: 60),
                             sleep: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) }) {
            results.removeFirst()
        }
        loop.kick()
        await waitUntil { loop.waits.count == 1 }
        XCTAssertEqual(loop.attempts, 1)
        let started = Date()
        loop.kick()
        await loop.untilIdle()
        XCTAssertEqual(loop.attempts, 2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "the 60 s wait was cut short")
    }

    /// A kick while a try is still running (it started before the phone reconnected) makes one
    /// more try straight after it, with no wait, and never two at once.
    func testKickDuringATryRunsOneMoreWithoutWaiting() async {
        let gate = Gate()
        var running = 0
        var maxRunning = 0
        var results = [false, true]
        let loop = RetryLoop(sleep: { _ in XCTFail("should retry at once, not wait") }) {
            running += 1
            maxRunning = max(maxRunning, running)
            if results.count == 2 { await gate.wait() }
            running -= 1
            return results.removeFirst()
        }
        loop.kick()
        await waitUntil { gate.isWaiting }
        loop.kick()
        gate.open()
        await loop.untilIdle()
        XCTAssertEqual(loop.attempts, 2)
        XCTAssertEqual(maxRunning, 1)
        XCTAssertEqual(loop.waits, [])
    }

    func testAKickStartsTheBackoffOver() async {
        var results = [false, false, true, false, true]
        let loop = RetryLoop(backoff: RetryBackoff(base: 2, cap: 300), sleep: { _ in }) {
            results.removeFirst()
        }
        loop.kick()
        await loop.untilIdle()
        loop.kick()
        await loop.untilIdle()
        XCTAssertEqual(loop.waits, [2, 4, 2])
    }

    /// Waiting for a try ends when it fails, without sitting out the backoff, and a kick during the
    /// wait can be waited for too.
    func testUntilTriedReturnsWhenATryFailsNotAfterTheWait() async {
        var results = [false, false, true]
        let loop = RetryLoop(backoff: RetryBackoff(base: 60, cap: 60),
                             sleep: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) }) {
            results.removeFirst()
        }
        await loop.untilTried()
        XCTAssertEqual(loop.attempts, 0, "nothing asked for: returns at once")

        let started = Date()
        loop.kick()
        await loop.untilTried()
        XCTAssertEqual(loop.attempts, 1)
        XCTAssertTrue(loop.isRunning, "still waiting to try again")
        await loop.untilTried()
        XCTAssertEqual(loop.attempts, 1, "only waiting: returns at once")

        loop.kick()
        await loop.untilTried()
        XCTAssertEqual(loop.attempts, 2)
        loop.kick()
        await loop.untilTried()
        XCTAssertEqual(loop.attempts, 3)
        XCTAssertFalse(loop.isRunning)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    // MARK: ConnectivityTracker

    func testOnlyOfflineToOnlineCountsAsAReconnect() {
        var t = ConnectivityTracker()
        XCTAssertFalse(t.update(online: true), "online at launch is not a reconnect")
        XCTAssertFalse(t.update(online: true))
        XCTAssertFalse(t.update(online: false))
        XCTAssertFalse(t.update(online: false))
        XCTAssertTrue(t.update(online: true))
        XCTAssertFalse(t.update(online: true))

        var startsOffline = ConnectivityTracker()
        XCTAssertFalse(startsOffline.update(online: false))
        XCTAssertTrue(startsOffline.update(online: true))
    }

    // MARK: Helpers

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("condition never became true", file: file, line: line)
    }
}

/// Holds a try open until the test lets it finish.
@MainActor
private final class Gate {
    private var continuation: CheckedContinuation<Void, Never>? = nil
    private(set) var isWaiting = false

    func wait() async {
        await withCheckedContinuation { c in
            continuation = c
            isWaiting = true
        }
    }

    func open() {
        continuation?.resume()
        continuation = nil
    }
}
