import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Explore's pull-up panel in the app (Noah, Dec 23): it follows the finger, springs from where
/// the finger left it, locks with one tick, and keeps its list built. Its rules are LoreCore's
/// `ExplorePanelTests`.
@MainActor
final class ExplorePanelMotionTests: XCTestCase {
    private let browse = ExplorePanelBounds(low: 215, full: 600, ceiling: 600, approach: 160, closes: false)
    private let night = ExplorePanelBounds(low: 260, full: 260, ceiling: 600, approach: 160, closes: true)

    private func panel(_ detent: ExploreDetent = .low) -> ExplorePanelMotion {
        let p = ExplorePanelMotion(detent: detent)
        p.place(browse)
        return p
    }

    /// Runs the spring by hand; returns every height on the way.
    private func settle(_ p: ExplorePanelMotion) -> [Double] {
        var seen: [Double] = []
        for _ in 0..<600 where p.isSettling {
            p.advance(1.0 / 120)
            seen.append(p.height)
        }
        XCTAssertFalse(p.isSettling)
        return seen
    }

    func testItOpensInItsPlaceWithoutMovingOrTicking() {
        for detent in ExploreDetent.allCases {
            let p = panel(detent)
            XCTAssertEqual(p.height, detent == .low ? 215 : 600)
            XCTAssertFalse(p.isSettling)
            XCTAssertEqual(p.locks, 0)
        }
    }

    /// It used to snap back to where the drag began the moment you let go.
    func testLettingGoStartsFromTheFingerAndLocksOnce() {
        let p = panel()
        p.grab()
        _ = p.drag(-250)
        XCTAssertEqual(p.height, 465, accuracy: 0.001)
        p.release(velocity: 300)
        XCTAssertEqual(p.height, 465, accuracy: 0.001, "no jump as the finger lifts")
        XCTAssertEqual(p.detent, .full)
        let seen = settle(p)
        XCTAssertEqual(seen, seen.sorted(), "straight up")
        XCTAssertEqual(p.height, 600)
        XCTAssertEqual(p.locks, 1)
    }

    func testALittlePullGoesBackWithoutATick() {
        let p = panel()
        p.grab()
        _ = p.drag(-60)
        p.release(velocity: 0)
        _ = settle(p)
        XCTAssertEqual(p.height, 215)
        XCTAssertEqual(p.locks, 0)
    }

    func testAFingerCatchesItOnTheWay() {
        let p = panel()
        p.toggle()
        for _ in 0..<8 { p.advance(1.0 / 120) }
        let caught = p.height
        p.grab()
        XCTAssertFalse(p.isSettling)
        _ = p.drag(-10)
        XCTAssertEqual(p.height, caught + 10, accuracy: 0.001)
    }

    func testTheListIsHeldWhileThePanelMovesAndHandedTheRest() {
        let p = panel()
        p.grab()
        let rising = p.drag(-300)
        XCTAssertEqual(rising?.offset, 0)
        XCTAssertEqual(rising?.hold, true)
        let handed = p.drag(-100)
        XCTAssertEqual(p.height, 600)
        XCTAssertEqual(handed?.offset ?? -1, 15, accuracy: 0.001)
        XCTAssertEqual(handed?.hold, false)
        XCTAssertNil(p.drag(-50, offset: 15), "at the top the list scrolls by itself")
        XCTAssertNil(p.drag(40, offset: 65))
        XCTAssertEqual(p.drag(45, offset: 25)?.hold, true, "the list is at its top: the panel lowers")
        XCTAssertEqual(p.height, 580, accuracy: 0.001)
    }

    func testFlickingTheListAtTheTopLeavesThePanelUp() {
        let p = panel(.full)
        p.grab()
        XCTAssertNil(p.drag(80, offset: 400))
        p.release(velocity: -3000)
        XCTAssertEqual(p.detent, .full)
        XCTAssertFalse(p.isSettling)
    }

    func testPullingAnOpenNightDownClosesItAndThePanelGoesBackWhereItWas() {
        let p = panel(.full)
        var closed = 0
        let watch = p.events.sink { if case .pulledClosed = $0 { closed += 1 } }
        defer { watch.cancel() }
        p.place(night)
        _ = settle(p)
        XCTAssertEqual(p.height, 260)
        XCTAssertEqual(p.locks, 0, "an open night has no places to lock into")
        p.grab()
        _ = p.drag(90)
        XCTAssertEqual(p.height, 170, accuracy: 0.001)
        p.release(velocity: 0)
        XCTAssertEqual(closed, 1)
        p.place(browse)
        _ = settle(p)
        XCTAssertEqual(p.height, 600)
    }

    func testReduceMotionGoesStraightThereOnATapAndStillFollowsAFinger() {
        let p = panel()
        p.reduceMotion = true
        p.toggle()
        XCTAssertEqual(p.height, 600)
        XCTAssertFalse(p.isSettling)
        XCTAssertEqual(p.locks, 1)
        p.grab()
        _ = p.drag(100)
        XCTAssertEqual(p.height, 500, accuracy: 0.001)
    }

    // MARK: On screen

    private final class Builds { var count = 0 }

    private struct Row: View {
        let builds: Builds
        var body: some View {
            builds.count += 1
            return Color.red.frame(height: 2000)
        }
    }

    private func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }

    /// Moving the panel never rebuilds its list, and the list can always be scrolled: a drag on it
    /// is what raises the panel.
    func testMovingThePanelDoesNotRebuildTheList() throws {
        let builds = Builds()
        let p = panel()
        let view = ExplorePanelView(motion: p, bounds: browse, total: 700, safeTop: 50, detent: .low) {
            Row(builds: builds)
        } night: {
            EmptyView()
        }
        let host = UIHostingController(rootView: view)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        // A while for every build that's coming (they're counted from here), and longer if the list isn't there.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        Until.spin { p.list?.scrollView != nil && builds.count > 0 }

        let scroll = try XCTUnwrap(p.list?.scrollView, "the panel found its list's scroll view")
        XCTAssertTrue(scroll.isScrollEnabled)
        XCTAssertTrue(all(host.view).contains(scroll))
        let before = builds.count
        XCTAssertGreaterThan(before, 0, "the list is there before the panel is raised")
        p.grab()
        for _ in 0..<20 {
            _ = p.drag(-15)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(p.height, 515, accuracy: 0.001)
        XCTAssertEqual(builds.count, before)
        p.release(velocity: 0)
        p.stop()
    }
}
