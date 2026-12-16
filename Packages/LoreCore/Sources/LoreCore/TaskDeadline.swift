import Foundation

/// Waits for `task` to finish, for at most `seconds`. Returns true when it finished in time.
/// When time runs out, `task` is cancelled and this returns false straight away, without waiting
/// for the task to wind down: a request stuck behind something that ignores cancellation (another
/// task's result, a token refresh) can't hold the caller past the deadline.
///
/// Log out uses this so it never hangs on the push-token clean-up (BB-38).
public func awaitTask(_ task: Task<Void, Never>, within seconds: TimeInterval) async -> Bool {
    let gate = ResumeOnce()
    return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
        let timer = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled, gate.claim() else { return }
            task.cancel()
            done.resume(returning: false)
        }
        Task {
            await task.value
            timer.cancel()
            if gate.claim() { done.resume(returning: true) }
        }
    }
}

/// Lets exactly one of two racing tasks resume a continuation.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
