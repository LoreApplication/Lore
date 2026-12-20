import XCTest
@testable import LoreCore

/// The share card's Night mode: the background's contrast rule, the route, the score ticket and
/// the 0-photo receipt.
final class ShareCardContrastTests: XCTestCase {

    func testLuminanceOfBlackAndWhite() {
        XCTAssertEqual(CardRGB(hex: 0x000000).luminance, 0, accuracy: 1e-9)
        XCTAssertEqual(CardRGB(hex: 0xFFFFFF).luminance, 1, accuracy: 1e-9)
    }

    /// WCAG's own example values.
    func testLinearisation() {
        XCTAssertEqual(srgbToLinear(0.04), 0.04 / 12.92, accuracy: 1e-12)
        XCTAssertEqual(srgbToLinear(0.5), 0.21404, accuracy: 1e-5)
    }

    func testContrastRatio() {
        XCTAssertEqual(contrastRatio(1, 0), 21, accuracy: 1e-9)
        XCTAssertEqual(contrastRatio(0, 1), 21, accuracy: 1e-9, "order doesn't matter")
        XCTAssertEqual(contrastRatio(0.5, 0.5), 1, accuracy: 1e-9)
    }

    /// numpy's default percentile (linear between ranks), which palette.py uses.
    func testPercentileMatchesNumpy() {
        XCTAssertEqual(percentile([1, 2, 3, 4, 5], 95), 4.8, accuracy: 1e-9)
        XCTAssertEqual(percentile([5, 1, 3], 50), 3, accuracy: 1e-9)
        XCTAssertEqual(percentile([7], 95), 7, accuracy: 1e-9)
        XCTAssertEqual(percentile([], 95), 0)
        XCTAssertEqual(percentile([1, 2], 0), 1, accuracy: 1e-9)
        XCTAssertEqual(percentile([1, 2], 100), 2, accuracy: 1e-9)
    }

    func testScaledClampsToTheChannelRange() {
        let c = CardRGB(r: 0.8, g: 0.5, b: 0).scaled(by: 2)
        XCTAssertEqual(c, CardRGB(r: 1, g: 1, b: 0))
    }

    /// The title ink is the card's cream (#F3EEE6), about 0.86 luminance; 7:1 against it leaves
    /// the background at most about 0.08.
    func testTargetBackgroundLuminanceForTheTitle() {
        let lt = NightBackdropMath.titleInk.luminance
        XCTAssertEqual(lt, 0.86, accuracy: 0.01)
        let target = NightBackdropMath.maxBackgroundLuminance(textLuminance: lt, ratio: 7)
        XCTAssertEqual(contrastRatio(lt, target), 7, accuracy: 1e-9)
    }

    /// A dark photo already passes and isn't darkened.
    func testDarkPhotoIsLeftAlone() {
        let pixels = Array(repeating: CardRGB(hex: 0x141010), count: 50)
        XCTAssertEqual(NightBackdropMath.brightnessFactor(for: pixels), 1)
    }

    /// A white photo is darkened until it passes, and not a step further.
    func testWhitePhotoIsDarkenedJustEnough() {
        let pixels = Array(repeating: CardRGB(hex: 0xFFFFFF), count: 50)
        let k = NightBackdropMath.brightnessFactor(for: pixels)
        XCTAssertLessThan(k, 1)
        XCTAssertGreaterThanOrEqual(k, NightBackdropMath.floorFactor)
        let lt = NightBackdropMath.titleInk.luminance
        XCTAssertGreaterThanOrEqual(contrastRatio(lt, NightBackdropMath.luminance95(pixels, factor: k)), 7)
        XCTAssertLessThan(contrastRatio(lt, NightBackdropMath.luminance95(pixels, factor: k + 0.02)), 7,
                          "one step brighter would fail, so the factor is the brightest that passes")
    }

