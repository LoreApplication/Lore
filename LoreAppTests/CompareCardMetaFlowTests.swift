import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The compare cards' date line ("new · Dec 6, 2026 · with Sam") at large text. Round 4 glued
/// each dot to the segment after it, which only moved the dot to the start of the next line
/// ("· with Sam"). `ChoiceCardView.MetaFlow` now wraps between segments and draws a dot only
/// between two segments on the same row, so no row starts or ends with a dot.
@MainActor
final class CompareCardMetaFlowTests: XCTestCase {
    typealias Flow = ChoiceCardView.MetaFlow

    private let sizes: [UIContentSizeCategory] = [.large, .accessibilityMedium, .accessibilityLarge,
                                                  .accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge]

    private func captionFont(_ category: UIContentSizeCategory, bold: Bool = false) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .caption1,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
        return UIFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
    }

    private func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func gap(_ category: UIContentSizeCategory) -> CGFloat {
        UIFontMetrics(forTextStyle: .caption1)
            .scaledValue(for: 4, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    /// The rows for "new · Dec 6, 2026 · with Sam" at `category` text and `maxWidth`.
    private func rows(_ category: UIContentSizeCategory, maxWidth: CGFloat) -> [[Flow.Item]] {
        let font = captionFont(category)
        let widths = [width("new", captionFont(category, bold: true)), width("Dec 6, 2026", font),
                      width("with Sam", font)]
        return Flow.rows(segmentWidths: widths, separatorWidth: width("·", font), gap: gap(category),
                         maxWidth: maxWidth)
    }

    func testSegmentsOfTheLine() {
        XCTAssertEqual(ChoiceCardView.metaSegments("Dec 6, 2026 · with Sam"), ["Dec 6, 2026", "with Sam"])
        XCTAssertEqual(ChoiceCardView.metaSegments("Nov 21, 2026"), ["Nov 21, 2026"])
        XCTAssertEqual(ChoiceCardView.metaSegments(""), [])
    }

    /// At AX3 (the review's size), the other accessibility sizes and standard text, at card
    /// widths from very narrow to roomy: no row starts or ends with a dot, every segment shows
    /// once in order, and a dot sits between each two segments that share a row.
    func testNoRowStartsOrEndsWithADot() {
        for category in sizes {
            for maxWidth in stride(from: CGFloat(80), through: 420, by: 10) {
                let rows = rows(category, maxWidth: maxWidth)
                let label = "\(category.rawValue) at \(maxWidth)"
                var segments: [Int] = []
                for row in rows {
                    XCTAssertFalse(row.isEmpty, label)
                    guard case .segment = row.first, case .segment = row.last else {
                        return XCTFail("\(label): a row starts or ends with a dot: \(row)")
                    }
                    for (k, item) in row.enumerated() {
                        switch item {
                        case .segment(let s):
                            segments.append(s)
                            if k > 0 { XCTAssertEqual(row[k - 1], .separator(s - 1), "\(label): \(row)") }
                        case .separator(let n):
                            XCTAssertEqual(row[k - 1], .segment(n), "\(label): \(row)")
                            XCTAssertEqual(row[k + 1], .segment(n + 1), "\(label): \(row)")
                        }
                    }
                }
                XCTAssertEqual(segments, [0, 1, 2], label)
            }
        }
    }

    /// The review's case: at AX3 on the compact card (about 300pt wide) "new · Dec 6, 2026"
    /// fits and "with Sam" goes to the next row with no dot before it.
    func testReviewCaseAtAX3() {
        let rows = rows(.accessibilityExtraLarge, maxWidth: 300)
        XCTAssertEqual(rows.first, [.segment(0), .separator(0), .segment(1)])
        XCTAssertEqual(rows.last, [.segment(2)])
    }

    /// Roomy: everything on one row with both dots.
    func testOneRowWhenItFits() {
        XCTAssertEqual(rows(.large, maxWidth: 393),
                       [[.segment(0), .separator(0), .segment(1), .separator(1), .segment(2)]])
    }

    func testRowWidthsNeverExceedTheMaximum() {
        let widths: [CGFloat] = [40, 120, 90, 300, 20]
        for maxWidth in stride(from: CGFloat(150), through: 400, by: 25) {
            for row in Flow.rows(segmentWidths: widths, separatorWidth: 6, gap: 4, maxWidth: maxWidth) {
                let total = row.reduce(CGFloat(0)) { sum, item in
                    switch item {
                    case .segment(let i): return sum + widths[i]
                    case .separator: return sum + 6 + 8
                    }
                }
                // A segment wider than a row sits alone and wraps inside itself.
                if row.count > 1 { XCTAssertLessThanOrEqual(total, maxWidth + 0.5, "\(row) at \(maxWidth)") }
            }
        }
    }

    /// The drawn line: at AX3 its height is one caption line per row, and it never asks for
    /// more width than it's given.
    func testDrawnLineMatchesTheRows() {
        let line = ChoiceCardView.MetaLine(
            segments: [Text("new").bold().foregroundColor(Theme.accent), Text("Dec 6, 2026"), Text("with Sam")],
            spokenLabel: "new, Dec 6, 2026, with Sam")
            .font(Theme.caption)
        let lineHeight = captionFont(.accessibilityExtraLarge).lineHeight
        var checked = 0
        for maxWidth in stride(from: CGFloat(180), through: 380, by: 20) {
            let size = XLLayoutProbe.fittingSize(line, width: maxWidth, size: .accessibility3)
            XCTAssertLessThanOrEqual(size.width, maxWidth + 1, "at \(maxWidth)")
            // Skip widths right at a break, where SwiftUI's and UIKit's text widths can differ.
            let count = rows(.accessibilityExtraLarge, maxWidth: maxWidth).count
            guard rows(.accessibilityExtraLarge, maxWidth: maxWidth - 8).count == count,
                  rows(.accessibilityExtraLarge, maxWidth: maxWidth + 8).count == count else { continue }
            checked += 1
            let expectedRows = CGFloat(count)
            XCTAssertEqual(size.height, expectedRows * lineHeight, accuracy: lineHeight * 0.5,
                           "at \(maxWidth): \(size)")
        }
        XCTAssertGreaterThan(checked, 3)
    }
}
