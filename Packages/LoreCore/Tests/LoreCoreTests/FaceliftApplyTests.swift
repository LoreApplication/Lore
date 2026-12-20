import XCTest
@testable import LoreCore

/// The facelift on the screens (facelift-v2 mockups): the pastel faces, the feed cover's chips,
/// the night page's header lines and top bar, the profile's numbers, and the contrast of every
/// text the new looks draw, in dark and light.
final class FaceliftApplyTests: XCTestCase {
    private let aa = 4.5

    /// `fg` at `alpha` over `bg`, as the screen shows it.
    private func blend(_ fg: UInt32, over bg: UInt32, alpha: Double) -> UInt32 {
        func ch(_ v: UInt32, _ shift: UInt32) -> Double { Double((v >> shift) & 0xFF) }
        func mix(_ shift: UInt32) -> UInt32 {
            UInt32((alpha * ch(fg, shift) + (1 - alpha) * ch(bg, shift)).rounded())
        }
        return mix(16) << 16 | mix(8) << 8 | mix(0)
    }

    // MARK: Faces

    func testPastelFacesAreTheMockupsFiveAndStable() {
        XCTAssertEqual(PastelFace.tones, [0xF9A8C9, 0xFFCBA4, 0xCDB4F6, 0xA7EBCB, 0xB5D3FF])
        XCTAssertEqual(PastelFace.tone(id: "0de00000-0000-4000-8000-000000000001", name: "Maya"),
                       PastelFace.tone(id: "0DE00000-0000-4000-8000-000000000001", name: "Maya Rosen"),
                       "keyed by the id, so a rename keeps the color")
        XCTAssertEqual(PastelFace.tone(key: "u:abc"), PastelFace.tone(key: "U:ABC"))
        // Launch 1.1: the feed card keys a face by the bare owner id, Activity by "u:<id>". One
        // person, one face (main's #335 finding 199).
        XCTAssertEqual(PastelFace.tone(key: "0DE00000-0000-4000-8000-0000000000B1"),
                       PastelFace.tone(key: "u:0de00000-0000-4000-8000-0000000000b1"))
        let spread = Set(["u:a", "u:b", "u:c", "u:d", "u:e", "u:f", "u:g", "u:h"].map { PastelFace.tone(key: $0) })
        XCTAssertGreaterThan(spread.count, 1, "people get different tones")
    }

