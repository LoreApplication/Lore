import XCTest
import UIKit
import CoreText
@testable import LoreApp

/// Round-4 XL check on the compact compare card: at AX3 the line "new · Dec 6, 2026 · with Sam"
/// broke as "new · Dec 6, 2026 ·" / "with Sam", a dot dangling at a line's end. Each dot is now
/// held to the segment after it by a no-break space.
final class CompareCardSeparatorTests: XCTestCase {

    func testSeparatorsAreHeldToTheNextSegment() {
        let line = ChoiceCardView.separatorsLeadSegments("Dec 6, 2026 · with Sam")
        XCTAssertEqual(line, "Dec 6, 2026 ·\u{00A0}with Sam")
        XCTAssertEqual(ChoiceCardView.separatorsLeadSegments("Nov 21, 2026"), "Nov 21, 2026")
        XCTAssertEqual(ChoiceCardView.separatorsLeadSegments(""), "")
    }

    /// The lines a paragraph breaks into at `width`, as CoreText lays it out.
    private func lines(_ text: String, font: UIFont, width: CGFloat) -> [String] {
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 10_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        let ns = text as NSString
        return (CTFrameGetLines(frame) as! [CTLine]).map { line in
            let r = CTLineGetStringRange(line)
            return ns.substring(with: NSRange(location: r.location, length: r.length))
        }
    }

    /// At every card width, at AX3 caption size, no line ends with a dot.
    func testNoLineEndsWithADotAtAccessibilityXL() {
        let font = UIFont.preferredFont(forTextStyle: .caption1,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge))
        let text = "new " + ChoiceCardView.separator + ChoiceCardView.separatorsLeadSegments("Dec 6, 2026 · with Sam")
        for width in stride(from: CGFloat(160), through: 400, by: 2) {
            for line in lines(text, font: font, width: width) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertFalse(trimmed.hasSuffix("·"), "width \(width): a line ends with a dot: \"\(line)\"")
            }
        }
    }
}
