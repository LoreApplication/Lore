import CoreGraphics
import XCTest
@testable import LoreCore

/// The share card (Dec 23): one photo, the name, the route as a thin line, a small Lore mark.
final class StoryCardTests: XCTestCase {

    /// Every letter half as wide as the type is tall: near enough to Gelasio, and easy to count.
    private func title(_ text: String) -> StoryCardTitle { StoryCardTitle(text) { Double($0.count) * 0.5 } }

    private func stop(_ name: String, _ lat: Double? = nil, _ lon: Double? = nil, isPrivate: Bool = false) -> StoryCardStop {
        StoryCardStop(name: name, latitude: lat, longitude: lon, isPrivate: isPrivate)
    }

    private var walk: [StoryCardStop] {
        [stop("Dante", 40.7289, -74.0016), stop("Smalls", 40.7344, -74.0027),
         stop("Bar Pisellino", 40.7330, -74.0033), stop("Employees Only", 40.7335, -74.0061)]
    }

    func testThePhotoCardIsTheOneShared() {
        XCTAssertEqual(ShareCardStyle.standard, .photo)
    }

    // MARK: Legible on any photo

    /// A pure white photo is the worst case: the words still clear 4.5:1 and the line 3:1 behind
    /// the lightest part of the scrim they sit on.
    func testTheWordsReadOnAWhitePhoto() {
        let white = CardRGB(r: 1, g: 1, b: 1)
        for opacity in [StoryCardSpec.scrimTop, StoryCardSpec.scrimBottom] {
            let ground = StoryCardSpec.scrimmed(white, opacity: opacity).luminance
            XCTAssertGreaterThanOrEqual(contrastRatio(CardRGB(hex: StoryCardSpec.ink).luminance, ground), 4.5)
            for hex in StoryCardSpec.line {
                XCTAssertGreaterThanOrEqual(contrastRatio(CardRGB(hex: hex).luminance, ground), 3)
            }
        }
        XCTAssertEqual(StoryCardSpec.fade.first?.opacity, 0, "no edge above the scrim")
        XCTAssertEqual(StoryCardSpec.fade.last?.opacity, StoryCardSpec.scrimTop)
    }

    /// The tallest the words get (route, five lines, two lines of stops) still sits between
    /// Instagram's bars.
    func testTheTallestCardStaysInsideInstagramsBars() {
        let name = StoryCardTitle.steps.map { $0.size * StoryCardSpec.titleLine * Double($0.maxLines) }.max() ?? 0
        let tallest = 6 + StoryCardSpec.routeHeight + 16 + name + 12 + 40 + StoryCardSpec.safeInset + 4
        XCTAssertLessThan(tallest, Double(ShareCardCanvas.size.height) - StoryCardSpec.safeInset)
    }

    // MARK: The name

    func testAShortNameIsBig() {
        XCTAssertEqual(title("Dante"), title("  Dante\n"))
        XCTAssertEqual(title("Dante").size, 56)
        XCTAssertEqual(title("WV Holiday Bar Crawl").size, 48)
        XCTAssertEqual(title("WV Holiday Bar Crawl").lines, ["WV Holiday", "Bar Crawl"])
    }

    func testEveryNameFits() {
        let names = ["The night we started at Dante and somehow ended up on a rooftop until the sun came up",
                     String(repeating: "Smalls until close ", count: 20), String(repeating: "x", count: 200),
                     "Donaudampfschifffahrtsgesellschaft", "日本語の長い夜の名前がここに入りますがとても長いので折り返します", "A"]
        for name in names {
            let fitted = title(name)
            XCTAssertFalse(fitted.lines.isEmpty, name)
            XCTAssertLessThanOrEqual(fitted.lines.count, 5, name)
            for line in fitted.lines {
                XCTAssertLessThanOrEqual(Double(line.count) * 0.5 * fitted.size, StoryCardSpec.width, line)
            }
        }
        XCTAssertEqual(title(String(repeating: "Smalls until close ", count: 20)).lines.last?.last, "…")
        XCTAssertFalse(title(names[0]).lines.joined().contains("…"), "a long name isn't cut")
    }

    // MARK: The stops

    func testStopsPackOntoTwoLinesWithoutBreakingAName() {
        XCTAssertEqual(StoryCardStops.lines(["Dante"]), ["Dante"])
        XCTAssertEqual(StoryCardStops.lines(["Dante", "Bar Pisellino", "Employees Only", "Smalls"]),
                       ["Dante · Bar Pisellino ·", "Employees Only · Smalls"])
        XCTAssertEqual(StoryCardStops.lines([]), [])
    }

