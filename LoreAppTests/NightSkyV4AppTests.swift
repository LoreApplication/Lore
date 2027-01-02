import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The night on the Feed, drawn: its card is short, carries the sky and fits its width at every
/// text size, dated or not; the full night page lays out; and
/// the drifting sky is the still sky when it rests, moves with its moon, never shows an edge, and
/// holds still under test. Offline: made-up nights only.
@MainActor
final class NightSkyV4AppTests: XCTestCase {
    /// The feed's card: 393 less 6 pt each side.
    private let cardWidth: CGFloat = 381
    private let smallsTime = ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z")!
    private let smalls = NightSkyPlace(latitude: 40.7344, longitude: -74.0027)

    private func post(date: String? = "2026-12-19", photos: [String] = ["file:///nonexistent.png"],
                      title: String = "WV Holiday Bar Crawl") -> FeedPost {
        FeedPost(id: "0de00000-0000-4000-8000-000000000041", who: "maya", initials: "M", when: "10h",
                 dateLabel: "Dec 19", title: title, person: "Sam and Ava", score: 9.1,
                 stops: [FeedStop(name: "Bar Pisellino", category: .drinks, subtype: nil, highlight: false, repeatCount: 0,
                                  timeMinutes: 21 * 60 + 10, area: "West Village", latitude: 40.7330, longitude: -74.0033),
                         FeedStop(name: "Smalls", category: .drinks, subtype: nil, highlight: true, repeatCount: 0,
                                  timeMinutes: 80, area: "West Village", latitude: 40.7344, longitude: -74.0027)],
                 photoURLs: photos, rankContext: "", comments: 0,
                 ownerId: "0de00000-0000-4000-8000-000000000042", nightDate: date,
                 nightId: "0de00000-0000-4000-8000-000000000041")
    }

    private func fit(_ post: FeedPost, _ text: DynamicTypeSize = .large) -> CGSize {
        XLLayoutProbe.fittingSize(FeedPostCard(post: .constant(post)), width: cardWidth, size: text)
    }

    // MARK: The card

    func testADatedNightGetsTheSkyOverItsLastStop() throws {
        let moment = try XCTUnwrap(FeedPostCard.skyMoment(post()))
        XCTAssertEqual(moment.stopName, "Smalls")
        XCTAssertEqual(moment.minutes, 80)
        XCTAssertEqual(moment.place, smalls)
        // No date, or one that can't be read: a card with no stars.
        XCTAssertNil(FeedPostCard.skyMoment(post(date: nil)))
        XCTAssertNil(FeedPostCard.skyMoment(post(date: "last week")))
    }

    func testTheDateLineNamesTheNeighbourhoodAndHowLongAgo() {
        let line = FeedPostCard.skyDateLine(post())
        XCTAssertTrue(line.contains("West Village"), line)
        XCTAssertTrue(line.hasSuffix("10h"), line)
    }

    func testTheSkyCardFitsItsWidthAtEveryTextSize() {
        for text in [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5] {
            let size = fit(post(), text)
            XCTAssertLessThanOrEqual(size.width, cardWidth + 1, "\(text)")
            XCTAssertGreaterThan(size.height, 200, "\(text)")
        }
        // A long name wraps: the card grows, it doesn't widen.
        let long = post(title: "The longest holiday bar crawl the West Village has ever seen")
        XCTAssertLessThanOrEqual(fit(long, .accessibility5).width, cardWidth + 1)
        XCTAssertGreaterThan(fit(long).height, fit(post()).height)
    }

