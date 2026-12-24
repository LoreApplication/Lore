import Foundation

// "I was there" on the route of a shared night: a friend's stop you weren't logged at goes on your
// own night, right from its row. The pure part: which rows offer it, the stop it makes and where
// that stop lands, and how the route looks once your night has changed on this phone (the server's
// copy of the route is only read when the page opens). Your night only: nothing here says anything
// about a friend's.

public enum RouteWereYouThere {
    // MARK: Words

    /// The same button as Activity's "Were you there?".
    public static let button = ActivityPromptCopy.buttons(.wereYouThere)?.yes ?? "I was there"
    public static let edit = "Edit"
    public static let undo = "Undo"

    /// VoiceOver: "I was there, Von Bar".
    public static func spoken(_ action: String, place: String) -> String { "\(action), \(place)" }
    /// Said by VoiceOver once it's on.
    public static func added(place: String) -> String { "\(place) is on your night." }
    public static func failed(place: String) -> String { "Couldn\u{2019}t add \(place). Try again." }

    // MARK: Which rows

    /// Whether a stop's row offers "I was there": one you weren't at, that isn't on your night
    /// already (`mine`, whatever the time), when it could be saved. Never a private place: you
    /// can't see where it was.
    public static func offers(_ stop: OverlapStop, on display: SharedNightDisplay, mine: [Venue],
                              canSave: Bool) -> Bool {
        guard canSave, !display.isMine(stop), !stop.isOnMyNight,
              !stop.isPrivatePlace, !PrivatePlace.isPrivate(subtype: stop.subtype),
              !stop.peopleIds.isEmpty,
              !stop.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !mine.contains { samePlace($0, stop) }
    }

    // MARK: Your copy of it

    /// Your own stop for a friend's: its place, kind and time. Not ranked.
    public static func stop(from stop: OverlapStop, id: String) -> UnsavedStop {
        let at = PrivatePlace.coordinates(subtype: stop.subtype, latitude: stop.latitude, longitude: stop.longitude)
        return UnsavedStop(id: id, name: stop.name, category: stop.category, subtype: stop.subtype, area: stop.area,
                           timeMinutes: stop.timeMinutes, latitude: at.latitude, longitude: at.longitude)
    }

    /// `db` with the stop on the night, in its place by time, and not ranked: last in its kind's list,
    /// where a stop with no rank loads too, so no other stop's place moves. Nil if the night isn't
    /// there or the stop already is.
    public static func adding(_ stop: UnsavedStop, to nightId: String, in db: AppDatabase) -> AppDatabase? {
        guard let night = db.evenings[nightId], db.items[stop.id] == nil else { return nil }
        var next = db
        next.items[stop.id] = stop.venue(nightId: nightId, bucket: nil)
        next.catRanks[stop.category, default: []].append(stop.id)
        next.evenings[nightId]?.stopIds.insert(stop.id, at: place(of: stop.timeMinutes, among: night.stopIds, in: db))
        return next
    }

    /// `db` without the stop, as it was before `adding`.
    public static func removing(_ stopId: String, from nightId: String, in db: AppDatabase) -> AppDatabase {
        guard let v = db.items[stopId] else { return db }
        var next = db
        next.items[stopId] = nil
        next.catRanks[v.category]?.removeAll { $0 == stopId }
        next.highlights.remove(stopId)
        next.evenings[nightId]?.stopIds.removeAll { $0 == stopId }
        return next
    }

    /// Whether Undo may still take the stop off: only while it's as the tap left it. Ranked, or with
    /// photos, it's more than a tap, and Edit night removes it.
    public static func canUndo(_ stop: Venue?, hasPhotos: Bool) -> Bool {
        guard let stop else { return false }
        return stop.bucket == nil && !hasPhotos
    }

    /// Before the first stop later in the night, else last. After midnight is late that night.
    static func place(of time: Int?, among stopIds: [String], in db: AppDatabase) -> Int {
        guard let time else { return stopIds.count }
        let key = nightTimelineKey(time)
        return stopIds.firstIndex { id in
            guard let t = db.items[id]?.timeMinutes else { return false }
            return nightTimelineKey(t) > key
        } ?? stopIds.count
    }

    // MARK: The same place

    static func samePlace(_ v: Venue, _ stop: OverlapStop) -> Bool {
        ActivityPrompts.samePlace(PromptPlace(name: v.name, latitude: v.latitude, longitude: v.longitude),
                                  PromptPlace(name: stop.name, latitude: stop.latitude, longitude: stop.longitude))
    }

