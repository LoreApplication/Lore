import XCTest
@testable import LoreCore

/// Log a night, v2 (the approved "Log a night, made fun" mockup): the ribbon's range, the name
/// chips, the best guess that never blocks, the caps kept as they were, the reveal scaled to the
/// night, Who was there's one-tap suggestions, and the tap count for a 3-stop night.
final class LogNightRitualTests: XCTestCase {

    // The mockup's night: WV Holiday Bar Crawl, Sat Dec 19.
    private let pisellino = 21 * 60 + 10   // 9:10 PM
    private let employeesOnly = 23 * 60 + 5 // 11:05 PM
    private let smalls = 1 * 60 + 20       // 1:20 AM

    // MARK: The ribbon

    func testTheRibbonRunsFromTheFirstStopsHourToTheLasts() throws {
        let r = try XCTUnwrap(NightRibbonLayout(stopMinutes: [pisellino, employeesOnly, smalls]))
        XCTAssertEqual(r.rangeLabel, "9 PM to 1 AM")
        XCTAssertEqual(r.ticks.map(\.label), ["9 PM", "10", "11", "12", "1 AM"])
        XCTAssertEqual(r.firstHour, 21 * 60)
        XCTAssertEqual(r.lastHour, 25 * 60, "1 AM is after midnight, on the same night")
    }

    func testTheRibbonRangeComesFromTheRealTimesInAnyOrder() throws {
        let a = try XCTUnwrap(NightRibbonLayout(stopMinutes: [smalls, pisellino, employeesOnly]))
        let b = try XCTUnwrap(NightRibbonLayout(stopMinutes: [pisellino, employeesOnly, smalls]))
        XCTAssertEqual(a, b)
        let early = try XCTUnwrap(NightRibbonLayout(stopMinutes: [19 * 60 + 40, 22 * 60]))
        XCTAssertEqual(early.rangeLabel, "7 PM to 10 PM")
        let one = try XCTUnwrap(NightRibbonLayout(stopMinutes: [22 * 60 + 30]))
        XCTAssertEqual(one.rangeLabel, "10 PM")
        XCTAssertNil(NightRibbonLayout(stopMinutes: []), "no stops, nothing to show")
    }

    func testEveryDotSitsInsideTheLineInNightOrder() throws {
        let r = try XCTUnwrap(NightRibbonLayout(stopMinutes: [pisellino, employeesOnly, smalls]))
        let xs = [pisellino, employeesOnly, smalls].map(r.fraction)
        XCTAssertEqual(xs, xs.sorted(), "1:20 AM comes after 11:05 PM")
        XCTAssertTrue(xs.allSatisfy { $0 > 0 && $0 < 1 }, "\(xs)")
        XCTAssertEqual(r.ticks.first?.fraction ?? 0, r.fraction(21 * 60), accuracy: 0.0001)
    }

    /// The ribbon is the night so far, never a progress meter: no "of", nothing left.
    func testTheRibbonOnlySaysWhatHappened() {
        let spoken = NightRibbonText.spoken([
            NightRibbonStop(name: "Bar Pisellino", minutes: pisellino, band: .loved),
            NightRibbonStop(name: "Employees Only", minutes: employeesOnly),
        ])
        XCTAssertEqual(spoken, "The night so far: Bar Pisellino, 9:10 PM, Loved it; Employees Only, 11:05 PM")
        for banned in [" of ", "left", "remaining", "Stop 1", "to go"] {
            XCTAssertFalse(spoken.contains(banned), banned)
        }
        XCTAssertEqual(NightRibbonText.spoken([]), "The night")
        XCTAssertEqual(NightRibbonText.gutKicker(pisellino), "gut take · 9:10 pm")
        XCTAssertEqual(NightRibbonText.clockLabelLower(smalls), "1:20 am")
    }

    // MARK: The name chips

    func testTheAutoNameIsTheFirstChipAndTheDefault() {
        let chips = NightNameChips.suggestions(autoName: "Noah's Saturday night", date: "2026-12-19",
                                               areas: ["West Village", "West Village", "West Village"],
                                               categories: [.drinks, .drinks, .club])
        XCTAssertEqual(chips.first, "Noah's Saturday night")
        XCTAssertEqual(chips, ["Noah's Saturday night", "WV Holiday Bar Crawl", "West Village crawl"])
    }

