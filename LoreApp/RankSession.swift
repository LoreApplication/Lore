import Foundation
import UIKit
import LoreCore

struct StopDraft: Identifiable {
    let tmpId: String
    var name: String { didSet { if name != oldValue { fill?.checked = true } } }
    var category: Category
    var highlight: Bool = false { didSet { if highlight != oldValue { fill?.checked = true } } }
    var subtype: String? = nil
    var area: String? = nil
    var price: Int? = nil
    var pending: Bool = false
    /// Minutes since midnight for where this stop falls on the night's timeline.
    /// Defaults are spread across a typical evening and can be dragged.
    var timeMinutes: Int = 20 * 60 {
        didSet {
            guard timeMinutes != oldValue else { return }
            hasTime = true
            fill?.checked = true
        }
    }
    /// When the person left (`NightEnd`). Only the night's last stop shows and saves it (`leftToSave`), so
    /// a stop that stops being the last keeps it while the night is edited.
    var leftMinutes: Int? = nil { didSet { if leftMinutes != oldValue { fill?.checked = true } } }
    /// Where the place is, once MapKit has resolved it. Nil until then, and for names that never resolve.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Photos picked for this stop, already shrunk for upload (at most 6).
    var photos: [UIImage] = [] {
        didSet { if !photos.elementsEqual(oldValue, by: ===) { fill?.checked = true } }
    }
    /// Photos from the phone that didn't fit under the cap (a drafted night's stop with more than
    /// 6): shown as "+2 more in your library". Never uploaded.
    var photosInLibrary: Int = 0
    /// A suggested past night only: this stop's own take, picked on the card. Nil copies the night's.
    var take: Bucket? = nil { didSet { if take != oldValue { fill?.checked = true } } }
    /// Log a night v2: the photos' best guess at this stop's place ("Smalls?"). It never blocks
    /// Rank; rating the stop confirms it, and its gut card offers "Not Smalls?".
    var bestGuess: Bool = false { didSet { if bestGuess != oldValue { fill?.checked = true } } }
    /// The other places near a best guess, for "Where were you?" and "Not Smalls?".
    var guessAlternatives: [DraftPlaceCandidate] = []
    /// False for a saved stop that has no time (Edit Night). `timeMinutes` is then only its place on
    /// the timeline, and is never saved. Moving the time gives it one.
    var hasTime: Bool = true
    /// Its place was changed (`changePlace`): Edit night saves the new map spot too, or none.
    var placeChanged = false
    /// Lore filled this stop in by itself, and for which night. Changing its place, time, photos, star
    /// or take, or checking a best guess, makes it the person's (`checked`). Nil on every other stop.
    /// Set it last: the changes above count from then on.
    var fill: LogStopFill? = nil
    var id: String { tmpId }

    /// The time to save: nil for a stop that has none.
    var savedTime: Int? { hasTime ? timeMinutes : nil }
}

extension StopDraft {
    /// A night's saved stops as drafts, in the order given. A stop with no time keeps having none;
    /// on the timeline it stays where it is, at the time of the stop before it (or the next one).
    static func saved(_ stops: [Venue], highlights: Set<String>) -> [StopDraft] {
        var last = stops.compactMap(\.timeMinutes).first ?? 20 * 60
        return stops.map { v in
            last = v.timeMinutes ?? last
            return StopDraft(tmpId: v.id, name: v.name, category: v.category,
                             highlight: highlights.contains(v.id), subtype: v.subtype, area: v.area,
                             price: v.price, timeMinutes: last, leftMinutes: v.leftMinutes, latitude: v.latitude, longitude: v.longitude,
                             hasTime: v.timeMinutes != nil)
        }
    }
}

extension StopDraft {
    /// Another place for the same stop: its name and everything about where it is. The stop keeps its
    /// id, time, photos, star and take. The place was picked by hand, so it's no longer a guess, or
    /// something Lore filled in.
    mutating func changePlace(to place: StopDraft) {
        name = place.name
        category = place.category
        subtype = place.subtype
        area = place.area
        price = place.price
        pending = place.pending
        latitude = place.latitude
        longitude = place.longitude
        placeChanged = true
        bestGuess = false
        guessAlternatives = []
        fill = nil
    }
}

extension Array where Element == StopDraft {
    /// The stop the night ends at: the last on its timeline.
    var lastStopId: String? {
        enumerated().max { a, b in
            (nightTimelineKey(a.element.timeMinutes), a.offset) < (nightTimelineKey(b.element.timeMinutes), b.offset)
        }?.element.tmpId
    }

    /// The end to save for the stop `id`: only the last has one, and only after it started.
    func leftToSave(_ id: String) -> Int? {
        guard id == lastStopId, let stop = first(where: { $0.tmpId == id }) else { return nil }
        return NightEnd.kept(stop.leftMinutes, after: stop.savedTime)
    }

