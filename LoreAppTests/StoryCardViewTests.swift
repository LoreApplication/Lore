import SwiftUI
import UIKit
import XCTest
import LoreCore
@testable import LoreApp

/// The share card (Dec 23) drawn: every case is 1080x1920, words sit between Instagram's bars, and
/// a private stop's name reaches no design of the card.
@MainActor
final class StoryCardViewTests: XCTestCase {

    private func photo(_ color: UIColor, _ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func data(_ title: String, _ names: [String]) -> ShareCardData {
        ShareCardData(title: title, person: "Sam", score: 9.1, dateLabel: "Dec 19, 2026",
                      venues: names.map { (name: $0, category: Category.drinks, timeMinutes: Int?.none) }, photoURLs: [])
    }

    func testEveryCaseRendersAt1080x1920() throws {
        let tall = photo(.white, CGSize(width: 900, height: 1600)), wide = photo(.orange, CGSize(width: 1600, height: 900))
        let many = (1...14).map { "Bar number \($0)" }
        let cases: [(String, ShareCardData, UIImage?)] = [
            ("tall photo", data("WV Holiday Bar Crawl", ["Dante", "Smalls"]), tall),
            ("wide photo", data("WV Holiday Bar Crawl", ["Dante", "Smalls"]), wide),
            ("no photo", data("Dante", ["Dante"]), nil),
            ("empty image", data("Dante", ["Dante"]), UIImage()),
            ("many stops", data("WV Holiday Bar Crawl", many), wide),
            ("no stops", data("", []), nil),
            ("long name", data(String(repeating: "Smalls until close ", count: 12), many), tall),
        ]
        for (name, data, photo) in cases {
            let image = try XCTUnwrap(StoryCardView.render(data: data, photo: photo)?.cgImage, name)
            XCTAssertEqual(image.width, 1080, name)
            XCTAssertEqual(image.height, 1920, name)
        }
    }

    /// The name is measured in the bundled font, so each line fits the card.
    func testTheNameFitsInItsRealFont() throws {
        let font = try XCTUnwrap(UIFont(name: Facelift.FontName.serifSemiBoldItalic, size: 100))
        for name in ["WV Holiday Bar Crawl", "Employees Only", String(repeating: "Smalls until close ", count: 12)] {
            let fitted = StoryCardView.fittedTitle(name)
            for line in fitted.lines {
                let width = Double((line as NSString).size(withAttributes: [.font: font]).width) * fitted.size / 100
                XCTAssertLessThanOrEqual(width, StoryCardSpec.width + 0.5, line)
            }
        }
        XCTAssertEqual(StoryCardView.fittedTitle("WV Holiday Bar Crawl").lines, ["WV Holiday", "Bar Crawl"])
    }

    /// Someone's place loses its name and spot before any design of the card sees it.
    func testAPrivateStopIsKeptOffEveryDesign() {
        let stops = [
            RevealStopInfo(name: "Dante", category: .drinks, subtype: nil, score: 9, highlight: false, bucket: .loved,
                           timeMinutes: 1270),
            RevealStopInfo(name: "Sam's place", category: .other, subtype: PrivatePlace.subtype, score: 9,
                           highlight: false, bucket: .loved, timeMinutes: 1400),
        ]
        let result = RevealResult(nightScore: 9, position: 2, total: 12, aggregate: 9, stops: stops, person: "",
                                  title: "WV Holiday Bar Crawl", bucket: .loved, showNightScore: true,
                                  showStopScores: true, date: "2026-12-12")
        let card = RevealStepView.shareData(for: result)
        XCTAssertEqual(card.venues.map { $0.name }, ["Dante", "A private place"], "the older designs")
        XCTAssertEqual(card.storyContent.names, ["Dante"], "the photo card leaves it out")

        var placed = data("Night", ["Dante", "Sam's place"])
        placed.venuePlaces = [NightSkyPlace(latitude: 40.7, longitude: -74), NightSkyPlace(latitude: 40.6, longitude: -73.9)]
        let hidden = placed.hidingPrivatePlaces([nil, PrivatePlace.subtype])
        XCTAssertNotNil(hidden.venuePlaces[0])
        XCTAssertNil(hidden.venuePlaces[1])
        XCTAssertEqual(hidden.privateStops, [1])
    }
}