    func testChipsComeFromTheDateTheNeighborhoodAndTheStops() {
        let june = NightNameChips.suggestions(autoName: "Ben's Friday night", date: "2026-06-12",
                                              areas: ["Lower East Side", nil], categories: [.dinner, .drinks])
        XCTAssertEqual(june, ["Ben's Friday night", "Lower East Side night", "Dinner and drinks"])
        let event = NightNameChips.suggestions(autoName: "Noah's Saturday night", date: "2026-12-19",
                                               areas: [], categories: [.drinks, .drinks],
                                               eventTitle: "Dante's birthday")
        XCTAssertEqual(event, ["Noah's Saturday night", "Dante's birthday", "Holiday Bar Crawl"])
        XCTAssertEqual(NightNameChips.shortArea("West Village"), "WV")
        XCTAssertEqual(NightNameChips.shortArea("Williamsburg"), "Williamsburg")
        XCTAssertEqual(NightNameChips.mainArea(["Chelsea", "West Village", "West Village"]), "West Village")
        let few = NightNameChips.suggestions(autoName: "Your night", date: "", areas: [], categories: [.other])
        XCTAssertEqual(few, ["Your night"], "never a made-up name with nothing to go on")
    }

    // MARK: A best guess never blocks

    func testABestGuessNeverBlocksRank() {
        let night = [LogStopState(lookingUp: false, bestGuess: false),
                     LogStopState(lookingUp: false, bestGuess: false),
                     LogStopState(lookingUp: false, bestGuess: true)]
        XCTAssertTrue(BestGuess.canRank(night, photosLoading: false), "Smalls? doesn't hold up Rank")
        XCTAssertTrue(BestGuess.canRank([LogStopState(lookingUp: false, bestGuess: true)], photosLoading: false))
        XCTAssertFalse(BestGuess.canRank([], photosLoading: false))
        XCTAssertFalse(BestGuess.canRank([LogStopState(lookingUp: true, bestGuess: false)], photosLoading: false))
        XCTAssertFalse(BestGuess.canRank(night, photosLoading: true))
    }

    func testRatingABestGuessConfirmsIt() {
        XCTAssertEqual(BestGuess.standing(["smalls"], rated: ["smalls"]), [])
        XCTAssertEqual(BestGuess.standing(["smalls"], rated: ["pis"]), ["smalls"])
        XCTAssertEqual(BestGuess.label("Smalls"), "Smalls?")
        XCTAssertEqual(BestGuess.change, "Change")
        // Its own kind first, then the others, three at most.
        let near: [(String, LoreCore.Category)] = [("Dante", .drinks), ("Lucien", .dinner), ("Insa", .drinks), ("Joe's Pizza", .dinner)]
        XCTAssertEqual(BestGuess.offered(near, kind: .dinner, of: { $0.1 }).map(\.0), ["Lucien", "Joe's Pizza", "Dante"])
    }

    // MARK: The caps

    func testTheCaps() {
        XCTAssertEqual(LogRankCaps.standard.perStop, 6)
        XCTAssertEqual(LogRankCaps.standard.perLog, 16)
        XCTAssertEqual(LogRankCaps(), LogRankCaps.standard)
    }

    /// Whatever the answers, a stop takes at most 6 taps, the log at most 16 before the night,
    /// and the night is always placed exactly.
    func testRandomNightsStayInsideTheCapsAndTheNightIsExact() {
        for seed in 0..<40 {
            var r = crawlRanker(nights: 9)
            var state = UInt64(seed) &+ 7
            func next(_ n: Int) -> Int {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Int((state >> 33) % UInt64(n))
            }
            var steps = 0
            while !r.isDone && steps < 200 {
                steps += 1
                switch r.step {
                case .gut, .nightGut: r.gut([Bucket.loved, .fine, .meh][next(3)])
                case .showdown, .compare, .night:
                    switch next(6) {
                    case 0: r.skip()
                    case 1: r.tooTough()
                    default: r.choose(newIsBetter: next(2) == 0)
                    }
                case .done: break
                }
            }
            XCTAssertTrue(r.isDone, "seed \(seed)")
            XCTAssertTrue(r.stopTaps.values.allSatisfy { $0 <= 6 }, "seed \(seed): \(r.stopTaps)")
            XCTAssertLessThanOrEqual(r.taps - r.nightTaps, 16, "seed \(seed)")
            XCTAssertEqual(r.night?.estimated, false, "seed \(seed): the night is placed exactly")
        }
    }

    // MARK: The tap count