    /// Puts `place` on the night as a stop of its own, or on the stop `replacing`. Returns the id of
    /// the stop that has it.
    mutating func putPlace(_ place: StopDraft, replacing: String?) -> String {
        guard let replacing, let i = firstIndex(where: { $0.tmpId == replacing }) else {
            append(place)
            return place.tmpId
        }
        self[i].changePlace(to: place)
        return replacing
    }

    /// The stop `id`, while it's still waiting for the details of the place `name`. Nil once it's off
    /// the night, or was changed to another place since: that one's details are the ones to keep.
    func lookingUp(_ name: String, on id: String) -> Int? {
        firstIndex { $0.tmpId == id && $0.pending && $0.name == name }
    }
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
    /// A suggested past night from "Add past nights" (`FlowState.init(importing:)`).
    var isImport: Bool = false
    /// "Only me": the night is saved private from the start. Shared unless it's turned on.
    var onlyMe: Bool = false
    /// The name and Only me, when Lore set them filling the night in.
    var filled: LogNightFill? = nil
}

struct RevealResult {
    let nightScore: Double
    let position: Int
    let total: Int
    let aggregate: Double
    let stops: [RevealStopInfo]
    let person: String
    let title: String
    let bucket: Bucket?
    /// False until enough nights are ranked (`minRankedBeforeScores`).
    let showNightScore: Bool
    /// False until enough stops are ranked (`minRankedBeforeScores`).
    let showStopScores: Bool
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
    /// Tonight's spots with their new ranks, best rank first (the capped log flow).
    var spots: [RevealSpot] = []
    /// Taps the log took (gut takes, showdowns, face-offs).
    var taps: Int = 0
    /// Weeks in a row with a logged night, ending with this night's week. Shown only here.
    var streakWeeks: Int = 0
    /// Stops on the night.
    var stopCount: Int = 0
    /// Something was placed by estimate: the reveal says it will sharpen.
    var anyEstimated: Bool = false
    /// No history before tonight: the reveal is "Your first #1!".
    var isFirstLog: Bool = false
    /// Tonight's stop photos by venue id, for the reveal's spot rows.
    var spotImages: [String: UIImage] = [:]
}

/// A photo picked while logging the night, kept for the reveal's share card.
struct RevealPhoto {
    let image: UIImage
    /// The stop it was picked for, as an index into `RevealResult.stops`; nil for a night photo.
    let stop: Int?
}

/// One of tonight's spots on the Saved reveal.
struct RevealSpot: Identifiable {
    let id: String
    let name: String
    let category: Category
    /// Where it stands now, in its category's list.
    let placement: SpotPlacement
}

/// The climb screen after a stop is placed ("Dante lands #2", "New #1!").
struct ClimbInfo: Identifiable {
    struct Row: Identifiable {
        let id: String
        let position: Int
        let name: String
        let category: Category
        let bucket: Bucket
        /// The stop that just landed.
        let isNew: Bool
        /// Another of tonight's stops.
        let tonight: Bool
    }
    var id: String { placement.stopId }
    let name: String
    let placement: SpotPlacement
    /// The rows around it (up to 5; 3 for an estimate).
    let rows: [Row]
    /// "Beat Los Tacos No. 1 and Smalls" (nil when nothing is below it).
    let beatLine: String?
    /// The next stop's name, or nil when the night is next.
    let nextName: String?
}

/// Something in the user's lists that is being ranked again, or (a stop just added in Edit
/// Night) ranked for the first time.
enum RerankTarget: Equatable, Identifiable {
    case night(String)
    case stop(String)

    var id: String {
        switch self {
        case .night(let i): return "night:\(i)"
        case .stop(let i): return "stop:\(i)"
        }
    }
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

    /// The capped, fun log flow (mockups/rank-fun R3). Nil for a re-rank, which keeps the
    /// bucket-then-compare flow below.
    @Published private(set) var ranker: LogRanker? = nil
    /// Climb screens waiting to show, oldest first. The view shows the first and drops it.
    @Published var climbs: [ClimbInfo] = []
    /// The first photo of each of tonight's stops, by venue id (also fixtures in screenshots).
    var stopImages: [String: UIImage] = [:]
    /// Saved photos by venue id (spots) and night id, loaded once for the face-off cards.
    @Published var photoURLs: [String: String] = [:]
    /// Ranked spots per category before tonight, for "first in its list" on the reveal.
    private var listCountsBefore: [Category: Int] = [:]
    let flowDate: String

