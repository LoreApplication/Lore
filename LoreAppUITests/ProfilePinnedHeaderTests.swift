import XCTest

/// Profile's pinned People · Nights · Gallery at Accessibility XL, whatever size the cell runs at. They
/// stack there and, with the slim header card, take a third of the screen. InvitedFriendJourneyTests
/// tapped a night that had scrolled under them (Dec 31 2026).
final class ProfilePinnedHeaderTests: SimTestCase {

    /// Lately's cards, one above the other at this size ("Lately, Dec 28: Rooftop and ramen").
    private var lately: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lately, "))
    }

    private var tabs: XCUIElement { element("profile.tabs") }

    /// Profile's Nights tab at XL text, scrolled until the tabs are pinned with Lately's second night
    /// below them.
    private func openNightsUnderThePinnedTabs() {
        launch("regular", textSize: "ax-xl")
        waitForFeed()
        goToTab("profile")
        scrollToProfileNightsTab()
        tap(button("Nights"), "Profile's Nights tab")
        let second = lately.element(boundBy: 1)
        wait(second, "Lately's second night")
        bringClearOfProfileHeader(second)
        let pin = app.buttons["profile.header.pinned"]
        XCTAssertTrue(pin.exists, "the slim header card is over the page")
        XCTAssertLessThanOrEqual(tabs.frame.minY, pin.frame.maxY + 20, "the tabs are pinned under it")
    }

    /// A night behind the tabs can't be tapped through them, and the one below them opens.
    func testANightOpensBelowThePinnedTabsAndNotThroughThem() {
        openNightsUnderThePinnedTabs()
        shot("nights-under-pinned-tabs")
        let night = lately.element(boundBy: 1)

        // Beside each word, where a card is right behind the tabs: nothing opens, no tab is picked and the
        // page stays. From the screen's right edge, not the bar's: the bar's own frame is only as wide as
        // its words, so a point just inside it is on a word.
        let bar = tabs.frame
        let words = ["People", "Nights", "Gallery"].map { tabs.buttons[$0].frame }
        let cards = [lately.element(boundBy: 0).frame, night.frame]
        let beside = words.map { CGPoint(x: app.frame.maxX - 40, y: $0.midY) }
            .filter { point in cards.contains { $0.contains(point) } }
        XCTAssertFalse(beside.isEmpty, "no night is behind the tabs: \(words), \(cards)")
        let before = night.frame.minY
        for point in beside {
            let at = "\(Int(point.x)),\(Int(point.y))"
            XCTAssertFalse(words.contains { $0.contains(point) }, "\(at) is on a tab, not beside it: \(words)")
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            log("tap the pinned tabs beside the words, at \(at)")
            XCTAssertFalse(button("More").waitForExistence(timeout: 3), "\(at): the night behind the tabs opened")
            XCTAssertTrue(tabs.buttons["Nights"].isSelected, "\(at): another tab was picked")
            XCTAssertTrue(night.exists, "\(at): the nights went away")
            XCTAssertEqual(night.frame.minY, before, accuracy: 2, "\(at): the page moved")
        }

        // The night below them: its middle is clear of the tabs, and a tap there opens it.
        XCTAssertGreaterThan(night.frame.midY, bar.maxY, "its middle is below the tabs")
        XCTAssertTrue(night.isHittable, "the night below the tabs can be tapped")
        let title = night.label.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
        XCTAssertFalse(title.isEmpty, "no title in \(night.label)")
        night.tap()
        log("tap \(title)")
        wait(button("More"), "the night's page")
        wait(text(containing: title), "\(title) on its page")
        shot("night-opened")
    }

    /// The tabs still switch while they are pinned.
    func testThePinnedTabsStillSwitch() {
        openNightsUnderThePinnedTabs()
        for name in ["Gallery", "People", "Nights"] {
            let tab = tabs.buttons[name]
            // A short tab can bring the page, and the tabs with it, back down.
            scrollToProfileNightsTab()
            tap(tab, name)
            let chosen = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: tab)
            wait(for: [chosen], timeout: 10)
        }
        wait(lately.firstMatch, "the nights are back")
    }
}

extension SimTestCase {
    /// Scrolls Profile until the middle of `night` is between the pinned tabs and the nav. XCTest can call
    /// a card hittable when only part of it shows, then tap its middle, which is behind the tabs.
    func bringClearOfProfileHeader(_ night: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<14 {
            let screen = app.frame
            var top: CGFloat = 60
            let pin = app.buttons["profile.header.pinned"]
            if pin.exists {
                top = max(top, pin.frame.maxY)
                let tabs = element("profile.tabs")
                // Further down than this they are still in their place on the page.
                if tabs.exists, tabs.frame.minY <= pin.frame.maxY + 20 { top = max(top, tabs.frame.maxY) }
            }
            // The nav's planets start about here.
            let bottom = screen.maxY - 164
            let frame = night.exists ? night.frame : .zero
            let known = !frame.isEmpty && frame.midY.isFinite
            if known, frame.midY > top + 24, frame.midY < bottom - 24 {
                log("\(night.label): its middle is at \(Int(frame.midY)), and \(Int(top)) to \(Int(bottom)) shows")
                return
            }
            // Far off screen it can have no frame: it is further down. Slow, and held before it lifts, so
            // the page stops where the finger does.
            let wanted = known ? (top + bottom) / 2 - frame.midY : -240
            let room = bottom - top - 40
            let move = min(room, max(-room, wanted))
            let from = move < 0 ? bottom - 20 : top + 20
            origin.withOffset(CGVector(dx: screen.midX, dy: from))
                .press(forDuration: 0.05,
                       thenDragTo: origin.withOffset(CGVector(dx: screen.midX, dy: from + move)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        fail("The night's middle stayed behind Profile's pinned tabs or the nav", file: file, line: line)
    }
}
