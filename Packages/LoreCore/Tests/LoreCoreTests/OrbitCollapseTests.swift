import XCTest
@testable import LoreCore

/// The Orbit nav folds as the page scrolls down and opens on the way back up (#370).
final class OrbitCollapseTests: XCTestCase {

    private func run(_ offsets: [Double], from start: OrbitCollapse = OrbitCollapse()) -> OrbitCollapse {
        var c = start
        for o in offsets { c.scrolled(to: o) }
        return c
    }

    func testStartsOpen() {
        XCTAssertFalse(OrbitCollapse().isCollapsed)
    }

    func testScrollingDownFarEnoughFoldsIt() {
        var c = OrbitCollapse()
        XCTAssertFalse(c.scrolled(to: 0))
        XCTAssertFalse(c.scrolled(to: 20), "inside the top zone")
        XCTAssertFalse(c.scrolled(to: 50), "30 pt down: not yet")
        XCTAssertFalse(c.isCollapsed)
        XCTAssertTrue(c.scrolled(to: 70), "50 pt down in one go: folded")
        XCTAssertTrue(c.isCollapsed)
        XCTAssertFalse(c.scrolled(to: 400), "already folded: no change")
    }

    func testAFirstReadingFarDownDoesNotFoldOnItsOwn() {
        var c = OrbitCollapse()
        XCTAssertFalse(c.scrolled(to: 900), "a page restored far down: no direction yet")
        XCTAssertFalse(c.isCollapsed)
    }

    func testScrollingBackUpOpensIt() {
        var c = run([0, 100, 300])
        XCTAssertTrue(c.isCollapsed)
        XCTAssertFalse(c.scrolled(to: 290), "a nudge up isn't enough")
        XCTAssertTrue(c.isCollapsed)
        XCTAssertTrue(c.scrolled(to: 265), "35 pt up: open")
        XCTAssertFalse(c.isCollapsed)
    }

    func testReachingTheTopAlwaysOpensIt() {
        var c = run([0, 100, 300])
        XCTAssertTrue(c.isCollapsed)
        // A jump to the top (status bar tap) opens it in one step.
        XCTAssertTrue(c.scrolled(to: 0))
        XCTAssertFalse(c.isCollapsed)
        // Pulling past the top (refresh) stays open.
        XCTAssertFalse(c.scrolled(to: -60))
        XCTAssertFalse(c.isCollapsed)
        // Inside the top zone, however it moves, it doesn't fold.
        XCTAssertFalse(run([0, 10, 20, 24]).isCollapsed)
    }

    func testChangingDirectionStartsCountingAgain() {
        // From a page restored at 300: down 30, up 10, down 30: never 44 in one direction.
        XCTAssertFalse(run([300, 330, 320, 350]).isCollapsed)
        // Then on down 20 more: 50 since it turned.
        XCTAssertTrue(run([300, 330, 320, 350, 370]).isCollapsed)
    }

    func testJitterIsIgnored() {
        var c = run([0, 100, 200])
        XCTAssertTrue(c.isCollapsed)
        for i in 0..<200 { c.scrolled(to: 200 + (i.isMultiple(of: 2) ? 0.2 : 0)) }
        XCTAssertTrue(c.isCollapsed, "bounce noise doesn't open it")
        XCTAssertFalse(c.scrolled(to: .nan))
    }

    func testASlowScrollStillFoldsIt() {
        var c = run([300])
        var y = 300.0
        while y < 360 { y += 0.3; c.scrolled(to: y) }
        XCTAssertTrue(c.isCollapsed, "0.3 pt a frame adds up")
    }

    func testExpandOpensAndStartsAfresh() {
        var c = run([0, 100, 300])
        XCTAssertTrue(c.expand(), "the folded control opens it")
        XCTAssertFalse(c.isCollapsed)
        XCTAssertNil(c.lastOffset)
        XCTAssertFalse(c.expand(), "already open")
        // The next page reading after a tab change isn't a direction.
        XCTAssertFalse(c.scrolled(to: 600))
        XCTAssertFalse(c.isCollapsed)
    }

    func testReduceMotionFadesAndOpeningTaps() {
        XCTAssertEqual(OrbitCollapse.motion(reduceMotion: true), .fade(duration: 0.2))
        guard case .spring(let response, let damping) = OrbitCollapse.motion(reduceMotion: false) else {
            return XCTFail("a spring without Reduce Motion")
        }
        XCTAssertGreaterThan(response, 0)
        XCTAssertLessThan(damping, 1, "a little bounce")
        XCTAssertTrue(OrbitCollapse.playsHaptic(nowCollapsed: false))
        XCTAssertFalse(OrbitCollapse.playsHaptic(nowCollapsed: true))
    }

    func testFoldedLayoutKeepsTheSunAndTheTab() {
        let width = OrbitNav.referenceWidth
        XCTAssertEqual(OrbitCollapse.shownPlanets(count: 4, selected: 1, collapsed: false), [0, 1, 2, 3])
        XCTAssertEqual(OrbitCollapse.shownPlanets(count: 4, selected: 1, collapsed: true), [1])
        // No tab filled in: nothing to open it with, so it never folds.
        XCTAssertFalse(OrbitCollapse.isFolded(collapsed: true, selected: nil, count: 4))
        XCTAssertEqual(OrbitCollapse.shownPlanets(count: 4, selected: nil, collapsed: true), [0, 1, 2, 3])
        XCTAssertFalse(OrbitCollapse.isFolded(collapsed: true, selected: 7, count: 4))

        // The sun stays in the middle, a little lower, and over 44 pt.
        let sun = OrbitCollapse.sunCenter(width: width, collapsed: true)
        XCTAssertEqual(sun.x, width / 2)
        XCTAssertGreaterThan(sun.y, OrbitNav.sunCenter(width: width).y)
        XCTAssertGreaterThanOrEqual(OrbitNav.sunDiameter * OrbitCollapse.collapsedSunScale, 44)

        // The tab you're on sits just left of it without touching; the rest go into the sun.
        let tab = OrbitCollapse.planetCenter(index: 3, count: 4, selected: 3, width: width, collapsed: true)
        XCTAssertEqual(tab.y, sun.y)
        let gap = (sun.x - tab.x) - OrbitNav.planetDiameter / 2 - OrbitNav.sunDiameter * OrbitCollapse.collapsedSunScale / 2
        XCTAssertEqual(gap, OrbitCollapse.collapsedGap, accuracy: 0.001)
        XCTAssertEqual(OrbitCollapse.planetCenter(index: 0, count: 4, selected: 3, width: width, collapsed: true), sun)
        // Open: exactly the arc's places.
        XCTAssertEqual(OrbitCollapse.planetCenter(index: 2, count: 4, selected: 3, width: width, collapsed: false),
                       OrbitNav.planetCenters(count: 4, width: width)[2])
    }

    func testTheFoldedControlSaysItOpensTheTabs() {
        XCTAssertEqual(OrbitCollapse.collapsedAccessibilityLabel(current: "Feed"), "Show all tabs, Feed selected")
        XCTAssertEqual(OrbitCollapse.collapsedAccessibilityLabel(current: nil), "Show all tabs")
    }
}
