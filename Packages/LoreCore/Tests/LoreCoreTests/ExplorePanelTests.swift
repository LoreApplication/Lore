import XCTest
@testable import LoreCore

/// Explore's pull-up panel (Noah, Dec 23: "when you scroll up it should take up the whole screen
/// … it's just very buggy").
final class ExplorePanelTests: XCTestCase {
    private typealias Move = ExplorePanelRules.Move
    private let browse = ExplorePanelBounds(low: 215, full: 600, ceiling: 600, approach: 160, closes: false)
    private let night = ExplorePanelBounds(low: 260, full: 260, ceiling: 600, approach: 160, closes: true)

    // MARK: One finger

    func testThePanelFollowsTheFingerPointForPoint() {
        XCTAssertEqual(ExplorePanelRules.move(Move(height: 215, offset: 0), dy: -100, full: 600), Move(height: 315, offset: 0))
        XCTAssertEqual(ExplorePanelRules.move(Move(height: 315, offset: 0), dy: 40, full: 600), Move(height: 275, offset: 0))
    }

    func testGoingUpThePanelFillsTheScreenThenTheListScrolls() {
        XCTAssertEqual(ExplorePanelRules.move(Move(height: 580, offset: 0), dy: -50, full: 600), Move(height: 600, offset: 30))
        XCTAssertEqual(ExplorePanelRules.move(Move(height: 600, offset: 30), dy: -50, full: 600), Move(height: 600, offset: 80))
    }

    func testGoingDownTheListReachesItsTopThenThePanelLowers() {
        XCTAssertEqual(ExplorePanelRules.move(Move(height: 600, offset: 80), dy: 50, full: 600), Move(height: 600, offset: 30))
        XCTAssertEqual(ExplorePanelRules.move(Move(height: 600, offset: 30), dy: 50, full: 600), Move(height: 580, offset: 0))
    }

    /// There and back again ends where it began, however the moves are cut up.
    func testNothingIsLostAtTheHandover() {
        var m = Move(height: 215, offset: 0)
        for dy in [-200.0, -150, -90, -37, 37, 90, 150, 200] { m = ExplorePanelRules.move(m, dy: dy, full: 600) }
        XCTAssertEqual(m.height, 215, accuracy: 0.001)
        XCTAssertEqual(m.offset, 0, accuracy: 0.001)
    }

    // MARK: Past its place

    func testPullingTheLowPanelDownGivesALittleAndNoMore() {
        XCTAssertEqual(ExplorePanelRules.shown(300, bounds: browse), 300)
        let near = ExplorePanelRules.shown(205, bounds: browse)
        XCTAssertLessThan(near, 215)
        XCTAssertGreaterThan(near, 205)
        XCTAssertGreaterThan(ExplorePanelRules.shown(-2000, bounds: browse), 215 - ExplorePanelRules.give)
    }

    func testPickingItUpMidPullDoesNotJump() {
        for asked in [100.0, 190, 215, 400] {
            let shown = ExplorePanelRules.shown(asked, bounds: browse)
            XCTAssertEqual(ExplorePanelRules.asked(shown, bounds: browse), asked, accuracy: 0.001)
        }
    }

    func testAnOpenNightFollowsTheFingerDown() {
        XCTAssertEqual(ExplorePanelRules.shown(120, bounds: night), 120)
        XCTAssertEqual(ExplorePanelRules.shown(-10, bounds: night), 0)
    }

    // MARK: Letting go

    func testAFlickDecides() {
        XCTAssertEqual(ExplorePanelRules.settles(height: 240, velocity: 800, low: 215, full: 600), .full)
        XCTAssertEqual(ExplorePanelRules.settles(height: 580, velocity: -800, low: 215, full: 600), .low)
    }

    func testASlowDragGoesToTheNearerPlace() {
        XCTAssertEqual(ExplorePanelRules.settles(height: 300, velocity: 50, low: 215, full: 600), .low)
        XCTAssertEqual(ExplorePanelRules.settles(height: 500, velocity: -50, low: 215, full: 600), .full)
    }

    func testFlickingTheListDownAtTheTopLeavesThePanelUp() {
        XCTAssertEqual(ExplorePanelRules.settles(height: 600, velocity: -2000, low: 215, full: 600), .full)
    }

    func testAnOpenNightClosesOnAPullOrAFlickDown() {
        XCTAssertFalse(ExplorePanelRules.closes(height: 240, velocity: 0, low: 260))
        XCTAssertTrue(ExplorePanelRules.closes(height: 190, velocity: 0, low: 260))
        XCTAssertTrue(ExplorePanelRules.closes(height: 240, velocity: -500, low: 260))
        XCTAssertFalse(ExplorePanelRules.closes(height: 190, velocity: 500, low: 260), "flicked back up")
    }

    // MARK: The spring

    private func run(_ spring: inout ExplorePanelSpring, to target: Double, seconds: Double = 2) -> [Double] {
        var seen: [Double] = []
        for _ in 0..<Int(seconds * 120) {
            let there = spring.advance(to: target, dt: 1 / 120)
            seen.append(spring.position)
            if there { break }
        }
        return seen
    }

    func testTheSpringArrivesSmoothlyAndNeverPassesItsPlace() {
        for velocity in [0.0, 900, 6000, -900] {
            var spring = ExplorePanelSpring(position: 315, velocity: velocity)
            let seen = run(&spring, to: 600)
            XCTAssertEqual(spring.position, 600, "velocity \(velocity)")
            XCTAssertLessThanOrEqual(seen.max() ?? 0, 600)
            XCTAssertLessThan(seen.count, 120, "under a second")
        }
    }

    func testTheSpringStartsAtTheFingersSpeed() {
        var spring = ExplorePanelSpring(position: 315, velocity: 1200)
        _ = spring.advance(to: 600, dt: 1 / 1000)
        XCTAssertEqual(spring.position, 316.2, accuracy: 0.1)
    }

    func testANewTargetMidwayDoesNotJump() {
        var spring = ExplorePanelSpring(position: 215)
        for _ in 0..<10 { _ = spring.advance(to: 600, dt: 1 / 120) }
        let before = spring.position
        _ = spring.advance(to: 260, dt: 1 / 120)
        XCTAssertEqual(spring.position, before, accuracy: 30)
    }

    // MARK: The whole screen

    func testThePanelCoversTheScreenOnlyAtTheTop() {
        XCTAssertEqual(ExplorePanelRules.coverage(height: 600, ceiling: 600, approach: 160), 1)
        XCTAssertEqual(ExplorePanelRules.coverage(height: 440, ceiling: 600, approach: 160), 0)
        XCTAssertEqual(ExplorePanelRules.coverage(height: 520, ceiling: 600, approach: 160), 0.5, accuracy: 0.001)
        XCTAssertEqual(ExplorePanelRules.coverage(height: 215, ceiling: 600, approach: 160), 0)
    }

    func testTheMapsButtonsFadeAsThePanelRises() {
        XCTAssertEqual(ExplorePanelRules.riderOpacity(height: 215, low: 215), 1)
        XCTAssertEqual(ExplorePanelRules.riderOpacity(height: 200, low: 215), 1)
        XCTAssertEqual(ExplorePanelRules.riderOpacity(height: 275, low: 215), 0.5, accuracy: 0.001)
        XCTAssertEqual(ExplorePanelRules.riderOpacity(height: 500, low: 215), 0)
    }
}