    /// The rule looks at the brightest 5%, not the average: a few bright highlights in a dark photo
    /// still pull the factor down, and a lone hot pixel doesn't.
    func testItIsTheBrightestFivePercentThatCounts() {
        let dark = Array(repeating: CardRGB(hex: 0x101010), count: 90)
        let bright = Array(repeating: CardRGB(hex: 0xF0C080), count: 10)
        XCTAssertLessThan(NightBackdropMath.brightnessFactor(for: dark + bright), 1)

        let lone = Array(repeating: CardRGB(hex: 0x101010), count: 99) + [CardRGB(hex: 0xFFFFFF)]
        XCTAssertEqual(NightBackdropMath.brightnessFactor(for: lone), 1)
    }

    /// Whatever the photo, the result clears 7:1 (warm, cool, mid grey, a saturated red).
    func testEveryResultClearsSevenToOne() {
        let lt = NightBackdropMath.titleInk.luminance
        for hex: UInt32 in [0xE0A060, 0x4060C0, 0x808080, 0xFF2020, 0xFFFFFF, 0x20C0FF] {
            let pixels = Array(repeating: CardRGB(hex: hex), count: 20) + [CardRGB(hex: 0x000000)]
            let k = NightBackdropMath.brightnessFactor(for: pixels)
            let ratio = contrastRatio(lt, NightBackdropMath.luminance95(pixels, factor: k))
            XCTAssertGreaterThanOrEqual(ratio, 7, String(format: "#%06X got %.2f at %.2f", hex, ratio, k))
        }
    }

    /// The factor sits on palette.py's 0.02 grid.
    func testFactorIsOnTheGrid() {
        let k = NightBackdropMath.brightnessFactor(for: [CardRGB(hex: 0xC0A080)])
        XCTAssertEqual((k * 100).rounded().truncatingRemainder(dividingBy: 2), 0)
    }

    func testNoPixelsIsUnchanged() {
        XCTAssertEqual(NightBackdropMath.brightnessFactor(for: []), 1)
    }
}

final class ShareCardRouteTests: XCTestCase {

    func testClockLabels() {
        XCTAssertEqual(clockLabel(20 * 60), "8 PM")
        XCTAssertEqual(clockLabel(21 * 60 + 15), "9:15 PM")
        XCTAssertEqual(clockLabel(22 * 60 + 40), "10:40 PM")
        XCTAssertEqual(clockLabel(10), "12:10 AM")
        XCTAssertEqual(clockLabel(0), "12 AM")
        XCTAssertEqual(clockLabel(12 * 60), "12 PM")
        XCTAssertEqual(clockLabel(24 * 60 + 70), "1:10 AM", "past midnight wraps")
        XCTAssertEqual(clockLabel(-60), "11 PM")
    }

    /// The mockup's route: each stop with its time, arrows between, none after the last.
    func testRouteHasTimesAndArrows() {
        let route = ShareRoute(stops: [
            ShareCardStop(name: "Los Tacos No. 1", timeMinutes: 20 * 60),
            ShareCardStop(name: "High Line", timeMinutes: 21 * 60 + 15),
            ShareCardStop(name: "Dante", timeMinutes: 22 * 60 + 40),
            ShareCardStop(name: "Lucien", timeMinutes: 10)
        ])
        XCTAssertEqual(route.items.map(\.time), ["8 PM", "9:15 PM", "10:40 PM", "12:10 AM"])
        XCTAssertEqual(route.items.map(\.name), ["Los Tacos No. 1", "High Line", "Dante", "Lucien"])
        XCTAssertEqual(route.items.map(\.arrowAfter), [true, true, true, false])
        XCTAssertNil(route.moreLabel)
    }

    /// A stop with no time falls back to its name alone.
    func testStopWithoutATimeShowsItsNameOnly() {
        let route = ShareRoute(stops: [ShareCardStop(name: "Dante", timeMinutes: nil),
                                       ShareCardStop(name: "Lucien", timeMinutes: 23 * 60)])
        XCTAssertNil(route.items[0].time)
        XCTAssertEqual(route.items[0].name, "Dante")
        XCTAssertEqual(route.items[1].time, "11 PM")
    }

    func testLongRouteEndsWithMore() {
        let stops = (1...9).map { ShareCardStop(name: "Stop \($0)", timeMinutes: 20 * 60 + $0 * 10) }
        let route = ShareRoute(stops: stops)
        XCTAssertEqual(route.items.count, ShareRoute.maxStops)
        XCTAssertEqual(route.moreLabel, "+3 more")
        XCTAssertTrue(route.items.allSatisfy(\.arrowAfter), "the last shown stop leads into \"+3 more\"")
    }

