import XCTest
@testable import LoreCore

/// Ben's #134 review (spots-empty at XL): "· $$$" wrapped onto a line of its own.
final class PlaceMetaLineTests: XCTestCase {
    func testPriceStaysJoinedToTheArea() {
        let line = placeMetaLine(area: "West Village", price: 3)
        XCTAssertEqual(line, "West Village\u{00A0}\u{00A0}·\u{00A0}\u{00A0}$$$")
        // The only breakable space is inside the area's own name.
        let tail = line.components(separatedBy: " ").last ?? ""
        XCTAssertTrue(tail.hasPrefix("Village"), tail)
        XCTAssertTrue(tail.hasSuffix("$$$"), tail)
    }

    func testEitherPartAlone() {
        XCTAssertEqual(placeMetaLine(area: "Chelsea", price: nil), "Chelsea")
        XCTAssertEqual(placeMetaLine(area: nil, price: 2), "$$")
        XCTAssertEqual(placeMetaLine(area: "  ", price: 0), "")
        XCTAssertEqual(placeMetaLine(area: nil, price: nil), "")
    }
}