    /// With a photo across it (`LaunchFlags.bigFeedPhotos`) and the route's map under that (`feedCardMap`, which
    /// Noah asked for knowing the card grows), a whole night still fits a 393 x 852 phone between the header and the
    /// tab bar. With no photo it's about two at a time.
    func testAWholeCardFitsOnAPhone() {
        let strip = LaunchFlags.feedCardMap ? NightBriefLayout.stripHeight + NightBriefLayout.gap : 0
        XCTAssertLessThan(fit(post()).height, LaunchFlags.bigFeedPhotos ? 500 + CGFloat(strip) : 370)
        // With no photo the route leads, under a strip of sky for the stars, as tall as a photo.
        XCTAssertLessThan(fit(post(photos: [])).height, 370)
        // Hall of Fame is one line on the card, and the whole line with its faces on the page.
        var marked = post()
        marked.hallOfFame = true
        XCTAssertLessThan(fit(marked).height - fit(post()).height, 60)
        XCTAssertGreaterThan(fit(marked).height, fit(post()).height)
    }

    /// The map adds its own height and nothing else, and takes the words' place when it names every stop. What
    /// loads changes neither.
    func testTheMapUnderThePhotoIsAlwaysTheSameHeight() throws {
        try XCTSkipUnless(LaunchFlags.bigFeedPhotos && LaunchFlags.feedCardMap)
        func placed(_ isPlaced: Bool, more: [String] = []) -> FeedPost {
            var night = post()
            night.stops = night.stops.map {
                FeedStop(name: $0.name, category: .drinks, subtype: nil, highlight: false, repeatCount: 0,
                         timeMinutes: $0.timeMinutes, latitude: isPlaced ? $0.latitude : nil, longitude: isPlaced ? $0.longitude : nil)
            } + more.map { FeedStop(name: $0, category: .drinks, subtype: nil, highlight: false, repeatCount: 0) }
            return night
        }
        let strip = CGFloat(NightBriefLayout.stripHeight + NightBriefLayout.gap)
        for text in [DynamicTypeSize.large, .accessibility3] {
            // One stop that isn't on the map: the words stay.
            XCTAssertEqual(fit(placed(true, more: ["Sam's place"]), text).height - fit(placed(false, more: ["Sam's place"]), text).height,
                           strip, accuracy: 1, "\(text)")
        }
        XCTAssertLessThan(fit(placed(true)).height - fit(placed(false)).height, strip - 10, "the map names both stops")
        XCTAssertEqual(fit(placed(true), .accessibility3).height - fit(placed(false), .accessibility3).height, strip, accuracy: 1,
                       "the largest text stays in the words")
        // Read out once either way.
        for night in [placed(true), placed(true, more: ["Sam's place"]), placed(false)] {
            XCTAssertEqual(try spokenOnCard(night).filter { $0.hasPrefix("Bar Pisellino, then Smalls") }.count, 1)
        }
    }

    /// One, five and forty stars, on the card and on the page: they fit, and the card is as tall as with none.
    func testTheStarsFitTheCardAndThePage() throws {
        func night(_ count: Int) -> FeedPost {
            var night = post()
            night.reactions = (0..<count).map {
                NightReaction(userId: "star-\($0)", name: "Alexandra \($0)", kind: ReactionKind.five[$0 % 5])
            }
            return night
        }
        for count in [1, 5, 40] {
            for text in [DynamicTypeSize.large, .accessibility3] {
                let size = fit(night(count), text)
                XCTAssertLessThanOrEqual(size.width, cardWidth + 1, "\(count) at \(text)")
            }
            // They sit over the photo: the feed never moves when they come in.
            XCTAssertEqual(fit(night(count)).height, fit(post()).height, accuracy: 0.5, "\(count)")
            for scheme in [ColorScheme.light, .dark] {
                let card = FeedPostCard(post: .constant(night(count))).environment(\.colorScheme, scheme).frame(width: 393)
                XCTAssertNotNil(ImageRenderer(content: card).uiImage, "\(count)")
            }
            let moment = try XCTUnwrap(FeedPostCard.skyMoment(post()))
            let page = FeedNightSkyPage(post: .constant(night(count)), showScore: true, moment: moment, style: .instant, onClose: {})
            let scroll = try XCTUnwrap(XLLayoutProbe.scrollViews(page, size: .large).first)
            XCTAssertEqual(scroll.frame.width, 393, accuracy: 1)
        }
        let labels = try spokenOnCard(night(2))
        XCTAssertTrue(labels.contains("Alexandra 0: Shooting star. Alexandra 1: North Star."), "\(labels)")
    }

