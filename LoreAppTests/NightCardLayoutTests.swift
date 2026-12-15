import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The night card at large text (onboarding's example night, the Nights list, search). As a row at
/// accessibility sizes, the rank and score pill squeezed the title to "Tacos / and a / long / walk".
/// It must stack at every accessibility size and stay a row at every standard size.
@MainActor
final class NightCardLayoutTests: XCTestCase {
    func testStacksAtEveryAccessibilitySize() {
        let accessibility: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                                .accessibility4, .accessibility5]
        for size in accessibility {
            XCTAssertTrue(nightCardStacks(at: size), "\(size)")
        }
    }

    func testStaysARowAtStandardSizes() {
        let standard: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        for size in standard {
            XCTAssertFalse(nightCardStacks(at: size), "\(size)")
        }
    }

    /// At accessibility sizes the stacked card offered the title a single line, so the Nights list
    /// cut night names to one line ("Karaoke on 2n…") (preview round 9, edge-rank-column XL). A
    /// title too long for one line must make the card taller, not be cut off.
    func testLongTitleWrapsAtAccessibilitySizes() {
        let width = XLLayoutProbe.phone.width - 2 * XLLayoutProbe.pagePadding
        for size: DynamicTypeSize in [.accessibility1, .accessibility3, .accessibility5] {
            let short = XLLayoutProbe.fittingSize(card(title: "Tacos"), width: width, size: size).height
            let long = XLLayoutProbe.fittingSize(card(title: "Jazz at midnight, pizza at 3, then the long walk home"),
                                                 width: width, size: size).height
            XCTAssertGreaterThan(long, short + 10, "\(size): the long title was cut to one line")
        }
    }

    private func card(title: String) -> some View {
        var db = AppDatabase()
        db.items["s1"] = Venue(id: "s1", name: "Los Tacos No. 1", category: .dinner, eveningId: "n1")
        let ev = Evening(id: "n1", title: title, person: "Sam", date: "2026-12-06", stopIds: ["s1"])
        return NightCard(ev: ev, rank: 12, score: nil, db: db, fresh: false, bucket: .loved, showScore: false)
    }
}
