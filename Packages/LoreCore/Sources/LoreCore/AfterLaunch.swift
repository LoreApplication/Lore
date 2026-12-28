import Foundation

/// What can wait as Lore opens (files to tidy up, suggestions) lets the feed's first page go first:
/// until it's in, or `longest` seconds, so none of it ever waits on a page that doesn't come.
@MainActor
public final class AfterLaunch {
    public static let shared = AfterLaunch()
    public nonisolated static let longest: TimeInterval = 3

    public private(set) var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let limit: TimeInterval

    public init(limit: TimeInterval = AfterLaunch.longest) { self.limit = limit }

    /// The first page is in, or couldn't be loaded.
    public func open() {
        isOpen = true
        let all = waiting
        waiting = []
        for one in all { one.resume() }
    }

    public func wait() async {
        guard !isOpen else { return }
        if waiting.isEmpty {
            let limit = self.limit
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                self?.open()
            }
        }
        await withCheckedContinuation { waiting.append($0) }
    }
}
