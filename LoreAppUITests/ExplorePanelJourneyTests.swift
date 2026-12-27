import XCTest

/// Explore's pull-up panel under a real finger (Noah, Dec 23: "when you scroll up it should take up
/// the whole screen"): raise it from the cards, scroll its list, pull it back down from the list,
/// swipe the cards sideways, and use the handle and the Map button.
final class ExplorePanelJourneyTests: SimTestCase {
    private var handle: XCUIElement { element("explore.handle") }
    private var map: XCUIElement { button("explore.map") }

    /// Drags between two points of the screen (0 to 1), stopping before the finger lifts, so where
    /// the panel ends up is down to where it was left and not to a flick.
    private func drag(from: CGVector, to: CGVector, _ what: String) {
        app.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to),
                   withVelocity: .default, thenHoldForDuration: 0.2)
        log(what)
    }

    /// The handle's height on the screen once it has stopped moving.
    private func restingHandle() -> CGFloat {
        var last = handle.frame.midY
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            let now = handle.frame.midY
            if abs(now - last) < 0.5 { return now }
            last = now
        }
        return last
    }

    /// The pull that follows is as long as the screen allows: it takes the list back to its top and has to
    /// lower the panel more than half way with what's left, or the panel rightly goes back up
    /// (`ExplorePanelRules.settles`). On a busy simulator the drag before it can end as a flick, and the
    /// list then runs on further than one pull can undo. Leaves the list scrolled, but within reach.
    private func bringTheListNearItsTop(_ title: XCUIElement, top: CGFloat, low: CGFloat, high: CGFloat) {
        let reach = app.frame.height * 0.65 - (low - high) / 2 - 60
        for _ in 0..<8 {
            waitForTheListToStop(title)
            // A row far off the top isn't in the tree.
            let scrolled = title.exists ? top - title.frame.minY : .infinity
            log("the list is \(scrolled) from its top, one pull reaches \(reach)")
            if scrolled <= reach { break }
            // Never more than is scrolled, so the panel isn't what moves.
            let back = min(scrolled - 60, app.frame.height * 0.3) / app.frame.height
            drag(from: CGVector(dx: 0.5, dy: 0.45), to: CGVector(dx: 0.5, dy: 0.45 + back), "scroll the list back a little")
            XCTAssertEqual(restingHandle(), high, accuracy: 2, "the panel stayed up")
        }
        XCTAssertTrue(title.exists && title.frame.minY < top - 20, "the list is still scrolled")
    }

    private func waitForTheListToStop(_ title: XCUIElement) {
        var last: CGFloat?
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = title.exists ? title.frame.minY : nil
            if now == last { return }
            last = now
        }
    }

    private func waitGone(_ element: XCUIElement, _ what: String) {
        for _ in 0..<20 where element.exists { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(element.exists, what)
    }

    func testThePanelRaisesScrollsLowersAndItsCardsSwipe() {
        launch("regular")
        waitForFeed()
        goToTab("explore")
        wait(handle, "the panel's handle")
        let card = element("explore.card.0")
        wait(card, "the first night card", timeout: 40)
        let low = restingHandle()
        XCTAssertFalse(map.exists, "the map is already there")
        shot("explore-low")

        // Sideways, the cards move and the panel doesn't.
        if card.isHittable {
            let before = card.frame.minX
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
            log("swipe the cards")
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(!card.exists || card.frame.minX < before - 20, "the cards swiped")
            XCTAssertEqual(restingHandle(), low, accuracy: 2, "and the panel stayed")
        }

        // Up from anywhere on the panel, to the whole screen.
        let grip = min(0.8, (low + 60) / app.frame.height)
        drag(from: CGVector(dx: 0.5, dy: grip), to: CGVector(dx: 0.5, dy: 0.12), "raise the panel")
        wait(map, "the Map button")
        let high = restingHandle()
        XCTAssertLessThan(high, low)
        XCTAssertTrue(element("explore.search").isHittable, "search is still there at the top")
        XCTAssertTrue(element("explore.time").isHittable, "and the time, beside it")
        shot("explore-whole-screen")

        // Now the same drag scrolls the list, and the panel stays.
        let title = element("explore.title")
        let titleBefore = title.frame.minY
        drag(from: CGVector(dx: 0.5, dy: 0.7), to: CGVector(dx: 0.5, dy: 0.5), "scroll the list")
        XCTAssertEqual(restingHandle(), high, accuracy: 2, "the panel stayed up")
        XCTAssertTrue(!title.exists || title.frame.minY < titleBefore - 20, "the list scrolled")
        XCTAssertTrue(map.exists)

        bringTheListNearItsTop(title, top: titleBefore, low: low, high: high)

        // One long pull: the list comes back to its top, then the panel comes down.
        drag(from: CGVector(dx: 0.5, dy: 0.3), to: CGVector(dx: 0.5, dy: 0.95), "pull the panel down")
        waitGone(map, "the panel came down with the same finger")
        XCTAssertEqual(restingHandle(), low, accuracy: 2, "back in its low place")
        shot("explore-low-again")

        // The handle, then the Map button.
        tapWhenSettled(handle, "the handle")
        wait(map, "the Map button")
        XCTAssertEqual(restingHandle(), high, accuracy: 2)
        tapWhenSettled(map, "Map")
        waitGone(map, "back to the map")
        XCTAssertEqual(restingHandle(), low, accuracy: 2)
    }

    /// Noah, Dec 23: "when searching for something the bottom bar gets pushed up above the keyboard".
    func testTheNavBarStaysBehindTheKeyboard() throws {
        launch("regular")
        waitForFeed()
        goToTab("explore")
        let tab = element("tab.explore")
        wait(tab, "the Explore tab")
        let before = tab.frame.midY
        tap(element("Search people, places, nights"), "Explore's search")
        let field = app.textFields.firstMatch
        wait(field, "the search field")
        field.tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 10) else { throw XCTSkip("this simulator has no on-screen keyboard") }
        Thread.sleep(forTimeInterval: 1)
        shot("explore-search-keyboard")
        XCTAssertEqual(tab.frame.midY, before, accuracy: 2, "the nav bar rode up with the keyboard")
        XCTAssertTrue(field.isHittable, "the search field is still there to type in")
    }
}