    /// A night's page opens with the stars it was last seen with, so they don't push it down.
    func testTheLastStarsReadAreRemembered() {
        let id = "0de00000-0000-4000-8000-0000000000F1"
        let star = NightReaction(userId: "ava", name: "Ava", kind: .planet)
        XCTAssertEqual(ReactionWrites.shared.remembered(id), [])
        ReactionWrites.shared.remember([star], on: id)
        XCTAssertEqual(ReactionWrites.shared.remembered(id.lowercased()), [star])
        ReactionWrites.shared.remember([], on: id)
        XCTAssertEqual(ReactionWrites.shared.remembered(id), [])
    }

    private func spokenOnCard(_ night: FeedPost) throws -> [String] {
        var labels: [String] = []
        try ScreenElements.read(FeedPostCard(post: .constant(night))) { labels = ScreenElements.labels($0) }
        return labels
    }

    func testHallOfFameInOneLine() {
        let jake = HallOfFamePerson(userId: "jake", name: "Jake")
        func words(_ people: [HallOfFamePerson] = [], mine: Bool = false, owner: String? = nil, youToo: Bool = false) -> String? {
            HallOfFameShortLine.words(people: people, mine: mine, ownerName: owner, youToo: youToo)
        }
        XCTAssertNil(words())
        XCTAssertEqual(words(owner: "maya"), "maya put this in their Hall of Fame")
        XCTAssertEqual(words([jake], owner: "maya", youToo: true), "maya and Jake put this in their Hall of Fame. You did too.")
        XCTAssertEqual(words(mine: true), "You put this in your Hall of Fame")
        XCTAssertEqual(words([jake], mine: true), "Jake put this in their Hall of Fame. You did too.")
    }

    /// Everything people do from the card is still on it, by the names VoiceOver uses.
    func testTheCardKeepsWhatPeopleDoFromIt() throws {
        try ScreenElements.read(FeedPostCard(post: .constant(post(photos: ["file:///a.png", "file:///b.png"])))) { elements in
            let labels = ScreenElements.labels(elements)
            let photos = LaunchFlags.bigFeedPhotos && LaunchFlags.feedPhotoSwipe ? "Photo" : "Photos, 2"
            for button in ["WV Holiday Bar Crawl", photos, Reactions.buttonLabel(mine: nil), "Comments",
                           "More options"] {
                XCTAssertTrue(labels.contains { $0.hasPrefix(button) }, "no \"\(button)\" in \(labels)")
            }
            if photos == "Photo" {
                XCTAssertEqual(elements.first { $0.accessibilityLabel == "Photo" }?.accessibilityValue, "1 of 2")
            }
        }
    }

    func testTheCardDrawsInLightAndDarkWithAndWithoutAPhoto() {
        for scheme in [ColorScheme.light, .dark] {
            for night in [post(), post(photos: []), post(date: nil)] {
                let card = FeedPostCard(post: .constant(night)).environment(\.colorScheme, scheme).frame(width: 393)
                XCTAssertNotNil(ImageRenderer(content: card).uiImage, "\(scheme)")
            }
        }
    }

    // MARK: The full night

    func testTheFullNightLaysOutAndGrowsWithTheText() throws {
        let night = post(photos: ["file:///nonexistent.png", "file:///nonexistent-2.png"])
        let moment = try XCTUnwrap(FeedPostCard.skyMoment(night))
        func height(_ text: DynamicTypeSize) throws -> CGFloat {
            let page = FeedNightSkyPage(post: .constant(night), showScore: true, moment: moment, style: .instant, onClose: {})
            let scroll = try XCTUnwrap(XLLayoutProbe.scrollViews(page, size: text).first)
            XCTAssertEqual(scroll.frame.width, 393, accuracy: 1, "\(text)")
            return scroll.contentHeight
        }
        let standard = try height(.large)
        // The sky block alone (buttons, the print, the words) is taller than the print.
        XCTAssertGreaterThan(standard, 500)
        XCTAssertGreaterThan(try height(.accessibility3), standard, "the words grow with the text size")
    }

