import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Ben's #134 review (compare-friends at XL): "Share the comparison" covered Sam's card, so
/// "It was fine" was hidden. The button now follows the cards when they don't fit.
@MainActor
final class CompareLayoutXLTests: XCTestCase {

    private let sides = [CompareSide(name: "noah", position: 1, bucket: .loved, isMe: true),
                         CompareSide(name: "Sam", position: 4, bucket: .fine, isMe: false),
                         CompareSide(name: "Priya", position: nil, bucket: nil, isMe: false)]

    private func page() -> some View {
        XLLayoutProbe.flowPage(
            CompareLayout(title: "Tacos and a long walk", subtitle: "Dec 6 · you and Sam and Priya were there",
                          onClose: {}, onShare: {}) {
                CompareCards(sides: sides)
            })
    }

    func testShareButtonNeverCoversACard() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let elements = XLLayoutProbe.elements(page(), size: size)
            XCTAssertEqual(XLLayoutProbe.covered(by: "Share the comparison", in: elements), [], "\(size)")
            XCTAssertTrue(elements.contains { $0.label.contains("It was fine") }, "\(size): \(elements.map(\.label))")
            XCTAssertEqual(XLLayoutProbe.offTheSides(elements), [], "\(size)")
        }
    }

    func testNoShareButtonWithoutAnAction() {
        let view = XLLayoutProbe.flowPage(CompareLayout(title: "Tacos", subtitle: "") { CompareCards(sides: sides) })
        let elements = XLLayoutProbe.elements(view, size: .large)
        XCTAssertNil(XLLayoutProbe.find("Share the comparison", in: elements))
    }
}
