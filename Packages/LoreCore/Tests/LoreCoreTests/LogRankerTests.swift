import XCTest
@testable import LoreCore

/// The capped, fun ranking inside logging (mockups/rank-fun README, R3 final): tap counts,
/// caps, estimates and tonight's showdown.
final class LogRankerTests: XCTestCase {

    // MARK: Helpers

    private func items(_ ids: [String], _ bucket: Bucket) -> [RankedItem] {
        ids.map { RankedItem(id: $0, bucket: bucket) }
    }

    /// Answers every question from `truth` (best first): the one higher in it wins.
    /// Stops' gut takes come from `bands`. Returns the finished ranker.
    @discardableResult
    private func play(_ r: inout LogRanker, bands: [String: Bucket], truth: [String],
                      maxSteps: Int = 100) -> LogRanker {
        func better(_ a: String, _ b: String) -> Bool {
            (truth.firstIndex(of: a) ?? Int.max) < (truth.firstIndex(of: b) ?? Int.max)
        }
        var guardSteps = 0
        while !r.isDone && guardSteps < maxSteps {
            guardSteps += 1
            switch r.step {
            case .gut(let i):
                r.gut(bands[r.stops[i].id] ?? .fine)
            case .nightGut:
                r.gut(.loved)
            case .showdown(let newId, let opp):
                r.choose(newIsBetter: better(newId, opp))
            case .compare(let i, let opp):
                r.choose(newIsBetter: better(r.stops[i].id, opp))
            case .night(let opp):
                r.choose(newIsBetter: better(r.nightId, opp))
            case .done:
                break
            }
        }
        XCTAssertTrue(r.isDone, "the flow finishes")
        return r
    }

    /// A small deterministic random source, so the property checks repeat exactly.
    private struct Rand {
        var state: UInt64
        mutating func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
    }

    /// Answers with random better / worse / Skip / Too tough. Returns the finished ranker.
    private func playRandom(_ r: inout LogRanker, seed: UInt64) {
        var rand = Rand(state: seed &+ 1)
        let bandsAll: [Bucket] = [.loved, .fine, .meh]
        var steps = 0
        while !r.isDone && steps < 200 {
            steps += 1
            switch r.step {
            case .gut, .nightGut:
                r.gut(bandsAll[rand.next(3)])
            case .showdown, .compare, .night:
                switch rand.next(10) {
                case 0: r.skip()
                case 1: r.tooTough()
                case 2:
                    if case .night = r.step { r.changeNightBand(bandsAll[rand.next(3)]) } else { r.choose(newIsBetter: true) }
                case 3...6: r.choose(newIsBetter: true)
                default: r.choose(newIsBetter: false)
                }
            case .done:
                break
            }
        }
        XCTAssertTrue(r.isDone, "seed \(seed) finishes")
    }

    private func assertCaps(_ r: LogRanker, maxTotal: Int, _ message: String) {
        XCTAssertLessThanOrEqual(r.taps, maxTotal, message)
        XCTAssertLessThanOrEqual(r.taps, r.caps.perLog, message)
        for s in r.stops {
            XCTAssertLessThanOrEqual(r.stopTaps[s.id] ?? 0, r.caps.perStop, "\(message): \(s.id)")
        }
        XCTAssertLessThanOrEqual(r.nightTaps, r.caps.perNight, message)
        XCTAssertEqual(r.placements.count, r.stops.count, message)
        XCTAssertNotNil(r.night, message)
    }

    /// The README's example history, in one list so the tap counts are the README's:
    /// Loved it: Bar Pisellino, Los Tacos No. 1, Smalls; Good: Joe's Pizza, High Line; Meh: Nom Wah.
    private let history: [RankedItem] =
        [RankedItem(id: "pisellino", bucket: .loved), RankedItem(id: "lostacos", bucket: .loved),
         RankedItem(id: "smalls", bucket: .loved), RankedItem(id: "joes", bucket: .fine),
         RankedItem(id: "highline", bucket: .fine), RankedItem(id: "nomwah", bucket: .meh)]

