import XCTest
@testable import LoreCore

/// The row-breaking math behind the app's `WrapHStack` (stop chips, taste tags).
final class ChipRowLayoutTests: XCTestCase {

    private func sizes(_ widths: [Double], height: Double = 20) -> [ChipSize] {
        widths.map { ChipSize(width: $0, height: height) }
    }

    func testChipsThatFitShareARow() {
        let r = chipRowLayout(sizes([40, 50, 60]), maxWidth: 200, spacing: 5)
        XCTAssertEqual(r.frames.map(\.row), [0, 0, 0])
        XCTAssertEqual(r.frames.map(\.x), [0, 45, 100])
        XCTAssertEqual(r.width, 160)
        XCTAssertEqual(r.height, 20)
    }

    func testWrapsWhenTheNextChipDoesNotFit() {
        let r = chipRowLayout(sizes([80, 80, 80]), maxWidth: 170, spacing: 6)
        XCTAssertEqual(r.frames.map(\.row), [0, 0, 1])
        XCTAssertEqual(r.frames[2].x, 0)
        XCTAssertEqual(r.frames[2].y, 26)   // first row's height + spacing
        XCTAssertEqual(r.height, 46)
    }

    func testAChipWiderThanTheRowIsNarrowedToIt() {
        // "The Long Island Bar & Restaurant — Atlantic Ave Brooklyn" measured wider than the card.
        let r = chipRowLayout(sizes([60, 900, 40]), maxWidth: 300, spacing: 6)
        XCTAssertEqual(r.frames.map(\.row), [0, 1, 2])
        XCTAssertEqual(r.frames[1].width, 300)
        XCTAssertEqual(r.frames[1].x, 0)
        for f in r.frames { XCTAssertLessThanOrEqual(f.x + f.width, 300) }
        XCTAssertEqual(r.width, 300)
    }

    func testALongFirstChipStaysOnTheFirstRow() {
        let r = chipRowLayout(sizes([500]), maxWidth: 200, spacing: 6)
        XCTAssertEqual(r.frames, [ChipFrame(x: 0, y: 0, width: 200, height: 20, row: 0)])
    }

    func testUnboundedWidthKeepsOneRowAtFullSize() {
        let r = chipRowLayout(sizes([400, 500]), maxWidth: .infinity, spacing: 6)
        XCTAssertEqual(r.frames.map(\.row), [0, 0])
        XCTAssertEqual(r.frames.map(\.width), [400, 500])
        XCTAssertEqual(r.width, 906)
    }

    func testRowHeightIsTheTallestChip() {
        let input = [ChipSize(width: 50, height: 20), ChipSize(width: 50, height: 30),
                     ChipSize(width: 50, height: 10)]
        let r = chipRowLayout(input, maxWidth: 110, spacing: 4)
        XCTAssertEqual(r.frames.map(\.row), [0, 0, 1])
        XCTAssertEqual(r.frames[2].y, 34)
        XCTAssertEqual(r.height, 44)
    }

    func testNoChipsIsEmpty() {
        let r = chipRowLayout([], maxWidth: 200, spacing: 6)
        XCTAssertTrue(r.frames.isEmpty)
        XCTAssertEqual(r.width, 0)
        XCTAssertEqual(r.height, 0)
    }
}
