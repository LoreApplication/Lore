import Foundation
import UIKit
import LoreCore

struct StopDraft: Identifiable {
    let tmpId: String
    var name: String
    var category: Category
    var highlight: Bool = false
    var subtype: String? = nil
    var area: String? = nil
    var price: Int? = nil
    var pending: Bool = false
    /// Minutes since midnight for where this stop falls on the night's timeline.
    /// Defaults are spread across a typical evening and can be dragged.
    var timeMinutes: Int = 20 * 60
    /// Where the place is, once MapKit has resolved it. Nil until then, and for names that never resolve.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Photos picked for this stop, already shrunk for upload (at most 6).
    var photos: [UIImage] = []
    /// Photos from the phone that didn't fit under the cap (a drafted night's stop with more than
    /// 6): shown as "+2 more in your library". Never uploaded.
    var photosInLibrary: Int = 0
    var id: String { tmpId }
}

struct FlowState {
    var phase: String = "log" // log, rank, reveal, who
    var title: String = ""
    var person: String = ""
    var date: String = todayLabel()
    var stops: [StopDraft] = []
    var photos: [UIImage] = []
    var result: RevealResult? = nil
    /// Set when ranking a night a friend tagged you in ("Rank it too"): the original night's id.
    var taggedFromNightId: String? = nil
}

struct RevealResult {
    let nightScore: Double
    let position: Int
    let total: Int
    let stops: [RevealStopInfo]
    let person: String
    let title: String
    let bucket: Bucket?
    /// False until enough nights are ranked (`minRankedBeforeScores`).
    let showNightScore: Bool
    /// The night the new one moved past, if any ("Was #N" on the reveal).
    var climb: RevealClimb? = nil
    /// The night's date as stored ("yyyy-MM-dd").
    var date: String = ""
    /// The new night's id, for "Who was there?" after the reveal.
    var nightId: String = ""
    /// Ranked nights including this one, for the reveal's "Scores unlock at N nights" card.
    var rankedNights: Int = 0
    /// The photos picked while logging, still on the phone, for the reveal's share card (BB-40).
    /// Set by the rank step when the night is saved.
    var photos: [RevealPhoto] = []
}

/// A photo picked while logging the night, kept for the reveal's share card.
struct RevealPhoto {
    let image: UIImage
    /// The stop it was picked for, as an index into `RevealResult.stops`; nil for a night photo.
    let stop: Int?
}

/// A night in the user's list that is being ranked again (Edit night or Nights → Re-rank).
/// Stops are not ranked: a stop's star (the night's highlight) is its only signal.
enum RerankTarget: Equatable, Identifiable {
    case night(String)

    var id: String {
        switch self {
        case .night(let i): return "night:\(i)"
        }
    }
}

struct CardData {
    let title: String
    let sub: String
    let isNight: Bool
    let stops: [(name: String, category: Category, highlight: Bool)]
}

/// Ranks one night: the gut take (Loved it / Fine / Not great), then a few pairwise
/// "Which was better?" questions against your other nights in that bucket, with Undo, Skip and
/// Too tough. Stops are not ranked; they are saved with the night, unranked, and keep their star.
final class RankSession: ObservableObject {
    var work: AppDatabase
    let eveningId: String

    /// "eveningTriage" (the gut take) or "compare" ("Which was better?").
    @Published var mode: String = "eveningTriage"
    /// Bumped after every answer so the compare buttons refresh.
    @Published var revision: Int = 0
    private var engine: RankingEngine? = nil
    /// The full night list as it was when the search began.
    private var listBeforeSearch: [String] = []
    /// The night's bucket before `beginSearch` wrote the new one.
    private var bucketBeforeSearch: Bucket? = nil
    /// Settings for the comparison engine. Tests may pin `allowRerank` here.
    var engineConfig: RankingConfig = .standard

    let flowTitle: String
    let flowPerson: String

    /// Set when this session re-ranks an existing night instead of logging a new one.
    let rerankTarget: RerankTarget?
    /// The night's bucket when the re-rank opened (nil if it was never ranked).
    let originalBucket: Bucket?

