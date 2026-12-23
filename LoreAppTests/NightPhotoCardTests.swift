import SwiftUI
import XCTest
@testable import LoreApp

/// The photo cards at the top of a profile's Nights tab keep their shape with no photo, and grow
/// rather than cut a long title or big text.
@MainActor
final class NightPhotoCardTests: XCTestCase {
    private let long = Array(repeating: "Dante, then Bar Pisellino, then Employees Only", count: 6).joined(separator: ", ")

    private func height(_ title: String, _ size: NightPhotoCard.Size, width: CGFloat = 363,
                        text: DynamicTypeSize = .large) -> CGFloat {
        let card = NightPhotoCard(photoURL: nil, title: title, detail: "Dec 2026 · 4 stops · West Village", size: size)
            .environment(\.dynamicTypeSize, text)
        return UIHostingController(rootView: card)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    func testACardWithoutAPhotoKeepsItsShape() {
        XCTAssertEqual(height("Dante", .hero), 363, accuracy: 1)
        XCTAssertEqual(height("Dante", .tall, width: 240), 300, accuracy: 1)
        XCTAssertEqual(height("Dante", .wide), 242, accuracy: 1)
    }

    func testABigCardGrowsWithALongTitleAndBigText() {
        XCTAssertGreaterThan(height(long, .hero), 380)
        XCTAssertGreaterThan(height(long, .wide, text: .accessibility3), 380)
    }

    func testLatelysRowStaysOneHeight() {
        XCTAssertEqual(height(long, .tall, width: 240), 300, accuracy: 1)
    }
}
