import XCTest
@testable import LoreCore

/// The feed's example route broke as "Los Tacos No." / "1" at XL text. A place's number stays
/// with the word before it (display only).
final class PlaceNameBreaksTests: XCTestCase {
    private let nbsp = "\u{00A0}"

    func testNumberStaysWithItsLabel() {
        XCTAssertEqual(keepingNumbersWithLabels("Los Tacos No. 1"), "Los Tacos No.\(nbsp)1")
        XCTAssertEqual(keepingNumbersWithLabels("Pier 57"), "Pier\(nbsp)57")
        XCTAssertEqual(keepingNumbersWithLabels("Pier 57 Rooftop"), "Pier\(nbsp)57 Rooftop")
        XCTAssertEqual(keepingNumbersWithLabels("Bar #1"), "Bar\(nbsp)#1")
        XCTAssertEqual(keepingNumbersWithLabels("Studio 54's"), "Studio\(nbsp)54's")
        XCTAssertEqual(keepingNumbersWithLabels("No. # 3"), "No.\(nbsp)#\(nbsp)3")
        XCTAssertEqual(keepingNumbersWithLabels("Los Tacos No.  1"), "Los Tacos No.\(nbsp)1")
    }

    func testOtherNamesAreUnchanged() {
        for name in ["", "Dante", "High Line walk", "Westlight", "Karaoke on 2nd Ave", "54 Below",
                     "Bar Pisellino", "No.1", "Room 9th"] {
            XCTAssertEqual(keepingNumbersWithLabels(name), name)
        }
    }

    func testOnlyTheSpacesChange() {
        let name = "Los Tacos No. 1"
        let shown = keepingNumbersWithLabels(name)
        XCTAssertEqual(shown.replacingOccurrences(of: nbsp, with: " "), name)
        XCTAssertEqual(keepingNumbersWithLabels(shown), shown)
    }
}
