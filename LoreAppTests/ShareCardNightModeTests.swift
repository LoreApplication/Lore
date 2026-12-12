import XCTest
import UIKit
import SwiftUI
import LoreCore
@testable import LoreApp

/// The share card's Night mode redesign: slot 1 is the main photo, the layout follows the photo
/// count, the background comes from the main photo (darkened to 7:1 under the title), every share
/// path carries the stops' times, and the export is still 1080x1920 and quick.
final class CardPicksMainPhotoTests: XCTestCase {

    func testFirstPickIsTheMainPhoto() {
        let picks = CardPicks(cap: 4, ids: ["a", "b", "c"])
        XCTAssertEqual(picks.main, "a")
        XCTAssertNil(CardPicks(cap: 4).main)
    }

    func testMakeMainMovesThePhotoToSlotOneAndKeepsTheOthersInOrder() {
        var picks = CardPicks(cap: 4, ids: ["a", "b", "c", "d"])
        picks.makeMain("c")
        XCTAssertEqual(picks.ids, ["c", "a", "b", "d"])
        XCTAssertEqual(picks.main, "c")
        picks.makeMain("d")
        XCTAssertEqual(picks.ids, ["d", "c", "a", "b"])
    }

    func testMakeMainOnTheMainPhotoChangesNothing() {
        var picks = CardPicks(cap: 4, ids: ["a", "b"])
        picks.makeMain("a")
        XCTAssertEqual(picks.ids, ["a", "b"])
    }

    func testMakeMainOnAPhotoNotOnTheCardChangesNothing() {
        var picks = CardPicks(cap: 4, ids: ["a", "b"])
        picks.makeMain("z")
        XCTAssertEqual(picks.ids, ["a", "b"])
        XCTAssertEqual(picks.count, 2)
    }

    /// Taking the main photo off makes the next one main.
    func testRemovingTheMainPhotoPromotesTheNext() {
        var picks = CardPicks(cap: 4, ids: ["a", "b", "c"])
        picks.remove("a")
        XCTAssertEqual(picks.main, "b")
    }

    /// The arrows still reorder, and moving a photo to the front makes it main.
    func testMovingToTheFrontMakesItMain() {
        var picks = CardPicks(cap: 4, ids: ["a", "b", "c"])
        picks.move(from: 1, to: 0)
        XCTAssertEqual(picks.main, "b")
    }
}

@MainActor
final class ShareCardNightModeTests: XCTestCase {