    func testTheStopsAreOnTheTimelineInTheNightsOrder() {
        let night = post()
        let rows = NightSkyV4Stops.rows(night.stops.map { (name: $0.name, minutes: $0.timeMinutes, highlight: $0.highlight) })
        XCTAssertEqual(rows.map(\.name), ["Bar Pisellino", "Smalls"])
        XCTAssertEqual(rows.map(\.isLast), [false, true])
        XCTAssertEqual(rows.last?.spoken, "Stop 2, Smalls, 1:20 AM, the highlight")
    }

    // MARK: The sky's layers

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

    private func alpha(_ p: (w: Int, h: Int, bytes: [UInt8]), x: Int, y: Int) -> Int {
        Int(p.bytes[(y * p.w + x) * 4 + 3])
    }

    private func render<V: View>(_ view: V, size: CGSize) throws -> (w: Int, h: Int, bytes: [UInt8]) {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        return try pixels(try XCTUnwrap(renderer.uiImage))
    }

    /// The brightest pixel within `reach` of (`x`, `y`).
    private func brightest(_ p: (w: Int, h: Int, bytes: [UInt8]), x: Double, y: Double, reach: Int) -> Double {
        var best = 0.0
        for dy in -reach...reach {
            for dx in -reach...reach {
                let px = Int(x.rounded()) + dx, py = Int(y.rounded()) + dy
                guard px >= 0, py >= 0, px < p.w, py < p.h else { continue }
                best = max(best, luminance(p, x: px, y: py))
            }
        }
        return best
    }

    private func mean(_ p: (w: Int, h: Int, bytes: [UInt8]), _ box: NightSkyPocket) -> Double {
        var sum = 0.0, n = 0.0
        for y in Int(box.y)..<Int(box.y + box.height) {
            for x in Int(box.x)..<Int(box.x + box.width) {
                sum += luminance(p, x: x, y: y)
                n += 1
            }
        }
        return n > 0 ? sum / n : 0
    }

    private let block = CGSize(width: 381, height: 520)

    /// Each layer draws its own part: the moon is in the whole sky and in the stars, never in the
    /// ground or the shade.
    func testEachLayerDrawsItsOwnPart() throws {
        let sky = NightSkySnapshot(place: smalls, time: smallsTime)
        let slot = NightSkyV4Layout.cardSlot
        let at = slot.point(width: Double(block.width), height: Double(block.height))
        func moon(_ layer: NightSkyLayer) throws -> Double {
            brightest(try render(NightSkyView(sky: sky, slot: slot, layer: layer), size: block), x: at.x, y: at.y, reach: 6)
        }
        XCTAssertGreaterThan(try moon(.all), 0.5, "the moon hangs above the print")
        XCTAssertGreaterThan(try moon(.stars), 0.5)
        XCTAssertLessThan(try moon(.ground), 0.1)
        XCTAssertLessThan(try moon(.shade), 0.1)
    }

    /// The drifting sky at rest is the still sky: the moon at its slot, and the same pocket
    /// behind a word.
    func testTheLiveSkyAtRestIsTheStillSky() throws {
        let sky = NightSkySnapshot(place: smalls, time: smallsTime)
        let slot = NightSkyV4Layout.cardSlot
        let at = slot.point(width: Double(block.width), height: Double(block.height))
        // A word right over the moon's glow, where a pocket takes the most away.
        let word = NightSkyPocket(x: at.x - 60, y: at.y + 20, width: 120, height: 24)
        let still = try render(NightSkyView(sky: sky, slot: slot, pockets: [word]), size: block)
        let live = try render(NightSkyLiveLayers(sky: sky, slot: slot, pockets: [word], size: block, seed: 0, fixed: .rest),
                              size: block)
        XCTAssertGreaterThan(brightest(live, x: at.x, y: at.y, reach: 6), 0.5, "the moon is at its slot")
        XCTAssertEqual(mean(live, word), mean(still, word), accuracy: 0.05, "the word's pocket is as dark")
        let open = try render(NightSkyLiveLayers(sky: sky, slot: slot, pockets: [], size: block, seed: 0, fixed: .rest),
                              size: block)
        XCTAssertLessThan(mean(live, word), mean(open, word), "the pocket dims the sky behind the word")
    }

