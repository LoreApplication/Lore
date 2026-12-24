import CoreGraphics
import XCTest
@testable import LoreCore

/// The share card (Dec 23): one photo under the night's sky, the name, the score of a night you
/// loved, who was there, the stops and two small prints.
final class StoryCardTests: XCTestCase {

    /// Every letter half as wide as the type is tall: near enough to Gelasio, and easy to count.
    private func title(_ text: String) -> StoryCardTitle { StoryCardTitle(text) { Double($0.count) * 0.5 } }

    private func stop(_ name: String, _ minutes: Int? = nil, isPrivate: Bool = false) -> StoryCardStop {
        StoryCardStop(name: name, minutes: minutes, isPrivate: isPrivate)
    }

    private var crawl: [StoryCardStop] {
        [stop("Dante", 1215), stop("Smalls", 1320), stop("Bar Pisellino", 1410), stop("Employees Only", 65)]
    }

    func testThePhotoCardIsTheOneShared() {
        XCTAssertEqual(ShareCardStyle.standard, .photo)
    }

    // MARK: Legible on any photo

    private let white = CardRGB(r: 1, g: 1, b: 1)

    private func assertReads(_ ink: CardRGB, on ground: CardRGB, _ what: String, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(contrastRatio(ink.luminance, ground.luminance), 4.5, what, line: line)
    }

    /// A pure white photo is the worst case: every word at the bottom still clears 4.5:1 behind the
    /// lightest part of the scrim it sits on.
    func testTheWordsReadOnAWhitePhoto() {
        let ink = CardRGB(hex: StoryCardSpec.ink)
        for opacity in [StoryCardSpec.scrimTop, StoryCardSpec.scrimRow, StoryCardSpec.scrimBottom] {
            assertReads(ink, on: StoryCardSpec.scrimmed(white, opacity: opacity), "words at \(opacity)")
        }
        for opacity in [StoryCardSpec.scrimRow, StoryCardSpec.scrimBottom] {
            let ground = StoryCardSpec.scrimmed(white, opacity: opacity)
            for hex in StoryCardSpec.line { assertReads(CardRGB(hex: hex), on: ground, "score and route") }
            for hex in NightSkyInk.score { assertReads(CardRGB(hex: hex), on: ground, "score") }
            assertReads(StoryCardSpec.over(ground, ink, opacity: StoryCardSpec.timeInk), on: ground, "times")
        }
        XCTAssertEqual(StoryCardSpec.fade.first?.opacity, 0, "no edge above the scrim")
        XCTAssertEqual(StoryCardSpec.fade.last?.opacity, StoryCardSpec.scrimTop)
        XCTAssertLessThan(StoryCardSpec.scrimTop, StoryCardSpec.scrimRow)
        XCTAssertLessThan(StoryCardSpec.scrimRow, StoryCardSpec.scrimBottom)
    }

    /// The mark and the date, on the real sky and on the plain one, both over a white photo.
    func testTheTopReadsOnAWhitePhoto() {
        let ink = CardRGB(hex: StoryCardSpec.ink)
        let bottom = StoryCardSpec.topY + StoryCardSpec.wordmarkHeight
        for y in stride(from: StoryCardSpec.topY, through: bottom, by: 2) {
            let opacity = StoryCardSpec.skyOpacity(at: y)
            // The moon's own glow at its strongest this far down, over the sky behind words.
            let real = StoryCardSpec.over(CardRGB(hex: NightSkyInk.brightestBehindWords), CardRGB(hex: 0xFFE6D2), opacity: 0.1)
            assertReads(ink, on: StoryCardSpec.over(white, real, opacity: opacity), "the real sky at \(y)")
            for x in stride(from: StoryCardSpec.edge, through: StoryCardSpec.edge + StoryCardSpec.width, by: 6) {
                let onMark = x <= StoryCardSpec.edge + StoryCardSpec.wordmarkWidth
                let onDate = x >= StoryCardSpec.edge + StoryCardSpec.width - StoryCardSpec.whenWidth
                guard onMark || onDate else { continue }
                var plain = CardRGB(hex: NightSkyInk.base)
                for glow in StoryCardSpec.glows {
                    let dx = x - glow.x * Double(ShareCardCanvas.size.width), dy = y - glow.y * Double(ShareCardCanvas.size.height)
                    let left = max(0, 1 - (dx * dx + dy * dy).squareRoot() / StoryCardSpec.glowReach)
                    plain = StoryCardSpec.over(plain, CardRGB(hex: glow.hex), opacity: glow.opacity * left)
                }
                assertReads(ink, on: StoryCardSpec.over(white, plain, opacity: opacity), "the plain sky at \(x), \(y)")
            }
        }
    }