    /// A photo with a coloured ground and a few bright spots, like a night photo's lights.
    private func photo(_ color: UIColor, size: CGSize = CGSize(width: 900, height: 1200)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 1, alpha: 0.9).setFill()
            for i in 0..<6 {
                let d = size.width / 5
                ctx.cgContext.fillEllipse(in: CGRect(x: CGFloat(i % 3) * size.width / 3 + 20,
                                                     y: CGFloat(i / 3) * size.height / 3 + 40, width: d, height: d))
            }
        }
    }

    private let colors: [UIColor] = [.orange, .systemBlue, .systemPink, .purple, .brown]

    private func card(photos n: Int, score: Double? = 9.4, band: String? = "Loved it",
                      title: String = "Tacos and a long walk", stops: Int = 4) -> (ShareCardData, [String: UIImage]) {
        let names = ["Los Tacos No. 1", "High Line", "Dante", "Lucien", "Bemelmans", "Joe's Pub",
                     "Katz's", "Smalls", "Russ & Daughters", "Veselka"]
        let times: [Int?] = [20 * 60, 21 * 60 + 15, 22 * 60 + 40, 10, nil, 60, 90, 120, 150, 180]
        let venues = (0..<stops).map { i in
            (name: names[i % names.count], category: Category.dinner, timeMinutes: times[i % times.count])
        }
        var images: [String: UIImage] = [:]
        var keys: [String] = []
        for i in 0..<n {
            let key = "p\(i)"
            keys.append(key)
            images[key] = photo(colors[i % colors.count])
        }
        let data = ShareCardData(title: title, person: "Sam", score: score, dateLabel: "Dec 6, 2026",
                                 venues: venues, photoURLs: keys,
                                 photoStops: Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) }),
                                 bandLabel: band, nightDate: "2026-12-06")
        return (data, images)
    }

    // MARK: Layout

    func testLayoutFollowsThePhotoCount() {
        let expected: [CardLayout] = [.receipt, .single, .pair, .trio, .quad, .quad]
        for n in 0...5 {
            let (data, images) = card(photos: n)
            XCTAssertEqual(ShareCardView(data: data, images: images, picked: data.photoURLs).layout, expected[n],
                           "\(n) photos")
        }
    }

    /// A picked photo that hasn't loaded isn't counted, so the layout matches what's drawn.
    func testUnloadedPicksDontCount() {
        let (data, images) = card(photos: 3)
        var some = images
        some["p1"] = nil
        XCTAssertEqual(ShareCardView(data: data, images: some, picked: data.photoURLs).layout, .pair)
    }

    func testNoPhotosDrawsTheReceipt() {
        let (data, images) = card(photos: 0)
        XCTAssertEqual(ShareCardView(data: data, images: images, picked: []).layout, .receipt)
    }

    /// The main photo is captioned with its own stop and time.
    func testMainPhotoCaptionUsesItsStopAndTime() {
        let (base, images) = card(photos: 2)
        var data = base
        data.photoStops = ["p0": 2]
        let view = ShareCardView(data: data, images: images, picked: data.photoURLs)
        let venue = view.captionVenue(0, stop: data.photoStops["p0"])
        XCTAssertEqual(venue?.name, "Dante")
        XCTAssertEqual(venue?.timeMinutes.map(clockLabel), "10:40 PM")
        // A photo with no stop takes the stop at its position; past the stops, nothing.
        XCTAssertEqual(view.captionVenue(1, stop: nil)?.name, "High Line")
        XCTAssertNil(view.captionVenue(9, stop: nil))
    }

    // MARK: Score

    /// Scores locked: the card's ticket and receipt show the band label, not the number.
    func testLockedScoreShowsTheBandLabel() {
        let (data, _) = card(photos: 1, score: nil, band: "It was fine")
        XCTAssertEqual(data.scoreDisplay, .label("It was fine"))
        XCTAssertFalse(data.scoreDisplay.showsOutOfTen)
        let receipt = ShareReceipt(stops: data.stops, person: data.person, score: data.scoreDisplay)
        XCTAssertEqual(receipt.score.text, "It was fine")
    }

    func testUnlockedScoreShowsTheNumber() {
        let (data, _) = card(photos: 1)
        XCTAssertEqual(data.scoreDisplay, .number("9.4"))
    }

    // MARK: Data from the share paths

    /// The reveal's card: the stops carry their times, the stored date comes along for the day
    /// line, and the score stays hidden while night scores are locked (a first night).
    func testRevealSharesTimesDateAndHidesALockedScore() throws {
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
        flow.date = "2026-12-06"
        flow.stops = [
            StopDraft(tmpId: "t1", name: "Rooftop Bar", category: .drinks, timeMinutes: 23 * 60),
            StopDraft(tmpId: "t2", name: "Los Tacos No. 1", category: .dinner, timeMinutes: 19 * 60)
        ]
        let s = RankSession(flow: flow, db: emptyDatabase())
        s.beginSearch(.loved)
        s.beginSearch(.loved)
        s.beginSearch(.loved)
        let result = try XCTUnwrap(s.result)
        XCTAssertFalse(result.showNightScore, "a first night has scores locked")

        let data = RevealStepView.shareData(for: result)
        XCTAssertEqual(data.venues.map { $0.name }, ["Los Tacos No. 1", "Rooftop Bar"])
        XCTAssertEqual(data.venues.map { $0.timeMinutes }, [19 * 60, 23 * 60])
        XCTAssertEqual(ShareRoute(stops: data.stops).items.map { $0.time }, ["7 PM", "11 PM"])
        XCTAssertEqual(data.nightDate, "2026-12-06")
        XCTAssertEqual(data.dayLine, formatShareCardDay("2026-12-06"))
        XCTAssertNil(data.score)
        XCTAssertEqual(data.scoreDisplay, .label("Loved it"))
    }

    /// Without a stored date the card keeps the date it was given, and draws no stamp.
    func testDayLineFallsBackToTheDateLabel() {
        var data = card(photos: 1).0
        data.nightDate = ""
        XCTAssertEqual(data.dayLine, "Dec 6, 2026")
        XCTAssertNil(shareCardStamp(data.nightDate))
    }

    // MARK: Background

    /// A bright photo is darkened until its brightest 5% clears 7:1 against the title.
    func testBackdropClearsSevenToOneUnderTheTitle() throws {
        for color in [UIColor.white, .orange, .systemTeal] {
            let backdrop = try XCTUnwrap(NightBackdrop.make(from: photo(color)))
            let cg = try XCTUnwrap(backdrop.cgImage)
            XCTAssertEqual(cg.width, Int(NightBackdrop.cardRect.width))
            XCTAssertEqual(cg.height, Int(NightBackdrop.cardRect.height))
            let l95 = percentile(NightBackdrop.pixels(of: cg, step: 1).map(\.luminance), 95)
            let ratio = contrastRatio(NightBackdropMath.titleInk.luminance, l95)
            // 8-bit rounding can cost a hair.
            XCTAssertGreaterThanOrEqual(ratio, 6.9, "\(color): \(ratio)")
        }
    }

    /// A photo that's already dark isn't darkened further.
    func testDarkPhotoKeepsItsBrightness() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let plain = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 80), format: format).image { ctx in
            UIColor(red: 0.08, green: 0.05, blue: 0.05, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 80))
        }
        let cg = try XCTUnwrap(NightBackdrop.make(from: plain)?.cgImage)
        let pixels = NightBackdrop.pixels(of: cg)
        let mean = pixels.map(\.r).reduce(0, +) / Double(pixels.count)
        XCTAssertEqual(mean, 0.08, accuracy: 0.03, "saturation aside, the colour is unchanged")
    }

    func testEmptyImageMakesNoBackdrop() {
        XCTAssertNil(NightBackdrop.make(from: UIImage()))
    }

    // MARK: Export

    /// Every layout, a locked score, a long title and a long night all render at 1080x1920.
    func testEveryCaseRendersAt1080x1920() throws {
        var cases: [(String, ShareCardData, [String: UIImage])] = []
        for n in 0...4 {
            let (d, i) = card(photos: n)
            cases.append(("\(n) photos", d, i))
        }
        let locked = card(photos: 2, score: nil, band: "It was fine")
        cases.append(("locked", locked.0, locked.1))
        let lockedReceipt = card(photos: 0, score: nil, band: "Not great")
        cases.append(("locked receipt", lockedReceipt.0, lockedReceipt.1))
        let long = card(photos: 4, title: "A very long night out that started with tacos and ended at sunrise on a roof")
        cases.append(("long title", long.0, long.1))
        let many = card(photos: 3, stops: 10)
        cases.append(("many stops", many.0, many.1))
        let manyReceipt = card(photos: 0, stops: 10)
        cases.append(("many stops receipt", manyReceipt.0, manyReceipt.1))
        let noStops = card(photos: 1, stops: 0)
        cases.append(("no stops", noStops.0, noStops.1))

        for (name, data, images) in cases {
            let backdrop = data.photoURLs.first.flatMap { images[$0] }.flatMap(NightBackdrop.make(from:))
            let image = try XCTUnwrap(ShareCardView.render(data: data, images: images, picked: data.photoURLs,
                                                           backdrop: backdrop), name)
            let cg = try XCTUnwrap(image.cgImage, name)
            XCTAssertEqual(cg.width, 1080, name)
            XCTAssertEqual(cg.height, 1920, name)
            // Kept in the test results (the CI artifact), for checking the cards by eye.
            let attachment = XCTAttachment(image: image)
            attachment.name = "share-card-\(name.replacingOccurrences(of: " ", with: "-"))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// The export with four photos returns well under a second (the background is made before,
    /// once per main photo; the render blurs nothing).
    func testFourPhotoRenderIsQuick() throws {
        let (data, images) = card(photos: 4)
        let backdrop = NightBackdrop.make(from: try XCTUnwrap(images["p0"]))
        // One render to warm up fonts and shaders, as the editor's preview has by the time Share is tapped.
        _ = ShareCardView.render(data: data, images: images, picked: data.photoURLs, backdrop: backdrop)
        let start = CFAbsoluteTimeGetCurrent()
        let image = ShareCardView.render(data: data, images: images, picked: data.photoURLs, backdrop: backdrop)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print(String(format: "ShareCard 4-photo render: %.3f s", elapsed))
        XCTAssertNotNil(image)
        XCTAssertLessThan(elapsed, 1.0)
    }

    /// Making the background is quick too, so the preview updates promptly after a new main photo.
    func testBackdropIsQuick() {
        let big = photo(.orange, size: CGSize(width: 1600, height: 1200))
        _ = NightBackdrop.make(from: big)
        let start = CFAbsoluteTimeGetCurrent()
        XCTAssertNotNil(NightBackdrop.make(from: big))
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print(String(format: "ShareCard backdrop: %.3f s", elapsed))
        // Runs off the main thread for the preview; a generous bound so a slow CI simulator
        // doesn't flake.
        XCTAssertLessThan(elapsed, 1.0)
    }
}
