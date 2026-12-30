import Foundation

/// One run of the same work for everyone who asks for it at once: a face on five cards downloads one
/// time. The work stops when nobody waits for it any more. Thread-safe.
public final class SharedWork<Value: Sendable>: @unchecked Sendable {
    private struct Running {
        let id: UUID
        /// What it is for, whichever key it runs under: `drop` ends it by this.
        let subject: String
        let task: Task<Value, Error>
        var waiting: Int
    }

    private let lock = NSLock()
    private var running: [String: Running] = [:]

    public init() {}

    /// How many callers wait for this now.
    public func waiting(for key: String) -> Int { lock.withLock { running[key]?.waiting ?? 0 } }

    /// `work` is handed `keep`: it runs its closure only if nothing was dropped since, so what it
    /// leaves behind can't come back after `drop`.
    public func value(_ key: String, subject: String,
                      _ work: @escaping @Sendable (_ keep: @Sendable (() -> Void) -> Void) async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let (id, task) = join(key, subject: subject, work)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            leave(key, id)
        }
    }

    private func join(_ key: String, subject: String,
                      _ work: @escaping @Sendable (_ keep: @Sendable (() -> Void) -> Void) async throws -> Value)
        -> (UUID, Task<Value, Error>) {
        lock.withLock {
            if let now = running[key] {
                running[key]?.waiting += 1
                return (now.id, now.task)
            }
            let id = UUID()
            let task = Task { [self] in
                defer { finish(key, id) }
                return try await work { write in whileRunning(key, id, write) }
            }
            running[key] = Running(id: id, subject: subject, task: task, waiting: 1)
            return (id, task)
        }
    }

    private func whileRunning(_ key: String, _ id: UUID, _ write: () -> Void) {
        lock.withLock { if running[key]?.id == id { write() } }
    }

    private func finish(_ key: String, _ id: UUID) {
        lock.withLock { if running[key]?.id == id { running[key] = nil } }
    }

    private func leave(_ key: String, _ id: UUID) {
        let ended: Task<Value, Error>? = lock.withLock {
            guard var now = running[key], now.id == id else { return nil }
            now.waiting -= 1
            running[key] = now.waiting > 0 ? now : nil
            return now.waiting > 0 ? nil : now.task
        }
        ended?.cancel()
    }

    /// Whoever waits still gets their answer, but it keeps nothing, and the next to ask starts again.
    public func drop(_ subjects: Set<String>) {
        lock.withLock { running = running.filter { !subjects.contains($0.value.subject) } }
    }

    public func dropAll() { lock.withLock { running = [:] } }
}

/// The few sizes a photo is kept at in memory. Few, so the same face on two screens is one picture,
/// and so dropping a photo can name every size of it.
public enum PhotoSize {
    /// The shorter side, in pixels.
    public static let steps = [128, 256, 512]

    /// The step that fills a square this many pixels wide. Nil: only the whole photo is sharp enough.
    public static func step(filling pixels: Double?) -> Int? {
        guard let pixels, pixels > 0 else { return nil }
        return steps.first { Double($0) >= pixels }
    }

    /// A copy at `has` does where `wants` is asked for. Nil is the whole photo.
    public static func covers(_ has: Int?, _ wants: Int?) -> Bool {
        guard let has else { return true }
        return wants.map { has >= $0 } ?? false
    }

    public static func key(_ name: String, step: Int?) -> String { step.map { "\(name)#\($0)" } ?? name }

    /// Every key a photo can be under.
    public static func allKeys(_ name: String) -> [String] { [name] + steps.map { key(name, step: $0) } }

    /// The longer side to ask for so the shorter one is still `step`. Nil when the photo is no bigger.
    public static func longerSide(width: Int, height: Int, step: Int) -> Int? {
        let short = min(width, height), long = max(width, height)
        guard short > step else { return nil }
        return Int((Double(long) * Double(step) / Double(short)).rounded(.up))
    }
}