    /// With no photo: the name just under the big moon, in its glow, with the horizon behind it.
    /// `moonGlow` and `moonCorona` (NightSkyView) are this strong this far from the moon's middle.
    func testTheWordsReadUnderTheBigMoon() {
        let base = CardRGB(hex: NightSkyInk.base)
        var sky = CardRGB(hex: NightSkyInk.gradient[NightSkyInk.gradient.count - 1].0)
        sky = StoryCardSpec.over(sky, CardRGB(hex: 0xFFCBA4), opacity: NightSkyInk.horizonOpacity)
        let glow = StoryCardSpec.over(sky, CardRGB(hex: 0xFFE6D2), opacity: 0.17)
        let nameGround = StoryCardSpec.over(glow, CardRGB(hex: 0xFFF1E4), opacity: 0.21)
        assertReads(CardRGB(hex: StoryCardSpec.ink),
                    on: StoryCardSpec.over(nameGround, base, opacity: StoryCardSpec.shadeTop), "the name")
        let rowGround = StoryCardSpec.over(glow, base, opacity: StoryCardSpec.shadeRow)
        for hex in NightSkyInk.score { assertReads(CardRGB(hex: hex), on: rowGround, "the score") }
        let times = StoryCardSpec.over(rowGround, CardRGB(hex: StoryCardSpec.ink), opacity: StoryCardSpec.timeInk)
        assertReads(times, on: rowGround, "the times")
    }

    /// Each shade is one gradient, darker all the way down, as strong as promised at the name and
    /// at the score's row.
    func testTheShadeHasNoSeams() {
        for (height, rows) in [(49.0, 0), (98, 4), (143, 4)] {
            let layout = StoryCardLayout(titleHeight: height, hasRow: true, rows: rows, prints: 0)
            for (shade, above, top) in [(layout.scrim, StoryCardSpec.fadeHeight, StoryCardSpec.scrimTop),
                                        (layout.skyShade, StoryCardSpec.shadeAbove, StoryCardSpec.shadeTop)] {
                XCTAssertEqual(shade.height, above + layout.wordsHeight, accuracy: 0.001)
                XCTAssertEqual(shade.stops.first?.opacity, 0)
                XCTAssertEqual(shade.stops.last?.location, 1)
                for (one, next) in zip(shade.stops, shade.stops.dropFirst()) {
                    XCTAssertLessThan(one.location, next.location)
                    XCTAssertLessThan(one.opacity, next.opacity)
                }
                let atName = shade.stops[shade.stops.count - 3]
                XCTAssertEqual(atName.opacity, top)
                XCTAssertEqual(atName.location * shade.height, above, accuracy: 0.001)
                let atRow = shade.stops[shade.stops.count - 2]
                XCTAssertEqual(atRow.location * shade.height, above + height + StoryCardSpec.rowGap, accuracy: 0.001)
            }
        }
    }

    // MARK: Where it sits

    /// The sky is strongest at the top and gone before the middle of the photo, where faces are.
    func testTheSkyIsGoneBeforeTheFaces() {
        XCTAssertGreaterThan(StoryCardSpec.skyOpacity(at: 110), 0.85)
        XCTAssertEqual(StoryCardSpec.skyOpacity(at: 290), 0, accuracy: 0.001)
        XCTAssertEqual(StoryCardSpec.skyOpacity(at: 400), 0)
        for y in stride(from: 0.0, to: 290, by: 5) {
            XCTAssertGreaterThanOrEqual(StoryCardSpec.skyOpacity(at: y), StoryCardSpec.skyOpacity(at: y + 5), "\(y)")
        }
    }

