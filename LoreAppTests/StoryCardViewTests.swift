import SwiftUI
import UIKit
import XCTest
import LoreCore
@testable import LoreApp

/// The share card (Dec 23) drawn: every case is 1080x1920, the words fit in their real fonts, the
/// score and the small prints follow their rules, and a private stop reaches no design of the card.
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
            for prints in [[], [wide], [wide, tall], [UIImage(), tall, wide, wide]] {
                let image = try XCTUnwrap(StoryCardView.render(data: data, photo: photo, prints: prints)?.cgImage, name)
                XCTAssertEqual(image.width, 1080, name)
                XCTAssertEqual(image.height, 1920, name)
            }
        }
    }

    /// Every harness screen draws, with its real sky.
    func testEveryHarnessCardRenders() throws {
        for name in StoryCardShotScreen.screens {
            let data = StoryCardShotScreen.data(name), photos = StoryCardShotScreen.photos(name)
            XCTAssertNotNil(data.storySky, name)
            let prints = data.storyPrints(main: "main", images: photos)
            XCTAssertEqual(prints.count, 2, name)
            let image = try XCTUnwrap(StoryCardView.render(data: data, photo: photos["main"], prints: prints)?.cgImage, name)
            XCTAssertEqual(image.width, 1080, name)
            XCTAssertEqual(image.height, 1920, name)
        }
    }

    /// The score is there on a night you loved, and never on another or while scores are locked.
    func testTheScoreIsOnlyOnANightYouLoved() {
        var card = data("Night", ["Dante"])
        XCTAssertNil(card.storyContent.score, "no band known")
        for (bucket, shown) in [(Bucket.loved, "9.1"), (.fine, nil), (.meh, nil)] as [(Bucket, String?)] {
            card.bandLabel = band(for: bucket).label
            XCTAssertEqual(card.storyContent.score, shown, "\(bucket)")
        }
        var locked = ShareCardData(title: "Night", person: "", score: nil, dateLabel: "", venues: [], photoURLs: [])
        locked.bandLabel = band(for: .loved).label
        XCTAssertNil(locked.storyContent.score)
        XCTAssertFalse(locked.storyContent.hasRow)
    }

    /// Who was there fits beside the score in the real fonts, and the count is right.
    func testThePeopleFitBesideTheScore() throws {
        for name in ["story-card", "story-card-many", "story-card-long"] {
            let content = StoryCardShotScreen.data(name).storyContent
            let people = try XCTUnwrap(StoryCardView.fittedPeople(content), name)
            let who = try XCTUnwrap(content.people)
            XCTAssertTrue(who.wordings.contains(people.words), people.words)
            XCTAssertLessThanOrEqual(people.faces, who.faces.count)
        }
        XCTAssertEqual(StoryCardView.fittedPeople(StoryCardShotScreen.data("story-card").storyContent)?.words, "with Sam and Ava")
        XCTAssertEqual(StoryCardView.fittedPeople(StoryCardShotScreen.data("story-card-many").storyContent)?.words,
                       "with Ade, Jess and 4 more")
        XCTAssertNil(StoryCardView.fittedPeople(StoryCardShotScreen.data("story-card-solo").storyContent))
    }

    /// A print whose photo hasn't come, or came empty, is left out. The library's photo can lead.
    func testAPrintThatHasntLoadedIsLeftOut() {
        let card = StoryCardShotScreen.data("story-card")
        let real = photo(.orange, CGSize(width: 90, height: 160))
        XCTAssertEqual(card.storyPrints(main: "main", images: ["main": real]).count, 0)
        XCTAssertEqual(card.storyPrints(main: "main", images: ["main": real, "one": real, "two": UIImage()]).count, 1)
        XCTAssertEqual(card.storyPrints(main: "library:1", images: ["main": real, "one": real, "two": real]).count, 2)
        XCTAssertEqual(card.storyPrints(main: nil, images: ["main": real, "one": real]).count, 0)
    }

    /// Without a stop on the map there's no guess at the moon.
    func testTheSkyNeedsAPlace() {
        XCTAssertNil(data("Night", ["Dante"]).storySky)
        var card = StoryCardShotScreen.data("story-card")
        XCTAssertNotNil(card.storySky)
        card.nightDate = ""
        XCTAssertNil(card.storySky)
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
        XCTAssertEqual(card.storyContent.rows.map(\.name), ["Dante"], "the photo card leaves it out")

        var placed = data("Night", ["Dante", "Sam's place"])
        placed.venuePlaces = [NightSkyPlace(latitude: 40.7, longitude: -74), NightSkyPlace(latitude: 40.6, longitude: -73.9)]
        let hidden = placed.hidingPrivatePlaces([nil, PrivatePlace.subtype])
        XCTAssertNotNil(hidden.venuePlaces[0])
        XCTAssertNil(hidden.venuePlaces[1])
        XCTAssertEqual(hidden.privateStops, [1])

        // Nor its photos, its place in the sky, or, on a night of nothing else, its neighborhood.
        let real = photo(.orange, CGSize(width: 90, height: 160))
        let shots = StoryCardShotScreen.data("story-card")
        let off = shots.hidingPrivatePlaces([nil, PrivatePlace.subtype, nil, nil])
        XCTAssertEqual(off.storyPrints(main: "main", images: ["main": real, "one": real, "two": real]).count, 1)
        XCTAssertEqual(off.area, "West Village")
        let all = shots.hidingPrivatePlaces(Array(repeating: PrivatePlace.subtype, count: 4))
        XCTAssertNil(all.area)
        XCTAssertNil(all.storySky)
        XCTAssertEqual(all.storyContent.rows, [])
    }
}