    @Published var stage: String = "venue" // venue, evening
    @Published var stopIdx: Int = 0
    @Published var mode: String = "triage" // triage, compare, eveningTriage
    /// A suggested past night: one gut take for the night, at most
    /// `maxComparisonsPerImportedNight` comparisons, then a few about the stops you loved. False for
    /// every other night, and after "Rank every stop".
    @Published private(set) var oneTake = false
    /// Questions left for a past night's stops (`maxStopComparisonsPerImportedNight`).
    private var stopQuestionsLeft = 0
    /// Stops with a take of their own, picked on the suggestion card. The rest copy the night's.
    private var stopTakes: [String: Bucket] = [:]
    /// Bumped after every answer so the compare buttons refresh.
    @Published var revision: Int = 0
    private var engine: RankingEngine? = nil
    /// The full current list (including ids with no bucket) as it was when the search began.
    private var listBeforeSearch: [String] = []
    /// The current item's bucket before `beginSearch` wrote the new one.
    private var bucketBeforeSearch: Bucket? = nil
    var agg: Double = 0
    var seedBucket: Bucket = .fine
    /// Settings for the comparison engine. Tests may pin `allowRerank` here.
    var engineConfig: RankingConfig = .standard

    let flowTitle: String
    let flowPerson: String

    /// Set when this session re-ranks an existing night or stop instead of logging a new night.
    let rerankTarget: RerankTarget?
    /// The item's bucket when the re-rank opened (nil if it was never ranked).
    let originalBucket: Bucket?

    init(flow: FlowState, db: AppDatabase) {
        work = db
        for c in Category.allCases where work.catRanks[c] == nil { work.catRanks[c] = [] }
        // nights.id is a uuid column; an IDGen id ("id1001") fails the insert with 22P02.
        // Lowercase to match the ids Postgres hands back.
        eveningId = UUID().uuidString.lowercased()
        flowTitle = flow.title
        flowPerson = flow.person
        flowDate = flow.date
        rerankTarget = nil
        originalBucket = nil

        var stopIds: [String] = []
        // Order stops along the night's timeline (after-midnight hours last).
        let timed = flow.stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }
        for s in timed {
            let id = IDGen.next()
            work.items[id] = Venue(id: id, name: s.name, category: s.category, eveningId: eveningId,
                                    bucket: nil, subtype: s.subtype, area: s.area, price: s.price,
                                    timeMinutes: s.timeMinutes,
                                    latitude: s.latitude, longitude: s.longitude,
                                    leftMinutes: flow.stops.leftToSave(s.tmpId))
            // No best-stop star in the ranked flow: every stop is ranked instead.
            if let first = s.photos.first { stopImages[id] = first }
            if let take = s.take { stopTakes[id] = take }
            newStops.append((id, s.category))
            stopIds.append(id)
        }
        work.evenings[eveningId] = Evening(id: eveningId, title: flow.title, person: flow.person, date: flow.date, stopIds: stopIds,
                                           loggedAt: Date(), privacy: flow.onlyMe ? .onlyMe : nil)
        // No stops to rank ("Rank it too" on a friend's night whose stops never saved):
        // go straight to the night, instead of a blank "Stop 1 of 0" card.
        oneTake = flow.isImport
        if newStops.isEmpty || oneTake {
            stage = "evening"
            mode = "eveningTriage"
        }