    func testInkReadsOnEveryFaceAndEveryGradientStop() {
        for tone in PastelFace.tones + FaceliftPalette.pastel.map(\.hex) {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(FaceliftPalette.ink, tone), aa,
                                        String(format: "ink on %06X", tone))
        }
    }

    // MARK: Feed cover chips

    func testRankChipShowsTopThreeOnly() {
        XCTAssertEqual(FeedCoverChips.rank(1), "#1")
        XCTAssertEqual(FeedCoverChips.rank(3), "#3")
        XCTAssertNil(FeedCoverChips.rank(4), "never a low rank")
        XCTAssertNil(FeedCoverChips.rank(0))
        XCTAssertNil(FeedCoverChips.rank(nil))
        XCTAssertEqual(FeedCoverChips.score(9.6, scoresVisible: true, band: "Loved it"), "9.6")
        XCTAssertEqual(FeedCoverChips.score(9.6, scoresVisible: false, band: "Loved it"), "Loved it")
        XCTAssertEqual(FeedCoverChips.photoCount(11), "11")
        XCTAssertNil(FeedCoverChips.photoCount(0))
        XCTAssertEqual(FeedCoverChips.spoken(rank: 1, scoreText: "9.6", scoresVisible: true), "Number 1, score 9.6")
        XCTAssertEqual(FeedCoverChips.spoken(rank: 7, scoreText: "7.9", scoresVisible: true), "Score 7.9")
        XCTAssertEqual(FeedCoverChips.spoken(rank: nil, scoreText: "Loved it", scoresVisible: false), "Loved it")
    }

    // MARK: Night header lines

    private var halloween: [NightDetail] {
        NightDetails.rows(date: "2026-10-31", stops: [
            NightDetailStop(name: "Lucien", area: "East Village", timeMinutes: 19 * 60 + 30, highlight: false),
            NightDetailStop(name: "Dante", area: "West Village", timeMinutes: 22 * 60, highlight: false),
            NightDetailStop(name: "Insa", area: "East Village", timeMinutes: 23 * 60 + 45, highlight: true),
            NightDetailStop(name: "Joe's Pizza", area: "Greenwich Village", timeMinutes: 2 * 60 + 30, highlight: false),
        ], locale: Locale(identifier: "en_US"))
    }

    func testKickerAndTimesLine() {
        XCTAssertEqual(NightHeaderLines.kicker(halloween), "Sat, Oct 31")
        XCTAssertEqual(NightHeaderLines.timesAndPlace(halloween), "7:30 PM \u{2013} 2:30 AM \u{00B7} East Village")
        let one = NightDetails.rows(date: "", stops: [
            NightDetailStop(name: "Dante", area: nil, timeMinutes: 21 * 60, highlight: false)])
        XCTAssertEqual(NightHeaderLines.timesAndPlace(one), "9 PM")
        XCTAssertNil(NightHeaderLines.kicker([]))
        XCTAssertNil(NightHeaderLines.timesAndPlace([]))
    }

    func testRankLineSplitsAroundTheNumber() {
        let split = NightHeaderLines.splitRank("your #1 of 24")
        XCTAssertEqual(split?.lead, "your ")
        XCTAssertEqual(split?.rank, "#1")
        XCTAssertEqual(split?.rest, " of 24")
        XCTAssertEqual(NightHeaderLines.splitRank("#12 of 40")?.rank, "#12")
        XCTAssertNil(NightHeaderLines.splitRank("a great night"))
        XCTAssertNil(NightHeaderLines.splitRank("# of nights"))
    }

    // MARK: Night top bar

    /// The regression in #354's 167-night-page-details.png: scrolled, the big title ran into the
    /// back and ••• buttons with nothing behind them. At every scroll position the bar is solid
    /// before any of the title reaches it.
    func testTitleNeverShowsBehindTheButtons() {
        let barBottom = 59 + NightHeaderChrome.barHeight
        for height in [44.0, 90, 180] {
            let rest = NightHeaderChrome.coverHeight - NightHeaderChrome.titleOverlap + 22
            var offset = 0.0
            while offset <= 2000 {
                let top = rest - offset
                XCTAssertFalse(NightHeaderChrome.collides(titleMinY: top, titleMaxY: top + height, barBottom: barBottom),
                               "title \(height) pt tall at offset \(offset)")
                offset += 0.5
            }
        }
    }

    func testBarIsClearOverTheCoverAndSolidOnceScrolled() {
        let barBottom = 59 + NightHeaderChrome.barHeight
        let rest = NightHeaderChrome.coverHeight - NightHeaderChrome.titleOverlap + 22
        let atRest = NightHeaderChrome.state(titleMinY: rest, titleMaxY: rest + 44, barBottom: barBottom)
        XCTAssertEqual(atRest.barOpacity, 0, "the circles float on the cover")
        XCTAssertFalse(atRest.showsCompactTitle)
        let reaching = NightHeaderChrome.state(titleMinY: barBottom, titleMaxY: barBottom + 44, barBottom: barBottom)
        XCTAssertEqual(reaching.barOpacity, 1)
        XCTAssertFalse(reaching.showsCompactTitle, "the big title is still showing")
        let gone = NightHeaderChrome.state(titleMinY: barBottom - 60, titleMaxY: barBottom - 1, barBottom: barBottom)
        XCTAssertEqual(gone.barOpacity, 1)
        XCTAssertTrue(gone.showsCompactTitle)
        let fading = NightHeaderChrome.state(titleMinY: barBottom + 24, titleMaxY: barBottom + 70, barBottom: barBottom)
        XCTAssertEqual(fading.barOpacity, 0.5, accuracy: 0.001)
    }

    func testCompactTitleKeepsClearOfTheCircles() {
        let width = 393.0
        let room = NightHeaderChrome.compactTitleWidth(screenWidth: width)
        XCTAssertGreaterThan(room, 100)
        // Centered: the right side holds share and •••, 16 pt from the edge, 10 pt apart.
        let rightCircles = 16 + 2 * NightHeaderChrome.button + 10
        XCTAssertLessThanOrEqual((width + room) / 2, width - rightCircles)
        XCTAssertEqual(NightHeaderChrome.compactTitleWidth(screenWidth: 100), 0)
    }

    // MARK: Profile numbers

    func testProfileNumbers() {
        XCTAssertEqual(FaceliftProfileStat.own(nights: 31, spots: 47, streakWeeks: 4).map(\.spoken),
                       ["31 nights", "47 spots", "4 week streak"])
        XCTAssertEqual(FaceliftProfileStat.own(nights: 1, spots: 1, streakWeeks: 1).map(\.spoken),
                       ["1 night", "1 spot"], "one week is never a streak")
        XCTAssertEqual(FaceliftProfileStat.own(nights: 0, spots: 0, streakWeeks: nil), [])
        for stat in FaceliftProfileStat.own(nights: 31, spots: 47, streakWeeks: 4) {
            XCTAssertNil(stat.label.range(of: "follow", options: .caseInsensitive), "no follower counts")
        }
    }

    // MARK: Contrast, dark and light

    /// Every text the facelift's screens draw on the page and on cards, in both modes.
    func testScreenTextClearsAAInDarkAndLight() {
        let grounds = [("background", Palette.background), ("card", Palette.surface)]
        let inks = [("text", Palette.text), ("textSecondary", Palette.textSecondary), ("accent", Palette.accent)]
        for (g, ground) in grounds {
            for (i, ink) in inks {
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ink.dark, ground.dark), aa, "dark \(i) on \(g)")
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ink.light, ground.light), aa, "light \(i) on \(g)")
            }
        }
        // Text on a `fill` (round buttons, the stop's number, quiet pills).
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(Palette.text.dark, FaceliftPalette.fill.dark), aa)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(Palette.text.light, FaceliftPalette.fill.light), aa)
    }

    /// The night page's rank chip is charcoal with F3EEE6 text in both modes, its "#1" pastel.
    func testRankChip() {
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(0xF3EEE6, 0x2B2826), aa)
        for stop in FaceliftPalette.pastel {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(stop.hex, 0x2B2826), aa)
        }
    }

    /// White on the photo chips, and every color the "#1" shimmer passes through (the pastel stops
    /// and its pale highlight), at 4.5:1 even over a white photo. The mockup's 0.66 glass left the
    /// pastel at 3.3:1 there, the bug this guards against.
    func testPhotoChipsReadOverAnyPhoto() {
        XCTAssertLessThan(ColorMath.contrastRatio(0xCDB4F6, blend(FaceliftPhotoChip.glass, over: 0xFFFFFF, alpha: 0.66)), aa,
                          "the mockup's glass was too light")
        let worst = blend(FaceliftPhotoChip.glass, over: 0xFFFFFF, alpha: FaceliftPhotoChip.opacity)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(0xFFFFFF, worst), aa)
        for hex in FaceliftPalette.pastel.map(\.hex) + [0xFFF6EA] {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex, worst), aa, String(format: "%06X on the chip", hex))
        }
    }

    // MARK: Motion

    /// The sheen waits off the chip (1.1 s, then 62% of each 3.6 s cycle) and crosses it after.
    func testSheenPath() {
        XCTAssertEqual(FaceliftSheenPath.offset(seconds: 0), -60)
        XCTAssertEqual(FaceliftSheenPath.offset(seconds: 1.1 + 0.5 * 3.6), -60, "still waiting")
        let mid = FaceliftSheenPath.offset(seconds: 1.1 + 0.81 * 3.6)
        XCTAssertGreaterThan(mid, -60)
        XCTAssertLessThan(mid, 320)
        XCTAssertEqual(FaceliftSheenPath.offset(seconds: 1.1 + 0.9999 * 3.6), 320, accuracy: 1)
        XCTAssertEqual(FaceliftSheenPath.offset(seconds: 1.1 + 3.6 + 0.1), -60, "and again next cycle")
        XCTAssertEqual(FaceliftSheenPath.offset(seconds: .nan), -60)
    }

    func testPinsPopInOneAfterAnother() {
        XCTAssertEqual(FaceliftPinPop.delay(number: 1), 0.52, accuracy: 0.0001)
        XCTAssertEqual(FaceliftPinPop.delay(number: 2), 0.68, accuracy: 0.0001)
        XCTAssertEqual(FaceliftPinPop.delay(number: 3), 0.84, accuracy: 0.0001)
        XCTAssertEqual(FaceliftPinPop.delay(number: 0), 0.52, accuracy: 0.0001)
    }

    /// The profile header: your name in ink and your @handle in ink at 0.72, on every stop of the
    /// dusk gradient and under its white blobs.
    func testProfileHeaderInkOnTheGradient() {
        let dusk: [UInt32] = [0xFFE3EC, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6]
        for stop in dusk {
            for ground in [stop, blend(0xFFFFFF, over: stop, alpha: 0.35)] {
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(FaceliftPalette.ink, ground), aa)
                let handle = blend(FaceliftPalette.ink, over: ground, alpha: 0.72)
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(handle, ground), aa,
                                            String(format: "handle on %06X", ground))
            }
        }
        // The dark face's initial.
        let face = blend(0x1A1614, over: 0xF9A8C9, alpha: 0.88)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(0xFFF3EC, face), aa)
    }
}
