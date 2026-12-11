import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The morning debrief's route, "Dante → Bar Pisellino → Los Tacos No. 1". As one Text joined
/// with "  →  " and capped at two lines it could end a row with "→" and split a stop name across
/// rows (the feed route Ben flagged on #126 had the same problem). `MorningDebriefView.RouteLine`
/// flows stop by stop: it wraps only between stops, an arrow leads the row after a wrap, and a
/// stop name stays on one row whenever it fits beside its arrow. Same checks as #126's
/// `ItineraryLineFlowTests`.
@MainActor
final class MorningRouteFlowTests: XCTestCase {
    typealias Flow = MorningDebriefView.RouteFlow

    /// Standard, AX1, AX3 and AX5.
    private let sizes: [UIContentSizeCategory] = [.large, .accessibilityMedium, .accessibilityExtraLarge,
                                                  .accessibilityExtraExtraExtraLarge]

    /// Nights to lay out: a typical one, one with a stop name too long for most rows, a long
    /// night, and a single stop.
    private let nights: [(String, [String])] = [
        ("typical", ["Dante", "Bar Pisellino", "Los Tacos No. 1", "High Line walk"]),
        ("long name", ["Bar Pisellino", "Brooklyn Bridge Park Pier 6 walk", "Dante"]),
        ("long night", ["Joe's Pizza", "Dante", "Bar Pisellino", "Los Tacos No. 1", "Westlight",
                        "Brooklyn Bridge Park Pier 6 walk", "Bar #1"]),
        ("one stop", ["Dante"]),
    ]

