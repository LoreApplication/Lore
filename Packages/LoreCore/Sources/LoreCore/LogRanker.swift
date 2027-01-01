import Foundation

// The capped, fun ranking inside logging (mockups/rank-fun, R3 final). Pure: no UI, no network.
//
// Order of play for a new night:
// 1. A gut take per stop, in route order (Loved it / Good / Meh). One tap each.
// 2. Tonight's showdown: tonight's stops that share a list (category) and a band face off,
//    by binary insertion among themselves. Each answer counts toward the log's cap.
// 3. Each stop is placed in its list against your history, in route order, with up to five
//    face-offs, which place it exactly among 31. A showdown result is a constraint: the winner's window ends above the loser, and
//    the other way round.
// 4. The night: its band is pre-filled from the stops (no tap), then it is placed exactly among
//    your nights by halving inside the band (about log2 of the nights in the band).
//
// Caps: one gut take and up to five history face-offs per stop, and 16 taps for the whole log
// (tonight's showdowns count toward it), shared out so the last stop gets its turn too. It was one
// face-off and 10, which put favorites a few places off (Noah, Dec 28 2026). The night is never capped: its exact place always completes, even
// past 10. Every answer is a tap (Skip and Too tough too; Undo is not). A stop placement left open
// is estimated (the middle of the open window) and marked, so the UI can say "~#12" and "We'll
// sharpen this as you log more".

/// The tap caps of the log flow.
public struct LogRankCaps: Equatable {
    /// Gut take plus history face-offs for one stop (tonight's showdowns don't count here).
    public var perStop: Int = 6
    /// Every tap of the whole log before the night's placement, which always completes.
    public var perLog: Int = 16
    /// Face-offs for the night itself. Nil: as many as its exact place takes.
    public var night: Int? = nil

    public init() {}
    public static let standard = LogRankCaps()
    /// A friend's night you were on, as one tap: at most one face-off, and only with nights to compare.
    public static let invitedNight: LogRankCaps = {
        var caps = LogRankCaps()
        caps.night = 1
        return caps
    }()
}

/// One of tonight's stops, in route order.
public struct LogRankStop: Equatable {
    public let id: String
    public let category: Category

    public init(id: String, category: Category) {
        self.id = id
        self.category = category
    }
}

/// What the flow asks next.
public enum LogRankStep: Equatable {
    /// "How was Lucien?" for `stops[stop]`.
    case gut(stop: Int)
    /// Tonight's showdown: `newId` (being placed among tonight's stops) against `opponentId`.
    case showdown(newId: String, opponentId: String)
    /// `stops[stop]` against a spot from your history.
    case compare(stop: Int, opponentId: String)
    /// A night with no stops: its band can't be pre-filled, so it is asked.
    case nightGut
    /// Tonight against one of your nights.
    case night(opponentId: String)
    case done
}

/// Where a stop landed in its list.
public struct SpotPlacement: Equatable {
    public let stopId: String
    public let category: Category
    public let bucket: Bucket
    /// 0-based, in the list of ranked spots of its category.
    public let index: Int
    /// The list's size with this spot in it.
    public let total: Int
    /// Placed in the middle of a window the cap left open.
    public let estimated: Bool
    /// History face-offs it took (showdowns not counted).
    public let faceOffs: Int
    /// The list had no other ranked spot.
    public let firstInList: Bool

    public init(stopId: String, category: Category, bucket: Bucket, index: Int, total: Int,
                estimated: Bool, faceOffs: Int, firstInList: Bool) {
        self.stopId = stopId
        self.category = category
        self.bucket = bucket
        self.index = index
        self.total = total
        self.estimated = estimated
        self.faceOffs = faceOffs
        self.firstInList = firstInList
    }

    public var position: Int { index + 1 }
    /// A new #1 of a list that already had spots.
    public var isNewNumberOne: Bool { index == 0 && !firstInList }
}

/// Where the night landed among your nights.
public struct NightPlacement: Equatable {
    public let index: Int
    public let total: Int
    public let bucket: Bucket
    public let estimated: Bool

