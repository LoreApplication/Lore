import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The sky over your night, drawn: the sky renders (the moon in its corner, the words' pockets
/// dark enough for 4.5:1, measured on the pixels), share card C1 exports at 1080 x 1920, and the
/// card's sky comes from the night's last stop. Offline: made-up nights only.
@MainActor
final class NightSkyViewTests: XCTestCase {
    private let smallsTime = ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z")!
    private let smalls = NightSkyPlace(latitude: 40.7344, longitude: -74.0027)

    /// RGBA bytes of an image, row by row.
    private func pixels(_ image: UIImage) throws -> (w: Int, h: Int, bytes: [UInt8]) {
        let cg = try XCTUnwrap(image.cgImage)
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(ok)
        return (w, h, bytes)
    }

    private func luminance(_ p: (w: Int, h: Int, bytes: [UInt8]), x: Int, y: Int) -> Double {
        let i = (y * p.w + x) * 4
        return CardRGB(r: Double(p.bytes[i]) / 255, g: Double(p.bytes[i + 1]) / 255, b: Double(p.bytes[i + 2]) / 255).luminance
    }

    private func render<V: View>(_ view: V, size: CGSize) throws -> UIImage {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        return try XCTUnwrap(renderer.uiImage)
    }

    /// The moon is drawn in its corner, lit, and the sky around it is night.
    func testTheSkyRendersWithTheMoonInItsCorner() throws {
        let size = CGSize(width: 393, height: 560)
        let view = NightSkyView(place: smalls, time: smallsTime, slot: NightSkyVariant.print.slot)
        let p = try pixels(try render(view, size: size))
        XCTAssertEqual(p.w, 393)
        // The moon's lit side, just off its centre (196.5, 32), is bright.
        let bright = (-6...6).flatMap { dx in (-6...6).map { dy in luminance(p, x: 196 + dx, y: 32 + dy) } }.max() ?? 0
        XCTAssertGreaterThan(bright, 0.5, "the moon is drawn at its slot")
        // The sky is dark: the median pixel is night.
        var all: [Double] = []
        for y in stride(from: 0, to: p.h, by: 7) { for x in stride(from: 0, to: p.w, by: 7) { all.append(luminance(p, x: x, y: y)) } }
        XCTAssertLessThan(percentile(all, 50), 0.05)
    }

    /// The words stay 4.5:1 or better over the sky, glyph by glyph: every word colour against the
    /// pixels inside a pocket, at the 1st percentile (as the mockup measured).
    func testWordsClearAAOverTheSkyPixels() throws {
        let size = CGSize(width: 393, height: 560)
        // Where V4's name, date and score sit on the crawl's sky.
        let pockets = [NightSkyPocket(x: 24, y: 400, width: 300, height: 16),
                       NightSkyPocket(x: 24, y: 422, width: 330, height: 39),
                       NightSkyPocket(x: 24, y: 461, width: 150, height: 39),
                       NightSkyPocket(x: 24, y: 516, width: 70, height: 46)]
        let view = NightSkyView(sky: NightSkySnapshot(place: smalls, time: smallsTime), slot: NightSkyVariant.print.slot,
                                pockets: pockets)
        let p = try pixels(try render(view, size: size))
        var behind: [Double] = []
        for pocket in pockets {
            for y in Int(pocket.y)..<min(p.h, Int(pocket.y + pocket.height)) {
                for x in Int(pocket.x)..<min(p.w, Int(pocket.x + pocket.width)) { behind.append(luminance(p, x: x, y: y)) }
            }
        }
        let bg = percentile(behind, 99)
        for ink in NightSkyInk.words {
            let ratio = contrastRatio(ColorMath.relativeLuminance(ink), bg)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, String(format: "%06X over the sky: %.2f:1", ink, ratio))
        }
    }

    /// The sky is the same in light and dark mode (an inset of night, not a themed colour).
    func testTheSkyIsTheSameInLightAndDark() throws {
        let size = CGSize(width: 200, height: 200)
        let base = NightSkyView(place: smalls, time: smallsTime, slot: NightSkySlot(x: 100, y: 40))
        let light = try pixels(try render(base.environment(\.colorScheme, .light), size: size))
        let dark = try pixels(try render(base.environment(\.colorScheme, .dark), size: size))
        XCTAssertEqual(light.bytes, dark.bytes)
    }

    // MARK: Share card C1

    private var crawl: ShareCardData {
        var data = ShareCardData(title: "WV Holiday Bar Crawl", person: "Sam and Ava", score: 9.1, dateLabel: "Dec 19, 2026",
                                 venues: [("Bar Pisellino", .drinks, 21 * 60 + 10), ("Employees Only", .drinks, 23 * 60 + 5),
                                          ("Smalls", .club, 80)],
                                 photoURLs: [])
        data.nightDate = "2026-12-19"
        data.venuePlaces = [NightSkyPlace(latitude: 40.7330, longitude: -74.0033), nil, smalls]
        data.area = "West Village"
        return data
    }

    func testCardSkyIsOverTheLastStopAtItsTime() throws {
        let moment = try XCTUnwrap(crawl.skyMoment)
        XCTAssertEqual(moment.stopName, "Smalls")
        XCTAssertEqual(moment.place, smalls)
        XCTAssertEqual(moment.minutes, 80)
        XCTAssertTrue(crawl.usesSkyCard, "C1 is the card")
        // A card without the night's date keeps the classic card.
        var undated = crawl
        undated.nightDate = ""
        XCTAssertFalse(undated.usesSkyCard)
    }

    func testCardExportsAt1080x1920() throws {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        let moment = try XCTUnwrap(crawl.skyMoment)
        let image = try XCTUnwrap(NightSkyCardView.render(data: crawl, moment: moment, photo: photo))
        let cg = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cg.width, 1080)
        XCTAssertEqual(cg.height, 1920)
        // The photo is drawn untouched on top: its middle is the photo's orange, not sky.
        let p = try pixels(image)
        // The photo's middle in the card's design points (153, 143), at 3x the card's scale.
        let x = Int(153 * Double(NightSkyCardView.scale) * 3), y = Int(143 * Double(NightSkyCardView.scale) * 3)
        let mid = (y * p.w + x) * 4
        XCTAssertGreaterThan(p.bytes[mid], 200, "red")
        XCTAssertLessThan(p.bytes[mid + 2], 80, "blue")
        // And with no photo it still renders.
        XCTAssertNotNil(NightSkyCardView.render(data: crawl, moment: moment, photo: nil))
    }

    #if DEBUG
    /// The crawl on the night page's screenshot is under the sky over Smalls at 1:20 AM.
    func testNightPageSkyScreenIsTheCrawlOverSmalls() throws {
        let db = NightPageShots.database
        let shown = NightPageShots.screen("night-page-sky")
        XCTAssertEqual(shown.nightId, NightPageShots.crawlId)
        let ev = try XCTUnwrap(db.evenings[shown.nightId])
        let venues = ev.stopIds.compactMap { db.items[$0] }
        let moment = try XCTUnwrap(NightSkyMoment.of(date: ev.date, stops: venues.map {
            (name: $0.name, minutes: $0.timeMinutes, latitude: $0.latitude, longitude: $0.longitude)
        }, timeZone: TimeZone(identifier: "America/New_York")!))
        XCTAssertEqual(moment.stopName, "Smalls")
        XCTAssertEqual(moment.time, smallsTime)
        XCTAssertEqual(NightPageShots.screen("night-page-sky-v2").fixture.skyVariant, .skyHeader)
        XCTAssertEqual(NightPageShots.screen("night-page-sky-v3").fixture.skyVariant, .skyCard)
        XCTAssertNil(NightPageShots.screen("night-page-sky").fixture.skyVariant, "V4, the current pick")
        XCTAssertEqual(db.eveningRank.count, 24, "still 24 nights")
    }
    #endif
}
