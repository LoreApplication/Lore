import Foundation

/// Runs async jobs one at a time, in the order they were added. Each job starts only after
/// the job before it has finished, so a later write can't land before an earlier one.
///
/// Several tasks awaiting the same earlier task are not resumed in any set order, and two
/// jobs that run at once interleave their requests. Chaining each job onto the last one
/// avoids both.
///
/// Not thread-safe: add jobs from one thread (the app adds them on the main thread).
public final class SerialTaskQueue {
    private var last: Task<Void, Never>? = nil

    public init() {}

    /// Adds `job` to the end of the queue. The returned task finishes when `job` has run.
    @discardableResult
    public func enqueue(_ job: @escaping () async -> Void) -> Task<Void, Never> {
        let previous = last
        let task = Task {
            await previous?.value
            await job()
        }
        last = task
        return task
    }
}
