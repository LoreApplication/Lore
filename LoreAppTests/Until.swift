import XCTest
import SwiftUI
import UIKit

/// Waits for something in the app to have happened, in place of a pause a busy Mac can outlast. Nothing is decided
/// by how long it takes: `limit` is only when to give up, and what the test asserts next then says what's missing.
@MainActor
enum Until {
    static let limit: TimeInterval = 20

    /// For a test that isn't `async`: gives the screen and the main actor's tasks their turns on the main run loop
    /// until `ready`. (From inside an `async` test the run loop can't start those tasks: use `eventually`.)
    @discardableResult
    static func spin(limit: TimeInterval = Until.limit, _ ready: @MainActor () throws -> Bool) rethrows -> Bool {
        let giveUp = Date().addingTimeInterval(limit)
        while try !ready() {
            guard Date() < giveUp else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        return true
    }

    /// For an `async` test: lets other tasks run until `ready`. It looks again at every turn at first, so a test that
    /// has to act within a short window (an Undo) gets there as soon as it can.
    @discardableResult
    static func eventually(limit: TimeInterval = Until.limit, _ ready: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if ready() { return true }
            await Task.yield()
        }
        let giveUp = Date().addingTimeInterval(limit)
        while !ready() {
            guard Date() < giveUp else { return false }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return true
    }
}

extension ScreenElements {
    /// `read`, for a screen that loads something first: `body` runs once `ready`, or when it's time to give up.
    static func read<V: View>(_ view: V, size: DynamicTypeSize = .large, height: CGFloat = 1_600,
                              once ready: @MainActor ([NSObject]) -> Bool,
                              _ body: ([NSObject]) throws -> Void) throws {
        try onScreen(view, size: size, height: height) { root in
            Until.spin { ready(elements(in: root)) }
            try body(elements(in: root))
        }
    }

    /// Waits until everything on `root` has stopped moving: the same words in the same places on two looks in a row.
    static func waitUntilStill(_ root: UIView) {
        func places() -> [String] { elements(in: root).map { "\($0.accessibilityLabel ?? "") \($0.accessibilityFrame)" } }
        var last = places()
        Until.spin {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let now = places()
            defer { last = now }
            return now == last
        }
    }
}