    /// 24 nights: 8 Great, 10 Good, 6 Meh.
    private var twentyFourNights: [RankedItem] {
        items((0..<8).map { "great\($0)" }, .loved) + items((0..<10).map { "good\($0)" }, .fine)
            + items((0..<6).map { "meh\($0)" }, .meh)
    }

    // MARK: The README example: 11 taps

    func testReadmeExampleTakesElevenTaps() {
        let stops = [LogRankStop(id: "lucien", category: LoreCore.Category.drinks),
                     LogRankStop(id: "dante", category: LoreCore.Category.drinks),
                     LogRankStop(id: "insa", category: LoreCore.Category.drinks)]
        var r = LogRanker(stops: stops, nightId: "tonight",
                          lists: [LoreCore.Category.drinks: history], nights: twentyFourNights)
        XCTAssertEqual(r.step, .gut(stop: 0), "the flow opens on the first stop's gut take")

        // Gut takes: Lucien Good, Dante Loved it, Insa Loved it (3 taps).
        r.gut(.fine); r.gut(.loved); r.gut(.loved)
        XCTAssertEqual(r.taps, 3)

        // Same-night showdown: Dante vs Insa, Insa takes it (1 tap).
        XCTAssertEqual(r.step, .showdown(newId: "insa", opponentId: "dante"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.showdowns, [ShowdownResult(above: "insa", below: "dante")])

        // Lucien vs history among the 2 Good spots (2 taps): better than High Line, not Joe's.
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "highline"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "joes"))
        r.choose(newIsBetter: false)
        XCTAssertEqual(r.placement(of: "lucien")?.position, 5)