    public init(index: Int, total: Int, bucket: Bucket, estimated: Bool) {
        self.index = index
        self.total = total
        self.bucket = bucket
        self.estimated = estimated
    }

    public var position: Int { index + 1 }
}

/// A showdown answer: `above` was better than `below`.
public struct ShowdownResult: Equatable {
    public let above: String
    public let below: String

    public init(above: String, below: String) {
        self.above = above
        self.below = below
    }
}

public struct LogRanker {
    public let caps: LogRankCaps
    public let config: RankingConfig
    /// Tonight's stops in route order.
    public private(set) var stops: [LogRankStop]
    public let nightId: String
    /// No ranked spots and no ranked nights before tonight: the first log. Nothing to compare
    /// against, so only tonight's showdown asks anything, and the log ends on "Your first night".
    public let isFirstLog: Bool

    /// Gut takes so far, by stop id.
    public private(set) var bands: [String: Bucket] = [:]
    /// Ranked spots per category, best first. Tonight's stops join as they are placed.
    public private(set) var lists: [Category: [RankedItem]]
    /// Ranked nights, best first. Tonight joins when placed.
    public private(set) var nights: [RankedItem]
    public private(set) var step: LogRankStep = .done

    /// Every tap so far.
    public private(set) var taps = 0
    /// Taps per stop: its gut take plus its face-offs against history.
    public private(set) var stopTaps: [String: Int] = [:]
    public private(set) var nightTaps = 0
    public private(set) var showdowns: [ShowdownResult] = []
    /// In the order they were placed (route order).
    public private(set) var placements: [SpotPlacement] = []
    public private(set) var night: NightPlacement?
    /// The night's band worked out from the stops (nil with no stops).
    public private(set) var suggestedNightBand: Bucket?
    /// The night's band: the suggestion until changed.
    public private(set) var nightBand: Bucket?
    /// The stops' average score, which suggests the night's band.
    public private(set) var stopAverageScore: Double?

    private var engine: RankingEngine?
    /// Showdown groups still to play (each in route order), and the one being played.
    private var groups: [[String]] = []
    private var groupOrder: [String] = []
    private var member = 0
    private var sdLo = 0
    private var sdHi = 0
    /// Which stop is being placed against history.
    private var placing = 0
    private var undoStack: [LogRanker] = []

    public init(stops: [LogRankStop], nightId: String, lists: [Category: [RankedItem]],
                nights: [RankedItem], config: RankingConfig = .standard, caps: LogRankCaps = .standard) {
        self.stops = stops
        self.nightId = nightId
        self.lists = lists
        let others = nights.filter { $0.id != nightId }
        self.nights = others
        isFirstLog = others.isEmpty && lists.values.allSatisfy { $0.isEmpty }
        self.config = config
        self.caps = caps
        step = stops.isEmpty ? .nightGut : .gut(stop: 0)
    }

    // MARK: State for the UI

    public var canUndo: Bool { !undoStack.isEmpty }
    public var isDone: Bool { step == .done }

    /// While a face-off against history is open: the insert slots the stop (or night) can
    /// still take, best first, in its list without it.
    public var liveRange: ClosedRange<Int>? { engine?.liveRange }

    /// True when any of tonight's spots, or the night, was estimated.
    public var anyEstimated: Bool { placements.contains { $0.estimated } || (night?.estimated ?? false) }

    public func placement(of stopId: String) -> SpotPlacement? {
        placements.first { $0.stopId == stopId }
    }

    /// The stop a step is about (nil for showdowns and the night).
    public var currentStopIndex: Int? {
        switch step {
        case .gut(let i), .compare(let i, _): return i
        default: return nil
        }
    }

    /// Taps tonight's showdowns and stop placements may still use. The night needs none of it:
    /// it is always placed exactly.
    private var stopBudgetLeft: Int { max(0, caps.perLog - taps) }

    private func stopTapsLeft(_ id: String) -> Int { max(0, caps.perStop - (stopTaps[id] ?? 0)) }