    /// A typical 3-stop night (the mockup's): the sun, no stops to build, a name chip, Rank, three
    /// gut takes, the showdown, capped face-offs, the night, Who was there's two adds, Share the
    /// night and the end: 18 taps or fewer, nothing typed.
    func testA3StopNightTakes18TapsOrFewer() {
        var r = crawlRanker(nights: 1)
        // Loved everything; tonight beats the history it's asked about.
        var steps = 0
        while !r.isDone && steps < 100 {
            steps += 1
            switch r.step {
            case .gut, .nightGut: r.gut(.loved)
            case .showdown, .compare, .night: r.choose(newIsBetter: true)
            case .done: break
            }
        }
        XCTAssertTrue(r.isDone)
        let flow = LogFlowTaps()
        XCTAssertEqual(flow.stops, 0, "stops come from the photos")
        XCTAssertLessThanOrEqual(flow.total(rankingTaps: r.taps), LogFlowTaps.budget,
                                 "ranking took \(r.taps) taps")
        XCTAssertLessThanOrEqual(LogFlowTaps.budget, 18)
    }

    private func crawlRanker(nights: Int) -> LogRanker {
        let stops = [LogRankStop(id: "pis", category: .drinks), LogRankStop(id: "eo", category: .drinks),
                     LogRankStop(id: "sm", category: .club)]
        let lists: [LoreCore.Category: [RankedItem]] = [
            .drinks: ["attaboy", "little-branch", "bemelmans"].map { RankedItem(id: $0, bucket: .loved) }
                + ["dante"].map { RankedItem(id: $0, bucket: .fine) },
            .club: [RankedItem(id: "vanguard", bucket: .loved), RankedItem(id: "mezzrow", bucket: .fine)],
        ]
        let history = (0..<nights).map { RankedItem(id: "n\($0)", bucket: $0 % 3 == 2 ? .fine : .loved) }
        return LogRanker(stops: stops, nightId: "tonight", lists: lists, nights: history)
    }

    // MARK: The reveal scales with the night

    func testRevealTiersByNightQuality() {
        XCTAssertEqual(RevealTier.of(bucket: .loved), .great)
        XCTAssertEqual(RevealTier.of(bucket: .fine), .good)
        XCTAssertEqual(RevealTier.of(bucket: .meh), .meh)
        XCTAssertEqual(RevealTier.of(bucket: nil), .good)

        XCTAssertEqual(RevealTier.great.numberPoints, 94)
        XCTAssertEqual(RevealTier.good.numberPoints, 82)
        XCTAssertNil(RevealTier.meh.numberPoints, "a meh night never puts its rank in big type")
        XCTAssertFalse(RevealTier.meh.showsNumber)
    }

    func testConfettiOnlyForAGreatNewNumberOne() {
        XCTAssertTrue(RevealTier.great.confetti(isNewNumberOne: true, isFirstLog: false))
        XCTAssertFalse(RevealTier.great.confetti(isNewNumberOne: false, isFirstLog: false))
        XCTAssertFalse(RevealTier.good.confetti(isNewNumberOne: true, isFirstLog: false))
        XCTAssertFalse(RevealTier.meh.confetti(isNewNumberOne: true, isFirstLog: true))
        XCTAssertTrue(RevealTier.isNewNumberOne(position: 1, total: 15))
        XCTAssertFalse(RevealTier.isNewNumberOne(position: 1, total: 1))
        XCTAssertFalse(RevealTier.isNewNumberOne(position: 6, total: 15))
    }

    func testHapticsScaleWithTheNight() {
        let great = RevealTier.great.haptics
        XCTAssertEqual(great.first, .success)
        let heavies = great.compactMap { h -> Double? in if case .heavy(let i) = h { return i } else { return nil } }
        XCTAssertEqual(heavies.count, 3)
        XCTAssertEqual(heavies, heavies.sorted(), "the heavies rise")
        XCTAssertEqual(RevealTier.good.haptics, [.medium, .light])
        XCTAssertEqual(RevealTier.meh.haptics, [.soft])
        XCTAssertEqual(RevealTier.mehLine, "Still a story, and it's in your lore now.")
    }

    // MARK: Who was there