    private func font(_ category: UIContentSizeCategory) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .caption1,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
        // Theme.caption is the caption style at medium weight.
        return UIFont.systemFont(ofSize: size, weight: .medium)
    }

    private func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func gap(_ category: UIContentSizeCategory) -> CGFloat {
        UIFontMetrics(forTextStyle: .caption1)
            .scaledValue(for: 3.5, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    private struct Measured {
        let parts: [String]
        let joins: [Flow.Join]
        let widths: [CGFloat]
        let arrow: CGFloat
        let gap: CGFloat
    }

    /// Each stop's natural width in the font the line draws with.
    private func measure(_ names: [String], _ category: UIContentSizeCategory) -> Measured {
        let f = font(category)
        let parts = MorningDebriefView.routeParts(names)
        return Measured(parts: parts, joins: MorningDebriefView.routeJoins(parts.count),
                        widths: parts.map { width($0, f) }, arrow: width("→", f), gap: gap(category))
    }

    private func rows(_ m: Measured, _ maxWidth: CGFloat) -> [[Flow.Placed]] {
        Flow.rows(widths: m.widths, joins: m.joins, arrowWidth: m.arrow, dotWidth: 0, gap: m.gap,
                  maxWidth: maxWidth)
    }

    private func rowOf(_ part: Int, in rows: [[Flow.Placed]]) -> Int? {
        rows.firstIndex { $0.contains { $0.item == .part(part) } }
    }

    /// Every rule of the route line, for one set of rows.
    private func assertRouteRules(_ rows: [[Flow.Placed]], _ m: Measured, maxWidth: CGFloat, _ label: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        // Every stop shows once, in order: nothing is cut off by a row cap.
        let parts = rows.flatMap { $0 }.compactMap { p -> Int? in
            if case .part(let i) = p.item { return i } else { return nil }
        }
        XCTAssertEqual(parts, Array(m.parts.indices), "\(label): stops", file: file, line: line)

        for (r, row) in rows.enumerated() {
            let text = row.map { "\($0.item)" }.joined(separator: " ")
            // No row ends with "→".
            if case .separator = row.last?.item {
                XCTFail("\(label): row \(r) ends with an arrow: \(text)", file: file, line: line)
            }
            for (k, placed) in row.enumerated() {
                guard case .separator(let i) = placed.item else { continue }
                XCTAssertEqual(m.joins[i], .arrow, "\(label): \(text)", file: file, line: line)
                // An arrow sits right before its stop; mid-row, right after the stop before it.
                XCTAssertEqual(k + 1 < row.count ? row[k + 1].item : nil, .part(i), "\(label): \(text)",
                               file: file, line: line)
                if k > 0 {
                    XCTAssertEqual(row[k - 1].item, .part(i - 1), "\(label): \(text)", file: file, line: line)
                }
            }
            // Nothing runs past the row (a stop wider than a row is capped and wraps inside itself).
            for placed in row {
                XCTAssertLessThanOrEqual(placed.x + placed.width, maxWidth + 0.5, "\(label): \(text)",
                                         file: file, line: line)
            }
        }

        for i in m.parts.indices.dropFirst() {
            guard let r = rowOf(i, in: rows), let before = rowOf(i - 1, in: rows) else { continue }
            // Every arrow is drawn once; after a wrap it leads the row: "→ Los Tacos No. 1".
            let arrows = rows.flatMap { $0 }.filter { $0.item == .separator(i) }.count
            XCTAssertEqual(arrows, 1, "\(label): arrow before stop \(i)", file: file, line: line)
            if r != before {
                XCTAssertEqual(rows[r].first?.item, .separator(i),
                               "\(label): stop \(i) wrapped without its arrow leading", file: file, line: line)
            }
        }

        // A stop name stays on one row whenever it fits one beside its arrow.
        for (i, part) in m.parts.enumerated() {
            guard let r = rowOf(i, in: rows),
                  let placed = rows[r].first(where: { $0.item == .part(i) }) else { continue }
            let lead = i > 0 ? m.arrow + Flow.padding(.arrow, gap: m.gap) : 0
            if m.widths[i] <= maxWidth - lead {
                XCTAssertEqual(placed.width, m.widths[i], accuracy: 0.01,
                               "\(label): \"\(part)\" split though it fits a row", file: file, line: line)
            }
        }
    }

    func testPartsAndJoins() {
        let names = ["Dante", "Bar Pisellino", "Los Tacos No. 1"]
        XCTAssertEqual(MorningDebriefView.routeParts(names), ["Dante", "Bar Pisellino", "Los Tacos No.\u{00A0}1"])
        XCTAssertEqual(MorningDebriefView.routeJoins(3).dropFirst(), [.arrow, .arrow])
        XCTAssertEqual(MorningDebriefView.routeJoins(1).count, 1)
        XCTAssertTrue(MorningDebriefView.routeJoins(0).isEmpty)
    }

    /// The local stand-in for LoreCore's `keepingNumbersWithLabels` (#126): "No. 1" stays together.
    func testNumbersStayWithTheirLabels() {
        let nbsp = "\u{00A0}"
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("Los Tacos No. 1"), "Los Tacos No.\(nbsp)1")
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("Pier 57"), "Pier\(nbsp)57")
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("Bar #1"), "Bar\(nbsp)#1")
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("No. # 3"), "No.\(nbsp)#\(nbsp)3")
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("Brooklyn Bridge Park Pier 6 walk"),
                       "Brooklyn Bridge Park Pier\(nbsp)6 walk")
        // Not a number on its own: left alone.
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("2nd Ave Deli"), "2nd Ave Deli")
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("Room 2B"), "Room 2B")
        XCTAssertEqual(MorningDebriefView.keepingNumbersWithLabels("Dante"), "Dante")
    }

    func testVoiceOverReadsTheRouteOnce() {
        let label = MorningDebriefView.routeSpokenLabel(["Dante", "Bar Pisellino", "Los Tacos No. 1"])
        XCTAssertEqual(label, "Dante, then Bar Pisellino, then Los Tacos No. 1.")
        XCTAssertFalse(label.contains("→"))
        XCTAssertFalse(label.contains("\u{00A0}"), "VoiceOver reads the stored names")
        XCTAssertEqual(MorningDebriefView.routeSpokenLabel(["Dante"]), "Dante.")
        XCTAssertEqual(MorningDebriefView.routeSpokenLabel([]), "")
    }

    /// The rules at standard, AX1, AX3 and AX5 across row widths 160–420pt, for each night.
    func testRowBreakingRules() {
        for category in sizes {
            for (name, stops) in nights {
                let m = measure(stops, category)
                for maxWidth in stride(from: CGFloat(160), through: 420, by: 5) {
                    assertRouteRules(rows(m, maxWidth), m, maxWidth: maxWidth,
                                     "\(name), \(category.rawValue) at \(maxWidth)")
                }
            }
        }
    }

    /// The review case: in the debrief card (about 321pt on a 393pt phone) the old line could end
    /// row 1 with "→" and split "Los Tacos No. 1". Now a wrapped stop is led by its arrow, and at
    /// standard text and AX1 every stop of the typical night is whole.
    func testReviewCaseInTheCard() {
        for category in sizes {
            let m = measure(nights[0].1, category)
            let rows = rows(m, 321)
            assertRouteRules(rows, m, maxWidth: 321, "card, \(category.rawValue)")
            guard category == .large || category == .accessibilityMedium else { continue }
            for i in m.parts.indices {
                let placed = rows.flatMap { $0 }.first { $0.item == .part(i) }!
                XCTAssertEqual(placed.width, m.widths[i], accuracy: 0.01, "\(category.rawValue): \(m.parts[i]) split")
            }
        }
    }

    /// Standard text with a short route still takes one row, as before.
    func testShortRouteStaysOnOneRowAtStandardSize() {
        let m = measure(["Dante", "Bar Pisellino"], .large)
        for maxWidth in stride(from: CGFloat(200), through: 420, by: 5) {
            XCTAssertEqual(rows(m, maxWidth).count, 1, "at \(maxWidth)")
        }
    }

    private func fittingSize<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize) -> CGSize {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
    }

    /// The drawn line fits its width at every size, and shows every stop: a long night at
    /// standard text takes more than two lines instead of being cut off with "…".
    func testDrawnLineFitsAndShowsEveryStop() {
        let line = MorningDebriefView.RouteLine(names: nights[2].1)
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5] {
            for width in [CGFloat(200), 321] {
                let fitted = fittingSize(line, width: width, size: size)
                XCTAssertLessThanOrEqual(fitted.width, width + 1, "\(size) at \(width)")
                XCTAssertGreaterThan(fitted.height, 10, "\(size) at \(width)")
            }
        }
        let standard = fittingSize(line, width: 200, size: .large)
        XCTAssertGreaterThan(standard.height, font(.large).lineHeight * 2.5,
                             "a long night shows all its stops at standard text: \(standard)")
    }
}
