import XCTest
@testable import LoreCore

final class SwipeDownCloseTests: XCTestCase {
    private func begins(_ x: Double, _ y: Double, atTop: Bool = true, held: Bool = false) -> Bool {
        SwipeDownClose.begins(velocityX: x, velocityY: y, atTop: atTop, held: held)
    }

    func testOnlyAMostlyDownwardDragStartsToClose() {
        XCTAssertTrue(begins(0, 300))
        XCTAssertTrue(begins(-200, 300))
        XCTAssertFalse(begins(300, 300), "a diagonal turns the page")
        XCTAssertFalse(begins(-400, 100), "sideways turns the page")
        XCTAssertFalse(begins(0, -300), "up scrolls")
        XCTAssertFalse(begins(0, 0))
    }

    func testAPageFurtherDownScrolls() {
        XCTAssertFalse(begins(0, 300, atTop: false))
    }

    func testNothingThatWouldBeLostCloses() {
        XCTAssertFalse(begins(0, 300, held: true))
    }

    func testAtTop() {
        func atTop(_ offset: Double, inset: Double = 0, content: Double = 2000) -> Bool {
            SwipeDownClose.isAtTop(offset: offset, topInset: inset, content: content, height: 800)
        }
        XCTAssertTrue(atTop(0))
        XCTAssertTrue(atTop(-59, inset: 59), "under the status bar's inset")
        XCTAssertFalse(atTop(0, inset: 59))
        XCTAssertTrue(atTop(-30), "already pulled past it")
        XCTAssertFalse(atTop(40))
        XCTAssertTrue(atTop(12, content: 800), "a row that only goes sideways doesn't count")
    }

    func testLettingGo() {
        XCTAssertTrue(SwipeDownClose.closes(distance: 120, velocity: 0))
        XCTAssertFalse(SwipeDownClose.closes(distance: 90, velocity: 0), "springs back")
        XCTAssertTrue(SwipeDownClose.closes(distance: 60, velocity: 1100), "a flick")
        XCTAssertFalse(SwipeDownClose.closes(distance: 60, velocity: 400))
        XCTAssertFalse(SwipeDownClose.closes(distance: 200, velocity: -600), "pushed back up")
        XCTAssertFalse(SwipeDownClose.closes(distance: -40, velocity: 2000))
    }

    func testAPulledPhotoShrinksALittleAndItsWordsGo() {
        XCTAssertEqual(SwipeDownClose.scale(distance: 0), 1)
        XCTAssertEqual(SwipeDownClose.scale(distance: 200), 0.9, accuracy: 0.001)
        XCTAssertEqual(SwipeDownClose.scale(distance: 2000), 0.85)
        XCTAssertEqual(SwipeDownClose.scale(distance: -50), 1)
        XCTAssertEqual(SwipeDownClose.wordsOpacity(distance: 0), 1)
        XCTAssertEqual(SwipeDownClose.wordsOpacity(distance: 50), 0.5, accuracy: 0.001)
        XCTAssertEqual(SwipeDownClose.wordsOpacity(distance: 300), 0)
    }
}
