import Foundation

/// Keeps the last answer to a costly question and what it was asked with, so a screen that redraws
/// many times a second (a sheet under a finger, a word being typed) works it out once.
///
/// Used from one thread, like the view that owns it.
public final class LastAnswer<Key: Equatable, Value> {
    private var kept: (key: Key, value: Value)?
    /// How many times the answer was worked out (tests).
    public private(set) var builds = 0

    public init() {}

    /// The kept answer when `key` is the one it was asked with; otherwise `make`'s, which is kept.
    public func value(for key: Key, _ make: () -> Value) -> Value {
        if let kept, kept.key == key { return kept.value }
        let value = make()
        kept = (key, value)
        builds += 1
        return value
    }
}
