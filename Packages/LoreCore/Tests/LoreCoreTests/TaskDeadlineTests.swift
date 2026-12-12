import XCTest
@testable import LoreCore

/// `awaitTask(_:within:)`: log out waits for the push-token clean-up, but never past a deadline (BB-38).
final class TaskDeadlineTests: XCTestCase {

    func testTaskThatFinishesInTimeReturnsTrue() async {
        let task = Task<Void, Never> { _ = try? await Task.sleep(nanoseconds: 20_000_000) }
        let finished = await awaitTask(task, within: 5)
        XCTAssertTrue(finished)
        XCTAssertFalse(task.isCancelled)
    }

    func testAlreadyFinishedTaskReturnsTrue() async {
        let task = Task<Void, Never> {}
        await task.value
        let finished = await awaitTask(task, within: 1)
        XCTAssertTrue(finished)
    }

    func testSlowTaskIsCancelledAtTheDeadline() async {
        let task = Task<Void, Never> { _ = try? await Task.sleep(nanoseconds: 10_000_000_000) }
        let started = Date()
        let finished = await awaitTask(task, within: 0.1)
        XCTAssertFalse(finished)
        XCTAssertTrue(task.isCancelled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    /// A task that ignores cancellation (it waits on another task's result) still doesn't hold
    /// the caller past the deadline.
    func testReturnsAtTheDeadlineEvenWhenTheTaskIgnoresCancellation() async {
        let blocker = Task<Void, Never> { _ = try? await Task.sleep(nanoseconds: 3_000_000_000) }
        let task = Task<Void, Never> { await blocker.value }
        let started = Date()
        let finished = await awaitTask(task, within: 0.1)
        XCTAssertFalse(finished)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        blocker.cancel()
    }
}