        var lists: [Category: [RankedItem]] = [:]
        for c in Category.allCases {
            lists[c] = (work.catRanks[c] ?? []).compactMap { id in
                work.items[id]?.bucket.map { RankedItem(id: id, bucket: $0) }
            }
            listCountsBefore[c] = lists[c]?.count ?? 0
        }
        let nights = work.eveningRank.compactMap { id in
            work.eveningBucket[id].map { RankedItem(id: id, bucket: $0) }
        }
        // A suggested past night ("Add past nights", #231) keeps its one take: the night only.
        if !flow.isImport {
            ranker = LogRanker(stops: newStops.map { LogRankStop(id: $0.id, category: $0.category) },
                               nightId: eveningId, lists: lists, nights: nights, config: engineConfig)
        }
    }

    /// Re-ranks a night (inside `eveningRank`) or a stop (inside its category list only).
    /// Works on a copy of `db`: nothing is saved until `finished`, so closing early, or
    /// undoing back to the bucket step, leaves the original order, buckets and scores as they were.
    init(rerank target: RerankTarget, db: AppDatabase) {
        work = db
        for c in Category.allCases where work.catRanks[c] == nil { work.catRanks[c] = [] }
        rerankTarget = target
        flowDate = ""
        switch target {
        case .night(let id):
            let ev = db.evenings[id]
            eveningId = id
            flowTitle = ev?.title ?? ""
            flowPerson = ev?.person ?? ""
            originalBucket = db.eveningBucket[id]
        case .stop(let sid):
            let v = db.items[sid]
            let ev = v.flatMap { db.evenings[$0.eveningId] }
            eveningId = v?.eveningId ?? ""
            flowTitle = ev?.title ?? ""
            flowPerson = ev?.person ?? ""
            originalBucket = v?.bucket
            if let v = v { newStops = [(v.id, v.category)] }
        }
        if case .night = target {
            stage = "evening"
            mode = "eveningTriage"
        }
        if let b = originalBucket { seedBucket = b }
    }

    /// False when the item to re-rank is not in the database (nothing to show).
    var isValid: Bool {
        switch rerankTarget {
        case .night(let id)?: return work.evenings[id] != nil
        case .stop?: return !newStops.isEmpty
        case nil: return true
        }
    }

    /// Where the item sits right now, e.g. "#3 of 12" or "#2 of 5 in Dinner".
    /// Nil for an item that had no bucket when the sheet opened (a stop just added in Edit
    /// Night): it is only appended to its list, so its index there isn't a rank.
    var currentPositionText: String? {
        guard isValid, originalBucket != nil else { return nil }
        // A stop with no rank is in its category's list too, and isn't one of the "of 5".
        let list = curCategory == nil ? listFor() : listFor().filter { bucketOf($0) != nil }
        guard let i = list.firstIndex(of: curId) else { return nil }
        if let cat = curCategory { return "#\(i + 1) of \(list.count) in \(cat.label)" }
        return "#\(i + 1) of \(list.count)"
    }

    /// Stop scores in `work` are shown only once enough stops are ranked.
    var stopScoresVisible: Bool { scoresAreVisible(rankedCount: rankedStopCount(work)) }

    /// The item being ranked. Empty when a stop session has no stop (a re-rank of a stop that was
    /// deleted): views gate on `isValid`, but nothing here traps if one doesn't.
    var curId: String {
        guard stage == "venue" else { return eveningId }
        return newStops.indices.contains(stopIdx) ? newStops[stopIdx].id : ""
    }
    var curCategory: Category? {
        guard stage == "venue", newStops.indices.contains(stopIdx) else { return nil }
        return newStops[stopIdx].category
    }
    var curName: String {
        stage == "venue" ? (work.items[curId]?.name ?? "") : flowTitle
    }

    var progress: (done: Int, total: Int) {
        let total = newStops.count + 1
        let done = stage == "venue" ? stopIdx : newStops.count
        return (done, total)
    }

    var canRankEveryStop: Bool { oneTake && mode == "eveningTriage" && !newStops.isEmpty }

    /// "Rank every stop": leaves the one take for the full ranking, stop by stop, then the night.
    /// Only before a take is given (or after undoing it), so there is nothing to put back.
    func rankEveryStop() {
        guard canRankEveryStop else { return }
        oneTake = false
        stopIdx = 0
        stage = "venue"
        mode = "triage"
    }

    /// The take picked on the card for the stop being ranked, if any.
    var curStopTake: Bucket? { stage == "venue" ? stopTakes[curId] : nil }

    /// What the night's take does to its stops: "Its stops get the same take, except Dante (Not great)."
    var sameTakeNote: String? {
        guard oneTake, !newStops.isEmpty else { return nil }
        let one = newStops.count == 1
        let own = newStops.compactMap { stop -> String? in
            guard let take = stopTakes[stop.id], let name = work.items[stop.id]?.name else { return nil }
            return "\(name) (\(band(for: take).label))"
        }
        guard let last = own.last else { return one ? "Its stop gets the same take." : "Its stops get the same take." }
        let names = own.count == 1 ? last : "\(own.dropLast().joined(separator: ", ")) and \(last)"
        if own.count == newStops.count {
            return one ? "Its stop keeps its own take: \(names)." : "Its stops keep their own takes: \(names)."
        }
        return "Its stops get the same take, except \(names)."
    }

    private func listFor() -> [String] {
        if stage == "venue" { return curCategory.flatMap { work.catRanks[$0] } ?? [] }
        return work.eveningRank
    }
    private func setList(_ list: [String]) {
        if stage == "venue" {
            if let category = curCategory { work.catRanks[category] = list }
        }
        else { work.eveningRank = list }
    }
    private func bucketOf(_ id: String) -> Bucket? {
        stage == "venue" ? work.items[id]?.bucket : work.eveningBucket[id]
    }
    private func setBucket(_ id: String, _ bucket: Bucket?) {
        if stage == "venue" { work.items[id]?.bucket = bucket }
        else { work.eveningBucket[id] = bucket }
    }

    /// The current list's ranked ids as engine items, in their saved order.
    /// Never regroups by bucket: the engine only opens a slot for the new id, so
    /// every existing id keeps its relative order. Ids without a bucket are left
    /// out of the engine and keep their place in the list on write-back.
    /// The current id stays in if it is already ranked, so `allowRerank` decides what happens.
    private func rankedItems() -> [RankedItem] {
        let list = listFor()
        listBeforeSearch = list
        return list.compactMap { id in bucketOf(id).map { RankedItem(id: id, bucket: $0) } }
    }

    /// Never once it's finished: the night is saved by then.
    var canUndo: Bool { !finished && (ranker?.canUndo ?? engine?.canUndo ?? false) }

    /// The X. Not once ranking has finished: the night is saved, while the last climb is still on
    /// screen or its photos are being prepared, and going back to rank it again saved it twice.
    var canLeave: Bool { !finished }

    func beginSearch(_ bucket: Bucket) {
        if ranker != nil {
            logGut(bucket)
            return
        }
        // A past night's stop, backed out of and given another take.
        if oneTake, stage == "venue" {
            stopTakes[curId] = bucket
            placeNextStop()
            return
        }
        let perf = PerfSignpost.begin("rank.begin")
        defer { PerfSignpost.end(perf) }
        // Read the list before writing the new bucket, so an already-ranked id
        // is seen in its old bucket.
        let current = rankedItems()
        bucketBeforeSearch = bucketOf(curId)
        setBucket(curId, bucket)
        var e = RankingEngine(items: current, config: oneTake ? engineConfig.forImportedNight : engineConfig)
        let step = e.beginInsert(id: curId, bucket: bucket)
        engine = e
        handle(step)
    }

    func answerCompare(newIsBetter: Bool) {
        if ranker != nil {
            updateLog { $0.choose(newIsBetter: newIsBetter) }
            return
        }
        // Timed after the guard, so a stray tap with no comparison open logs nothing.
        guard var e = engine else { return }
        let perf = PerfSignpost.begin("rank.answer")
        defer { PerfSignpost.end(perf) }
        let step = newIsBetter ? e.newIsBetter() : e.opponentIsBetter()
        engine = e
        handle(step)
    }

    func skipCompare() {
        if ranker != nil {
            updateLog { $0.skip() }
            return
        }
        guard var e = engine else { return }
        let perf = PerfSignpost.begin("rank.answer")
        defer { PerfSignpost.end(perf) }
        let step = e.skip()
        engine = e
        handle(step)
    }

    func tooTough() {
        if ranker != nil {
            updateLog { $0.tooTough() }
            return
        }
        guard var e = engine else { return }
        let perf = PerfSignpost.begin("rank.answer")
        defer { PerfSignpost.end(perf) }
        let step = e.tooTough()
        engine = e
        handle(step)
    }

    func undoCompare() {
        if ranker != nil {
            guard !finished else { return }
            climbs = []
            updateLog { $0.undo() }
            return
        }
        guard var e = engine else { return }
        let step = e.undo()
        engine = e
        if let step = step {
            handle(step)
            return
        }
        // Nothing left to undo: back out to triage for this item. A new item is not
        // in the list and goes back to no bucket; an already-ranked one (rerank)
        // gets its old bucket back, matching the position it still holds.
        engine = nil
        setBucket(curId, listFor().contains(curId) ? bucketBeforeSearch : nil)
        mode = stage == "venue" ? "triage" : "eveningTriage"
        revision += 1
    }

    private func handle(_ step: RankStep) {
        switch step {
        case .needsChoice:
            mode = "compare"
            revision += 1
        case .placed:
            writeBack()
            if oneTake, stage == "venue" { stopQuestionsLeft -= engine?.answerCount ?? 0 }
            engine = nil
            revision += 1
            advance()
        }
    }

    /// Copies the engine's order and buckets into the working database.
    private func writeBack() {
        guard let e = engine else { return }
        setList(RankingEngine.mergeRanked(into: listBeforeSearch, ranked: e.items.map { $0.id }, newId: curId))
        for it in e.items { setBucket(it.id, it.bucket) }
    }

    private func advance() {
        // A re-rank places one item and is done; the caller saves `work`.
        if rerankTarget != nil {
            finished = true
            return
        }
        if oneTake {
            if stage == "venue" {
                stopIdx += 1
            } else {
                stopIdx = 0
                stopQuestionsLeft = engineConfig.maxStopComparisonsPerImportedNight
            }
            placeNextStop()
            return
        }
        if stage == "venue" {
            if stopIdx < newStops.count - 1 {
                stopIdx += 1
                mode = "triage"
            } else {
                let cfg = RankingConfig.standard
                agg = aggregateFor(eveningId, work, config: cfg)
                seedBucket = agg >= cfg.lovedLow ? .loved : (agg >= cfg.fineLow ? .fine : .meh)
                stage = "evening"
                mode = "eveningTriage"
            }
        } else {
            finish()
        }
    }

    // MARK: The capped log flow

    /// A gut take on a stop (or a night with no stops), or a new band for the night.
    /// "Change" on a stop's gut card: another place, of any kind, for the stop on screen. It keeps its id,
    /// time and photos. Nil spot: a typed name no lookup could place.
    func changePlace(of id: String, to place: ImportPlace) {
        guard let r = ranker, case .gut = r.step, work.items[id] != nil else { return }
        let real = !(place.latitude == 0 && place.longitude == 0)
        work.items[id]?.name = place.name
        work.items[id]?.category = place.category
        work.items[id]?.subtype = place.subtype
        work.items[id]?.area = place.area
        work.items[id]?.price = nil
        work.items[id]?.latitude = real ? place.latitude : nil
        work.items[id]?.longitude = real ? place.longitude : nil
        if let i = newStops.firstIndex(where: { $0.id == id }) { newStops[i].category = place.category }
        ranker?.changeKind(of: id, to: place.category)
        revision += 1
    }

    func logGut(_ bucket: Bucket) {
        guard let r = ranker else { return }
        switch r.step {
        case .gut, .nightGut: updateLog { $0.gut(bucket) }
        case .night: updateLog { $0.changeNightBand(bucket) }
        default: return
        }
    }

    /// Applies one answer, queues a climb for every stop it placed, and finishes once done.
    private func updateLog(_ change: (inout LogRanker) -> Void) {
        guard var r = ranker, !finished else { return }
        let before = r.placements.count
        change(&r)
        ranker = r
        if r.placements.count > before {
            let new = Array(r.placements[before...])
            for (i, p) in new.enumerated() where RankFunCopy.showsClimb(p, firstLog: r.isFirstLog) {
                climbs.append(climbInfo(p, r, notYetPlaced: Set(new[(i + 1)...].map(\.stopId))))
            }
        }
        syncStageFromLog(r.step)
        revision += 1
        if r.isDone { finishLog() }
    }

    /// Keeps `stage` / `mode` meaningful for code that still reads them.
    private func syncStageFromLog(_ step: LogRankStep) {
        switch step {
        case .gut: stage = "venue"; mode = "triage"
        case .showdown, .compare: stage = "venue"; mode = "compare"
        case .nightGut: stage = "evening"; mode = "eveningTriage"
        case .night: stage = "evening"; mode = "compare"
        case .done: stage = "evening"
        }
    }

    /// `notYetPlaced`: stops the same answer placed after this one. Their own climbs come next, so
    /// they aren't in this one's list yet: `p.index` is from before they were.
    private func climbInfo(_ p: SpotPlacement, _ r: LogRanker, notYetPlaced: Set<String> = []) -> ClimbInfo {
        let list = (r.lists[p.category] ?? []).filter { !notYetPlaced.contains($0.id) }
        let tonight = Set(r.stops.map(\.id))
        let window = p.estimated ? 1 : 2
        var start = max(0, p.index - window)
        let size = p.estimated ? 3 : 5
        start = max(0, min(start, list.count - size))
        let rows = list.indices.filter { $0 >= start && $0 < start + size }.map { i in
            ClimbInfo.Row(id: list[i].id, position: i + 1, name: work.items[list[i].id]?.name ?? "",
                          category: p.category, bucket: list[i].bucket,
                          isNew: list[i].id == p.stopId, tonight: tonight.contains(list[i].id))
        }
        let below = list.indices.filter { $0 > p.index }.prefix(2).map { work.items[list[$0].id]?.name ?? "" }
        let i = r.stops.firstIndex { $0.id == p.stopId } ?? 0
        let next = i + 1 < r.stops.count ? work.items[r.stops[i + 1].id]?.name : nil
        return ClimbInfo(name: work.items[p.stopId]?.name ?? "", placement: p, rows: rows,
                         beatLine: RankFunCopy.beatLine(Array(below)), nextName: next)
    }

    /// The climb on screen moved on (by itself after about 1.2 s, or a tap).
    func climbShown() {
        if !climbs.isEmpty { climbs.removeFirst() }
    }

    /// Writes the log flow's lists and bands into `work`, then builds the reveal.
    private func finishLog() {
        guard let r = ranker else { return }
        for c in Category.allCases {
            guard let ranked = r.lists[c] else { continue }
            work.catRanks[c] = mergeRankedOrder(into: work.catRanks[c] ?? [], ranked: ranked.map(\.id))
        }
        for (id, b) in r.bands { work.items[id]?.bucket = b }
        work.eveningRank = mergeRankedOrder(into: work.eveningRank, ranked: r.nights.map(\.id))
        work.eveningBucket[eveningId] = r.night?.bucket ?? r.nightBand ?? .fine
        agg = r.stopAverageScore ?? 0
        finish()
    }

    /// Tonight's spots as they stand after the whole log, best rank first.
    private func revealSpots(_ r: LogRanker) -> [RevealSpot] {
        let spots = r.stops.compactMap { stop -> RevealSpot? in
            guard let placed = r.placement(of: stop.id),
                  let list = r.lists[stop.category],
                  let index = list.firstIndex(where: { $0.id == stop.id }) else { return nil }
            let now = SpotPlacement(stopId: stop.id, category: stop.category, bucket: placed.bucket,
                                    index: index, total: list.count, estimated: placed.estimated,
                                    faceOffs: placed.faceOffs,
                                    firstInList: (listCountsBefore[stop.category] ?? 0) == 0)
            return RevealSpot(id: stop.id, name: work.items[stop.id]?.name ?? "", category: stop.category,
                              placement: now)
        }
        // Best rank first; ties keep route order (a stable sort by position).
        let ordered: [(offset: Int, spot: RevealSpot)] = spots.enumerated().map { (offset: $0.offset, spot: $0.element) }
        let sorted = ordered.sorted { (a: (offset: Int, spot: RevealSpot), b: (offset: Int, spot: RevealSpot)) -> Bool in
            let pa = a.spot.placement.position
            let pb = b.spot.placement.position
            if pa != pb { return pa < pb }
            return a.offset < b.offset
        }
        return sorted.map { $0.spot }
    }

    /// Loads saved photos for the face-off cards (history spots and nights). Never in tests:
    /// only the rank screen calls it, and nights without a server id are skipped without a fetch.
    @MainActor
    func loadPhotos() async {
        let nights = Array(work.evenings.values).filter { $0.id != eveningId }
        let index = await SupabaseAPI.shared.photoIndex(for: nights, db: work, perStop: true)
        var urls: [String: String] = [:]
        for (id, list) in index.byStop { if let first = list.first { urls[id] = first } }
        for (id, list) in index.byNight { if let first = list.first { urls[id] = first } }
        photoURLs = urls
        await readAhead()
    }

    /// The photos most likely to come up next, on the phone before their card is: halving asks about the
    /// middle of a list, then its quarters.
    @MainActor
    private func readAhead() async {
        var lists = [work.eveningRank.filter { $0 != eveningId }]
        for category in Set(newStops.map(\.category)) { lists.append(work.catRanks[category] ?? []) }
        var ids: [String] = []
        for band in [Bucket.loved, .fine] {
            for list in lists {
                let same = list.filter { (work.items[$0]?.bucket ?? work.eveningBucket[$0]) == band }
                for share in [0.5, 0.25, 0.75, 0.125, 0.375, 0] where !same.isEmpty {
                    ids.append(same[min(same.count - 1, Int(Double(same.count) * share))])
                }
            }
        }
        var seen = Set<String>()
        for id in ids where seen.insert(id).inserted {
            guard !finished, !Task.isCancelled else { return }
            if let url = photoURLs[id].flatMap(URL.init(string:)) { _ = try? await PhotoLoader.data(url) }
        }
    }

    /// The face-off's two cards on a past night, with their photos.
    func faceOff() -> (new: RankCardModel, other: RankCardModel)? {
        guard oneTake, mode == "compare", let id = engine?.currentOpponentId, let words = compareCards() else { return nil }
        func stops(_ night: String) -> StopListPreview {
            StopListPreview(stopIds: work.evenings[night]?.stopIds ?? [], items: work.items)
        }
        if stage == "venue" {
            guard let spot = work.items[curId], let other = work.items[id] else { return nil }
            return (RankCardModel(spot: spot, sub: words.newCard.sub, image: stopImages[curId], url: nil),
                    RankCardModel(spot: other, sub: words.oppCard.sub, image: stopImages[id], url: photoURLs[id]))
        }
        let mine = (work.evenings[eveningId]?.stopIds ?? []).lazy.compactMap { self.stopImages[$0] }.first
        return (RankCardModel(title: words.newCard.title, sub: words.newCard.sub, category: nil, image: mine, url: nil,
                              isNight: true, stops: stops(eveningId)),
                RankCardModel(title: words.oppCard.title, sub: words.oppCard.sub, category: nil, image: stopImages[id],
                              url: photoURLs[id], isNight: true, stops: stops(id)))
    }

    /// A past night's stops, from `stopIdx` on, once the night has its place. Each copies the night's
    /// take, or keeps its own. A loved one is compared with your others: in the middle of them, unasked,
    /// your favorite bar came in at #2. The rest go in the middle of their group.
    private func placeNextStop() {
        let take = work.eveningBucket[eveningId] ?? .fine
        stage = "venue"
        while newStops.indices.contains(stopIdx) {
            let bucket = stopTakes[curId] ?? take
            guard bucket == .loved, stopQuestionsLeft > 0, engineConfig.maxComparisonsPerImportedStop > 0 else {
                placeStopInMiddle(curId, bucket: bucket, in: &work)
                stopIdx += 1
                continue
            }
            let current = rankedItems()
            bucketBeforeSearch = nil
            setBucket(curId, bucket)
            var e = RankingEngine(items: current, config: engineConfig.forImportedStop(
                left: stopQuestionsLeft, stops: newStops.count - stopIdx))
            let step = e.beginInsert(id: curId, bucket: bucket)
            engine = e
            // Placed at once, with nothing to compare it with, it goes on to the next stop from there.
            handle(step)
            return
        }
        stage = "evening"
        agg = aggregateFor(eveningId, work)
        finish()
    }

    @Published var finished = false
    var result: RevealResult? = nil

    /// Builds the reveal (scores, position, stop list).
    private func finish() {
        let perf = PerfSignpost.begin("rank.reveal")
        defer { PerfSignpost.end(perf) }
        let cfg = RankingConfig.standard
        let escores = eveningScoresFor(work, config: cfg)
        let pos = (work.eveningRank.firstIndex(of: eveningId) ?? 0) + 1
        let stopScores = venueScoresFor(work, config: cfg)
        let stopIds = work.evenings[eveningId]?.stopIds ?? []
        let stops = revealStops(stopIds: stopIds, items: work.items, highlights: work.highlights, scores: stopScores)
        result = RevealResult(nightScore: escores[eveningId] ?? 0, position: pos, total: work.eveningRank.count,
                               aggregate: agg, stops: stops, person: flowPerson, title: flowTitle,
                               bucket: work.eveningBucket[eveningId],
                               showNightScore: scoresAreVisible(rankedCount: rankedNightCount(work), config: cfg),
                               showStopScores: scoresAreVisible(rankedCount: rankedStopCount(work), config: cfg),
                               climb: revealClimb(eveningRank: work.eveningRank, newId: eveningId,
                                                  titles: work.evenings.mapValues(\.title)),
                               date: work.evenings[eveningId]?.date ?? "",
                               nightId: eveningId,
                               rankedNights: rankedNightCount(work))
        if let r = ranker {
            result?.spots = revealSpots(r)
            result?.taps = r.taps
            result?.anyEstimated = r.anyEstimated
            result?.stopCount = r.stops.count
            result?.isFirstLog = r.isFirstLog
            // Weeks in a row with a night out. Only nights out count (Noah, Dec 19 2026).
            result?.streakWeeks = recapWeekStreak(nightDates: work.evenings.values.map(\.date), weekEnd: flowDate)
        }
        finished = true
    }

    func compareCards() -> (newCard: CardData, oppCard: CardData)? {
        if let r = ranker {
            switch r.step {
            case .compare(let i, let opp):
                guard r.stops.indices.contains(i), let v = work.items[r.stops[i].id], work.items[opp] != nil else { return nil }
                return (CardData(title: v.name, sub: v.category.label, isNight: false, stops: []),
                        CardData(title: work.items[opp]?.name ?? "", sub: subForVenue(opp), isNight: false, stops: []))
            case .showdown(let newId, let opp):
                guard let a = work.items[newId], let b = work.items[opp] else { return nil }
                return (CardData(title: a.name, sub: a.category.label, isNight: false, stops: []),
                        CardData(title: b.name, sub: b.category.label, isNight: false, stops: []))
            case .night(let opp):
                guard let oe = work.evenings[opp] else { return nil }
                return (CardData(title: flowTitle, sub: nightCardSub(eveningId), isNight: true, stops: stopsSummary(eveningId)),
                        CardData(title: oe.title, sub: nightCardSub(opp), isNight: true, stops: stopsSummary(opp)))
            default:
                return nil
            }
        }
        guard mode == "compare", let oppId = engine?.currentOpponentId else { return nil }
        let newCard: CardData
        let oppCard: CardData
        if stage == "venue" {
            guard let category = curCategory, let ov = work.items[oppId] else { return nil }
            newCard = CardData(title: curName, sub: category.label, isNight: false, stops: [])
            oppCard = CardData(title: ov.name, sub: subForVenue(oppId), isNight: false, stops: [])
        } else {
            guard let oe = work.evenings[oppId] else { return nil }
            newCard = CardData(title: flowTitle, sub: nightCardSub(eveningId), isNight: true, stops: stopsSummary(eveningId))
            oppCard = CardData(title: oe.title, sub: nightCardSub(oppId), isNight: true, stops: stopsSummary(oppId))
        }
        return (newCard, oppCard)
    }

    /// "Dec 6, 2026 · with Sam" under a night on the compare card. The person is optional.
    private func nightCardSub(_ id: String) -> String {
        guard let ev = work.evenings[id] else { return "" }
        return revealSubtitle(dateLabel: ev.date.isEmpty ? "" : formatDateLabelLong(ev.date), person: ev.person)
    }

    private func subForVenue(_ id: String) -> String {
        guard let v = work.items[id] else { return "" }
        if let ev = work.evenings[v.eveningId] { return ev.title }
        return v.category.label
    }

    private func stopsSummary(_ eveningId: String) -> [(name: String, category: Category, highlight: Bool)] {
        stopSummaryLines(stopIds: work.evenings[eveningId]?.stopIds ?? [],
                         items: work.items, highlights: work.highlights)
    }
}

// `revealStops`, `stopSummaryLines` and `aggregateFor` live in LoreCore (RankSessionHelpers.swift).