    // MARK: Answers

    /// A gut take for the current stop, or the night's band on `.nightGut`.
    public mutating func gut(_ bucket: Bucket) {
        switch step {
        case .gut(let i):
            save()
            let id = stops[i].id
            bands[id] = bucket
            taps += 1
            stopTaps[id, default: 0] += 1
            if i + 1 < stops.count {
                step = .gut(stop: i + 1)
            } else {
                startShowdowns()
            }
        case .nightGut:
            save()
            taps += 1
            nightTaps += 1
            nightBand = bucket
            startNight()
        default:
            return
        }
    }

    /// Changes the night's pre-filled band (one tap) and starts its face-offs over in that band.
    public mutating func changeNightBand(_ bucket: Bucket) {
        guard case .night = step, bucket != nightBand else { return }
        save()
        taps += 1
        nightTaps += 1
        nightBand = bucket
        startNight()
    }

    /// The answer to a showdown, a history face-off or a night face-off.
    public mutating func choose(newIsBetter: Bool) {
        switch step {
        case .showdown(let newId, let opp):
            save()
            countShowdownTap()
            let mid = (sdLo + sdHi) / 2
            if newIsBetter {
                showdowns.append(ShowdownResult(above: newId, below: opp))
                sdHi = mid
            } else {
                showdowns.append(ShowdownResult(above: opp, below: newId))
                sdLo = mid + 1
            }
            if sdLo >= sdHi {
                groupOrder.insert(newId, at: sdLo)
                member += 1
            }
            nextShowdown()
        case .compare, .night:
            guard var e = engine else { return }
            save()
            countEngineTap()
            let s = newIsBetter ? e.newIsBetter() : e.opponentIsBetter()
            engine = e
            handle(s)
        default:
            return
        }
    }

    /// Skip: ask about someone else. In a showdown it ends this stop's showdown.
    public mutating func skip() { pass(tooTough: false) }

    /// Too tough: the two sit side by side. In a showdown it ends this stop's showdown.
    public mutating func tooTough() { pass(tooTough: true) }

    private mutating func pass(tooTough: Bool) {
        switch step {
        case .showdown:
            save()
            countShowdownTap()
            member += 1
            nextShowdown()
        case .compare, .night:
            guard var e = engine else { return }
            save()
            countEngineTap()
            let s = tooTough ? e.tooTough() : e.skip()
            engine = e
            handle(s)
        default:
            return
        }
    }

    /// The stop turned out to be another kind of place ("Change" on its gut card): it's ranked in that
    /// kind's list instead. Only while the gut takes go on, before anything is compared. Going back
    /// keeps the change: it's about where you were, not an answer.
    public mutating func changeKind(of stopId: String, to category: Category) {
        guard case .gut = step, let i = stops.firstIndex(where: { $0.id == stopId }) else { return }
        stops[i] = LogRankStop(id: stopId, category: category)
        for k in undoStack.indices { undoStack[k].stops[i] = stops[i] }
    }

