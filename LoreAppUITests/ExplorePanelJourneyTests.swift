import XCTest

/// Explore's pull-up panel under a real finger (Noah, Dec 23: "when you scroll up it should take up
/// the whole screen"): raise it from the cards, scroll its list, pull it back down from the list,
/// swipe the cards sideways, and use the handle and the Map button.
final class ExplorePanelJourneyTests: SimTestCase {
    private var handle: XCUIElement { element("explore.handle") }
    private var map: XCUIElement { button("explore.map") }

    /// Drags between two points of the screen (0 to 1), stopping before the finger lifts, so where
    /// the panel ends up is down to where it was left and not to a flick.
    ///
    /// Slow, as holding still isn't enough: XCTest sends nothing while it holds, so when the finger lifts
    /// UIKit still has the speed of the last move. At `.default` that was 280 points a second after a
    /// whole second's hold, and the list ran on: 335 points for a drag of 170 (Dec 27), further than the
    /// one long pull below can undo and still lower the panel.
    private func drag(from: CGVector, to: CGVector, _ what: String) {
        app.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        log(what)
    }

    /// The handle's height on the screen once it has stopped moving.
    private func restingHandle() -> CGFloat { resting(handle) }

    /// `element`'s height on the screen once it has stopped moving: in the same place on two looks.
    @discardableResult
    private func resting(_ element: XCUIElement) -> CGFloat {
        var last = element.frame.midY
        for _ in 0..<80 {
            Thread.sleep(forTimeInterval: 0.25)
            let now = element.frame.midY
            if abs(now - last) < 0.5 { return now }
            last = now
        }
        return last
    }

    private func waitGone(_ element: XCUIElement, _ what: String) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 20), what)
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
            // One look at a time: a card that goes between two fails the test.
            func swiped() -> Bool {
                guard card.exists, let now = try? card.snapshot() else { return true }
                return now.frame.minX < before - 20
            }
            let giveUp = Date().addingTimeInterval(10)
            while !swiped() && Date() < giveUp { Thread.sleep(forTimeInterval: 0.25) }
            XCTAssertTrue(swiped(), "the cards swiped")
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
        // All the way up: a nav bar that rides up does it with the keyboard.
        resting(keyboard)
        resting(tab)
        shot("explore-search-keyboard")
        XCTAssertEqual(tab.frame.midY, before, accuracy: 2, "the nav bar rode up with the keyboard")
        XCTAssertTrue(field.isHittable, "the search field is still there to type in")
    }
}