    /// At the far end of its path the sky still covers its block (no edge shows) and the moon has
    /// moved with it, a couple of points.
    func testTheLiveSkyAtItsFurthestStillCoversItsBlock() throws {
        let sky = NightSkySnapshot(place: smalls, time: smallsTime)
        let slot = NightSkyV4Layout.cardSlot
        let at = slot.point(width: Double(block.width), height: Double(block.height))
        for sign in [1.0, -1.0] {
            let far = NightSkyDriftState(dx: sign * NightSkyDrift.amplitudeX, dy: sign * NightSkyDrift.amplitudeY,
                                         degrees: sign * NightSkyDrift.swing)
            let p = try render(NightSkyLiveLayers(sky: sky, slot: slot, pockets: [], size: block, seed: 0, fixed: far),
                               size: block)
            for corner in [(1, 1), (p.w - 2, 1), (1, p.h - 2), (p.w - 2, p.h - 2)] {
                XCTAssertEqual(alpha(p, x: corner.0, y: corner.1), 255, "the sky reaches every corner")
            }
            XCTAssertGreaterThan(brightest(p, x: at.x + far.dx, y: at.y + far.dy, reach: 6), 0.5,
                                 "the moon moved with the sky")
        }
    }

    // MARK: Holding still

    func testTheSkyOnlyDriftsWithAKeyARealSizeAndMotionAllowed() {
        XCTAssertTrue(NightSkyLiveBackdrop.isLive(drift: "night", size: block, reduceMotion: false, still: false))
        XCTAssertFalse(NightSkyLiveBackdrop.isLive(drift: nil, size: block, reduceMotion: false, still: false),
                       "the share card's sky has no key: it never moves")
        XCTAssertFalse(NightSkyLiveBackdrop.isLive(drift: "night", size: .zero, reduceMotion: false, still: false))
        XCTAssertFalse(NightSkyLiveBackdrop.isLive(drift: "night", size: block, reduceMotion: true, still: false))
        XCTAssertFalse(NightSkyLiveBackdrop.isLive(drift: "night", size: block, reduceMotion: false, still: true))
        // Under test (and in screenshots) every sky is held still.
        XCTAssertTrue(MotionEnv.still)
        XCTAssertFalse(NightSkyLiveBackdrop.isLive(drift: "night", size: block, reduceMotion: false))
    }

    /// The profile header's ground draws, at rest, in light and dark and with Reduce Motion.
    func testTheProfileHeadersGroundDraws() {
        for scheme in [ColorScheme.light, .dark] {
            for reduce in [true, false] {
                let ground = ProfileTileGround()
                    .environment(\.colorScheme, scheme)
                    .environment(\.faceliftReduceMotion, reduce)
                    .frame(width: 393, height: 260)
                XCTAssertNotNil(ImageRenderer(content: ground).uiImage, "\(scheme) \(reduce)")
            }
        }
    }

    /// The card opens as the system's zoom only with motion allowed; under test it is simply there.
    func testTheCardOpensWithoutMotionWhenAsked() {
        XCTAssertEqual(NightSkyV4Expand.style(reduceMotion: false, still: MotionEnv.still), .instant)
        XCTAssertFalse(NightSkyV4Expand.animatesPresentation(.fade))
        XCTAssertTrue(NightSkyV4Expand.startsVisible(.instant))
    }
}
