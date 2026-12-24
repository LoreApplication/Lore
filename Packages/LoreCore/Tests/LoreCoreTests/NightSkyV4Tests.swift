import XCTest
@testable import LoreCore

/// V4 "the print" on the Feed card and the full V4 night view it opens into: the layout's numbers
/// against the prototype, the moon's place above the print, the words on the sky, the stops on
/// their timeline, and how the card opens. Offline: made-up nights and fixed dates only.
final class NightSkyV4Tests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let enUS = Locale(identifier: "en_US")

    /// The crawl's sky: over Smalls at 1:20 AM on Dec 20 2026.
    private func crawlSky() throws -> NightSkySnapshot {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z"))
        return NightSkySnapshot(place: NightSkyPlace(latitude: 40.7344, longitude: -74.0027), time: time)
    }

    private func date(_ iso: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
    }

    // MARK: Layout

    func testThePrintKeepsThePrototypesShape() {
        XCTAssertEqual(NightSkyV4Layout.printAspect, 361.0 / 276.0, accuracy: 0.0001)
        XCTAssertEqual(NightSkyV4Layout.pagePrintRadius, 22)
        XCTAssertEqual(NightSkyV4Layout.pageSkyRadius, 34)
        XCTAssertEqual(NightSkyV4Layout.pageTitleSize, 34)
        XCTAssertEqual(NightSkyV4Layout.pageTitleLine, 39)
        // On the card the sky sits inside the card's corners, and the print inside the sky's.
        XCTAssertEqual(NightSkyV4Layout.cardSkyRadius, SpruceCard.radius - SpruceCard.inset)
        XCTAssertEqual(NightSkyV4Layout.cardPrintRadius, NightSkyV4Layout.cardSkyRadius - NightSkyV4Layout.cardPrintInset)
        XCTAssertLessThan(NightSkyV4Layout.cardTitleSize, NightSkyV4Layout.pageTitleSize)
    }

    /// The prototype's `data-slot="196,72"` with its buttons at 56: the middle, 36 pt above the print.
    func testThePagesMoonIsThePrototypes() {
        let p = NightSkyV4Layout.pageSlot(top: 56).point(width: 393, height: 600)
        XCTAssertEqual(p.x, 196.5, accuracy: 0.001)
        XCTAssertEqual(p.y, 72, accuracy: 0.001)
        // The print starts under the 44 pt buttons and an 8 pt gap.
        XCTAssertEqual(56 + 44 + 8 - p.y, NightSkyV4Layout.moonAbovePrint, accuracy: 0.001)
        // A sheet with no status bar never puts the moon off the top.
        XCTAssertGreaterThanOrEqual(NightSkyV4Layout.pageSlot(top: -20).point(width: 393, height: 600).y, 16)
    }

    func testTheCardsMoonHangsAboveThePrintAndClearOfTheWords() throws {
        let width = 381.0, height = 520.0
        let room = NightSkyV4Layout.cardMoonRoom
        let printHeight = (width - 2 * NightSkyV4Layout.cardPrintInset) / NightSkyV4Layout.printAspect
        let print = NightSkyPocket(x: NightSkyV4Layout.cardPrintInset, y: room,
                                   width: width - 2 * NightSkyV4Layout.cardPrintInset, height: printHeight)
        let words = NightSkyPocket(x: NightSkyV4Layout.cardWordsInset, y: room + printHeight + 16, width: 300, height: 110)
        XCTAssertTrue(NightSkyV4Layout.heroIsClear(slot: NightSkyV4Layout.cardSlot, width: width, height: height,
                                                   of: [print, words]),
                      "the moon never sits under the print or a word, wherever the sky has drifted")
        // And it isn't cut off by the sky's top edge.
        XCTAssertGreaterThanOrEqual(NightSkyV4Layout.cardMoonY - NightSkyScene.moonRadius - NightSkyDrift.maxTravelAtPivot, 0)
        // A box over the slot is caught.
        let over = NightSkyPocket(x: width / 2 - 20, y: 10, width: 40, height: 20)
        XCTAssertFalse(NightSkyV4Layout.heroIsClear(slot: NightSkyV4Layout.cardSlot, width: width, height: height, of: [over]))

        // The real moon is drawn there.
        let scene = NightSkyScene(sky: try crawlSky(), width: width, height: height, slot: NightSkyV4Layout.cardSlot)
        let moon = try XCTUnwrap(scene.moon)
        XCTAssertEqual(moon.center.x, width / 2, accuracy: 0.01)
        XCTAssertEqual(moon.center.y, NightSkyV4Layout.cardMoonY, accuracy: 0.01)
        XCTAssertEqual(scene.hero, .moon)
    }

    /// The drifting sky is drawn larger than its block. It must be the same sky: every star where
    /// it was, moved by the margin.
    func testASkyDrawnLargerIsTheSameSky() throws {
        let sky = try crawlSky()
        let width = 381.0, height = 520.0
        let slot = NightSkyV4Layout.cardSlot
        let pivot = slot.point(width: width, height: height)
        let bleed = NightSkyDrift.overscan(width: width, height: height, pivotX: pivot.x, pivotY: pivot.y)
        let plain = NightSkyScene(sky: sky, width: width, height: height, slot: slot)
        let large = NightSkyScene(sky: sky, width: width + 2 * bleed, height: height + 2 * bleed,
                                  slot: NightSkySlot(x: pivot.x + bleed, y: pivot.y + bleed))
        XCTAssertEqual(large.zenith.x, plain.zenith.x + bleed, accuracy: 0.001)
        XCTAssertEqual(large.zenith.y, plain.zenith.y + bleed, accuracy: 0.001)
        XCTAssertEqual(large.horizonRadius, plain.horizonRadius, accuracy: 0.001)
        let plainMoon = try XCTUnwrap(plain.moon), largeMoon = try XCTUnwrap(large.moon)
        XCTAssertEqual(largeMoon.center.x, plainMoon.center.x + bleed, accuracy: 0.001)
        XCTAssertEqual(largeMoon.center.y, plainMoon.center.y + bleed, accuracy: 0.001)
        XCTAssertEqual(largeMoon.limbAngle, plainMoon.limbAngle, accuracy: 0.001)
        XCTAssertFalse(plain.dots.isEmpty)
        for dot in plain.dots {
            XCTAssertTrue(large.dots.contains {
                abs($0.center.x - dot.center.x - bleed) < 0.001 && abs($0.center.y - dot.center.y - bleed) < 0.001
                    && $0.radius == dot.radius
            }, "a star at \(dot.center) is in the larger sky too")
        }
    }

    func testAPocketMovesWithTheLargerSky() {
        let pocket = NightSkyPocket(x: 12, y: 300, width: 200, height: 30)
        XCTAssertEqual(pocket.offsetBy(dx: 9, dy: 9), NightSkyPocket(x: 21, y: 309, width: 200, height: 30))
        XCTAssertEqual(pocket.offsetBy(dx: 0, dy: 0), pocket)
    }

    // MARK: The score

    func testTheScoreOnTheSky() {
        let own = NightSkyV4Words.score(.score(text: "9.1", visible: true), isOwn: true)
        XCTAssertEqual(own, NightSkyV4Score(text: "9.1", caption: "your score", isNumber: true, spoken: "Your score 9.1"))
        let friend = NightSkyV4Words.score(.score(text: "8.9", visible: true), isOwn: false)
        XCTAssertEqual(friend, NightSkyV4Score(text: "8.9", caption: "score", isNumber: true, spoken: "Score 8.9"))
        // While your own scores are locked: the band's words, set smaller, no caption.
        let locked = NightSkyV4Words.score(.score(text: "Loved it", visible: false), isOwn: false)
        XCTAssertEqual(locked, NightSkyV4Score(text: "Loved it", caption: nil, isNumber: false, spoken: "Loved it"))
        XCTAssertNil(NightSkyV4Words.score(.none, isOwn: false))
        XCTAssertNil(NightSkyV4Words.score(.score(text: "  ", visible: true), isOwn: true))
    }

    /// A friend's place shows only inside their top 10 (the chip's rule), with the score when you
    /// can see scores.
    func testAFriendsTopTenNight() {
        let withScore = NightSkyV4Words.score(.topTen(position: 4, score: "8.9"), isOwn: false)
        XCTAssertEqual(withScore?.text, "8.9")
        XCTAssertEqual(withScore?.caption, "their #4")
        XCTAssertEqual(withScore?.spoken, "Their number 4, score 8.9")
        let locked = NightSkyV4Words.score(.topTen(position: 4, score: nil), isOwn: false)
        XCTAssertEqual(locked?.text, "#4")
        XCTAssertEqual(locked?.caption, "of their nights")
        XCTAssertEqual(locked?.spoken, "Their number 4")
        // The feed's own content builds that chip, and never for your own night.
        let feed = NightCardContent.feed(title: "WV Holiday Bar Crawl", who: "maya", person: "Sam and Ava", dateLine: "Dec 19 · 10h",
                                         stops: ["Smalls"], score: 8.9, scoresVisible: true, bandLabel: "Loved it",
                                         rankPosition: 4, isOwn: false, photoCount: 1, firstStopPlaced: true)
        XCTAssertEqual(NightSkyV4Words.score(feed.chip, isOwn: false)?.caption, "their #4")
        let mine = NightCardContent.feed(title: "WV Holiday Bar Crawl", who: "maya", person: "", dateLine: "Dec 19",
                                         stops: ["Smalls"], score: 9.1, scoresVisible: true, bandLabel: "Loved it",
                                         rankPosition: 2, isOwn: true, photoCount: 0, firstStopPlaced: false)
        XCTAssertEqual(NightSkyV4Words.score(mine.chip, isOwn: true)?.caption, "your score")
        let outside = NightCardContent.feed(title: "Friday dinner", who: "sam", person: "", dateLine: "Dec 4",
                                            stops: ["Dante"], score: 6.2, scoresVisible: true, bandLabel: "It was fine",
                                            rankPosition: 14, isOwn: false, photoCount: 0, firstStopPlaced: false)
        XCTAssertEqual(NightSkyV4Words.score(outside.chip, isOwn: false)?.caption, "score", "no place outside their top 10")
    }

    // MARK: The date line

    func testTheDateLineOverTheName() throws {
        let now = try date("2026-12-20T15:00:00Z")
        XCTAssertEqual(NightSkyV4Words.dateLine(nightDate: "2026-12-19", dateLabel: "Dec 19", area: "West Village",
                                                posted: "10h", now: now, locale: enUS),
                       "Sat, Dec 19 · West Village · 10h")
        // Another year keeps the feed's own label, with its year.
        XCTAssertEqual(NightSkyV4Words.dateLine(nightDate: "2025-12-19", dateLabel: "Dec 19, 2025", area: nil,
                                                posted: "3d", now: now, locale: enUS),
                       "Dec 19, 2025 · 3d")
        // No label to fall back on: the weekday form.
        XCTAssertEqual(NightSkyV4Words.dateLine(nightDate: "2025-12-19", dateLabel: nil, area: " ", posted: nil,
                                                now: now, locale: enUS),
                       "Fri, Dec 19")
        // A date that can't be read: the label alone.
        XCTAssertEqual(NightSkyV4Words.dateLine(nightDate: "last week", dateLabel: "Dec 5", area: "SoHo", posted: "",
                                                now: now, locale: enUS),
                       "Dec 5 · SoHo")
        XCTAssertEqual(NightSkyV4Words.dateLine(nightDate: nil, dateLabel: nil, area: nil, posted: nil, now: now, locale: enUS), "")
        XCTAssertEqual(NightSkyV4Words.spoken("Sat, Dec 19 · West Village · 10h"), "Sat, Dec 19, West Village, 10h")
    }

    func testTheNeighbourhoodIsTheLastStopsThatHasOne() {
        XCTAssertEqual(NightSkyV4Words.area(["West Village", nil, "Greenwich Village"]), "Greenwich Village")
        XCTAssertEqual(NightSkyV4Words.area(["West Village", "  ", nil]), "West Village")
        XCTAssertNil(NightSkyV4Words.area([nil, ""]))
        XCTAssertNil(NightSkyV4Words.area([]))
    }

    // MARK: The moment

    func testAFeedNightsSkyIsOverItsLastStop() throws {
        let stops: [(name: String, minutes: Int?, latitude: Double?, longitude: Double?)] = [
            ("Bar Pisellino", 21 * 60 + 10, 40.7330, -74.0033),
            ("Employees Only", 23 * 60 + 5, 40.7335, -74.0061),
            ("Smalls", 80, 40.7344, -74.0027),
        ]
        let moment = try XCTUnwrap(NightSkyV4Words.moment(nightDate: "2026-12-19", stops: stops, timeZone: newYork))
        XCTAssertEqual(moment.stopName, "Smalls")
        XCTAssertEqual(moment.minutes, 80)
        XCTAssertEqual(moment.time, try date("2026-12-20T06:20:00Z"), "1:20 AM is the next morning")
        XCTAssertEqual(NightSkyV4Words.skySpoken(moment.sky, moment: moment),
                       "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion.")
        // No date, or one that can't be read: no sky, so the card is the classic one.
        XCTAssertNil(NightSkyV4Words.moment(nightDate: nil, stops: stops, timeZone: newYork))
        XCTAssertNil(NightSkyV4Words.moment(nightDate: "", stops: stops, timeZone: newYork))
        XCTAssertNil(NightSkyV4Words.moment(nightDate: "Dec 19", stops: stops, timeZone: newYork))
        XCTAssertNil(NightSkyV4Words.moment(nightDate: "2026-13-40", stops: stops, timeZone: newYork))
        // A night with no stops still has a sky: New York's, at 11 PM.
        let bare = try XCTUnwrap(NightSkyV4Words.moment(nightDate: "2026-12-19", stops: [], timeZone: newYork))
        XCTAssertEqual(bare.place, .newYork)
        XCTAssertEqual(bare.minutes, NightSkyMoment.defaultMinutes)
    }

    // MARK: The stops

    func testTheStopsOnTheirTimeline() {
        let rows = NightSkyV4Stops.rows([
            (name: "Bar Pisellino", minutes: 21 * 60 + 10, highlight: false),
            (name: "  ", minutes: 22 * 60, highlight: false),
            (name: "Employees Only", minutes: nil, highlight: true),
            (name: "Smalls", minutes: 80, highlight: false),
        ])
        XCTAssertEqual(rows.map(\.number), [1, 2, 3])
        XCTAssertEqual(rows.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls"])
        XCTAssertEqual(rows.map(\.time), ["9:10 PM", nil, "1:20 AM"])
        XCTAssertEqual(rows.map(\.isLast), [false, false, true], "the last dot is the one the sky is over")
        XCTAssertEqual(rows.map(\.isHighlight), [false, true, false])
        XCTAssertEqual(rows[0].spoken, "Stop 1, Bar Pisellino, 9:10 PM")
        XCTAssertEqual(rows[1].spoken, "Stop 2, Employees Only, the highlight")
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        XCTAssertTrue(NightSkyV4Stops.rows([]).isEmpty)
        XCTAssertEqual(NightSkyV4Stops.rows([(name: "Dante", minutes: 19 * 60, highlight: false)]).map(\.isLast), [true])
        XCTAssertEqual(NightSkyV4Stops.countLabel(1), "1 stop")
        XCTAssertEqual(NightSkyV4Stops.countLabel(3), "3 stops")
        XCTAssertEqual(NightSkyV4Stops.countLabel(-2), "0 stops")
        XCTAssertGreaterThanOrEqual(NightSkyV4Stops.rowMinHeight, 44, "a row is a full tap target")
    }

    /// Two bars can share a name, and a friend's home isn't in Maps at all.
    func testARowKnowsItsNeighborhoodAndSomeonesPlace() {
        let rows = NightSkyV4Stops.rows(places: [
            (name: "Dante", minutes: nil, highlight: false, area: "West Village", subtype: nil),
            (name: "Sam's place", minutes: nil, highlight: false, area: nil, subtype: PrivatePlace.subtype),
        ])
        XCTAssertEqual(rows.map(\.area), ["West Village", nil])
        XCTAssertEqual(rows.map(\.isPrivate), [false, true])
    }

    // MARK: A night opened by its link

    /// Over the last stop whose place is known, never someone's place, and no stand-in city.
    func testALinkedNightsSkyIsOnlyOverAPlaceTheViewerWasGiven() throws {
        let dante = (name: "Dante", minutes: Int?.some(19 * 60), latitude: Double?.some(40.7290),
                     longitude: Double?.some(-74.0006), isPrivate: false)
        let home = (name: "Sam's place", minutes: Int?.some(23 * 60), latitude: Double?.some(40.6872),
                    longitude: Double?.some(-73.9418), isPrivate: true)
        let unplaced = (name: "Smalls", minutes: Int?.some(80), latitude: Double?.none,
                        longitude: Double?.none, isPrivate: false)
        let moment = try XCTUnwrap(NightSkyV4Words.linkedMoment(nightDate: "2026-12-19", stops: [dante, home, unplaced],
                                                                timeZone: newYork))
        XCTAssertEqual(moment.stopName, "Dante")
        XCTAssertEqual(moment.place, NightSkyPlace(latitude: 40.7290, longitude: -74.0006))
        XCTAssertNil(NightSkyV4Words.linkedMoment(nightDate: "2026-12-19", stops: [home, unplaced]))
        XCTAssertNil(NightSkyV4Words.linkedMoment(nightDate: "2026-12-19", stops: []))
        XCTAssertNil(NightSkyV4Words.linkedMoment(nightDate: "", stops: [dante]))
        XCTAssertNil(NightSkyV4Words.linkedMoment(nightDate: "some night", stops: [dante]))
    }

    /// The calm sky has stars, and no moon or planets to be wrong about.
    func testTheCalmSkyHasStarsAndNoMoon() {
        let scene = NightSkyScene(sky: .calm, width: 393, height: 260, slot: NightSkyV4Layout.pageSlot(top: 16))
        XCTAssertNil(scene.moon)
        XCTAssertGreaterThan(scene.dots.count, 10)
        XCTAssertTrue(NightSkyScene.planetsUp(.calm).isEmpty)
        XCTAssertNotEqual(NightSkySnapshot.calm.place, .newYork)
    }

    // MARK: Opening

    func testTheCardZoomsOpenAndHoldsStillWhenAsked() {
        XCTAssertEqual(NightSkyV4Expand.style(reduceMotion: false, still: false), .zoom)
        XCTAssertEqual(NightSkyV4Expand.style(reduceMotion: true, still: false), .fade)
        XCTAssertEqual(NightSkyV4Expand.style(reduceMotion: false, still: true), .instant)
        XCTAssertEqual(NightSkyV4Expand.style(reduceMotion: true, still: true), .instant)
        // Only the zoom lets the system animate the presentation.
        XCTAssertTrue(NightSkyV4Expand.animatesPresentation(.zoom))
        XCTAssertFalse(NightSkyV4Expand.animatesPresentation(.fade))
        XCTAssertFalse(NightSkyV4Expand.animatesPresentation(.instant))
        // Only the fade starts clear.
        XCTAssertTrue(NightSkyV4Expand.startsVisible(.zoom))
        XCTAssertFalse(NightSkyV4Expand.startsVisible(.fade))
        XCTAssertTrue(NightSkyV4Expand.startsVisible(.instant))
        XCTAssertLessThanOrEqual(NightSkyV4Expand.fadeDuration, 0.3)
    }

    // MARK: Copy

    /// Noah's copy rules, and the names that never ship.
    func testTheWordsKeepToTheRules() {
        let score = [NightSkyV4Words.score(.score(text: "9.1", visible: true), isOwn: true),
                     NightSkyV4Words.score(.score(text: "9.1", visible: true), isOwn: false),
                     NightSkyV4Words.score(.topTen(position: 1, score: "9.9"), isOwn: false),
                     NightSkyV4Words.score(.topTen(position: 1, score: nil), isOwn: false)]
            .compactMap { $0 }.flatMap { [$0.text, $0.caption ?? "", $0.spoken] }
        let words = score + [NightSkyV4Words.openHint, NightSkyV4Words.closeLabel, NightSkyV4Words.stopsTitle,
                             NightSkyV4Stops.countLabel(2)]
        for word in words {
            let lower = word.lowercased()
            XCTAssertFalse(lower.contains("crew"), word)
            XCTAssertFalse(lower.contains("sticker"), word)
            XCTAssertFalse(lower.contains("disco"), word)
            XCTAssertFalse(word.contains("!"), word)
        }
    }
}
