import Foundation
import UIKit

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
    /// Photos picked for this stop, already shrunk for upload (at most 6).
    var photos: [UIImage] = []
    var id: String { tmpId }
}

struct FlowState {
    var phase: String = "details" // details, stops, rank, reveal
    var title: String = ""
    var person: String = ""
    var date: String = todayLabel()
    var stops: [StopDraft] = []
    var photos: [UIImage] = []
    var result: RevealResult? = nil
}

struct RevealStopInfo {
    let name: String
    let category: Category
    let subtype: String?
    let score: Double?
    let highlight: Bool
}

struct RevealResult {
    let nightScore: Double
    let position: Int
    let total: Int
    let aggregate: Double
    let stops: [RevealStopInfo]
    let person: String
    let title: String
}

struct CardData {
    let title: String
    let sub: String
    let isNight: Bool
    let stops: [(name: String, category: Category, highlight: Bool)]
}

/// Mirrors the JS `buildRankSession` / `RankStep` closures as a single
/// mutable session object driving the multi-step ranking UI.
final class RankSession: ObservableObject {
    var work: AppDatabase
    let eveningId: String
    var newStops: [(id: String, category: Category)] = []

    @Published var stage: String = "venue" // venue, evening
    @Published var stopIdx: Int = 0
    @Published var mode: String = "triage" // triage, compare, eveningTriage
    var search: (lo: Int, hi: Int)? = nil
    var agg: Double = 0
    var seedBucket: Bucket = .fine

    let flowTitle: String
    let flowPerson: String

    init(flow: FlowState, db: AppDatabase) {
        work = db
        for c in Category.allCases where work.catRanks[c] == nil { work.catRanks[c] = [] }
        // nights.id is a uuid column; an IDGen id ("id1001") fails the insert with 22P02.
        // Lowercase to match the ids Postgres hands back.
        eveningId = UUID().uuidString.lowercased()
        flowTitle = flow.title
        flowPerson = flow.person

        var stopIds: [String] = []
        // Order stops along the night's timeline (after-midnight hours last).
        let timed = flow.stops.sorted { a, b in
            func key(_ m: Int) -> Int { m < 5 * 60 ? m + 24 * 60 : m }
            return key(a.timeMinutes) < key(b.timeMinutes)
        }
        for s in timed {
            let id = IDGen.next()
            work.items[id] = Venue(id: id, name: s.name, category: s.category, eveningId: eveningId,
                                    bucket: nil, subtype: s.subtype, area: s.area, price: s.price,
                                    timeMinutes: s.timeMinutes)
            if s.highlight { work.highlights.insert(id) }
            newStops.append((id, s.category))
            stopIds.append(id)
        }
        work.evenings[eveningId] = Evening(id: eveningId, title: flow.title, person: flow.person, date: flow.date, stopIds: stopIds)
    }

    var curId: String { stage == "venue" ? newStops[stopIdx].id : eveningId }
    var curCategory: Category? { stage == "venue" ? newStops[stopIdx].category : nil }
    var curName: String {
        stage == "venue" ? (work.items[curId]?.name ?? "") : flowTitle
    }

    var progress: (done: Int, total: Int) {
        let total = newStops.count + 1
        let done = stage == "venue" ? stopIdx : newStops.count
        return (done, total)
    }

    private func listFor() -> [String] {
        if stage == "venue" { return work.catRanks[curCategory!] ?? [] }
        return work.eveningRank
    }
    private func setList(_ list: [String]) {
        if stage == "venue" { work.catRanks[curCategory!] = list }
        else { work.eveningRank = list }
    }
    private func bucketOf(_ id: String) -> Bucket {
        stage == "venue" ? (work.items[id]?.bucket ?? .fine) : (work.eveningBucket[id] ?? .fine)
    }

    func beginSearch(_ bucket: Bucket) {
        if stage == "venue" { work.items[curId]?.bucket = bucket }
        else { work.eveningBucket[curId] = bucket }
        let list = listFor()
        let ordered = list.map { (id: $0, bucket: bucketOf($0)) }
        let (lo, hi) = bucketRange(ordered, bucket)
        if lo >= hi { insert(at: lo); return }
        search = (lo, hi)
        mode = "compare"
    }