    /// The moon sits over the date, never on it.
    func testTheMoonIsClearOfTheWords() {
        let small = StoryCardSpec.moonSlot.point(width: Double(ShareCardCanvas.size.width), height: StoryCardSpec.skyHeight)
        XCTAssertLessThan(small.y + StoryCardSpec.moonRadius, StoryCardSpec.topY)
        for wordsTop in stride(from: 250.0, through: 460, by: 10) {
            let big = StoryCardSpec.bigMoonSlot(wordsTop: wordsTop)
            XCTAssertGreaterThan(big.y - StoryCardSpec.bigMoonRadius, StoryCardSpec.topY + StoryCardSpec.wordmarkHeight)
            XCTAssertLessThan(big.y + StoryCardSpec.bigMoonRadius, wordsTop)
        }
    }

    /// The tallest card (five lines, the row, four stops, prints) still starts under the mark, and
    /// nothing is in Instagram's bars.
    func testTheTallestCardStaysInsideInstagramsBars() {
        let name = StoryCardTitle.steps.map { $0.size * StoryCardSpec.titleLine * Double($0.maxLines) }.max() ?? 0
        let tallest = StoryCardLayout(titleHeight: name, hasRow: true, rows: StoryCardRow.most, prints: StoryCardPrints.most)
        XCTAssertGreaterThan(tallest.wordsTop, StoryCardSpec.topY + StoryCardSpec.wordmarkHeight + 100, "room for the photo")
        XCTAssertGreaterThanOrEqual(StoryCardSpec.topY, StoryCardSpec.safeInset)
        XCTAssertGreaterThanOrEqual(StoryCardSpec.bottomInset, StoryCardSpec.safeInset)
        XCTAssertGreaterThan(StoryCardSpec.wordmarkHeight, 17 * 2, "over twice the old mark")
        let least = StoryCardLayout(titleHeight: 49, hasRow: false, rows: 0, prints: 0)
        XCTAssertEqual(least.listHeight, 0)
        XCTAssertEqual(least.wordsHeight, 49 + StoryCardSpec.bottomInset, accuracy: 0.001)
    }

    /// The prints take their own room, tilted corners and all, so they can't touch the stops, and
    /// the stops keep enough for "Employees Only".
    func testThePrintsNeverTouchTheWords() {
        for count in 1...StoryCardPrints.most {
            let box = StoryCardPrints.box(count), places = StoryCardPrints.places(count)
            XCTAssertEqual(places.count, count)
            for place in places {
                let turn = abs(place.degrees) * Double.pi / 180
                let w = Double(StoryCardPrints.size.width), h = Double(StoryCardPrints.size.height)
                let across = (w * cos(turn) + h * sin(turn)) / 2, down = (w * sin(turn) + h * cos(turn)) / 2
                let x = Double(place.center.x), y = Double(place.center.y)
                XCTAssertGreaterThanOrEqual(x - across, 0)
                XCTAssertGreaterThanOrEqual(y - down, 0)
                XCTAssertLessThanOrEqual(x + across, Double(box.width))
                XCTAssertLessThanOrEqual(y + down, Double(box.height))
            }
            let layout = StoryCardLayout(titleHeight: 49, hasRow: true, rows: 1, prints: count)
            XCTAssertLessThan(layout.listWidth + Double(box.width), StoryCardSpec.width)
            XCTAssertGreaterThanOrEqual(layout.listHeight, Double(box.height), "never up into the people")
            let name = layout.listWidth - StoryCardSpec.dot - StoryCardSpec.timeWidth - StoryCardSpec.columnGap * 2
            XCTAssertGreaterThan(name, 14 * StoryCardSpec.stopPoints * StoryCardSpec.monoLetter, "\(count)")
        }
        XCTAssertEqual(StoryCardPrints.places(0), [])
        XCTAssertEqual(StoryCardLayout(titleHeight: 49, hasRow: true, rows: 4, prints: 0).listWidth, StoryCardSpec.width)
    }

