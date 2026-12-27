import Foundation

// Pure helpers behind the ranking flow. `RankSession` itself (an ObservableObject that also
// holds UIKit photos) stays in the app, in LoreApp/RankSession.swift.

public struct RevealStopInfo {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let score: Double?
    public let highlight: Bool
    public let bucket: Bucket?
    /// Minutes since midnight on the night's timeline, when the stop has a time (the share card's
    /// route and captions).
    public let timeMinutes: Int?

    public init(name: String, category: Category, subtype: String?, score: Double?,
                highlight: Bool, bucket: Bucket?, timeMinutes: Int? = nil) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.score = score
        self.highlight = highlight
        self.bucket = bucket
        self.timeMinutes = timeMinutes
    }
}

/// Stops to show at the end of ranking. A night can still name a stop that was removed;
/// those ids are skipped instead of crashing.
public func revealStops(stopIds: [String], items: [String: Venue], highlights: Set<String>,
                        scores: [String: Double]) -> [RevealStopInfo] {
    stopIds.compactMap { sid in
        guard let v = items[sid] else { return nil }
        return RevealStopInfo(name: v.name, category: v.category, subtype: v.subtype,
                               score: scores[sid], highlight: highlights.contains(sid),
                               bucket: v.bucket, timeMinutes: v.timeMinutes)
    }
}

/// Names for the compare card. Missing stops are left off the card.
public func stopSummaryLines(stopIds: [String], items: [String: Venue],
                             highlights: Set<String>) -> [(name: String, category: Category, highlight: Bool)] {
    stopIds.compactMap { sid in
        guard let v = items[sid] else { return nil }
        return (v.name, v.category, highlights.contains(sid))
    }
}

/// The stops listed on a night's face-off card: the first few names in the order they happened,
/// then how many are left ("+2 more"). Missing and unnamed stops are skipped. A night with none
/// has no names and no "more" line, so the card draws nothing for it.
public struct StopListPreview: Equatable {
    public let names: [String]
    public let hidden: Int

    public var moreLine: String? { hidden > 0 ? "+\(hidden) more" : nil }

    /// Every line, top to bottom.
    public var lines: [String] { names + [moreLine].compactMap { $0 } }

    public static let empty = StopListPreview(names: [], hidden: 0)

    public init(names: [String], hidden: Int) {
        self.names = names
        self.hidden = hidden
    }

    public init(stopIds: [String], items: [String: Venue], limit: Int = 3) {
        let all = stopSummaryLines(stopIds: stopIds, items: items, highlights: [])
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let shown = max(0, limit)
        self.init(names: Array(all.prefix(shown)), hidden: max(0, all.count - shown))
    }

    /// One row of the route drawn beside the names: a dot, joined to its neighbours by a line.
    public struct RouteRow: Equatable {
        public let text: String
        /// The "+N more" row, which gets a hollow dot.
        public let isMore: Bool
        public let lineAbove: Bool
        public let lineBelow: Bool
    }

    /// `lines` with their route. A single stop is a dot with no line.
    public var route: [RouteRow] {
        let all = lines
        return all.enumerated().map { i, text in
            RouteRow(text: text, isMore: i >= names.count, lineAbove: i > 0, lineBelow: i < all.count - 1)
        }
    }
}

/// The line under a face-off card's title. A night's card has none: its stops tell it apart.
public func faceOffSubtitle(_ sub: String, isNight: Bool) -> String? {
    isNight || sub.isEmpty ? nil : sub
}

/// What VoiceOver reads for a face-off card: the title, the line under it when one shows, the stops.
public func faceOffSpokenLabel(title: String, sub: String, isNight: Bool, stops: StopListPreview) -> String {
    ([title, faceOffSubtitle(sub, isNight: isNight) ?? ""] + stops.lines)
        .filter { !$0.isEmpty }.joined(separator: ", ")
}

/// Words on the re-rank sheet (`RerankView`).
/// `firstRank`: the item has no bucket yet, so it's being ranked, not re-ranked.
/// `mustRank`: the sheet Edit Night opens after Save for a stop it just added. It has no close
/// button; the stop gets ranked, or the sheet's "Remove this stop" drops it.
/// `position` is the item's place now ("#3 of 12 in Dinner"); nil when it has none.
public struct RerankCopy: Equatable {
    public let title: String
    public let subtitle: String
    public let hint: String
    /// Tag on the item's card in the comparisons.
    public let newTag: String

    public init(isNight: Bool, firstRank: Bool, mustRank: Bool, position: String?, nightTitle: String) {
        let what = isNight ? "night" : "stop"
        title = firstRank ? "Rank this \(what)" : "Re-rank this \(what)"

        let place = position.map { "Now \($0)" } ?? (firstRank ? "Not ranked yet" : nil)
        let from = isNight || nightTitle.isEmpty ? nil : "from \(nightTitle)"
        let parts = [place, from].compactMap { $0 }
        subtitle = parts.isEmpty ? "Rank this \(what) again" : parts.joined(separator: " · ")

        let pick = "Pick a bucket, then compare it with the others in it."
        if mustRank {
            hint = "\(pick) If you didn't mean to add this stop, remove it below."
        } else if firstRank {
            hint = pick
        } else {
            hint = "\(pick) Close to keep it where it is."
        }

        newTag = firstRank ? "new" : "re-rank"
    }
}