    func testBlankNamesAreSkipped() {
        let route = ShareRoute(stops: [ShareCardStop(name: "  "), ShareCardStop(name: " Dante ")])
        XCTAssertEqual(route.items.map(\.name), ["Dante"])
        XCTAssertFalse(route.items[0].arrowAfter)
        XCTAssertTrue(ShareRoute(stops: []).isEmpty)
    }
}

final class ShareCardScoreTests: XCTestCase {

    func testUnlockedScoreIsTheNumber() {
        let s = ShareCardScore(score: 9.4, bandLabel: "Loved it")
        XCTAssertEqual(s, .number("9.4"))
        XCTAssertEqual(s.text, "9.4")
        XCTAssertTrue(s.showsOutOfTen)
        XCTAssertEqual(ShareCardScore(score: 9, bandLabel: nil).text, "9.0")
    }

    /// Scores locked: the share paths pass a nil score, and the card shows the band label, never
    /// a number and never "out of 10".
    func testLockedScoreShowsTheBandLabel() {
        let s = ShareCardScore(score: nil, bandLabel: "Loved it")
        XCTAssertEqual(s, .label("Loved it"))
        XCTAssertEqual(s.text, "Loved it")
        XCTAssertFalse(s.showsOutOfTen)
        XCTAssertNil(s.text.rangeOfCharacter(from: .decimalDigits))
    }

    func testNoScoreAndNoBandIsADash() {
        XCTAssertEqual(ShareCardScore(score: nil, bandLabel: nil).text, "—")
        XCTAssertEqual(ShareCardScore(score: nil, bandLabel: "  ").text, "—")
        XCTAssertFalse(ShareCardScore(score: nil, bandLabel: nil).showsOutOfTen)
    }
}

final class ShareReceiptTests: XCTestCase {

    private let stops = [
        ShareCardStop(name: "Los Tacos No. 1", timeMinutes: 20 * 60),
        ShareCardStop(name: "High Line", timeMinutes: 21 * 60 + 15),
        ShareCardStop(name: "Dante", timeMinutes: 22 * 60 + 40),
        ShareCardStop(name: "Lucien", timeMinutes: 10)
    ]

    /// The A-0 mockup: the stops with times, how many, who with, the score, the sign-off.
    func testReceiptContents() {
        let r = ShareReceipt(stops: stops, person: "Sam", score: ShareCardScore(score: 9.4, bandLabel: nil))
        XCTAssertEqual(r.rows.map(\.time), ["8 PM", "9:15 PM", "10:40 PM", "12:10 AM"])
        XCTAssertEqual(r.rows.map(\.name), ["Los Tacos No. 1", "High Line", "Dante", "Lucien"])
        XCTAssertEqual(r.stopCount, 4)
        XCTAssertEqual(r.with, "Sam")
        XCTAssertEqual(r.score.text, "9.4")
        XCTAssertEqual(r.footer, "Four stops, one night")
        XCTAssertEqual(ShareReceipt.thanks, "Thank you. Come again.")
        XCTAssertNil(r.moreLabel)
    }

    func testReceiptWithScoresLockedShowsTheBand() {
        let r = ShareReceipt(stops: stops, person: "Sam", score: ShareCardScore(score: nil, bandLabel: "It was fine"))
        XCTAssertEqual(r.score.text, "It was fine")
    }

    func testNoOneWithLeavesTheWithLineOff() {
        XCTAssertNil(ShareReceipt(stops: stops, person: "  ", score: .missing).with)
    }

    func testStopsWithoutTimesKeepTheirNames() {
        let r = ShareReceipt(stops: [ShareCardStop(name: "Dante")], person: "", score: .missing)
        XCTAssertEqual(r.rows, [ShareReceipt.Row(time: nil, name: "Dante")])
        XCTAssertEqual(r.footer, "One stop, one night")
    }

