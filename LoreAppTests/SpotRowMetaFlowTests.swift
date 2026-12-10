import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The spot rows' "Bar Pisellino · Wine bar" and "West Village · $$" lines at large text. At AX3
/// the name line broke as "Bar Pisellino ·" / "Wine bar", a dot dangling at the line's end.
/// `SpotRow.MetaFlow` wraps between parts only and draws a dot only between two parts on the
/// same row, so no row starts or ends with a dot.
@MainActor
final class SpotRowMetaFlowTests: XCTestCase {
    typealias Flow = SpotRow.MetaFlow

    private let sizes: [UIContentSizeCategory] = [.large, .accessibilityMedium, .accessibilityLarge,
                                                  .accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge]

    private func font(_ style: UIFont.TextStyle, _ category: UIContentSizeCategory,
                      weight: UIFont.Weight) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: style,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    private func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func gap(_ base: CGFloat, _ category: UIContentSizeCategory) -> CGFloat {
        UIFontMetrics(forTextStyle: .caption1)
            .scaledValue(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    private func row(_ name: String) -> SpotRow {
        let spot = FirstRunExamples.spots.first { $0.name == name }!
        return SpotRow(index: 2, v: spot.venue(id: "s", eveningId: ""), ev: nil, score: 0,
                       showScore: false, canSave: false)
    }

    /// Checks every row of `rows`: it starts and ends with a part, each dot sits between the
    /// two parts around it, and every part shows once, in order.
    private func assertDotsOnlyBetweenParts(_ rows: [[Flow.Item]], count: Int, _ label: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        var parts: [Int] = []
        for row in rows {
            guard case .segment = row.first, case .segment = row.last else {
                return XCTFail("\(label): a row starts or ends with a dot: \(row)", file: file, line: line)
            }
            for (k, item) in row.enumerated() {
                switch item {
                case .segment(let s):
                    parts.append(s)
                    if k > 0 { XCTAssertEqual(row[k - 1], .separator(s - 1), label, file: file, line: line) }
                case .separator(let n):
                    XCTAssertEqual(row[k - 1], .segment(n), label, file: file, line: line)
                    XCTAssertEqual(row[k + 1], .segment(n + 1), label, file: file, line: line)
                }
            }
        }
        XCTAssertEqual(parts, Array(0..<count), label, file: file, line: line)
    }

    func testPartsOfTheLines() {
        let pisellino = row("Bar Pisellino")
        XCTAssertEqual(pisellino.nameParts, ["Bar Pisellino", "Wine bar"])
        XCTAssertEqual(pisellino.areaParts, ["West Village", "$$"])
        let plain = SpotRow(index: 1, v: Venue(id: "v", name: "Dante", category: .drinks, eveningId: "",
                                               bucket: .loved, subtype: nil, area: nil, price: nil),
                            ev: nil, score: nil)
        XCTAssertEqual(plain.nameParts, ["Dante"])
        XCTAssertEqual(plain.areaParts, [])
        XCTAssertEqual(SpotRow.spoken(["West Village", "$$"]), "West Village, $$")
    }

    /// The name line ("Bar Pisellino" in body semibold, "Wine bar" in caption) and the area line
    /// ("West Village", "$$"), at standard and accessibility sizes and many row widths.
    func testNoRowStartsOrEndsWithADot() {
        for category in sizes {
            let caption = font(.caption1, category, weight: .medium)
            let name = font(.body, category, weight: .semibold)
            for maxWidth in stride(from: CGFloat(60), through: 400, by: 10) {
                let label = "\(category.rawValue) at \(maxWidth)"
                assertDotsOnlyBetweenParts(
                    Flow.rows(segmentWidths: [width("Bar Pisellino", name), width("Wine bar", caption)],
                              separatorWidth: width("·", caption), gap: gap(3.5, category), maxWidth: maxWidth),
                    count: 2, "name line, \(label)")
                assertDotsOnlyBetweenParts(
                    Flow.rows(segmentWidths: [width("West Village", caption), width("$$", caption)],
                              separatorWidth: width("·", caption), gap: gap(7, category), maxWidth: maxWidth),
                    count: 2, "area line, \(label)")
            }
        }
    }

    /// The review's case: at AX3 the name line's row (about 300pt beside the rank) can't hold
    /// "Bar Pisellino · Wine bar", so "Wine bar" goes to the next row with no dot on either.
    func testReviewCaseAtAX3() {
        let category = UIContentSizeCategory.accessibilityExtraLarge
        let caption = font(.caption1, category, weight: .medium)
        let rows = Flow.rows(
            segmentWidths: [width("Bar Pisellino", font(.body, category, weight: .semibold)), width("Wine bar", caption)],
            separatorWidth: width("·", caption), gap: gap(3.5, category), maxWidth: 300)
        XCTAssertEqual(rows, [[.segment(0)], [.segment(1)]])
    }

    /// Standard text: both lines stay on one row with their dot.
    func testStandardSizeKeepsOneRow() {
        let category = UIContentSizeCategory.large
        let caption = font(.caption1, category, weight: .medium)
        XCTAssertEqual(
            Flow.rows(segmentWidths: [width("Bar Pisellino", font(.body, category, weight: .semibold)),
                                      width("Wine bar", caption)],
                      separatorWidth: width("·", caption), gap: gap(3.5, category), maxWidth: 250),
            [[.segment(0), .separator(0), .segment(1)]])
    }

    /// The drawn rows fit the page at AX3 and at standard text.
    func testRowsFitThePage() {
        for spot in FirstRunExamples.spots {
            for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
                let fitted = XLLayoutProbe.fittingSize(row(spot.name), width: 357, size: size)
                XCTAssertLessThanOrEqual(fitted.width, 358, "\(spot.name) at \(size)")
                XCTAssertGreaterThan(fitted.height, 20, "\(spot.name) at \(size)")
            }
        }
    }

    /// The row number sits beside the name line with `.firstTextBaseline`. A custom layout has no
    /// text baseline unless it reports one, so once "Bar Pisellino · Wine bar" wrapped at AX3 the
    /// "2" sat above the name. With the flow reporting its first row's baseline, the number and
    /// the name (same font) start at the same height.
    func testRowNumberLinesUpWithTheWrappedNameLine() {
        final class Box { var number: CGFloat = -1; var name: CGFloat = -1 }
        let box = Box()
        func reader(_ set: @escaping (CGFloat) -> Void) -> some View {
            GeometryReader { g -> Color in
                set(g.frame(in: .global).minY)
                return Color.clear
            }
        }
        let row = HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("2").font(Theme.body)
                .background(reader { box.number = $0 })
            Flow(gap: 4) {
                Text("Bar Pisellino").font(Theme.body)
                    .background(reader { box.name = $0 })
                Text("·").font(Theme.body)
                Text("Wine bar").font(Theme.body)
            }
        }
        .frame(width: 220, alignment: .leading)
        .environment(\.dynamicTypeSize, .accessibility3)
        let host = UIHostingController(rootView: row)
        host.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(box.number, 0)
        XCTAssertGreaterThanOrEqual(box.name, 0)
        XCTAssertEqual(box.number, box.name, accuracy: 2,
                       "number top \(box.number), name top \(box.name)")
    }
}
