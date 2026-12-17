import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// XL check from the "streaks on the profile only" screenshots (Dec 15 2026). At AX5:
/// - Year in review's night cards broke titles mid-word and squeezed stop chips to a letter per
///   line beside the rank and the score pill. They now stack like `NightCard`.
/// - Profile's Who you go with / Your top spots rows broke names mid-word ("Dumplin g Den") beside
///   the count and cut "Nights average" short. The count now goes under the text.
@MainActor
final class YearAndProfileXLTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func review() -> YearReview {
        let c = cal
        let nights = (0..<3).map { i -> StatNight in
            StatNight(id: "local:n\(i)", nightId: "n\(i)", title: "Rooftop sunset \(i + 1)", person: "Sam",
                      date: "", day: c.date(from: DateComponents(year: 2026, month: 11, day: 2 + 7 * i))!,
                      score: Double(6 + i),
                      stops: [StatStop(name: "Dumpling Den", category: .dinner, subtype: nil, area: nil,
                                       highlight: true, score: nil)])
        }
        return YearReview(year: 2026, nights: nights, now: c.date(from: DateComponents(year: 2026, month: 12, day: 9))!,
                          calendar: c)
    }

    private func frame(_ label: String, in elements: [NSObject]) throws -> CGRect {
        try XCTUnwrap(elements.first { $0.accessibilityLabel == label }, "no \(label)").accessibilityFrame
    }

    /// The best night's score pill sits beside its title at standard size, and under it at AX5.
    func testYearNightCardsStackAtAccessibilitySizes() throws {
        let content = VStack(alignment: .leading, spacing: 18) {
            YearReviewContent(review: review(), calendar: cal, showScores: true)
        }.padding(18)
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(content, size: size, height: 6_000) { elements in
                let title = try frame("Rooftop sunset 3", in: elements)
                let pill = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").hasPrefix("Score 8.0") },
                                         "no pill: \(ScreenElements.labels(elements))").accessibilityFrame
                // "#2" stays on one line (it broke into "#" over "2" in a fixed 24pt column).
                let rank = try frame("#2", in: elements)
                XCTAssertGreaterThan(rank.width, rank.height / 2, "\(size): \"#2\" wrapped onto two lines")
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(pill.minY, title.maxY - 0.5, "AX5: the pill isn't under the title")
                } else {
                    XCTAssertLessThan(pill.minY, title.maxY, "standard: the pill should sit beside the title")
                }
            }
        }
    }

    /// The visit count sits at the row's end at standard size and under the name at AX5, so the
    /// name gets the row's width.
    func testRankedStatRowPutsTheCountUnderTheNameAtAccessibilitySizes() throws {
        let row = RankedStatRow(index: 1, title: "Dumpling Den", detail: "Dumplings", sub: "Nights average 8.0",
                                starred: true, count: 3).padding(.horizontal, 16)
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(row, size: size) { elements in
                let count = try frame("3×", in: elements)
                let sub = try frame("Nights average 8.0", in: elements)
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(count.minY, sub.maxY - 0.5, "AX5: the count isn't under the text")
                } else {
                    XCTAssertGreaterThan(count.minX, sub.maxX, "standard: the count should end the row")
                }
            }
        }
    }
}