    /// Takes back the last tap, whatever step it was on.
    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        let rest = undoStack
        self = previous
        undoStack = rest
    }

    private mutating func save() {
        var copy = self
        copy.undoStack = []
        undoStack.append(copy)
    }

    /// A showdown answer counts toward the log's cap, not either stop's.
    private mutating func countShowdownTap() {
        taps += 1
    }

    private mutating func countEngineTap() {
        taps += 1
        switch step {
        case .compare(let i, _): stopTaps[stops[i].id, default: 0] += 1
        case .night: nightTaps += 1
        default: break
        }
    }

    // MARK: Showdowns

    private mutating func startShowdowns() {
        var seen: [String: [String]] = [:]
        var keys: [String] = []
        for s in stops {
            guard let b = bands[s.id] else { continue }
            let key = "\(s.category.rawValue)|\(b.rawValue)"
            if seen[key] == nil { keys.append(key) }
            seen[key, default: []].append(s.id)
        }
        groups = keys.compactMap { seen[$0] }.filter { $0.count >= 2 }
        groupOrder = []
        member = 0
        nextShowdown()
    }

    /// Asks the next showdown question, or moves on to history once no group has one left.
    private mutating func nextShowdown() {
        while let group = groups.first {
            if groupOrder.isEmpty {
                groupOrder = [group[0]]
                member = 1
            }
            guard member < group.count else {
                groups.removeFirst()
                groupOrder = []
                member = 0
                continue
            }
            let newId = group[member]
            if case .showdown(let current, _) = step, current == newId {
                // Same stop, next question in its binary search: keep the window.
            } else {
                sdLo = 0
                sdHi = groupOrder.count
            }
            let opp = groupOrder[(sdLo + sdHi) / 2]
            guard stopBudgetLeft > 0 else {
                // No taps left for this one: it stays unordered against the rest of the group.
                member += 1
                step = .done
                continue
            }
            step = .showdown(newId: newId, opponentId: opp)
            return
        }
        placing = 0
        placeNextStop()
    }

    /// `a` is above `b` through tonight's showdown answers (transitively).
    private func beat(_ a: String, _ b: String) -> Bool {
        var seen: Set<String> = [a]
        var frontier = [a]
        while let x = frontier.popLast() {
            for r in showdowns where r.above == x && !seen.contains(r.below) {
                if r.below == b { return true }
                seen.insert(r.below)
                frontier.append(r.below)
            }
        }
        return false
    }

    // MARK: History

    private mutating func placeNextStop() {
        guard placing < stops.count else {
            startNightFromStops()
            return
        }
        let stop = stops[placing]
        let bucket = bands[stop.id] ?? .fine
        let list = lists[stop.category] ?? []
        let placedTonight = placements.filter { $0.category == stop.category }.map { $0.stopId }
        var limits = InsertLimits(estimateWhenCapped: true)
        limits.below = placedTonight.filter { beat($0, stop.id) }
        limits.above = placedTonight.filter { beat(stop.id, $0) }
        limits.maxAnswers = min(stopTapsLeft(stop.id), evenShare(of: stopBudgetLeft, among: stops.count - placing))
        var e = RankingEngine(items: list, config: config)
        let s = e.beginInsert(id: stop.id, bucket: bucket, limits: limits)
        engine = e
        step = .compare(stop: placing, opponentId: "")
        handle(s)
    }

    private mutating func handle(_ s: RankStep) {
        guard let e = engine else { return }
        switch s {
        case .needsChoice(_, let opp, _):
            switch step {
            case .compare(let i, _): step = .compare(stop: i, opponentId: opp)
            case .night: step = .night(opponentId: opp)
            default: break
            }
        case .placed(let index):
            switch step {
            case .compare(let i, _):
                let stop = stops[i]
                let before = lists[stop.category] ?? []
                lists[stop.category] = e.items
                placements.append(SpotPlacement(
                    stopId: stop.id, category: stop.category, bucket: bands[stop.id] ?? .fine,
                    index: index, total: e.items.count, estimated: e.lastInsertEstimated,
                    faceOffs: e.answerCount, firstInList: before.isEmpty))
                engine = nil
                placing = i + 1
                placeNextStop()
            case .night:
                nights = e.items
                night = NightPlacement(index: index, total: e.items.count, bucket: nightBand ?? .fine,
                                       estimated: e.lastInsertEstimated)
                engine = nil
                step = .done
            default:
                break
            }
        }
    }

    // MARK: The night

    /// Score of every ranked spot, per list, as the app scores them.
    public func spotScores() -> [String: Double] {
        var out: [String: Double] = [:]
        for (_, items) in lists {
            out.merge(RankingEngine.scores(items: items, config: config)) { _, new in new }
        }
        return out
    }

    private mutating func startNightFromStops() {
        let scores = spotScores()
        let tonight = stops.compactMap { scores[$0.id] }
        if tonight.isEmpty {
            step = .nightGut
            return
        }
        let avg = tonight.reduce(0, +) / Double(tonight.count)
        stopAverageScore = RankingEngine.roundScore(avg, config: config)
        let band = suggestedBand(forScore: avg, config: config)
        suggestedNightBand = band
        nightBand = band
        startNight()
    }

    /// Opens the night's face-offs in `nightBand`: halving inside the band until its exact place
    /// is found. No cap (not even `perLog`), so the night always lands exactly where it belongs, unless
    /// `caps.night` keeps it to a few questions: then what's left open is estimated.
    /// Never estimated: when Skip has passed over every night left in the window, the night takes
    /// the window's edge its answers point to, as an exact place (an estimate there read as
    /// "~#4" on a night you did rank).
    private mutating func startNight() {
        let band = nightBand ?? .fine
        let limits = InsertLimits(maxAnswers: caps.night ?? Int.max, estimateWhenCapped: caps.night != nil)
        var e = RankingEngine(items: nights, config: config)
        let s = e.beginInsert(id: nightId, bucket: band, limits: limits)
        engine = e
        step = .night(opponentId: "")
        handle(s)
    }
}