    // MARK: The name

    func testAShortNameIsBig() {
        XCTAssertEqual(title("Dante"), title("  Dante\n"))
        XCTAssertEqual(title("Dante").size, 46)
        XCTAssertEqual(title("WV Holiday Bar Crawl").size, 46)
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

    func testUpToFourStopsEachGetALine() {
        let rows = StoryCardRow.rows(crawl)
        XCTAssertEqual(rows.map(\.name), ["Dante", "Smalls", "Bar Pisellino", "Employees Only"])
        XCTAssertEqual(rows.map(\.time), ["8:15", "10:00", "11:30", "1:05"])
        XCTAssertEqual(StoryCardRow.rows([]), [])
    }

    /// More than four: the first two, how many are left out, and the last.
    func testTooManyStopsKeepTheFirstTwoAndTheLast() {
        let five = crawl + [stop("Joe's Pizza", 130)]
        XCTAssertEqual(StoryCardRow.rows(five).map(\.name), ["Dante", "Smalls", "+2 more", "Joe's Pizza"])
        for count in 5...20 {
            let rows = StoryCardRow.rows((1...count).map { stop("Bar \($0)") })
            XCTAssertEqual(rows.count, StoryCardRow.most)
            XCTAssertEqual(rows[2].name, "+\(count - 3) more")
            XCTAssertEqual(rows[3].name, "Bar \(count)")
        }
    }

    func testNoTimesLeavesTheColumnOut() {
        XCTAssertFalse(StoryCardContent(title: "Night", stops: [stop("Dante"), stop("Smalls")]).hasTimes)
        XCTAssertTrue(StoryCardContent(title: "Night", stops: [stop("Dante"), stop("Smalls", 1320)]).hasTimes)
        XCTAssertEqual(StoryCardRow.rows([stop("Dante", 0), stop("Smalls", 1440 + 65)]).map(\.time), ["12:00", "1:05"])
    }

    func testANightNamedAfterItsOneStopSaysItOnce() {
        XCTAssertEqual(StoryCardContent(title: "Dante", stops: [stop("dante ", 1215)]).rows, [])
        XCTAssertEqual(StoryCardContent(title: "Date night", stops: [stop("Dante")]).rows.map(\.name), ["Dante"])
        XCTAssertEqual(StoryCardContent(title: "  ", stops: []).title, StoryCardContent.untitled)
    }

    /// The card with a private stop is exactly the card without it: no name, time, dot or count.
    func testAPrivateStopLeavesNoTrace() {
        var withPrivate = crawl
        withPrivate.insert(stop("Sam's place", 1400, isPrivate: true), at: 2)
        let shown = StoryCardContent(title: "WV Holiday Bar Crawl", stops: withPrivate)
        XCTAssertEqual(shown, StoryCardContent(title: "WV Holiday Bar Crawl", stops: crawl))
        XCTAssertFalse(shown.spoken(people: nil, prints: 0).contains("Sam"))
        XCTAssertEqual(StoryCardContent(title: "Friday night", stops: [stop("Sam's place", isPrivate: true)]).rows, [])
    }

    // MARK: The score

    /// Only a night you loved shows its number, and only once scores are unlocked (nil until then).
    func testOnlyANightYouLovedShowsItsScore() {
        func card(_ score: Double?, loved: Bool) -> StoryCardContent {
            StoryCardContent(title: "Night", stops: crawl, score: score, loved: loved)
        }
        XCTAssertEqual(card(9.14, loved: true).score, "9.1")
        XCTAssertNil(card(5.2, loved: false).score)
        XCTAssertNil(card(nil, loved: true).score)
        XCTAssertNil(card(.nan, loved: true).score)
        XCTAssertFalse(card(5.2, loved: false).hasRow, "nobody and no score: no row")
        XCTAssertTrue(StoryCardContent(title: "Night", stops: crawl, person: "Sam", score: 5.2).hasRow)
    }

    // MARK: The people

    private func words(_ person: String) -> [String] { StoryCardPeople(person: person)?.wordings ?? [] }

    func testTheCountIsAlwaysExact() {
        XCTAssertEqual(words("Sam").first, "with Sam")
        XCTAssertEqual(words("Sam and Ava"), ["with Sam and Ava", "with Sam and 1 more", "with 2 others"])
        XCTAssertEqual(words("Sam, Ava and Jake").first, "with Sam, Ava and 1 more")
        XCTAssertEqual(words("Ade, Jess, Tom, Ben, Jake and Sam"),
                       ["with Ade, Jess and 4 more", "with Ade and 5 more", "with 6 others"])
        XCTAssertEqual(words("Sam, Nia and 2 more").first, "with Sam, Nia and 2 more")
        XCTAssertEqual(words("Sam +2").first, "with Sam and 2 more")
        XCTAssertEqual(words("2 friends"), ["with 2 others"])
        for person in ["", "  ", "just me", "solo"] { XCTAssertNil(StoryCardPeople(person: person), person) }
    }

    func testFirstNamesOnlyAndGroupsStayWhole() {
        XCTAssertEqual(words("Sam Lee and Ava Maria Cho").first, "with Sam and Ava")
        for group in ["the whole office", "The Boys", "Work friends", "Sam's roommates", "Uncle Bob"] {
            XCTAssertEqual(words(group), ["with \(group)"])
            XCTAssertEqual(StoryCardPeople(person: group)?.faces, [], group)
        }
        XCTAssertEqual(StoryCardPeople(person: "Ade, Jess, Tom, Ben")?.faces, ["Ade", "Jess", "Tom"])
    }

    /// Whatever the names, the row fits the card, with a score beside it or not.
    func testThePeopleFitTheRow() throws {
        let long = "Bartholomew Montgomery-Fitzgerald"
        for person in ["Sam", "Sam and Ava", "Ade, Jess, Tom, Ben, Jake and Sam", "Christopher, Alexandria and 14 more",
                       "\(long), \(long) and Sam"] {
            let people = try XCTUnwrap(StoryCardPeople(person: person))
            for room in [StoryCardSpec.width, StoryCardSpec.width - 85] {
                let fitted = people.fitting(room) { Double($0.count) * 7.5 }
                XCTAssertLessThanOrEqual(StoryCardPeople.facesWidth(fitted.faces) + Double(fitted.words.count) * 7.5, room, person)
                XCTAssertGreaterThanOrEqual(fitted.faces, min(2, people.faces.count))
            }
        }
        let six = try XCTUnwrap(StoryCardPeople(person: "Ade, Jess, Tom, Ben, Jake and Sam"))
        let wide = six.fitting(StoryCardSpec.width) { Double($0.count) * 7.5 }
        XCTAssertEqual(wide.words, "with Ade, Jess and 4 more")
        XCTAssertEqual(wide.faces, 3)
    }

    // MARK: The small prints

    private func prints(_ stops: [String: Int], main: String? = "a", privateStops: Set<Int> = [],
                        loaded: Set<String> = ["a", "b", "c", "d"]) -> [String] {
        StoryCardPrints.pick(photos: ["a", "b", "c", "d", "b"], stops: stops, main: main, privateStops: privateStops,
                             loaded: loaded)
    }

    func testThePrintsComeFromOtherStops() {
        XCTAssertEqual(prints(["a": 0, "b": 0, "c": 1, "d": 2]), ["c", "d"])
        XCTAssertEqual(prints(["a": 0, "b": 1, "c": 1, "d": 2]), ["b", "d"], "and from each other's")
        XCTAssertEqual(prints(["a": 0, "b": 0, "c": 0, "d": 1]), ["d", "b"], "the same stop when there's nothing else")
        XCTAssertEqual(prints(["a": 0, "b": 0]), ["c", "d"], "a photo of no stop before the main one's stop")
        XCTAssertEqual(prints([:]), ["b", "c"])
    }

    func testAPrintIsNeverMissingItsPhoto() {
        XCTAssertEqual(prints([:], loaded: ["a", "c"]), ["c"])
        XCTAssertEqual(prints([:], loaded: ["a"]), [])
        XCTAssertEqual(prints([:], main: nil), [], "no photo picked: the sky alone")
        XCTAssertEqual(prints([:], main: "library:1"), ["a", "b"], "a photo from the library leads, the night's follow")
    }

    /// Someone's place stays off, and so does a photo that might be from there.
    func testNoPrintFromAPrivatePlace() {
        XCTAssertEqual(prints(["a": 0, "b": 1, "c": 2], privateStops: [1]), ["c"])
        XCTAssertEqual(prints([:], privateStops: [1]), [])
    }

    // MARK: The top, and VoiceOver

    func testTheDayAndTheNeighborhood() {
        let card = StoryCardContent(title: "Night", stops: crawl, date: "2026-12-19", area: "  West  Village ",
                                    locale: Locale(identifier: "en_US"))
        XCTAssertEqual(card.day, "Sat, Dec 19", "no year")
        XCTAssertEqual(card.area, "West Village")
        let bare = StoryCardContent(title: "Night", stops: crawl, date: "", area: " ")
        XCTAssertNil(bare.day)
        XCTAssertNil(bare.area)
    }

    func testVoiceOverSaysWhatsOnIt() {
        let card = StoryCardContent(title: "WV Holiday Bar Crawl", stops: crawl + [stop("Joe's Pizza", 130)],
                                    person: "Sam and Ava", score: 9.1, loved: true, date: "2026-12-19",
                                    area: "West Village", locale: Locale(identifier: "en_US"))
        XCTAssertEqual(card.spoken(people: "with Sam and Ava", prints: 2),
                       "Share card: WV Holiday Bar Crawl. Sat, Dec 19, West Village. Scored 9.1, with Sam and Ava. "
                           + "Dante, 8:15 PM. Smalls, 10 PM. 2 more. Joe's Pizza, 2:10 AM. 2 small photos")
        XCTAssertEqual(StoryCardContent(title: "Friday night", stops: []).spoken(people: nil, prints: 0),
                       "Share card: Friday night")
    }

    // MARK: The sky

    /// The night page stands in New York when no stop has a place. The card doesn't: a moon on a
    /// picture people post was really up.
    func testTheCardsSkyNeedsARealPlace() {
        typealias Stop = (name: String, minutes: Int?, latitude: Double?, longitude: Double?)
        let dante: Stop = ("Dante", 1215, 40.7289, -74.0016), unknown: Stop = ("Smalls", 1400, nil, nil)
        let nowhere: Stop = ("Smalls", 1400, 0, 0)
        XCTAssertEqual(NightSkyMoment.known(date: "2026-12-19", stops: [dante, unknown, nowhere])?.stopName, "Dante")
        XCTAssertNil(NightSkyMoment.known(date: "2026-12-19", stops: [unknown, nowhere]))
        XCTAssertNil(NightSkyMoment.known(date: "", stops: [dante]))
        XCTAssertNotNil(NightSkyMoment.of(date: "2026-12-19", stops: [unknown]))
    }

    /// The bigger moon is the same moon: only its size changes.
    func testABiggerMoonIsTheSameSky() throws {
        let moment = try XCTUnwrap(NightSkyMoment.known(date: "2026-12-19", stops: [("Smalls", 1320, 40.7344, -74.0027)],
                                                        timeZone: try XCTUnwrap(TimeZone(identifier: "America/New_York"))))
        let slot = StoryCardSpec.moonSlot
        let usual = NightSkyScene(sky: moment.sky, width: 360, height: 290, slot: slot)
        let bigger = NightSkyScene(sky: moment.sky, width: 360, height: 290, slot: slot, moonRadius: StoryCardSpec.moonRadius)
        XCTAssertEqual(usual.moon?.center, bigger.moon?.center)
        XCTAssertEqual(try XCTUnwrap(bigger.moon).radius, StoryCardSpec.moonRadius)
        XCTAssertEqual(try XCTUnwrap(usual.moon).radius, NightSkyScene.moonRadius)
        XCTAssertEqual(usual.dots, bigger.dots)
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