/// Weighted average of a night's stop scores. Starred stops count `highlightWeight`,
/// others `unhighlightedWeight`.
public func aggregateFor(_ eveningId: String, _ work: AppDatabase, config: RankingConfig = .standard) -> Double {
    guard let ev = work.evenings[eveningId] else { return 0 }
    let scores = venueScoresFor(work, config: config)
    return stopAverage(ev, scores: scores, highlights: work.highlights, config: config)
}

/// Ranks a stop without asking anything: it goes in the middle of `bucket` in its category. For a
/// suggested past night, whose stops copy the night's take. Every other stop keeps its order.
public func placeStopInMiddle(_ stopId: String, bucket: Bucket, in db: inout AppDatabase) {
    guard let category = db.items[stopId]?.category else { return }
    let list = (db.catRanks[category] ?? []).filter { $0 != stopId }
    var ranked = list.compactMap { id in db.items[id]?.bucket.map { RankedItem(id: id, bucket: $0) } }
    let (start, end) = RankingEngine.bucketRange(ranked, bucket)
    ranked.insert(RankedItem(id: stopId, bucket: bucket), at: RankingEngine.middleSlot(start, end))
    db.catRanks[category] = RankingEngine.mergeRanked(into: list, ranked: ranked.map(\.id), newId: stopId)
    db.items[stopId]?.bucket = bucket
}

/// A stop's place was changed to one of another category. Its place in the old ranking was against
/// other kinds of places, so it leaves that one. It keeps its take, and goes in the middle of it in
/// the new category; a stop with no take goes last, as unranked stops do. In the same category
/// nothing moves.
public func moveStop(_ stopId: String, to category: Category, in db: inout AppDatabase) {
    guard let stop = db.items[stopId], stop.category != category else { return }
    db.catRanks[stop.category]?.removeAll { $0 == stopId }
    db.items[stopId]?.category = category
    if let bucket = stop.bucket {
        placeStopInMiddle(stopId, bucket: bucket, in: &db)
    } else {
        db.catRanks[category, default: []].append(stopId)
    }
}

// MARK: - Reveal: rank and climb

/// The night the new one moved past, shown under the reveal as "Was #N".
public struct RevealClimb: Equatable {
    /// Title of the night that is now right below the new one.
    public let title: String
    /// Where that night was before the new one went in (the new night's spot now).
    public let wasPosition: Int
    /// Where that night is now.
    public let nowPosition: Int

    public init(title: String, wasPosition: Int, nowPosition: Int) {
        self.title = title
        self.wasPosition = wasPosition
        self.nowPosition = nowPosition
    }
}

/// After a new night goes into `eveningRank` (best first), the night right below it held the
/// new night's position before. Nil when the new night is last (it passed nobody) or missing.
public func revealClimb(eveningRank: [String], newId: String, titles: [String: String]) -> RevealClimb? {
    guard let i = eveningRank.firstIndex(of: newId), i + 1 < eveningRank.count else { return nil }
    let title = (titles[eveningRank[i + 1]] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return RevealClimb(title: title.isEmpty ? "Untitled night" : title, wasPosition: i + 1, nowPosition: i + 2)
}

/// The line under the rank on the reveal. `position` is 1-based.
public func revealHeadline(position: Int, total: Int) -> String {
    if total <= 1 { return "Your first ranked night" }
    if position == 1 { return "Your new best night, out of \(total)" }
    return "#\(position) of your \(total) nights"
}

/// "Dec 6 · with Sam" above the reveal title. Either part is left out when empty.
public func revealSubtitle(dateLabel: String, person: String) -> String {
    let who = person.trimmingCharacters(in: .whitespacesAndNewlines)
    return [dateLabel, who.isEmpty ? "" : "with \(who)"].filter { !$0.isEmpty }.joined(separator: " · ")
}

// MARK: - Who was there

/// "with Sam" for a night's byline, or nil when nobody is named (the person is optional).
public func withLine(_ person: String) -> String? {
    let who = person.trimmingCharacters(in: .whitespacesAndNewlines)
    return who.isEmpty ? nil : "with \(who)"
}

/// The person line a night gets from the friends picked in "Who was there?":
/// "Sam", "Sam and Nia", "Sam, Nia and 2 more". Blank names are skipped.
public func personFromNames(_ names: [String]) -> String {
    let n = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    switch n.count {
    case 0: return ""
    case 1: return n[0]
    case 2: return "\(n[0]) and \(n[1])"
    default: return "\(n[0]), \(n[1]) and \(n.count - 2) more"
    }
}

/// The person saved after "Who was there?": a typed name wins, else the tagged friends' names.
public func resolvedPerson(typed: String, taggedNames: [String]) -> String {
    let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? personFromNames(taggedNames) : t
}