    func testManyStopsEndWithMore() {
        let many = (1...10).map { ShareCardStop(name: "Stop \($0)", timeMinutes: nil) }
        let r = ShareReceipt(stops: many, person: "", score: .missing)
        XCTAssertEqual(r.rows.count, ShareReceipt.maxRows)
        XCTAssertEqual(r.moreLabel, "+4 more")
        XCTAssertEqual(r.stopCount, 10)
        XCTAssertEqual(r.footer, "Ten stops, one night")
    }

    func testNoStopsHasNoFooter() {
        let r = ShareReceipt(stops: [], person: "Sam", score: .missing)
        XCTAssertTrue(r.rows.isEmpty)
        XCTAssertNil(r.footer)
        XCTAssertEqual(ShareReceipt.footerLine(stopCount: 13), "13 stops, one night")
    }
}

/// The ticket said "Admit two" on every card. It now counts the party, you included.
final class ShareCardPartyTests: XCTestCase {
    func testPartySizeCountsYouAndEveryoneNamed() {
        let cases: [(String, Int)] = [
            ("", 1), ("  \n ", 1),
            ("Sam", 2), ("Sam Okafor", 2),
            ("Sam and Maya", 3), ("Sam & Maya", 3), ("Sam AND Maya", 3), ("Sam + Maya", 3), ("Sam/Maya", 3),
            ("Ben, Jake & Sam", 4), ("Sam, Nia and Maya", 4), ("Sam, Nia, and Maya", 4), ("Sam&Nia&Maya", 4),
            ("Sam and Sam", 3),
        ]
        for (person, size) in cases { XCTAssertEqual(sharePartySize(person: person), size, "\"\(person)\"") }
    }

    func testPartySizeAddsPeopleCountedButNotNamed() {
        for person in ["A, B +2", "A, B + 2", "Sam, Nia and 2 more", "Sam, Nia +2 more", "Sam, Nia and 2 others",
                       "Sam, Nia and 2 friends"] {
            XCTAssertEqual(sharePartySize(person: person), 5, person)
        }
        XCTAssertEqual(sharePartySize(person: "Sam and 1 other"), 3)
        XCTAssertEqual(sharePartySize(person: "50 Cent"), 2, "a name with a number in it is one person")
    }

    /// What the app itself writes for a set of tagged friends counts back to the same number.
    func testPartySizeReadsTheAppsOwnLines() {
        let names = ["Sam", "Nia", "Maya", "Jess", "Jordan"]
        for n in 0...names.count {
            let friends = Array(names.prefix(n))
            XCTAssertEqual(sharePartySize(person: personFromNames(friends)), n + 1, personFromNames(friends))
            XCTAssertEqual(sharePartySize(person: joinedPersonNames(friends)), n + 1, joinedPersonNames(friends))
        }
    }

    func testYouAreNotCountedTwice() {
        XCTAssertEqual(sharePartySize(person: "just me"), 1)
        XCTAssertEqual(sharePartySize(person: "Solo"), 1)
        XCTAssertEqual(sharePartySize(person: "you, Kemi"), 2)
        XCTAssertEqual(sharePartySize(person: "Sam, Nia and me"), 3)
    }

    func testAdmitLine() {
        XCTAssertEqual((1...4).map { shareAdmitLine(partySize: $0) },
                       ["Admit one", "Admit two", "Admit three", "Admit four"])
        XCTAssertEqual(shareAdmitLine(partySize: 12), "Admit twelve")
        XCTAssertEqual(shareAdmitLine(partySize: 13), "Admit 13")
        XCTAssertEqual(shareAdmitLine(partySize: 0), "Admit one", "you were there")
    }
}

final class ShareCardDayTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    func testDayLineHasTheWeekdayAndYear() {
        XCTAssertEqual(formatShareCardDay("2026-12-06", locale: en), "Sun, Dec 6, 2026")
    }

    func testStampIsMonthDayYear() {
        XCTAssertEqual(shareCardStamp("2026-12-06"), "12 06 '26")
        XCTAssertEqual(shareCardStamp("2025-01-31"), "01 31 '25")
    }

    func testNonISODatesGiveNothing() {
        XCTAssertNil(formatShareCardDay("Dec 6", locale: en))
        XCTAssertNil(shareCardStamp("2h"))
        XCTAssertNil(shareCardStamp(""))
    }
}