    func testWhoSuggestionsCopy() {
        XCTAssertEqual(WhoQuick.again(["Sam", "Ava"]), "Sam and Ava again?")
        XCTAssertEqual(WhoQuick.again(["Sam"]), "Sam again?")
        XCTAssertNil(WhoQuick.again([]))
        XCTAssertEqual(WhoQuick.addAll(2), "Add both")
        XCTAssertEqual(WhoQuick.addAll(1), "Add")
        let jake = WhoAlsoThere(personId: "j", name: "Jake Moss", placeName: "Smalls", timeMinutes: smalls)
        XCTAssertEqual(WhoQuick.alsoThere(jake), "Jake was at Smalls too")
        XCTAssertEqual(WhoQuick.alsoThereSub(jake), "logged Smalls · about 1 AM")
        XCTAssertEqual(WhoQuick.withLine(["Sam", "Ava", "Jake"]), "with Sam, Ava and Jake")
    }

    func testAgainMeansAtLeastTwoNightsAndNobodyAlreadyOnTheNight() {
        let past = [WhoPastPerson(name: "Sam", friend: nil, nights: 3, lastDate: "2026-12-12"),
                    WhoPastPerson(name: "Ava", friend: nil, nights: 3, lastDate: "2026-12-12"),
                    WhoPastPerson(name: "Dante", friend: nil, nights: 1, lastDate: "2026-11-01")]
        XCTAssertEqual(WhoQuick.usual(past, onNight: WhoPeople(person: "", tagged: [])).map(\.name), ["Sam", "Ava"])
        XCTAssertEqual(WhoQuick.usual(past, onNight: WhoPeople(person: "Sam", tagged: [])).map(\.name), ["Ava"])
    }

    func testJakeWasAtSmallsTooComesFromTheLinkedNight() {
        let night = OverlapNight(nightId: "n1", title: "WV Holiday Bar Crawl", date: "2026-12-19", ownerId: "me",
                                 people: [OverlapPerson(id: "me", name: "Noah", isMe: true),
                                          OverlapPerson(id: "jake", name: "Jake")],
                                 stops: [OverlapStop(id: "s1", name: "Smalls", category: .club, timeMinutes: smalls,
                                                     peopleIds: ["me", "jake"], addedBy: "jake")])
        let s = WhoQuick.alsoThere(night, meId: "me", onNightIds: [], myStopNames: ["Bar Pisellino", "Smalls"])
        XCTAssertEqual(s?.firstName, "Jake")
        XCTAssertEqual(s?.placeName, "Smalls")
        XCTAssertNil(WhoQuick.alsoThere(night, meId: "me", onNightIds: ["jake"], myStopNames: ["Smalls"]),
                     "already on the night")
        XCTAssertNil(WhoQuick.alsoThere(night, meId: "me", onNightIds: [], myStopNames: ["Dante"]))
    }

    // MARK: The end page

    func testAvaMovedCloser() throws {
        let before = [WhoPastPerson(name: "Ava", friend: nil, nights: 4, lastDate: "2026-12-12"),
                      WhoPastPerson(name: "Sam", friend: nil, nights: 2, lastDate: "2026-12-12")]
        let after = [WhoPastPerson(name: "Ava", friend: nil, nights: 5, lastDate: "2026-12-19"),
                     WhoPastPerson(name: "Sam", friend: nil, nights: 3, lastDate: "2026-12-19")]
        let m = try XCTUnwrap(LogEnd.webMoment(before: before, after: after))
        XCTAssertEqual(m.title, "You're up to 5 nights with Ava")
        XCTAssertEqual(m.sub, "you and Ava · 5 nights · on your web")
        XCTAssertNil(LogEnd.webMoment(before: after, after: after))
        let both = [WhoPastPerson(name: "Ava", friend: nil, nights: 5, lastDate: "2026-12-19"),
                    WhoPastPerson(name: "Sam", friend: nil, nights: 5, lastDate: "2026-12-19")]
        XCTAssertEqual(LogEnd.webMoment(before: before, after: both)?.title, "Another one with Ava and Sam")
    }

    func testRewardsAreTheTiersThatWentUpTonight() {
        let before = [BadgeProgress(kind: .nightOwl, value: 4, tier: .bronze, nextThreshold: 5)]
        let after = [BadgeProgress(kind: .nightOwl, value: 5, tier: .silver, nextThreshold: 10),
                     BadgeProgress(kind: .critic, value: 3, tier: nil, nextThreshold: 5)]
        let won = LogEnd.rewards(before: before, after: after)
        XCTAssertEqual(won.map(\.kind), [.nightOwl])
        XCTAssertEqual(LogEnd.rewardTitle(won[0], name: "Night owl"), "Night owl · silver")
        XCTAssertTrue(LogEnd.rewards(before: after, after: after).isEmpty)
    }
}
