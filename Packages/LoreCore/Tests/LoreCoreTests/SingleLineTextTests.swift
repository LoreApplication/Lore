import XCTest
@testable import LoreCore

/// Regression tests for #107: the night-name field became a vertical-axis TextField (so it
/// wraps at XL text), and Return then inserted a newline, so a night name could hold line
/// breaks. `singleLineText` flattens any that get in, and the save path runs it again.
final class SingleLineTextTests: XCTestCase {

    func testPlainTextIsUnchanged() {
        XCTAssertEqual(singleLineText("Tacos and a long walk"), "Tacos and a long walk")
        XCTAssertEqual(singleLineText(""), "")
    }

    func testNewlineBecomesASpace() {
        XCTAssertEqual(singleLineText("Tacos\nand a long walk"), "Tacos and a long walk")
    }

    func testCarriageReturnBecomesASpace() {
        XCTAssertEqual(singleLineText("Tacos\rand a long walk"), "Tacos and a long walk")
    }

    func testCRLFBecomesOneSpace() {
        XCTAssertEqual(singleLineText("Tacos\r\nand a long walk"), "Tacos and a long walk")
    }

    func testOtherLineSeparatorsBecomeASpace() {
        XCTAssertEqual(singleLineText("Tacos\u{2028}walk"), "Tacos walk")
        XCTAssertEqual(singleLineText("Tacos\u{2029}walk"), "Tacos walk")
    }

    func testPastedMultiLineTextReadsAsOneLine() {
        let pasted = "Tacos at La Taqueria\n\nthen a long walk\r\n  and one more drink\n"
        XCTAssertEqual(singleLineText(pasted), "Tacos at La Taqueria then a long walk and one more drink")
    }

    func testSpacesAroundABreakCollapseToOne() {
        XCTAssertEqual(singleLineText("Tacos \n walk"), "Tacos walk")
        XCTAssertEqual(singleLineText("Tacos\t\n\twalk"), "Tacos walk")
    }

    func testLeadingAndTrailingWhitespaceIsTrimmed() {
        XCTAssertEqual(singleLineText("  Tacos  "), "Tacos")
        XCTAssertEqual(singleLineText("\n\nTacos\n"), "Tacos")
        XCTAssertEqual(singleLineText("\r\n \t"), "")
    }

    func testSpacingInsideALineIsKept() {
        XCTAssertEqual(singleLineText("Tacos  and  a walk"), "Tacos  and  a walk")
    }

    func testResultNeverContainsALineBreak() {
        let inputs = ["a\nb", "a\rb", "a\r\nb", "\n", "\r", "a\n\r\nb", "a\u{85}b", "x\u{2028}\u{2029}y"]
        for input in inputs {
            let out = singleLineText(input)
            XCTAssertFalse(out.contains(where: \.isNewline), "\(input.debugDescription) -> \(out.debugDescription)")
            XCTAssertFalse(out.unicodeScalars.contains { $0 == "\n" || $0 == "\r" },
                           "\(input.debugDescription) -> \(out.debugDescription)")
        }
    }

    func testIsIdempotent() {
        let once = singleLineText(" Tacos\r\n\nwalk ")
        XCTAssertEqual(singleLineText(once), once)
    }

    // MARK: - Return key vs paste

    func testReturnAtTheEndIsAReturnPress() {
        XCTAssertTrue(isReturnKeyPress(old: "Tacos", new: "Tacos\n"))
    }

    func testReturnInTheMiddleIsAReturnPress() {
        XCTAssertTrue(isReturnKeyPress(old: "Tacos walk", new: "Tacos\n walk"))
        XCTAssertTrue(isReturnKeyPress(old: "", new: "\n"))
    }

    func testPasteIsNotAReturnPress() {
        XCTAssertFalse(isReturnKeyPress(old: "Tacos", new: "Tacos\nand a walk"))
        XCTAssertFalse(isReturnKeyPress(old: "", new: "Tacos\nwalk"))
        XCTAssertFalse(isReturnKeyPress(old: "Tacos", new: "Tacos\n\n"))
    }

    func testTypingALetterIsNotAReturnPress() {
        XCTAssertFalse(isReturnKeyPress(old: "Taco", new: "Tacos"))
        XCTAssertFalse(isReturnKeyPress(old: "Tacos", new: "Tacos"))
    }
}