    func answerCompare(newIsBetter: Bool) {
        guard let s = search else { return }
        let mid = (s.lo + s.hi) / 2
        if newIsBetter { search = (s.lo, mid) } else { search = (mid + 1, s.hi) }
        if let s2 = search, s2.lo >= s2.hi { insert(at: s2.lo) }
    }

    private func insert(at pos: Int) {
        var list = listFor()
        list.insert(curId, at: pos)
        setList(list)
        search = nil
        advance()
    }

    private func advance() {
        if stage == "venue" {
            if stopIdx < newStops.count - 1 {
                stopIdx += 1
                mode = "triage"
            } else {
                agg = aggregateFor(eveningId, work)
                seedBucket = agg >= 7 ? .loved : (agg >= 4 ? .fine : .meh)
                stage = "evening"
                mode = "eveningTriage"
            }
        } else {
            finish()
        }
    }

    @Published var finished = false
    var result: RevealResult? = nil

    private func finish() {
        let ordered = work.eveningRank.compactMap { id -> (id: String, bucket: Bucket)? in
            guard let b = work.eveningBucket[id] else { return nil }
            return (id, b)
        }
        let escores = computeScores(ordered)
        let pos = (work.eveningRank.firstIndex(of: eveningId) ?? 0) + 1
        var stopScores: [String: Double] = [:]
        for (_, ids) in work.catRanks {
            let o = ids.compactMap { id -> (id: String, bucket: Bucket)? in
                guard let v = work.items[id], let b = v.bucket else { return nil }
                return (id, b)
            }
            stopScores.merge(computeScores(o)) { _, n in n }
        }
        let stopIds = work.evenings[eveningId]?.stopIds ?? []
        let stops = stopIds.map { sid -> RevealStopInfo in
            let v = work.items[sid]!
            return RevealStopInfo(name: v.name, category: v.category, subtype: v.subtype,
                                   score: stopScores[sid], highlight: work.highlights.contains(sid))
        }
        result = RevealResult(nightScore: escores[eveningId] ?? 0, position: pos, total: work.eveningRank.count,
                               aggregate: agg, stops: stops, person: flowPerson, title: flowTitle)
        finished = true
    }

    func compareCards() -> (newCard: CardData, oppCard: CardData)? {
        guard let s = search else { return nil }
        let list = listFor()
        let mid = (s.lo + s.hi) / 2
        guard mid < list.count else { return nil }
        let oppId = list[mid]
        let newCard: CardData
        let oppCard: CardData
        if stage == "venue" {
            newCard = CardData(title: curName, sub: curCategory!.label, isNight: false, stops: [])
            let ov = work.items[oppId]!
            oppCard = CardData(title: ov.name, sub: subForVenue(oppId), isNight: false, stops: [])
        } else {
            newCard = CardData(title: flowTitle, sub: "with \(flowPerson)", isNight: true, stops: stopsSummary(eveningId))
            let oe = work.evenings[oppId]!
            oppCard = CardData(title: oe.title, sub: "with \(oe.person)", isNight: true, stops: stopsSummary(oppId))
        }
        return (newCard, oppCard)
    }

    private func subForVenue(_ id: String) -> String {
        guard let v = work.items[id] else { return "" }
        if let ev = work.evenings[v.eveningId] { return ev.title }
        return v.category.label
    }

    private func stopsSummary(_ eveningId: String) -> [(name: String, category: Category, highlight: Bool)] {
        (work.evenings[eveningId]?.stopIds ?? []).map { sid in
            let v = work.items[sid]!
            return (v.name, v.category, work.highlights.contains(sid))
        }
    }
}

func aggregateFor(_ eveningId: String, _ work: AppDatabase) -> Double {
    var scores: [String: Double] = [:]
    for (_, ids) in work.catRanks {
        let o = ids.compactMap { id -> (id: String, bucket: Bucket)? in
            guard let v = work.items[id], let b = v.bucket else { return nil }
            return (id, b)
        }
        scores.merge(computeScores(o)) { _, n in n }
    }
    guard let ev = work.evenings[eveningId] else { return 0 }
    var wsum = 0.0, w = 0.0
    for sid in ev.stopIds {
        let wt: Double = work.highlights.contains(sid) ? 2 : 1
        wsum += (scores[sid] ?? 0) * wt
        w += wt
    }
    return w > 0 ? ((wsum / w) * 10).rounded() / 10 : 0
}
