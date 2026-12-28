import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The Hall of Fame ask at the accessibility text sizes: the seal, the words and Yes were in one row,
/// so the words had about a third of the card, and Yes stayed small.
@MainActor
final class HallOfFameLargeTextTests: XCTestCase {
    private let width: CGFloat = 361

    override func tearDown() async throws {
        HallOfFameStore.shared.setForScreenshots([])
    }

    private func height<V: View>(_ view: V, _ size: DynamicTypeSize, width: CGFloat) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    private var card: some View {
        HallOfFameAskCard(nightId: HallOfFameShots.revealNightId, day: "2026-12-12", titleFor: { _ in nil }, animates: false)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(HallOfFame.askTitle).font(HallOfFameFont.italic(22, relativeTo: .title3, semibold: true))
                .fixedSize(horizontal: false, vertical: true)
            Text(HallOfFame.askLine).font(HallOfFameFont.mono(12)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func testTheWordsHaveTheCardsWholeWidthAtLargeText() {
        HallOfFameStore.shared.setForScreenshots([])
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let pill = max(44, Theme.scaledSize(15, at: size) * 1.3)
            // 62 of seal, 12 between each, 12 above and below; the words across all but the card's 14 pt edges.
            let stacked = 62 + 12 + height(words, size, width: width - 28) + 12 + pill + 24
            XCTAssertEqual(height(card, size, width: width), stacked, accuracy: 14, "\(size)")
        }
    }

    func testItStaysOneRowAtTheUsualSizes() {
        HallOfFameStore.shared.setForScreenshots([])
        for size in [DynamicTypeSize.small, .large] {
            XCTAssertLessThan(height(card, size, width: width), 62 + 12 + 44 + 24, "\(size): stacked")
        }
    }
}
