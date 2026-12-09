import XCTest
@testable import LoreCore

/// Server writes from Edit Night and re-rank go through `SerialTaskQueue`.
/// Before the fix, each re-rank awaited the same Edit Night task, so two re-ranks finished
/// during a slow save could send their rank rows in either order, and the older rows could
/// overwrite the newer ones.
final class SerialTaskQueueTests: XCTestCase {

    private actor Log {
        var entries: [String] = []
        func add(_ s: String) { entries.append(s) }
    }

    func testJobsRunInOrderEvenWhenAnEarlierOneIsSlower() async {
        let queue = SerialTaskQueue()
        let log = Log()
        queue.enqueue {
            await log.add("edit start")
            try? await Task.sleep(nanoseconds: 80_000_000)
            await log.add("edit end")
        }
        queue.enqueue { await log.add("rerank 1") }
        queue.enqueue { await log.add("rerank 2") }
        let last = queue.enqueue { await log.add("rerank 3") }
        await last.value
        let entries = await log.entries
        XCTAssertEqual(entries, ["edit start", "edit end", "rerank 1", "rerank 2", "rerank 3"])
    }

    func testNextJobWaitsForTheWholePreviousJob() async {
        let queue = SerialTaskQueue()
        let log = Log()
        queue.enqueue {
            for i in 0..<3 {
                try? await Task.sleep(nanoseconds: 10_000_000)
                await log.add("first \(i)")
            }
        }
        let second = queue.enqueue { await log.add("second") }
        await second.value
        let entries = await log.entries
        XCTAssertEqual(entries, ["first 0", "first 1", "first 2", "second"])
    }

    func testJobAddedAfterTheQueueEmptiesStillRuns() async {
        let queue = SerialTaskQueue()
        let log = Log()
        await queue.enqueue { await log.add("a") }.value
        await queue.enqueue { await log.add("b") }.value
        let entries = await log.entries
        XCTAssertEqual(entries, ["a", "b"])
    }
}
