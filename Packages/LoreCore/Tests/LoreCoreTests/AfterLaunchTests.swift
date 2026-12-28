import XCTest
@testable import LoreCore

@MainActor
final class AfterLaunchTests: XCTestCase {
    func testWhatWaitsGoesWhenTheFirstPageIsIn() async {
        let gate = AfterLaunch(limit: 60)
        var done = 0
        let tasks = (0..<2).map { _ in Task { await gate.wait(); done += 1 } }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(done, 0)
        gate.open()
        gate.open()
        for task in tasks { await task.value }
        XCTAssertEqual(done, 2)
        await gate.wait()
        XCTAssertTrue(gate.isOpen, "and nothing waits after that")
    }

    func testItGoesAnywayWhenThePageNeverComes() async {
        let gate = AfterLaunch(limit: 0.02)
        await gate.wait()
        XCTAssertTrue(gate.isOpen)
    }
}