    /// The same place within 90 minutes: what the server links as one stop.
    static func sameVisit(_ v: Venue, _ stop: OverlapStop) -> Bool {
        guard samePlace(v, stop) else { return false }
        guard let a = v.timeMinutes, let b = stop.timeMinutes else { return true }
        return abs(nightTimelineKey(a) - nightTimelineKey(b)) <= 90
    }
}

public extension SharedNightDisplay {
    /// The route with your own stops as they are on this phone now (`mine`): one you just added is a
    /// stop you were at, one you took off isn't, and one you moved is at its new time.
    ///
    /// `seen` are the ids of your stops this page has shown: a stop of yours that is in neither
    /// `mine` nor `seen` came from another phone, and stays. `added` says which row each stop added
    /// here came from (your stop's id to the row's). A friend's own row for a stop you have too
    /// joins yours, as it does when the server links them.
    func following(_ mine: [Venue], seen: Set<String> = [], added: [String: String] = [:]) -> SharedNightDisplay {
        guard !mine.isEmpty || !seen.isEmpty else { return self }
        let gone = Set(seen.map { $0.lowercased() }).subtracting(mine.map { $0.id.lowercased() })
        var left = mine
        var claimed: [Int: Venue] = [:]
        func claim(_ index: Int, where match: (Venue) -> Bool) {
            guard claimed[index] == nil, let i = left.firstIndex(where: match) else { return }
            claimed[index] = left.remove(at: i)
        }
        // By id first, so a place you went to twice can't be matched the wrong way round.
        for (i, stop) in stops.enumerated() where isMine(stop) {
            guard let own = stop.myStopId?.lowercased() else { continue }
            claim(i) { $0.id.lowercased() == own }
        }
        for (i, stop) in stops.enumerated() { claim(i) { added[$0.id] == stop.id } }
        for (i, stop) in stops.enumerated() where stop.myStopId == nil && (isMine(stop) || !stop.isPrivatePlace) {
            claim(i) { RouteWereYouThere.sameVisit($0, stop) }
        }

        var out: [OverlapStop] = []
        for (i, stop) in stops.enumerated() {
            var s = stop
            if let v = claimed[i] {
                s.name = v.name
                s.category = v.category
                s.subtype = v.subtype
                s.timeMinutes = v.timeMinutes ?? s.timeMinutes
                s.isOnMyNight = true
                s.myStopId = v.id
                if !s.peopleIds.contains(meId) { s.peopleIds.append(meId) }
            } else if isMine(stop), let own = stop.myStopId?.lowercased(), gone.contains(own) {
                s.peopleIds.removeAll { $0 == meId }
                guard !s.peopleIds.isEmpty else { continue }
                s.isOnMyNight = false
                s.myStopId = nil
                if s.isPrivatePlace {
                    // Not there after all: it hides itself, as it does for anyone who wasn't.
                    s.name = privatePlaceLabel(area: s.area)
                    s.area = nil
                    s.peopleIds = []
                }
            }
            out.append(s)
        }
        // A friend's own row for a place you were at around the same time is the same stop.
        for v in claimed.values {
            guard let at = out.firstIndex(where: { $0.myStopId == v.id }) else { continue }
            let twins = out.indices.filter {
                $0 != at && out[$0].myStopId == nil && !out[$0].isPrivatePlace && !out[$0].peopleIds.contains(meId)
                    && RouteWereYouThere.sameVisit(v, out[$0])
            }
            var here = out[at].peopleIds
            for t in twins {
                for person in out[t].peopleIds where !here.contains(person) { here.append(person) }
            }
            out[at].peopleIds = here
            for t in twins.reversed() { out.remove(at: t) }
        }
        // Yours alone: added on Edit night, or not on the server yet.
        for v in left {
            let isPrivate = PrivatePlace.isPrivate(subtype: v.subtype)
            out.append(OverlapStop(id: v.id, name: v.name, category: v.category, area: v.area,
                                   timeMinutes: v.timeMinutes, peopleIds: [meId], addedBy: meId,
                                   isPrivatePlace: isPrivate, privateKind: isPrivate ? "Private place" : nil,
                                   isOnMyNight: true, subtype: v.subtype, latitude: v.latitude,
                                   longitude: v.longitude, myStopId: v.id))
        }
        let ordered = out.enumerated().sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes ?? 20 * 60)
            let kb = nightTimelineKey(b.element.timeMinutes ?? 20 * 60)
            return ka == kb ? a.offset < b.offset : ka < kb
        }.map(\.element)
        return SharedNightDisplay(meId: meId, title: title, date: date, people: people,
                                  anonymousCount: anonymousCount, stops: ordered)
    }
}
