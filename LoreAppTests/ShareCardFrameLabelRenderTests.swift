import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The exported share card draws nothing on a photo frame with no stop to name (it used to print the
/// editing prompt "Add a stop" there). A stop with a blank name gets no label either, so a card
/// missing a stop and a card with a blank one in its place must come out as the same image.
@MainActor
final class ShareCardFrameLabelRenderTests: XCTestCase {
    private func pixels(stops: [String], photos: Int) throws -> Data {
        let keys = (0..<photos).map { "photo-\($0)" }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let card = ShareCardView(
            data: ShareCardData(title: "Night", person: "", score: 8, dateLabel: "Dec 6",
                                venues: stops.map { (name: $0, category: Category.dinner) }, photoURLs: keys),
            theme: .light,
            images: Dictionary(uniqueKeysWithValues: keys.map { ($0, photo) }))
        return try XCTUnwrap(card.exportedImage()?.pngData())
    }

    func testFramesPastTheLastStopHaveNoLabel() throws {
        let fewer = try pixels(stops: ["Taco Spot"], photos: 2)
        XCTAssertEqual(fewer, try pixels(stops: ["Taco Spot", " "], photos: 2))
        XCTAssertNotEqual(fewer, try pixels(stops: ["Taco Spot", "Wine Bar"], photos: 2),
                          "a real stop is still labeled")
    }

    func testNightWithNoStopsHasNoLabels() throws {
        for photos in [0, 4] {
            let none = try pixels(stops: [], photos: photos)
            XCTAssertEqual(none, try pixels(stops: [" "], photos: photos))
            XCTAssertNotEqual(none, try pixels(stops: ["Taco Spot"], photos: photos))
        }
    }
}
