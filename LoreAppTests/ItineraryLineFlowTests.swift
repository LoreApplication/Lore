import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The feed's route line, "8 PM Los Tacos No. 1 → High Line walk → Westlight · Westlight was the
/// highlight". As one wrapped Text it left an arrow at the end of a row ("High Line walk →"),
/// glued "Westlight · Westlight…" together, and at large text split stop names ("8 PM Los Tacos" /
/// "No. 1 → High Line" / "walk →"). `ItineraryLine.RouteFlow` wraps between parts only: an arrow
/// leads the row after a wrap, the dot before the highlight is dropped at a wrap, and a stop name
/// stays on one row whenever it fits.
@MainActor
final class ItineraryLineFlowTests: XCTestCase {
    typealias Flow = ItineraryLine.RouteFlow

    /// Standard, AX1, AX3 and AX5.
    private let sizes: [UIContentSizeCategory] = [.large, .accessibilityMedium, .accessibilityExtraLarge,
                                                  .accessibilityExtraExtraExtraLarge]

    private func font(_ category: UIContentSizeCategory, weight: UIFont.Weight) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .caption1,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    private func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func gap(_ category: UIContentSizeCategory) -> CGFloat {
        UIFontMetrics(forTextStyle: .caption1)
            .scaledValue(for: 3.5, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    /// The example post's stops, as the example card builds them (the time on the first stop).
    private func exampleStops(withTime: Bool = true) -> [FeedStop] {
        let post = FirstRunExamples.feedPost
        return feedStops(post.stops, start: withTime ? post.startMinutes : nil)
    }

    /// The route Ben reviewed: the example post's stops before #247 made it a two-bar West Village
    /// crawl. Kept here because it has what the line's rules need: a numbered name, a three-word
    /// stop, two arrows and a highlight note.
    private func reviewStops(withTime: Bool = true) -> [FeedStop] {
        feedStops([FirstRunExamples.losTacos, FirstRunExamples.highLine, FirstRunExamples.westlight],
                  start: withTime ? 20 * 60 : nil)
    }

    private func feedStops(_ stops: [ExampleStop], start: Int?) -> [FeedStop] {
        stops.enumerated().map { i, s in
            FeedStop(name: s.name, category: s.category, subtype: s.subtype, highlight: s.highlight,
                     repeatCount: 1, timeMinutes: i == 0 ? start : nil)
        }
    }

    /// A night with a long stop name, to check names that can't fit a row.
    private var longNameStops: [FeedStop] {
        [FeedStop(name: "Bar Pisellino", category: .drinks, subtype: nil, highlight: false, repeatCount: 1,
                  timeMinutes: 21 * 60 + 30),
         FeedStop(name: "Brooklyn Bridge Park Pier 6 walk", category: .activity, subtype: nil, highlight: true,
                  repeatCount: 1),
         FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 1)]
    }

    private struct Measured {
        let parts: [ItineraryLine.Part]
        let joins: [Flow.Join]
        let widths: [CGFloat]
        let arrow: CGFloat
        let dot: CGFloat
        let gap: CGFloat
    }

    /// Each part's natural width in the fonts the line draws with.
    private func measure(_ stops: [FeedStop], _ category: UIContentSizeCategory) -> Measured {
        let regular = font(category, weight: .medium)
        let bold = font(category, weight: .semibold)
        let parts = ItineraryLine.parts(stops)
        let widths: [CGFloat] = parts.map { part in
            switch part {
            case .icon:
                let image = UIImage(systemName: ItineraryLine.iconName,
                                    withConfiguration: UIImage.SymbolConfiguration(font: regular))
                return ceil(image?.size.width ?? regular.pointSize)
            case .time(let t): return width(t, bold)
            case .stop(let s), .note(let s): return width(s, regular)
            }
        }
        return Measured(parts: parts, joins: ItineraryLine.joins(parts), widths: widths,
                        arrow: width("→", regular), dot: width("·", regular), gap: gap(category))
    }

    private func rows(_ m: Measured, _ maxWidth: CGFloat) -> [[Flow.Placed]] {
        Flow.rows(widths: m.widths, joins: m.joins, arrowWidth: m.arrow, dotWidth: m.dot, gap: m.gap,
                  maxWidth: maxWidth)
    }

    private func rowOf(_ part: Int, in rows: [[Flow.Placed]]) -> Int? {
        rows.firstIndex { $0.contains { $0.item == .part(part) } }
    }

    /// Every rule of the route line, for one set of rows.
    private func assertRouteRules(_ rows: [[Flow.Placed]], _ m: Measured, maxWidth: CGFloat, _ label: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        // Every part shows once, in order.
        let parts = rows.flatMap { $0 }.compactMap { p -> Int? in
            if case .part(let i) = p.item { return i } else { return nil }
        }
        XCTAssertEqual(parts, Array(m.parts.indices), "\(label): parts", file: file, line: line)

        for (r, row) in rows.enumerated() {
            let text = row.map { "\($0.item)" }.joined(separator: " ")
            // No row ends with "→" or "·".
            if case .separator = row.last?.item {
                XCTFail("\(label): row \(r) ends with a separator: \(text)", file: file, line: line)
            }
            // No row starts with "·".
            if case .separator(let i) = row.first?.item, m.joins[i] == .dot {
                XCTFail("\(label): row \(r) starts with a dot: \(text)", file: file, line: line)
            }
            for (k, placed) in row.enumerated() {
                guard case .separator(let i) = placed.item else { continue }
                XCTAssertTrue(m.joins[i] == .arrow || m.joins[i] == .dot, "\(label): \(text)", file: file, line: line)
                // A separator sits right before its part; mid-row, right after the part before it.
                XCTAssertEqual(k + 1 < row.count ? row[k + 1].item : nil, .part(i), "\(label): \(text)",
                               file: file, line: line)
                if k > 0 {
                    XCTAssertEqual(row[k - 1].item, .part(i - 1), "\(label): \(text)", file: file, line: line)
                }
            }
            // Nothing runs past the row (a part wider than a row is capped and wraps inside itself).
            for placed in row {
                XCTAssertLessThanOrEqual(placed.x + placed.width, maxWidth + 0.5, "\(label): \(text)",
                                         file: file, line: line)
            }
        }

        for i in m.parts.indices.dropFirst() {
            guard let r = rowOf(i, in: rows), let before = rowOf(i - 1, in: rows) else { continue }
            let hasSeparator = rows[r].contains { $0.item == .separator(i) }
            switch m.joins[i] {
            case .arrow:
                // Every arrow is drawn; after a wrap it leads the row: "→ High Line walk".
                XCTAssertTrue(hasSeparator, "\(label): arrow before part \(i) missing", file: file, line: line)
                if r != before {
                    XCTAssertEqual(rows[r].first?.item, .separator(i),
                                   "\(label): part \(i) wrapped without its arrow leading", file: file, line: line)
                }
            case .dot:
                // The dot shows only when the note shares the row with the stop before it.
                XCTAssertEqual(hasSeparator, r == before, "\(label): dot before part \(i)", file: file, line: line)
            case .glue:
                XCTAssertEqual(r, before, "\(label): glued part \(i) wrapped", file: file, line: line)
            case .space:
                XCTAssertFalse(hasSeparator, label, file: file, line: line)
            }
        }

        // A stop name stays on one row whenever it fits one (beside its arrow, if it has one).
        for (i, part) in m.parts.enumerated() {
            guard case .stop = part, let r = rowOf(i, in: rows),
                  let placed = rows[r].first(where: { $0.item == .part(i) }) else { continue }
            let lead = m.joins[i] == .arrow ? m.arrow + Flow.padding(.arrow, gap: m.gap) : 0
            if m.widths[i] <= maxWidth - lead {
                XCTAssertEqual(placed.width, m.widths[i], accuracy: 0.01,
                               "\(label): stop \(part) split though it fits a row", file: file, line: line)
            }
        }
    }

    func testPartsAndJoins() {
        let parts = ItineraryLine.parts(reviewStops())
        XCTAssertEqual(parts, [.icon, .time("8 PM"), .stop("Los Tacos No.\u{00A0}1"), .stop("High Line walk"),
                               .stop("Westlight"), .note("Westlight was the highlight")])
        XCTAssertEqual(ItineraryLine.joins(parts).dropFirst(), [.glue, .space, .arrow, .arrow, .dot])
        // No time: the first stop follows the icon with a space, so it can take a row of its own.
        let untimed = ItineraryLine.parts(reviewStops(withTime: false))
        XCTAssertEqual(ItineraryLine.joins(untimed).dropFirst(), [.space, .arrow, .arrow, .dot])
        // The example post (#247): two West Village bars, Dante the highlight.
        let example = ItineraryLine.parts(exampleStops())
        XCTAssertEqual(example, [.icon, .time("8 PM"), .stop("Bar Pisellino"), .stop("Dante"),
                                 .note("Dante was the highlight")])
        XCTAssertEqual(ItineraryLine.joins(example).dropFirst(), [.glue, .space, .arrow, .dot])
    }

    func testVoiceOverReadsTheRouteOnce() {
        XCTAssertEqual(ItineraryLine.spokenLabel(reviewStops()),
                       "8 PM, Los Tacos No. 1, then High Line walk, then Westlight. Westlight was the highlight.")
        XCTAssertEqual(ItineraryLine.spokenLabel(reviewStops(withTime: false)),
                       "Los Tacos No. 1, then High Line walk, then Westlight. Westlight was the highlight.")
        XCTAssertFalse(ItineraryLine.spokenLabel(reviewStops()).contains("→"))
        XCTAssertEqual(ItineraryLine.spokenLabel(exampleStops()),
                       "8 PM, Bar Pisellino, then Dante. Dante was the highlight.")
        XCTAssertEqual(ItineraryLine.spokenLabel([]), "")
    }

    /// The rules at standard, AX1, AX3 and AX5 across row widths 160–420pt, for the reviewed route
    /// (with and without a start time), the example night, and a night with a stop name too long
    /// for most rows.
    func testRowBreakingRules() {
        for category in sizes {
            for (name, stops) in [("review", reviewStops()), ("untimed", reviewStops(withTime: false)),
                                  ("example", exampleStops()), ("example untimed", exampleStops(withTime: false)),
                                  ("long name", longNameStops)] {
                let m = measure(stops, category)
                for maxWidth in stride(from: CGFloat(160), through: 420, by: 5) {
                    assertRouteRules(rows(m, maxWidth), m, maxWidth: maxWidth,
                                     "\(name), \(category.rawValue) at \(maxWidth)")
                }
            }
        }
    }

    /// Ben's XL case: at AX3 in the example card (about 328pt), "Los Tacos No. 1" and "High Line
    /// walk" each stay on one row, and "High Line walk" is led by its arrow.
    func testReviewCaseAtAX3() {
        let m = measure(reviewStops(), .accessibilityExtraLarge)
        let rows = rows(m, 328)
        assertRouteRules(rows, m, maxWidth: 328, "AX3 at 328")
        for i in [2, 3, 4] {
            let placed = rows.flatMap { $0 }.first { $0.item == .part(i) }!
            XCTAssertEqual(placed.width, m.widths[i], accuracy: 0.01, "\(m.parts[i]) split")
        }
        let highLine = rowOf(3, in: rows)!
        if highLine != rowOf(2, in: rows) { XCTAssertEqual(rows[highLine].first?.item, .separator(3)) }
    }

    /// Standard text stays as compact as the old line: two rows in the card, with the stops on the
    /// first and the note last. With room for the whole route, the note takes the next row with no
    /// dot.
    func testStandardSizeStaysCompact() {
        let m = measure(reviewStops(), .large)
        for maxWidth in stride(from: CGFloat(290), through: 420, by: 5) {
            let rows = rows(m, maxWidth)
            XCTAssertLessThanOrEqual(rows.count, 2, "at \(maxWidth): \(rows)")
            XCTAssertEqual(rows.first?.prefix(4).map(\.item), [.part(0), .part(1), .part(2), .separator(3)],
                           "at \(maxWidth)")
            XCTAssertEqual(rows.last?.last?.item, .part(5))
        }
        let full = m.widths[0...4].reduce(0, +) + 2 * (m.arrow + 2 * Flow.padding(.arrow, gap: m.gap)) + 2 * m.gap
        let wide = rows(m, ceil(full))
        XCTAssertEqual(wide.count, 2)
        XCTAssertEqual(wide[0].last?.item, .part(4), "the whole route on row 1")
        XCTAssertEqual(wide[1].map(\.item), [.part(5)], "the note alone, no dot")
    }

    /// The drawn line fits its width at every size, and at standard text it is at most two lines.
    func testDrawnLineFits() {
        let line = ItineraryLine(stops: reviewStops())
        for drawn in [line, ItineraryLine(stops: exampleStops())] {
            for size in [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5] {
                for width in [CGFloat(200), 328] {
                    let fitted = XLLayoutProbe.fittingSize(drawn, width: width, size: size)
                    XCTAssertLessThanOrEqual(fitted.width, width + 1, "\(size) at \(width)")
                    XCTAssertGreaterThan(fitted.height, 10, "\(size) at \(width)")
                }
            }
        }
        let standard = XLLayoutProbe.fittingSize(line, width: 328, size: .large)
        XCTAssertLessThanOrEqual(standard.height, font(.large, weight: .medium).lineHeight * 2.6,
                                 "standard text: \(standard)")
    }
}