    func testTooManyStopsBecomeMore() {
        let names = ["Dante", "Bar Pisellino", "Employees Only", "Smalls", "Katana Kitten", "Little Branch",
                     "The Up & Up", "Joe's Pub", "Bar Goto"]
        XCTAssertEqual(StoryCardStops.lines(names), ["Dante · Bar Pisellino ·", "Employees Only · Smalls · +5 more"])
    }

    func testAVeryLongStopIsCut() {
        let lines = StoryCardStops.lines([String(repeating: "Bar ", count: 30), String(repeating: "Pub ", count: 30),
                                          String(repeating: "Den ", count: 30)])
        XCTAssertFalse(lines.isEmpty)
        XCTAssertLessThanOrEqual(lines.count, StoryCardStops.maxLines)
        XCTAssertTrue(lines.allSatisfy { $0.count <= StoryCardStops.lettersPerLine }, "\(lines)")
    }

    func testANightNamedAfterItsOneStopSaysItOnce() {
        let content = StoryCardContent(title: "Dante", stops: [stop("dante ")])
        XCTAssertEqual(content.stopLines, [])
        XCTAssertEqual(content.route, [])
        XCTAssertEqual(StoryCardContent(title: "Date night", stops: [stop("Dante")]).stopLines, ["Dante"])
        XCTAssertEqual(StoryCardContent(title: "  ", stops: []).title, StoryCardContent.untitled)
    }

    // MARK: A private stop

    /// The card with a private stop is exactly the card without it: no name, spot, dot or count.
    func testAPrivateStopLeavesNoTrace() {
        var withPrivate = walk
        withPrivate.insert(stop("Sam's place", 40.70, -73.95, isPrivate: true), at: 2)
        let shown = StoryCardContent(title: "WV Holiday Bar Crawl", stops: withPrivate)
        XCTAssertEqual(shown, StoryCardContent(title: "WV Holiday Bar Crawl", stops: walk))
        XCTAssertFalse(shown.spoken.contains("Sam"))

        let only = StoryCardContent(title: "Friday night", stops: [stop("Sam's place", isPrivate: true)])
        XCTAssertEqual(only.stopLines, [])
        XCTAssertEqual(only.route, [])
        XCTAssertEqual(only.spoken, "Share card: Friday night")
    }

    // MARK: The route

    private func assertInTheBox(_ points: [CGPoint], line: UInt = #line) {
        for p in points {
            XCTAssertTrue((-0.001...StoryCardSpec.width + 0.001).contains(Double(p.x)), "\(p)", line: line)
            XCTAssertTrue((-0.001...StoryCardSpec.routeHeight + 0.001).contains(Double(p.y)), "\(p)", line: line)
        }
    }

    func testAMappedWalkKeepsItsShapeLeftToRight() throws {
        let points = StoryCardRoute.points(walk)
        XCTAssertEqual(points, try XCTUnwrap(StoryCardRoute.walk(walk, width: StoryCardSpec.width,
                                                                 height: StoryCardSpec.routeHeight)))
        XCTAssertEqual(points.count, 4)
        XCTAssertLessThan(points[0].x, points[3].x)
        assertInTheBox(points)
    }

    func testStopsOffTheMapOrOnTopOfEachOtherGetTheWave() {
        let unmapped = [stop("Dante", 40.7289, -74.0016), stop("Smalls"), stop("Dante", 40.7289, -74.0016)]
        let sameDoor = [stop("Dante", 40.7289, -74.0016), stop("Dante bar", 40.7289, -74.0016), stop("Smalls", 40.7344, -74.0027)]
        for stops in [unmapped, sameDoor, Array(walk.prefix(2))] {
            XCTAssertEqual(StoryCardRoute.points(stops), StoryCardRoute.wave(stops.count, width: StoryCardSpec.width))
        }
        for count in 2...20 {
            let points = StoryCardRoute.wave(count, width: StoryCardSpec.width)
            XCTAssertEqual(points.count, count)
            assertInTheBox(points)
        }
    }

    // MARK: The photo

    func testAPhotoGoesOnWithATapAndOffWithAnother() {
        XCTAssertEqual(CardPhotoPick.cover.key(cover: "a"), "a")
        XCTAssertNil(CardPhotoPick.cover.key(cover: nil))
        XCTAssertEqual(CardPhotoPick.cover.tapping("b", cover: "a"), .photo("b"))
        XCTAssertEqual(CardPhotoPick.cover.tapping("a", cover: "a"), CardPhotoPick.none)
        XCTAssertNil(CardPhotoPick.none.key(cover: "a"))
        XCTAssertEqual(CardPhotoPick.none.tapping("a", cover: "a"), .photo("a"))
    }
}