        // Dante among the 3 Loved spots (2 taps): beats Los Tacos, not Pisellino. Lands #2.
        XCTAssertEqual(r.step, .compare(stop: 1, opponentId: "lostacos"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.step, .compare(stop: 1, opponentId: "pisellino"))
        r.choose(newIsBetter: false)
        XCTAssertEqual(r.placement(of: "dante")?.position, 2)
        XCTAssertFalse(r.placement(of: "dante")?.estimated ?? true)

        // Insa: above Dante from the showdown, so only Pisellino is left (1 tap). New #1.
        XCTAssertEqual(r.step, .compare(stop: 2, opponentId: "pisellino"))
        r.choose(newIsBetter: true)
        let insa = r.placement(of: "insa")
        XCTAssertEqual(insa?.position, 1)
        XCTAssertEqual(insa?.isNewNumberOne, true)
        XCTAssertEqual(r.taps, 9)

        // The night: pre-filled Great night from the stops (0 taps), then 2 face-offs.
        XCTAssertEqual(r.suggestedNightBand, .loved)
        XCTAssertEqual(r.nightBand, .loved)
        guard case .night(let first) = r.step else { return XCTFail("the night's face-off, got \(r.step)") }
        XCTAssertNotEqual(first, "great0", "it starts at the slot the stops predict, not the top")
        r.choose(newIsBetter: true)
        guard case .night = r.step else { return XCTFail("a second night face-off, got \(r.step)") }
        r.choose(newIsBetter: true)

        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.nightTaps, 2)
        XCTAssertEqual(r.taps, 11, "README R3: 11 taps")
        XCTAssertEqual(r.night?.bucket, .loved)
        XCTAssertEqual(r.night?.total, 25)
        XCTAssertEqual(r.lists[LoreCore.Category.drinks]?.map { $0.id },
                       ["insa", "pisellino", "dante", "lostacos", "smalls", "joes", "lucien", "highline", "nomwah"])
    }

    // MARK: Caps

    func testOneStopNightTakesAtMostSixTaps() {
        // Big lists, answers that never close a window: every cap is reached.
        let dinners = items((0..<64).map { "d\($0)" }, .loved)
        let nights = items((0..<30).map { "n\($0)" }, .loved)
        var truth = (0..<32).map { "d\($0)" } + ["stop"] + (32..<64).map { "d\($0)" }
        truth += (0..<15).map { "n\($0)" } + ["tonight"] + (15..<30).map { "n\($0)" }
        var r = LogRanker(stops: [LogRankStop(id: "stop", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [LoreCore.Category.dinner: dinners], nights: nights)
        play(&r, bands: ["stop": .loved], truth: truth)
        XCTAssertEqual(r.taps, 6, "1 gut take + 3 face-offs + 2 night face-offs")
        XCTAssertEqual(r.stopTaps["stop"], 4)
        XCTAssertEqual(r.nightTaps, 2)
        assertCaps(r, maxTotal: 6, "one stop")

        for seed in UInt64(0)..<150 {
            var random = LogRanker(stops: [LogRankStop(id: "stop", category: LoreCore.Category.dinner)], nightId: "tonight",
                                   lists: [LoreCore.Category.dinner: dinners], nights: nights)
            playRandom(&random, seed: seed)
            assertCaps(random, maxTotal: 6, "one stop, seed \(seed)")
        }
    }

    func testFiveStopNightStaysAtTwelveTaps() {
        let stops = [LogRankStop(id: "s1", category: LoreCore.Category.dinner),
                     LogRankStop(id: "s2", category: LoreCore.Category.drinks),
                     LogRankStop(id: "s3", category: LoreCore.Category.drinks),
                     LogRankStop(id: "s4", category: LoreCore.Category.club),
                     LogRankStop(id: "s5", category: LoreCore.Category.drinks)]
        let lists: [LoreCore.Category: [RankedItem]] = [
            .dinner: items((0..<40).map { "d\($0)" }, .loved) + items((0..<20).map { "df\($0)" }, .fine),
            .drinks: items((0..<40).map { "k\($0)" }, .loved) + items((0..<20).map { "kf\($0)" }, .fine),
            .club: items((0..<40).map { "c\($0)" }, .loved),
        ]
        let nights = items((0..<30).map { "n\($0)" }, .loved) + items((0..<30).map { "nf\($0)" }, .fine)
        var truth = (0..<20).map { "d\($0)" } + (0..<20).map { "k\($0)" } + (0..<20).map { "c\($0)" }
        truth += ["s3", "s1", "s2", "s5", "s4"]
        truth += (20..<40).map { "d\($0)" } + (20..<40).map { "k\($0)" } + (20..<40).map { "c\($0)" }
        truth += (0..<15).map { "n\($0)" } + ["tonight"] + (15..<30).map { "n\($0)" }

        var r = LogRanker(stops: stops, nightId: "tonight", lists: lists, nights: nights)
        play(&r, bands: ["s1": .loved, "s2": .loved, "s3": .loved, "s4": .loved, "s5": .loved], truth: truth)
        assertCaps(r, maxTotal: 12, "five stops")
        XCTAssertEqual(r.taps, 12, "5 gut takes, then the budget runs out: 12 at most")
        XCTAssertFalse(r.showdowns.isEmpty, "the budget goes to showdowns first")
        XCTAssertTrue(r.anyEstimated, "past the cap, positions are estimated")

        for seed in UInt64(0)..<150 {
            var random = LogRanker(stops: stops, nightId: "tonight", lists: lists, nights: nights)
            playRandom(&random, seed: seed)
            assertCaps(random, maxTotal: 12, "five stops, seed \(seed)")
        }
    }

    func testCapHitEstimatesTheMiddleOfTheOpenWindow() {
        let spots = items((0..<61).map { "x\($0)" }, .loved)
        var r = LogRanker(stops: [LogRankStop(id: "dante", category: LoreCore.Category.drinks)], nightId: "tonight",
                          lists: [LoreCore.Category.drinks: spots], nights: [])
        r.gut(.loved)
        // Binary search: x30 (better), x15 (better), x7 (worse). The cap (3) leaves slots 8...15 open.
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "x30"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "x15"))
        XCTAssertEqual(r.liveRange, 0...30, "it beat x30: it can still land anywhere from #1 to #31")
        XCTAssertEqual(RankFunCopy.liveChip(name: "Dante", range: 0...30, listCount: 61), "Dante\(RankFunCopy.dot)top 31 so far")
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "x7"))
        r.choose(newIsBetter: false)

        let p = try? XCTUnwrap(r.placement(of: "dante"))
        XCTAssertEqual(p?.estimated, true)
        XCTAssertEqual(p?.faceOffs, 3)
        XCTAssertEqual(p?.index, 12, "the middle of slots 8...15")
        XCTAssertEqual(p?.total, 62)
        XCTAssertEqual(r.stopTaps["dante"], 4, "1 gut take + 3 face-offs")
        if let p = p {
            XCTAssertEqual(RankFunCopy.pill(p), "~#13")
            XCTAssertEqual(RankFunCopy.placedLine(faceOffs: p.faceOffs), "Placed after 3 face-offs")
        }
        XCTAssertTrue(r.anyEstimated)
        XCTAssertEqual(RankFunCopy.sharpen, "We'll sharpen this as you log more")
        // No other nights: the night is placed without a question.
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.night?.position, 1)
    }

    func testMehStopGetsOneFaceOff() {
        let spots = items((0..<10).map { "m\($0)" }, .meh)
        var r = LogRanker(stops: [LogRankStop(id: "s", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [LoreCore.Category.dinner: spots], nights: [])
        r.gut(.meh)
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.placement(of: "s")?.faceOffs, 1)
        XCTAssertEqual(r.placement(of: "s")?.estimated, true)
    }

    // MARK: The first logs

    /// Plays a log answering "new is better" every time, and returns every opponent asked about.
    private func opponentsAsked(_ r: inout LogRanker, bands: [String: Bucket]) -> [String] {
        var asked: [String] = []
        var guardSteps = 0
        while !r.isDone && guardSteps < 50 {
            guardSteps += 1
            switch r.step {
            case .gut(let i): r.gut(bands[r.stops[i].id] ?? .loved)
            case .nightGut: r.gut(.loved)
            case .showdown(_, let opp), .compare(_, let opp), .night(let opp):
                asked.append(opp)
                r.choose(newIsBetter: true)
            case .done: break
            }
        }
        return asked
    }

    func testFirstLogAsksOnlyTonightsShowdown() {
        let stops = [LogRankStop(id: "a", category: LoreCore.Category.drinks),
                     LogRankStop(id: "b", category: LoreCore.Category.drinks),
                     LogRankStop(id: "c", category: LoreCore.Category.club)]
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [])
        XCTAssertTrue(r.isFirstLog)
        let asked = opponentsAsked(&r, bands: ["a": .loved, "b": .loved, "c": .loved])
        XCTAssertEqual(asked, ["a"], "only b vs a (same list, same band): no history, no other nights")
        XCTAssertEqual(r.taps, 4)
        XCTAssertEqual(r.night?.position, 1)
        XCTAssertEqual(r.lists[LoreCore.Category.drinks]?.map { $0.id }, ["b", "a"])
        XCTAssertTrue(r.placements.allSatisfy { $0.faceOffs == 0 })
        // No climb screens on the first log; the reveal celebrates instead.
        XCTAssertFalse(r.placements.contains { RankFunCopy.showsClimb($0, firstLog: r.isFirstLog) })
        XCTAssertEqual(RankFunCopy.firstLogTitle, "Your first #1!")
    }

    func testFirstLogWithOneStopAsksNothing() {
        var r = LogRanker(stops: [LogRankStop(id: "a", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [LoreCore.Category.dinner: []], nights: [])
        XCTAssertTrue(r.isFirstLog, "empty lists count as no history")
        r.gut(.fine)
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.taps, 1)
        XCTAssertEqual(r.nightBand, .fine)
    }

    func testSecondLogComparesOnlyAgainstWhatExists() {
        // One night and one drinks spot before tonight.
        let stops = [LogRankStop(id: "a", category: LoreCore.Category.drinks),
                     LogRankStop(id: "c", category: LoreCore.Category.club)]
        var r = LogRanker(stops: stops, nightId: "tonight",
                          lists: [LoreCore.Category.drinks: items(["x"], .loved)], nights: items(["n0"], .loved))
        XCTAssertFalse(r.isFirstLog)
        let asked = opponentsAsked(&r, bands: ["a": .loved, "c": .loved])
        XCTAssertEqual(asked, ["x", "n0"], "the one spot in Drinks, then the one night; nothing in Club")
        XCTAssertEqual(r.taps, 4)
        XCTAssertLessThanOrEqual(r.taps, r.caps.perLog)
        XCTAssertEqual(r.placement(of: "c")?.faceOffs, 0)
        XCTAssertEqual(r.placement(of: "a")?.isNewNumberOne, true)
        XCTAssertEqual(r.placement(of: "c")?.total, 1)
        XCTAssertFalse(RankFunCopy.showsClimb(r.placement(of: "c")!, firstLog: false), "alone in Club: no climb")
        XCTAssertTrue(RankFunCopy.showsClimb(r.placement(of: "a")!, firstLog: false))
        XCTAssertEqual(r.night?.position, 1)
    }

    // MARK: Tonight's showdown

    func testShowdownPutsTheWinnerAboveTheLoser() {
        // The loser comes first in route order: the winner's window ends above it.
        let stops = [LogRankStop(id: "dante", category: LoreCore.Category.drinks),
                     LogRankStop(id: "insa", category: LoreCore.Category.drinks)]
        let spots = items(["a", "b", "c", "d"], .loved)
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [LoreCore.Category.drinks: spots], nights: [])
        r.gut(.loved); r.gut(.loved)
        XCTAssertEqual(r.step, .showdown(newId: "insa", opponentId: "dante"))
        r.choose(newIsBetter: true)   // Insa takes it
        // Dante: b (worse), c (better) -> between b and c.
        play(&r, bands: [:], truth: ["a", "b", "dante", "c", "d"])
        let list = r.lists[LoreCore.Category.drinks]?.map { $0.id } ?? []
        let winner = list.firstIndex(of: "insa") ?? Int.max
        let loser = list.firstIndex(of: "dante") ?? -1
        XCTAssertLessThan(winner, loser, "the showdown's winner is placed above its loser")
        XCTAssertLessThanOrEqual(r.placement(of: "insa")?.faceOffs ?? 99, 2, "its window is clipped above Dante")
    }

    func testShowdownWinnerFirstInRoutePushesTheLoserBelow() {
        // The winner comes first: with nothing else in the list, the loser needs no face-off.
        let stops = [LogRankStop(id: "winner", category: LoreCore.Category.club),
                     LogRankStop(id: "loser", category: LoreCore.Category.club)]
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [])
        r.gut(.fine); r.gut(.fine)
        XCTAssertEqual(r.step, .showdown(newId: "loser", opponentId: "winner"))
        r.choose(newIsBetter: false)
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.lists[LoreCore.Category.club]?.map { $0.id }, ["winner", "loser"])
        XCTAssertEqual(r.placement(of: "loser")?.faceOffs, 0)
        XCTAssertEqual(r.placement(of: "winner")?.firstInList, true)
        XCTAssertEqual(r.placement(of: "loser")?.isNewNumberOne, false)
        XCTAssertEqual(r.taps, 3)
    }

    func testNoShowdownAcrossBandsOrLists() {
        let stops = [LogRankStop(id: "a", category: LoreCore.Category.drinks),
                     LogRankStop(id: "b", category: LoreCore.Category.drinks),
                     LogRankStop(id: "c", category: LoreCore.Category.club)]
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [])
        r.gut(.loved); r.gut(.fine); r.gut(.loved)
        XCTAssertTrue(r.isDone, "different bands or lists: no showdown, empty lists: no face-off")
        XCTAssertTrue(r.showdowns.isEmpty)
        XCTAssertEqual(r.taps, 3)
    }

    // MARK: The night

    func testNightBandIsPrefilledAndCanBeChanged() {
        let nights = items((0..<6).map { "g\($0)" }, .loved) + items((0..<6).map { "f\($0)" }, .fine)
        var r = LogRanker(stops: [LogRankStop(id: "s", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [:], nights: nights)
        r.gut(.fine)
        // A lone Good spot scores the top of Good (6.7): a Good night, starting at Good's top.
        XCTAssertEqual(r.suggestedNightBand, .fine)
        XCTAssertEqual(r.nightBand, .fine)
        XCTAssertEqual(r.step, .night(opponentId: "f0"))
        XCTAssertEqual(r.taps, 1, "the pre-filled band costs no tap")
        r.changeNightBand(.fine)
        XCTAssertEqual(r.taps, 1, "picking the same band changes nothing")
        r.changeNightBand(.loved)
        XCTAssertEqual(r.nightBand, .loved)
        XCTAssertEqual(r.nightTaps, 1)
        XCTAssertEqual(r.taps, 2)
        XCTAssertEqual(r.step, .night(opponentId: "g5"), "Great is above the stops' prediction: start at its bottom")
    }

    func testNightWithNoStopsAsksItsGutTake() {
        var r = LogRanker(stops: [], nightId: "tonight", lists: [:], nights: items(["a"], .loved))
        XCTAssertEqual(r.step, .nightGut)
        r.gut(.meh)
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.night?.position, 2)
        XCTAssertEqual(r.taps, 1)
    }

    // MARK: Undo

    func testUndoTakesBackTheLastTapAcrossSteps() {
        let stops = [LogRankStop(id: "a", category: LoreCore.Category.drinks),
                     LogRankStop(id: "b", category: LoreCore.Category.drinks)]
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [])
        XCTAssertFalse(r.canUndo)
        r.gut(.loved)
        r.gut(.loved)
        XCTAssertEqual(r.step, .showdown(newId: "b", opponentId: "a"))
        r.undo()
        XCTAssertEqual(r.step, .gut(stop: 1))
        XCTAssertEqual(r.taps, 1)
        XCTAssertNil(r.bands["b"])
        r.gut(.fine)
        XCTAssertTrue(r.isDone)
        r.undo()
        XCTAssertEqual(r.step, .gut(stop: 1))
        XCTAssertTrue(r.placements.isEmpty)
        r.undo()
        XCTAssertEqual(r.step, .gut(stop: 0))
        XCTAssertFalse(r.canUndo)
    }

    // MARK: Engine limits

    func testEngineGallopsFromThePredictedSlot() {
        var e = RankingEngine(items: items((0..<10).map { "n\($0)" }, .loved))
        var step = e.beginInsert(id: "new", bucket: .loved, limits: InsertLimits(startNear: 6))
        XCTAssertEqual(step, .needsChoice(newId: "new", opponentId: "n6", comparisonIndex: 0))
        step = e.newIsBetter()
        XCTAssertEqual(step, .needsChoice(newId: "new", opponentId: "n5", comparisonIndex: 1), "one row up")
        step = e.newIsBetter()
        XCTAssertEqual(step, .needsChoice(newId: "new", opponentId: "n3", comparisonIndex: 2), "two rows up")
        step = e.opponentIsBetter()
        // Bracketed between n3 and n5: halving finds n4.
        XCTAssertEqual(step, .needsChoice(newId: "new", opponentId: "n4", comparisonIndex: 3))
        step = e.newIsBetter()
        XCTAssertEqual(step, .placed(index: 4))
        XCTAssertFalse(e.lastInsertEstimated)
    }

    func testEngineZeroAnswersEstimatesAtOnce() {
        var e = RankingEngine(items: items((0..<9).map { "n\($0)" }, .loved))
        let step = e.beginInsert(id: "new", bucket: .loved,
                                 limits: InsertLimits(maxAnswers: 0, estimateWhenCapped: true))
        XCTAssertEqual(step, .placed(index: 5))
        XCTAssertTrue(e.lastInsertEstimated)
    }

    func testEngineDropsContradictoryConstraints() {
        var e = RankingEngine(items: items(["a", "b", "c"], .loved))
        // Below c and above a can't both hold: the band alone decides.
        let step = e.beginInsert(id: "new", bucket: .loved, limits: InsertLimits(below: ["c"], above: ["a"]))
        XCTAssertEqual(step, .needsChoice(newId: "new", opponentId: "b", comparisonIndex: 0))
    }

    func testEngineDefaultsUnchanged() {
        var e = RankingEngine(items: items(["a", "b", "c"], .loved))
        let step = e.beginInsert(id: "new", bucket: .loved)
        XCTAssertEqual(step, .needsChoice(newId: "new", opponentId: "b", comparisonIndex: 0))
        XCTAssertEqual(e.liveRange, 0...3)
    }

    // MARK: Lists and copy

    func testMergeRankedOrderKeepsUnrankedIdsInPlace() {
        XCTAssertEqual(mergeRankedOrder(into: ["a", "u1", "b", "u2"], ranked: ["new2", "b", "a", "new1"]),
                       ["new2", "b", "u2", "a", "u1", "new1"])
        XCTAssertEqual(mergeRankedOrder(into: ["u0", "a"], ranked: ["a", "n"]), ["u0", "a", "n"])
        XCTAssertEqual(mergeRankedOrder(into: [], ranked: ["n"]), ["n"])
    }

    func testCopy() {
        XCTAssertEqual([Bucket.loved, .fine, .meh].map(RankFunCopy.spotBand), ["Loved it", "Good", "Meh"])
        XCTAssertEqual([Bucket.loved, .fine, .meh].map(RankFunCopy.nightBand), ["Great night", "Good night", "Meh"])
        XCTAssertEqual(RankFunCopy.gutQuestion("Lucien"), "How was Lucien?")
        XCTAssertEqual(RankFunCopy.showdownTitle("Dante", "Insa"), "Dante vs Insa")
        XCTAssertEqual(RankFunCopy.showdownSub(.loved), "Both great. Which was better?")
        XCTAssertEqual(RankFunCopy.takesIt("Insa"), "Insa takes it")
        XCTAssertEqual(RankFunCopy.progress(.gut(stop: 1), stopCount: 3).label, "Stop 2 of 3")
        XCTAssertEqual(RankFunCopy.progress(.compare(stop: 2, opponentId: "x"), stopCount: 3).fraction, 1, accuracy: 0.001)
        XCTAssertEqual(RankFunCopy.progress(.showdown(newId: "a", opponentId: "b"), stopCount: 3).label, "Tonight's spots")
        XCTAssertEqual(RankFunCopy.progress(.night(opponentId: "n"), stopCount: 3).label, "The night")
        XCTAssertNil(RankFunCopy.liveChip(name: "Dante", range: 0...3, listCount: 3), "not sure to beat anyone yet")
        XCTAssertEqual(RankFunCopy.liveChip(name: "Dante", range: 0...2, listCount: 6), "Dante\(RankFunCopy.dot)top 3 so far")

        let second = SpotPlacement(stopId: "d", category: LoreCore.Category.drinks, bucket: .loved, index: 1, total: 8,
                                   estimated: false, faceOffs: 2, firstInList: false)
        XCTAssertEqual(RankFunCopy.landsTitle(name: "Dante", second), "Dante lands")
        XCTAssertEqual(RankFunCopy.rankText(second), "#2")
        XCTAssertEqual(RankFunCopy.landsSub(name: "Dante", second), "of your 8 drinks spots")
        XCTAssertEqual(RankFunCopy.pill(second), "Top 3")
        XCTAssertEqual(RankFunCopy.savedSpotLine(second), "#2 of 8 drinks spots\(RankFunCopy.dot)Loved it")

        let top = SpotPlacement(stopId: "i", category: LoreCore.Category.club, bucket: .loved, index: 0, total: 9,
                                estimated: false, faceOffs: 1, firstInList: false)
        XCTAssertEqual(RankFunCopy.landsTitle(name: "Insa", top), "New #1!")
        XCTAssertEqual(RankFunCopy.landsSub(name: "Insa", top), "Insa tops your 9 club spots.")
        XCTAssertEqual(RankFunCopy.pill(top), "New #1")

        let first = SpotPlacement(stopId: "l", category: LoreCore.Category.dinner, bucket: .fine, index: 0, total: 1,
                                  estimated: false, faceOffs: 0, firstInList: true)
        XCTAssertFalse(first.isNewNumberOne, "a first spot isn't a new #1: no confetti")
        XCTAssertEqual(RankFunCopy.landsSub(name: "Lucien", first), "Your first dinner spot")
        XCTAssertNil(RankFunCopy.pill(first))
        XCTAssertEqual(RankFunCopy.savedSpotLine(first), "Your first dinner spot\(RankFunCopy.dot)Good")
        let firstOfTwo = SpotPlacement(stopId: "l", category: LoreCore.Category.dinner, bucket: .fine, index: 0,
                                       total: 2, estimated: false, faceOffs: 0, firstInList: true)
        XCTAssertEqual(RankFunCopy.savedSpotLine(firstOfTwo), "#1 of 2 dinner spots\(RankFunCopy.dot)Good")

        XCTAssertEqual(RankFunCopy.beatLine(["Los Tacos No. 1", "Smalls", "Nom Wah"]), "Beat Los Tacos No. 1 and Smalls")
        XCTAssertNil(RankFunCopy.beatLine([]))
        XCTAssertEqual(RankFunCopy.nextLine("Insa"), "Next: Insa")
        XCTAssertEqual(RankFunCopy.nextLine(nil), "Next: the night")
        XCTAssertEqual(RankFunCopy.streak(weeks: 3), "3-week streak")
        XCTAssertNil(RankFunCopy.streak(weeks: 1))
        // Lines break only before a dot: never after one, never inside a segment ("11:45 PM").
        XCTAssertEqual(RankFunCopy.meta(["11:45 PM", "Drinks", nil, "", "East Village"]),
                       "11:45\u{00A0}PM ·\u{00A0}Drinks ·\u{00A0}East\u{00A0}Village")
        for line in [RankFunCopy.meta(["11:45 PM", "Drinks", "Gowanus"]), RankFunCopy.fromSpots,
                     RankFunCopy.savedDateLine(date: "2026-12-12", stopCount: 3)] {
            XCTAssertFalse(line.contains("· "), "a breakable space after a dot strands it: \(line)")
            XCTAssertFalse(line.contains("\u{00A0}·"), "the break before a dot must stay allowed: \(line)")
        }
        let breakable = RankFunCopy.meta(["11:45 PM", "Drinks", "Gowanus"]).split(separator: " ").map(String.init)
        XCTAssertEqual(breakable, ["11:45\u{00A0}PM", "·\u{00A0}Drinks", "·\u{00A0}Gowanus"],
                       "the only break points are before the dots")
        XCTAssertEqual(RankFunCopy.savedDateLine(date: "2026-12-12", stopCount: 3), "Sat,\u{00A0}Dec\u{00A0}12 ·\u{00A0}3\u{00A0}stops")
        XCTAssertEqual(RankFunCopy.savedRankSub(total: 25), "of your nights")
    }
}
