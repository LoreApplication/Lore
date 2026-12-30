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

    /// One answer can place two stops of a category. The first one's `index` is its place before the
    /// second landed.
    func testOneAnswerCanPlaceTwoStopsAndTheFirstIsWhereItWas() throws {
        var r = LogRanker(stops: [LogRankStop(id: "lucien", category: .dinner), LogRankStop(id: "carbone", category: .dinner)],
                          nightId: "n", lists: [.dinner: [RankedItem(id: "d1", bucket: .loved), RankedItem(id: "d2", bucket: .fine)]],
                          nights: items(["n1"], .loved), caps: Self.tight)
        r.gut(.loved)
        r.gut(.fine)
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "d1"))
        r.choose(newIsBetter: false)
        XCTAssertEqual(r.step, .compare(stop: 1, opponentId: "d2"))
        XCTAssertEqual(r.placements.map(\.stopId), ["lucien"])

        // Carbone Meh instead: nothing to compare it with, so one answer places both.
        var both = LogRanker(stops: r.stops, nightId: "n",
                             lists: [.dinner: [RankedItem(id: "d1", bucket: .loved), RankedItem(id: "d2", bucket: .fine)]],
                             nights: items(["n1"], .loved), caps: Self.tight)
        both.gut(.loved)
        both.gut(.meh)
        both.choose(newIsBetter: false)
        XCTAssertEqual(both.placements.map(\.stopId), ["lucien", "carbone"])
        XCTAssertEqual(both.placements.first?.index, 1)
        XCTAssertEqual(both.lists[.dinner]?.map(\.id), ["d1", "lucien", "d2", "carbone"])
    }

    /// Where an answer puts its stop shows before the answer goes in.
    func testAnAnswerSaysWhereItPutsItsStop() {
        let r0 = LogRanker(stops: [LogRankStop(id: "lucien", category: .dinner), LogRankStop(id: "carbone", category: .dinner)],
                           nightId: "n", lists: [.dinner: [RankedItem(id: "d1", bucket: .loved), RankedItem(id: "d2", bucket: .fine)]],
                           nights: items(["n1"], .loved))
        var r = r0
        XCTAssertEqual(ranks(r, after: .skip), [:], "a gut take places nothing")
        r.gut(.loved); r.gut(.meh)
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "d1"))
        XCTAssertEqual(ranks(r, after: .choose(newIsBetter: true)), ["lucien": "#1", "carbone": "#4"])
        XCTAssertEqual(ranks(r, after: .choose(newIsBetter: false)), ["lucien": "#2", "carbone": "#4"])
        XCTAssertEqual(ranks(r, after: .tooTough)["lucien"], "#2")
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "d1"), "asking changes nothing")

        // An answer with more to ask places nothing, and neither does the night's.
        var more = LogRanker(stops: [LogRankStop(id: "dante", category: .drinks)], nightId: "n",
                             lists: [.drinks: items(["a", "b", "c"], .loved)], nights: items(["n1"], .loved))
        more.gut(.loved)
        XCTAssertEqual(ranks(more, after: .choose(newIsBetter: true)), [:])
        more.choose(newIsBetter: true)
        XCTAssertEqual(ranks(more, after: .choose(newIsBetter: false)), ["dante": "#2"])
        more.choose(newIsBetter: false)
        guard case .night = more.step else { return XCTFail("the night is next") }
        XCTAssertEqual(ranks(more, after: .choose(newIsBetter: true)), [:])
    }

    /// The ranks an answer would give, by stop.
    private func ranks(_ r: LogRanker, after answer: LogRanker.Answer) -> [String: String] {
        Dictionary(uniqueKeysWithValues: r.landings(after: answer).map { ($0.placement.stopId, RankFunCopy.rankText($0.placement)) })
    }

    func testALandingHasItsListsSizeAndItsNeighbours() throws {
        var r = LogRanker(stops: [LogRankStop(id: "dante", category: .drinks)], nightId: "n",
                          lists: [.drinks: items(["a", "b"], .loved) + items(["c"], .meh)], nights: items(["n1"], .loved))
        // The only Good one goes straight between the bands: its gut take places it.
        let gut = try XCTUnwrap(r.landings(after: .gut(.fine)).first)
        XCTAssertEqual([gut.aboveId, gut.belowId], ["b", "c"])
        XCTAssertEqual(gut.placement.position, 3)
        XCTAssertEqual(gut.placement.total, 4)
        XCTAssertEqual(RankFunCopy.ofTotal(gut.placement), "of 4")
        XCTAssertEqual(RankFunCopy.landedSpoken(name: "Dante", gut.placement, above: "Smalls", below: "Attaboy"),
                       "Dante, #3 of 4 in your bars, below Smalls, above Attaboy")

        // Last in its list: never "#4 of 4".
        r.gut(.meh)
        let last = try XCTUnwrap(r.landings(after: .choose(newIsBetter: false)).first)
        XCTAssertNil(last.belowId)
        XCTAssertNil(RankFunCopy.ofTotal(last.placement))
        XCTAssertEqual(RankFunCopy.landedSpoken(name: "Dante", last.placement, above: "Smalls"), "Dante, #4 in your bars, below Smalls")

        // The only one of its kind has nothing to land between.
        let club = LogRanker(stops: [LogRankStop(id: "smalls", category: .club)], nightId: "n",
                             lists: [.drinks: items(["a"], .loved)], nights: items(["n1"], .loved))
        XCTAssertEqual(club.landings(after: .gut(.loved)), [])
    }

    /// Whatever is answered, the rank shown is where the stop then stands.
    func testTheRankShownIsTrue() {
        for seed in UInt64(0)..<60 {
            var rand = Rand(state: seed &+ 5)
            var r = LogRanker(stops: (0..<4).map { LogRankStop(id: "s\($0)", category: $0 == 3 ? .club : .drinks) }, nightId: "n",
                              lists: [.drinks: items((0..<9).map { "x\($0)" }, .loved)], nights: items(["n1"], .loved))
            while !r.isDone {
                if case .gut = r.step { r.gut(rand.next(3) == 0 ? .fine : .loved); continue }
                let answers: [LogRanker.Answer] = [.choose(newIsBetter: true), .choose(newIsBetter: false), .skip, .tooTough]
                let answer = answers[rand.next(4)]
                let said = ranks(r, after: answer)
                r.answer(answer)
                for (id, rank) in said {
                    let at = r.lists[id == "s3" ? .club : .drinks]?.firstIndex { $0.id == id }
                    XCTAssertEqual(rank.replacingOccurrences(of: "~", with: ""), "#\((at ?? -1) + 1)", "seed \(seed)")
                }
            }
        }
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

    /// The limits these were written for, tight enough to show what happens when they run out.
    /// `testFavoritesLandExactly` has the app's own.
    fileprivate static let tight: LogRankCaps = {
        var caps = LogRankCaps()
        caps.perStop = 2
        caps.perLog = 10
        return caps
    }()

    /// With the app's limits, the place you like best comes in at #1, and any other at its own place,
    /// among up to 31 (Noah, Dec 28 2026: a favorite bar came in at #2).
    func testFavoritesLandExactly() {
        for count in [1, 2, 7, 15, 31] {
            let ids = (0..<count).map { "x\($0)" }
            for slot in 0...count {
                var truth = ids
                truth.insert("bar", at: slot)
                var r = LogRanker(stops: [LogRankStop(id: "bar", category: LoreCore.Category.drinks)], nightId: "tonight",
                                  lists: [LoreCore.Category.drinks: items(ids, .loved)], nights: [])
                playToTruth(&r, nightBand: .loved, truth: truth)
                XCTAssertEqual(r.placement(of: "bar")?.index, slot, "\(count) bars")
                XCTAssertEqual(r.placement(of: "bar")?.estimated, false)
                XCTAssertLessThanOrEqual(r.placement(of: "bar")?.faceOffs ?? 9, 5)
            }
        }
    }

    /// The questions are shared out: the last stop of a long night still gets some.
    func testTheLastStopIsAskedAboutToo() {
        let lists = Dictionary(uniqueKeysWithValues: Self.fiveLists.map { c in (c, items((0..<30).map { "\(c.rawValue)\($0)" }, .loved)) })
        for seed in UInt64(0)..<60 {
            var r = LogRanker(stops: Self.fiveLists.enumerated().map { LogRankStop(id: "s\($0)", category: $1) },
                              nightId: "tonight", lists: lists, nights: [])
            for _ in 0..<5 { r.gut(.loved) }
            playRandom(&r, seed: seed)
            XCTAssertTrue(r.placements.allSatisfy { $0.faceOffs >= 1 }, "seed \(seed)")
            XCTAssertLessThanOrEqual(r.taps - r.nightTaps, r.caps.perLog)
        }
    }

    /// The caps: 10 taps before the night (gut takes, showdowns, stop face-offs), one history
    /// face-off per stop, and the night always placed.
    private func assertCaps(_ r: LogRanker, _ message: String) {
        XCTAssertLessThanOrEqual(r.taps - r.nightTaps, r.caps.perLog, message)
        for s in r.stops {
            XCTAssertLessThanOrEqual(r.stopTaps[s.id] ?? 0, r.caps.perStop, "\(message): \(s.id)")
        }
        XCTAssertTrue(r.placements.allSatisfy { $0.faceOffs <= 1 }, message)
        XCTAssertEqual(r.placements.count, r.stops.count, message)
        XCTAssertNotNil(r.night, message)
    }

    /// Plays a log from a ground-truth order (best first): stops' gut takes from `bands`, the
    /// night's band changed to `nightBand` if the stops suggested another one (with no stops,
    /// its gut take), and every face-off answered from `truth`.
    @discardableResult
    private func playToTruth(_ r: inout LogRanker, bands: [String: Bucket] = [:], nightBand: Bucket,
                             truth: [String]) -> LogRanker {
        func better(_ a: String, _ b: String) -> Bool {
            (truth.firstIndex(of: a) ?? Int.max) < (truth.firstIndex(of: b) ?? Int.max)
        }
        var guardSteps = 0
        while !r.isDone && guardSteps < 200 {
            guardSteps += 1
            switch r.step {
            case .gut(let i): r.gut(bands[r.stops[i].id] ?? .loved)
            case .nightGut: r.gut(nightBand)
            case .showdown(let newId, let opp): r.choose(newIsBetter: better(newId, opp))
            case .compare(let i, let opp): r.choose(newIsBetter: better(r.stops[i].id, opp))
            case .night(let opp):
                if r.nightBand != nightBand {
                    r.changeNightBand(nightBand)
                } else {
                    r.choose(newIsBetter: better(r.nightId, opp))
                }
            case .done: break
            }
        }
        XCTAssertTrue(r.isDone, "the flow finishes")
        return r
    }

    /// `n` nights, best first: the better half (rounded up) Great, the rest Good.
    private func nightsList(_ n: Int) -> [RankedItem] {
        let great = (n + 1) / 2
        return (0..<n).map { RankedItem(id: "n\($0)", bucket: $0 < great ? .loved : .fine) }
    }

    private static let fiveLists: [LoreCore.Category] = [.dinner, .drinks, .club, .activity, .coffee]

    /// `k` stops, each in its own list of 10 Loved spots where it truly sits 6th, and `n` nights
    /// (`nightsList`) where tonight truly sits at `slot`. Returns the finished log.
    private func logStops(_ k: Int, nights n: Int, slot: Int) -> LogRanker {
        let stops = (0..<k).map { LogRankStop(id: "s\($0)", category: Self.fiveLists[$0]) }
        var lists: [LoreCore.Category: [RankedItem]] = [:]
        var truth: [String] = []
        for j in 0..<k {
            let ids = (0..<10).map { "h\(j)_\($0)" }
            lists[Self.fiveLists[j]] = items(ids, .loved)
            truth += Array(ids[..<5]) + ["s\(j)"] + Array(ids[5...])
        }
        let nights = nightsList(n)
        var nightOrder = nights.map(\.id)
        nightOrder.insert("tonight", at: slot)
        truth += nightOrder
        var r = LogRanker(stops: stops, nightId: "tonight", lists: lists, nights: nights, caps: Self.tight)
        playToTruth(&r, nightBand: .loved, truth: truth)
        return r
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

    // MARK: The README example: 10 taps

    func testReadmeExampleTakesTenTaps() {
        let stops = [LogRankStop(id: "lucien", category: LoreCore.Category.drinks),
                     LogRankStop(id: "dante", category: LoreCore.Category.drinks),
                     LogRankStop(id: "insa", category: LoreCore.Category.drinks)]
        var r = LogRanker(stops: stops, nightId: "tonight",
                          lists: [LoreCore.Category.drinks: history], nights: twentyFourNights, caps: Self.tight)
        XCTAssertEqual(r.step, .gut(stop: 0), "the flow opens on the first stop's gut take")

        // Gut takes: Lucien Good, Dante Loved it, Insa Loved it (3 taps).
        r.gut(.fine); r.gut(.loved); r.gut(.loved)
        XCTAssertEqual(r.taps, 3)

        // Same-night showdown: Dante vs Insa, Insa takes it (1 tap).
        XCTAssertEqual(r.step, .showdown(newId: "insa", opponentId: "dante"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.showdowns, [ShowdownResult(above: "insa", below: "dante")])

        // Lucien: one face-off among the 2 Good spots, better than High Line. Between Joe's and
        // High Line is left open: estimated.
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "highline"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.placement(of: "lucien")?.position, 5)
        XCTAssertEqual(r.placement(of: "lucien")?.estimated, true)

        // Dante: one face-off among the 3 Loved spots, beats Los Tacos: ~#2.
        XCTAssertEqual(r.step, .compare(stop: 1, opponentId: "lostacos"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.placement(of: "dante")?.position, 2)
        XCTAssertEqual(r.placement(of: "dante")?.estimated, true)

        // Insa: above Dante from the showdown, so only Pisellino is left (1 tap). New #1, exact.
        XCTAssertEqual(r.step, .compare(stop: 2, opponentId: "pisellino"))
        r.choose(newIsBetter: true)
        let insa = r.placement(of: "insa")
        XCTAssertEqual(insa?.position, 1)
        XCTAssertEqual(insa?.isNewNumberOne, true)
        XCTAssertEqual(insa?.estimated, false)
        XCTAssertEqual(r.taps, 7)

        // The night: pre-filled Great night from the stops (0 taps), then halving among the 8
        // Great nights until its exact place: after Great 2, above Great 3.
        XCTAssertEqual(r.suggestedNightBand, .loved)
        XCTAssertEqual(r.nightBand, .loved)
        XCTAssertEqual(r.step, .night(opponentId: "great4"))
        r.choose(newIsBetter: true)
        XCTAssertEqual(r.step, .night(opponentId: "great2"))
        r.choose(newIsBetter: false)
        XCTAssertEqual(r.step, .night(opponentId: "great3"))
        r.choose(newIsBetter: true)

        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.nightTaps, 3)
        XCTAssertEqual(r.taps, 10)
        XCTAssertEqual(r.night?.position, 4)
        XCTAssertEqual(r.night?.estimated, false, "the night is always placed exactly")
        XCTAssertEqual(r.night?.bucket, .loved)
        XCTAssertEqual(r.night?.total, 25)
        XCTAssertEqual(r.lists[LoreCore.Category.drinks]?.map { $0.id },
                       ["insa", "pisellino", "dante", "lostacos", "smalls", "joes", "lucien", "highline", "nomwah"])
    }

    // MARK: The night lands exactly

    /// For 0, 5, 10, 25, 50 and 100 nights and every slot tonight truly belongs in, the night
    /// lands in exactly that slot, unestimated, in at most log2 of its band's size (rounded up).
    func testTheNightLandsInItsExactSlot() {
        for n in [0, 5, 10, 25, 50, 100] {
            let nights = nightsList(n)
            for slot in 0...n {
                // Tonight's band is the band of the night just below it (the last one's at the bottom).
                let band: Bucket = slot < n ? nights[slot].bucket : (nights.last?.bucket ?? .loved)
                var truth = nights.map(\.id)
                truth.insert("tonight", at: slot)
                var r = LogRanker(stops: [], nightId: "tonight", lists: [:], nights: nights, caps: Self.tight)
                playToTruth(&r, nightBand: band, truth: truth)
                let message = "\(n) nights, slot \(slot)"
                XCTAssertEqual(r.night?.index, slot, message)
                XCTAssertEqual(r.night?.estimated, false, message)
                XCTAssertEqual(r.nights.map(\.id), truth, message)
                let inBand = nights.filter { $0.bucket == band }.count
                var bound = 0
                while (1 << bound) < inBand + 1 { bound += 1 }
                XCTAssertLessThanOrEqual(r.nightTaps - 1, bound, "\(message): halving, not a scan")
            }
        }
    }

    /// With stops too: past the 10-tap cap, the night still completes exactly.
    func testTheNightCompletesExactlyPastTheCap() {
        for (n, slot) in [(25, 4), (25, 12), (100, 0), (100, 37), (50, 25)] {
            let r = logStops(5, nights: n, slot: slot)
            XCTAssertEqual(r.taps - r.nightTaps, 10, "5 gut takes + 5 face-offs use the whole cap")
            XCTAssertGreaterThan(r.taps, 10, "the night goes past the cap")
            XCTAssertEqual(r.night?.index, slot, "\(n) nights, slot \(slot)")
            XCTAssertEqual(r.night?.estimated, false)
            assertCaps(r, "five stops, \(n) nights")
        }
    }

    // MARK: Taps

    /// One gut take and one face-off per stop, then halving for the night (25 nights, 13 Great,
    /// tonight 5th): 4 night face-offs.
    func testOneToFiveStopsTapCounts() {
        let expected = [1: 6, 2: 8, 3: 10, 4: 12, 5: 14]
        for k in 1...5 {
            let r = logStops(k, nights: 25, slot: 4)
            XCTAssertEqual(r.taps, expected[k], "\(k) stops")
            XCTAssertEqual(r.taps - r.nightTaps, 2 * k, "\(k) stops: a gut take and a face-off each")
            XCTAssertEqual(r.nightTaps, 4)
            XCTAssertTrue(r.placements.allSatisfy { $0.faceOffs == 1 && $0.estimated }, "\(k) stops")
            XCTAssertEqual(r.night?.index, 4)
            assertCaps(r, "\(k) stops")
        }
    }

    /// The proposal's examples: 3 stops at 25 nights = 10, 1 stop at 100 = 8, 2 stops at 5 = 6.
    func testProposalExamples() {
        XCTAssertEqual(logStops(3, nights: 25, slot: 4).taps, 10)
        XCTAssertEqual(logStops(1, nights: 100, slot: 0).taps, 8)
        XCTAssertEqual(logStops(2, nights: 5, slot: 0).taps, 6)
    }

    // MARK: Caps

    func testCapHoldsForRandomAnswers() {
        // Five stops, three of them in one list and band: showdowns count toward the cap too.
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

        var r = LogRanker(stops: stops, nightId: "tonight", lists: lists, nights: nights, caps: Self.tight)
        play(&r, bands: ["s1": .loved, "s2": .loved, "s3": .loved, "s4": .loved, "s5": .loved], truth: truth)
        assertCaps(r, "five stops")
        XCTAssertEqual(r.taps - r.nightTaps, 10, "5 gut takes, the showdowns, then the budget runs out")
        XCTAssertFalse(r.showdowns.isEmpty, "the budget goes to showdowns first")
        XCTAssertTrue(r.anyEstimated, "past the cap, stop positions are estimated")
        XCTAssertEqual(r.night?.index, 15, "the night is still exact")
        XCTAssertEqual(r.night?.estimated, false)

        for seed in UInt64(0)..<200 {
            var random = LogRanker(stops: stops, nightId: "tonight", lists: lists, nights: nights, caps: Self.tight)
            playRandom(&random, seed: seed)
            assertCaps(random, "five stops, seed \(seed)")
        }
        for seed in UInt64(0)..<150 {
            var random = LogRanker(stops: [LogRankStop(id: "stop", category: LoreCore.Category.dinner)],
                                   nightId: "tonight", lists: [LoreCore.Category.dinner: lists[.dinner]!],
                                   nights: nights, caps: Self.tight)
            playRandom(&random, seed: seed)
            assertCaps(random, "one stop, seed \(seed)")
            XCTAssertLessThanOrEqual(random.taps - random.nightTaps, 2, "one stop: a gut take and one face-off")
        }
    }

    func testCapHitEstimatesTheMiddleOfTheOpenWindow() {
        let spots = items((0..<61).map { "x\($0)" }, .loved)
        var r = LogRanker(stops: [LogRankStop(id: "dante", category: LoreCore.Category.drinks)], nightId: "tonight",
                          lists: [LoreCore.Category.drinks: spots], nights: [], caps: Self.tight)
        r.gut(.loved)
        // One face-off: x30 (better). The cap leaves slots 0...30 open.
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "x30"))
        XCTAssertEqual(r.liveRange, 0...61)
        r.choose(newIsBetter: true)
        XCTAssertEqual(RankFunCopy.liveChip(name: "Dante", range: 0...30, listCount: 61), "Dante\(RankFunCopy.dot)top 31 so far")

        let p = try? XCTUnwrap(r.placement(of: "dante"))
        XCTAssertEqual(p?.estimated, true)
        XCTAssertEqual(p?.faceOffs, 1)
        XCTAssertEqual(p?.index, 15, "the middle of slots 0...30")
        XCTAssertEqual(p?.total, 62)
        XCTAssertEqual(r.stopTaps["dante"], 2, "1 gut take + 1 face-off")
        if let p = p { XCTAssertEqual(RankFunCopy.rankText(p), "~#16") }
        XCTAssertTrue(r.anyEstimated)
        XCTAssertEqual(RankFunCopy.sharpen, "We'll sharpen this as you log more")
        // No other nights: the night is placed without a question.
        XCTAssertTrue(r.isDone)
        XCTAssertEqual(r.night?.position, 1)
    }

    func testMehStopGetsOneFaceOff() {
        let spots = items((0..<10).map { "m\($0)" }, .meh)
        var r = LogRanker(stops: [LogRankStop(id: "s", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [LoreCore.Category.dinner: spots], nights: [], caps: Self.tight)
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
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [], caps: Self.tight)
        XCTAssertTrue(r.isFirstLog)
        let asked = opponentsAsked(&r, bands: ["a": .loved, "b": .loved, "c": .loved])
        XCTAssertEqual(asked, ["a"], "only b vs a (same list, same band): no history, no other nights")
        XCTAssertEqual(r.taps, 4)
        XCTAssertEqual(r.night?.position, 1)
        XCTAssertEqual(r.lists[LoreCore.Category.drinks]?.map { $0.id }, ["b", "a"])
        XCTAssertTrue(r.placements.allSatisfy { $0.faceOffs == 0 })
        // No rank between places on the first log: there's nothing it came in ahead of.
        r.undo()
        XCTAssertEqual(r.step, .showdown(newId: "b", opponentId: "a"))
        XCTAssertEqual(ranks(r, after: .choose(newIsBetter: true)), [:])
    }

    func testFirstLogWithOneStopAsksNothing() {
        var r = LogRanker(stops: [LogRankStop(id: "a", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [LoreCore.Category.dinner: []], nights: [], caps: Self.tight)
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
                          lists: [LoreCore.Category.drinks: items(["x"], .loved)], nights: items(["n0"], .loved), caps: Self.tight)
        XCTAssertFalse(r.isFirstLog)
        let asked = opponentsAsked(&r, bands: ["a": .loved, "c": .loved])
        XCTAssertEqual(asked, ["x", "n0"], "the one spot in Drinks, then the one night; nothing in Club")
        XCTAssertEqual(r.taps, 4)
        XCTAssertLessThanOrEqual(r.taps, r.caps.perLog)
        XCTAssertEqual(r.placement(of: "c")?.faceOffs, 0)
        XCTAssertEqual(r.placement(of: "a")?.isNewNumberOne, true)
        XCTAssertEqual(r.placement(of: "c")?.total, 1)
        XCTAssertEqual(r.night?.position, 1)
    }

    // MARK: Tonight's showdown

    func testShowdownPutsTheWinnerAboveTheLoser() {
        // The loser comes first in route order: the winner's window ends above it.
        let stops = [LogRankStop(id: "dante", category: LoreCore.Category.drinks),
                     LogRankStop(id: "insa", category: LoreCore.Category.drinks)]
        let spots = items(["a", "b", "c", "d"], .loved)
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [LoreCore.Category.drinks: spots], nights: [], caps: Self.tight)
        r.gut(.loved); r.gut(.loved)
        XCTAssertEqual(r.step, .showdown(newId: "insa", opponentId: "dante"))
        r.choose(newIsBetter: true)   // Insa takes it
        // Dante: b (worse), c (better) -> between b and c.
        play(&r, bands: [:], truth: ["a", "b", "dante", "c", "d"])
        let list = r.lists[LoreCore.Category.drinks]?.map { $0.id } ?? []
        let winner = list.firstIndex(of: "insa") ?? Int.max
        let loser = list.firstIndex(of: "dante") ?? -1
        XCTAssertLessThan(winner, loser, "the showdown's winner is placed above its loser")
        XCTAssertLessThanOrEqual(r.placement(of: "insa")?.faceOffs ?? 99, 1, "its window is clipped above Dante")
    }

    func testShowdownWinnerFirstInRoutePushesTheLoserBelow() {
        // The winner comes first: with nothing else in the list, the loser needs no face-off.
        let stops = [LogRankStop(id: "winner", category: LoreCore.Category.club),
                     LogRankStop(id: "loser", category: LoreCore.Category.club)]
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [], caps: Self.tight)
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

    /// "Change" on a gut card: the bar Lore took for a restaurant is ranked with the bars.
    func testAStopCanChangeKindWhileTheGutTakesGoOn() {
        var r = LogRanker(stops: [LogRankStop(id: "a", category: .dinner), LogRankStop(id: "b", category: .dinner)],
                          nightId: "n", lists: [.dinner: items(["d1"], .loved), .drinks: items(["b1"], .loved)],
                          nights: items(["n1"], .loved))
        r.gut(.loved)
        r.changeKind(of: "b", to: .drinks)
        XCTAssertEqual(r.step, .gut(stop: 1), "still the same question")
        r.undo()
        XCTAssertEqual(r.stops.map(\.category), [.dinner, .drinks], "going back keeps the place")
        r.gut(.loved)
        r.gut(.loved)
        XCTAssertEqual(r.step, .compare(stop: 0, opponentId: "d1"), "no showdown: they're different kinds now")
        r.changeKind(of: "a", to: .drinks)
        XCTAssertEqual(r.stops.first?.category, .dinner, "not once comparing has started")
        play(&r, bands: [:], truth: ["a", "b", "d1", "b1", "n", "n1"])
        XCTAssertEqual(r.lists[.drinks]?.map(\.id), ["b", "b1"])
        XCTAssertEqual(r.lists[.dinner]?.map(\.id), ["a", "d1"])
    }

    func testNoShowdownAcrossBandsOrLists() {
        let stops = [LogRankStop(id: "a", category: LoreCore.Category.drinks),
                     LogRankStop(id: "b", category: LoreCore.Category.drinks),
                     LogRankStop(id: "c", category: LoreCore.Category.club)]
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [], caps: Self.tight)
        r.gut(.loved); r.gut(.fine); r.gut(.loved)
        XCTAssertTrue(r.isDone, "different bands or lists: no showdown, empty lists: no face-off")
        XCTAssertTrue(r.showdowns.isEmpty)
        XCTAssertEqual(r.taps, 3)
    }

    // MARK: The night

    func testNightBandIsPrefilledAndCanBeChanged() {
        let nights = items((0..<6).map { "g\($0)" }, .loved) + items((0..<6).map { "f\($0)" }, .fine)
        var r = LogRanker(stops: [LogRankStop(id: "s", category: LoreCore.Category.dinner)], nightId: "tonight",
                          lists: [:], nights: nights, caps: Self.tight)
        r.gut(.fine)
        // A lone Good spot scores the top of Good (6.7): a Good night, starting at Good's top.
        XCTAssertEqual(r.suggestedNightBand, .fine)
        XCTAssertEqual(r.nightBand, .fine)
        // Halving inside Good (f0...f5) starts in its middle.
        XCTAssertEqual(r.step, .night(opponentId: "f3"))
        XCTAssertEqual(r.taps, 1, "the pre-filled band costs no tap")
        r.changeNightBand(.fine)
        XCTAssertEqual(r.taps, 1, "picking the same band changes nothing")
        r.changeNightBand(.loved)
        XCTAssertEqual(r.nightBand, .loved)
        XCTAssertEqual(r.nightTaps, 1)
        XCTAssertEqual(r.taps, 2)
        XCTAssertEqual(r.step, .night(opponentId: "g3"), "halving starts again in the middle of Great")
    }

    func testNightWithNoStopsAsksItsGutTake() {
        var r = LogRanker(stops: [], nightId: "tonight", lists: [:], nights: items(["a"], .loved), caps: Self.tight)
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
        var r = LogRanker(stops: stops, nightId: "tonight", lists: [:], nights: [], caps: Self.tight)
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
                       ["new2", "b", "a", "u1", "new1", "u2"])
        XCTAssertEqual(mergeRankedOrder(into: ["u0", "a"], ranked: ["a", "n"]), ["u0", "a", "n"])
        XCTAssertEqual(mergeRankedOrder(into: [], ranked: ["n"]), ["n"])
    }

    /// "I was there" puts a stop with no rank at the end of its list. The next night's stop placed last
    /// went in after it, and was saved and shown a place too low ("#4" of three).
    func testAnUnrankedStopAtTheEndNeverPushesARankedOneDown() {
        XCTAssertEqual(mergeRankedOrder(into: ["a", "b", "there"], ranked: ["a", "b", "new"]), ["a", "b", "new", "there"])
        XCTAssertEqual(mergeRankedOrder(into: ["there"], ranked: ["new"]), ["new", "there"])
        XCTAssertEqual(mergeRankedOrder(into: ["a", "there"], ranked: ["new", "a"]), ["new", "a", "there"])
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
        XCTAssertEqual(RankFunCopy.rankText(second), "#2")
        XCTAssertEqual(RankFunCopy.inYourList(second), "in your bars")

        let first = SpotPlacement(stopId: "l", category: LoreCore.Category.dinner, bucket: .fine, index: 0, total: 1,
                                  estimated: false, faceOffs: 0, firstInList: true)
        XCTAssertFalse(first.isNewNumberOne, "a first spot isn't a new #1")
        XCTAssertEqual(RankFunCopy.inYourList(first), "first in your restaurants")
        XCTAssertEqual(LoreCore.Category.allCases.map(RankFunCopy.places),
                       ["restaurants", "bars", "clubs", "activities", "coffee spots", "other places"])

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
    }
}