    init(flow: FlowState, db: AppDatabase) {
        work = db
        for c in Category.allCases where work.catRanks[c] == nil { work.catRanks[c] = [] }
        // nights.id is a uuid column; an IDGen id ("id1001") fails the insert with 22P02.
        // Lowercase to match the ids Postgres hands back.
        eveningId = UUID().uuidString.lowercased()
        flowTitle = flow.title
        flowPerson = flow.person
        rerankTarget = nil
        originalBucket = nil

        var stopIds: [String] = []
        // Order stops along the night's timeline (after-midnight hours last).
        let timed = flow.stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }
        for s in timed {
            let id = IDGen.next()
            // Unranked: no bucket. It goes last in its category, where a library load puts a
            // stop with no rank, so Spots lists it the same before and after a relaunch.
            work.items[id] = Venue(id: id, name: s.name, category: s.category, eveningId: eveningId,
                                    bucket: nil, subtype: s.subtype, area: s.area, price: s.price,
                                    timeMinutes: s.timeMinutes,
                                    latitude: s.latitude, longitude: s.longitude)
            work.catRanks[s.category, default: []].append(id)
            if s.highlight { work.highlights.insert(id) }
            stopIds.append(id)
        }
        work.evenings[eveningId] = Evening(id: eveningId, title: flow.title, person: flow.person, date: flow.date, stopIds: stopIds,
                                           loggedAt: Date())
    }

    /// Re-ranks a night inside `eveningRank`. Works on a copy of `db`: nothing is saved until
    /// `finished`, so closing early, or undoing back to the bucket step, leaves the original
    /// order, buckets and scores as they were.
    init(rerank target: RerankTarget, db: AppDatabase) {
        work = db
        for c in Category.allCases where work.catRanks[c] == nil { work.catRanks[c] = [] }
        rerankTarget = target
        switch target {
        case .night(let id):
            let ev = db.evenings[id]
            eveningId = id
            flowTitle = ev?.title ?? ""
            flowPerson = ev?.person ?? ""
            originalBucket = db.eveningBucket[id]
        }
    }

    /// False when the night to re-rank is not in the database (nothing to show).
    var isValid: Bool { work.evenings[eveningId] != nil }

    /// Where the night sits right now, e.g. "#3 of 12". Nil for a night that had no bucket when
    /// the sheet opened: its index in the list isn't a rank.
    var currentPositionText: String? {
        guard isValid, originalBucket != nil,
              let i = work.eveningRank.firstIndex(of: eveningId) else { return nil }
        return "#\(i + 1) of \(work.eveningRank.count)"
    }

    /// The night's ranked neighbors as engine items, in their saved order.
    /// Never regroups by bucket: the engine only opens a slot for the night, so every other
    /// night keeps its relative order. Nights without a bucket are left out of the engine and
    /// keep their place in the list on write-back. The night stays in if it is already ranked,
    /// so `allowRerank` decides what happens.
    private func rankedItems() -> [RankedItem] {
        let list = work.eveningRank
        listBeforeSearch = list
        return list.compactMap { id in work.eveningBucket[id].map { RankedItem(id: id, bucket: $0) } }
    }

    var canUndo: Bool { engine?.canUndo ?? false }

    /// The gut take. Does nothing once the night is placed, so a stray second tap can't
    /// rank it again.
    func beginSearch(_ bucket: Bucket) {
        guard !finished, isValid else { return }
        let perf = PerfSignpost.begin("rank.begin")
        defer { PerfSignpost.end(perf) }
        // Read the list before writing the new bucket, so an already-ranked night is seen in
        // its old bucket.
        let current = rankedItems()
        bucketBeforeSearch = work.eveningBucket[eveningId]
        work.eveningBucket[eveningId] = bucket
        var e = RankingEngine(items: current, config: engineConfig)
        let step = e.beginInsert(id: eveningId, bucket: bucket)
        engine = e
        handle(step)
    }

    func answerCompare(newIsBetter: Bool) {
        // Timed after the guard, so a stray tap with no comparison open logs nothing.
        guard var e = engine else { return }
        let perf = PerfSignpost.begin("rank.answer")
        defer { PerfSignpost.end(perf) }
        let step = newIsBetter ? e.newIsBetter() : e.opponentIsBetter()
        engine = e
        handle(step)
    }

    func skipCompare() {
        guard var e = engine else { return }
        let perf = PerfSignpost.begin("rank.answer")
        defer { PerfSignpost.end(perf) }
        let step = e.skip()
        engine = e
        handle(step)
    }

    func tooTough() {
        guard var e = engine else { return }
        let perf = PerfSignpost.begin("rank.answer")
        defer { PerfSignpost.end(perf) }
        let step = e.tooTough()
        engine = e
        handle(step)
    }

    func undoCompare() {
        guard var e = engine else { return }
        let step = e.undo()
        engine = e
        if let step = step {
            handle(step)
            return
        }
        // Nothing left to undo: back out to the gut take. A new night is not in the list and
        // goes back to no bucket; an already-ranked one (re-rank) gets its old bucket back,
        // matching the position it still holds.
        engine = nil
        work.eveningBucket[eveningId] = work.eveningRank.contains(eveningId) ? bucketBeforeSearch : nil
        mode = "eveningTriage"
        revision += 1
    }

    private func handle(_ step: RankStep) {
        switch step {
        case .needsChoice:
            mode = "compare"
            revision += 1
        case .placed:
            writeBack()
            engine = nil
            revision += 1
            // A re-rank places the night and is done; the caller saves `work`.
            if rerankTarget != nil { finished = true } else { finish() }
        }
    }

    /// Copies the engine's order and buckets into the working database.
    private func writeBack() {
        guard let e = engine else { return }
        work.eveningRank = RankingEngine.mergeRanked(into: listBeforeSearch, ranked: e.items.map { $0.id },
                                                     newId: eveningId)
        for it in e.items { work.eveningBucket[it.id] = it.bucket }
    }

    @Published var finished = false
    var result: RevealResult? = nil

    /// Builds the reveal (score, position, the night it moved past, stop list).
    private func finish() {
        let perf = PerfSignpost.begin("rank.reveal")
        defer { PerfSignpost.end(perf) }
        let cfg = RankingConfig.standard
        let escores = eveningScoresFor(work, config: cfg)
        let pos = (work.eveningRank.firstIndex(of: eveningId) ?? 0) + 1
        let stopIds = work.evenings[eveningId]?.stopIds ?? []
        let stops = revealStops(stopIds: stopIds, items: work.items, highlights: work.highlights,
                                scores: venueScoresFor(work, config: cfg))
        result = RevealResult(nightScore: escores[eveningId] ?? 0, position: pos, total: work.eveningRank.count,
                               stops: stops, person: flowPerson, title: flowTitle,
                               bucket: work.eveningBucket[eveningId],
                               showNightScore: scoresAreVisible(rankedCount: rankedNightCount(work), config: cfg),
                               climb: revealClimb(eveningRank: work.eveningRank, newId: eveningId,
                                                  titles: work.evenings.mapValues(\.title)),
                               date: work.evenings[eveningId]?.date ?? "",
                               nightId: eveningId,
                               rankedNights: rankedNightCount(work))
        finished = true
    }

    func compareCards() -> (newCard: CardData, oppCard: CardData)? {
        guard mode == "compare", let oppId = engine?.currentOpponentId,
              let oe = work.evenings[oppId] else { return nil }
        let newCard = CardData(title: flowTitle, sub: nightCardSub(eveningId), isNight: true,
                               stops: stopsSummary(eveningId))
        let oppCard = CardData(title: oe.title, sub: nightCardSub(oppId), isNight: true, stops: stopsSummary(oppId))
        return (newCard, oppCard)
    }

    /// "Dec 6, 2026 · with Sam" under a night on the compare card. The person is optional.
    private func nightCardSub(_ id: String) -> String {
        guard let ev = work.evenings[id] else { return "" }
        return revealSubtitle(dateLabel: ev.date.isEmpty ? "" : formatDateLabelLong(ev.date), person: ev.person)
    }

    private func stopsSummary(_ eveningId: String) -> [(name: String, category: Category, highlight: Bool)] {
        stopSummaryLines(stopIds: work.evenings[eveningId]?.stopIds ?? [],
                         items: work.items, highlights: work.highlights)
    }
}

// `revealStops` and `stopSummaryLines` live in LoreCore (RankSessionHelpers.swift).