extension LogRanker {
    /// What a question about a stop can be answered with.
    public enum Answer: Equatable, Sendable {
        case gut(Bucket), choose(newIsBetter: Bool), skip, tooTough
    }

    public mutating func answer(_ answer: Answer) {
        switch answer {
        case .gut(let bucket): gut(bucket)
        case .choose(let newIsBetter): choose(newIsBetter: newIsBetter)
        case .skip: skip()
        case .tooTough: tooTough()
        }
    }

    /// The stops this answer would place, and where, without answering. Never a stop alone in its list,
    /// or the first log: there's nothing it came in ahead of.
    public func landings(after answer: Answer) -> [SpotLanding] {
        guard !isFirstLog else { return [] }
        var next = self
        next.answer(answer)
        return next.placements.dropFirst(placements.count).compactMap { p in
            let list = next.lists[p.category] ?? []
            guard list.count > 1, let at = list.firstIndex(where: { $0.id == p.stopId }) else { return nil }
            // One placed by the same answer may have gone in above it since.
            return SpotLanding(
                placement: SpotPlacement(stopId: p.stopId, category: p.category, bucket: p.bucket, index: at, total: list.count,
                                         estimated: p.estimated, faceOffs: p.faceOffs, firstInList: p.firstInList),
                aboveId: at > 0 ? list[at - 1].id : nil,
                belowId: at + 1 < list.count ? list[at + 1].id : nil)
        }
    }
}

/// A stop that was just placed: its rank, and the two it came in between.
public struct SpotLanding: Equatable {
    public let placement: SpotPlacement
    public let aboveId: String?
    public let belowId: String?

    public init(placement: SpotPlacement, aboveId: String? = nil, belowId: String? = nil) {
        self.placement = placement
        self.aboveId = aboveId
        self.belowId = belowId
    }
}

/// The band a score falls in, by the config's lows (Loved from 6.8, Fine from 3.4).
public func suggestedBand(forScore score: Double, config: RankingConfig = .standard) -> Bucket {
    if score >= config.lovedLow { return .loved }
    if score >= config.fineLow { return .fine }
    return .meh
}

/// Puts a ranked order back into a full list that may also hold unranked ids (no bucket).
/// The ranked ids take the order of `ranked`, including ids `full` doesn't have yet; each
/// unranked id stays right after the id it followed in `full` (first when it led the list). Those at
/// the end of `full`, where a stop with no rank goes, stay at the end: nothing ranked goes after them.
public func mergeRankedOrder(into full: [String], ranked: [String]) -> [String] {
    let rankedSet = Set(ranked)
    var out = ranked
    var previous: String? = nil
    let end = full.lastIndex(where: rankedSet.contains).map { $0 + 1 } ?? 0
    for id in full[..<end] {
        if rankedSet.contains(id) {
            previous = id
            continue
        }
        if let p = previous, let at = out.firstIndex(of: p) {
            out.insert(id, at: at + 1)
        } else {
            out.insert(id, at: 0)
        }
        previous = id
    }
    return out + full[end...]
}
