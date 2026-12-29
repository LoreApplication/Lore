import Foundation

// A queued Edit Night save that would overwrite a change made on another device.
//
// The server has no version column on nights or stops, so the check compares contents. An edit kept
// in the outbox remembers the night as it was before the first unsent edit (`editBase`) and every
// version this phone has tried to send since (`editSentVersions`). Just before the edit is sent, the
// server's night is read. A field it has that is neither what the edit started from, nor something
// this phone sent (a try whose reply was lost), nor what is about to be sent, was changed elsewhere:
// the edit is held (`editConflict`) until the person chooses.
//
// Ranks, scores, photos and tags aren't compared: an edit doesn't write them this way.

// MARK: - What is compared

/// The parts of a night an Edit Night save writes.
public struct NightEditSnapshot: Codable, Equatable, Sendable {
    public struct Stop: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var category: String
        public var subtype: String?
        public var area: String?
        public var highlight: Bool
        public var timeMinutes: Int?
        public var leftMinutes: Int?

        public init(id: String, name: String, category: String, subtype: String? = nil, area: String? = nil,
                    highlight: Bool = false, timeMinutes: Int? = nil, leftMinutes: Int? = nil) {
            self.id = id.lowercased()
            self.name = name
            self.category = category
            self.subtype = subtype
            self.area = area
            self.highlight = highlight
            self.timeMinutes = timeMinutes
            self.leftMinutes = leftMinutes
        }
    }

    public var title: String
    public var person: String
    public var date: String
    /// In timeline order.
    public var stops: [Stop]

    public init(title: String, person: String, date: String, stops: [Stop]) {
        self.title = singleLineText(title)
        self.person = singleLineText(person)
        self.date = date
        self.stops = stops
    }

    /// The night `nightId` as it stands in `db`, or nil if it isn't there. Stops whose id only
    /// exists on this phone are left out: the server never has them.
    public init?(nightId: String, in db: AppDatabase) {
        guard let ev = db.evenings[nightId] else { return nil }
        self.init(title: ev.title, person: ev.person, date: ev.date, stops: ev.stopIds.compactMap { sid in
            guard UUID(uuidString: sid) != nil, let v = db.items[sid] else { return nil }
            return Stop(id: sid, name: v.name, category: v.category.rawValue, subtype: v.subtype, area: v.area,
                        highlight: db.highlights.contains(sid), timeMinutes: v.timeMinutes, leftMinutes: v.leftMinutes)
        })
    }

    /// Puts this version of the night over `db`'s: its words, and its stops. Stops it doesn't have
    /// go, out of their rankings too. A stop `db` never had comes in unranked, until the next load.
    /// Changes nothing for a night `db` doesn't have.
    public func apply(nightId: String, to db: inout AppDatabase) {
        guard let ev = db.evenings[nightId] else { return }
        let byId = Dictionary(stops.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var localIds: [String: String] = [:]
        for sid in ev.stopIds {
            if byId[sid.lowercased()] != nil {
                localIds[sid.lowercased()] = sid
            } else {
                if let v = db.items[sid] { db.catRanks[v.category]?.removeAll { $0 == sid } }
                db.items[sid] = nil
                db.highlights.remove(sid)
            }
        }
        var order: [String] = []
        for s in stops {
            let sid = localIds[s.id] ?? s.id
            let category = Category(rawValue: s.category) ?? .other
            if var v = db.items[sid] {
                if v.category != category { db.catRanks[v.category]?.removeAll { $0 == sid } }
                // Another place: its map spot isn't in here, and this one is the old place's. It
                // comes with the next load.
                if v.name != s.name { (v.latitude, v.longitude) = (nil, nil) }
                v.name = s.name
                v.category = category
                v.subtype = s.subtype
                v.area = s.area
                v.timeMinutes = s.timeMinutes
                v.leftMinutes = s.leftMinutes
                db.items[sid] = v
            } else {
                db.items[sid] = Venue(id: sid, name: s.name, category: category, eveningId: nightId, bucket: nil,
                                      subtype: s.subtype, area: s.area, price: nil, timeMinutes: s.timeMinutes,
                                      latitude: nil, longitude: nil, leftMinutes: s.leftMinutes)
            }
            if s.highlight { db.highlights.insert(sid) } else { db.highlights.remove(sid) }
            order.append(sid)
        }
        db.evenings[nightId]?.title = title
        db.evenings[nightId]?.person = person
        db.evenings[nightId]?.date = date
        db.evenings[nightId]?.stopIds = order
    }
}

// MARK: - The decision

/// What to do with a queued edit, given what the server has now.
public enum QueuedEditDecision: Equatable, Sendable {
    case send
    case hold
}

/// The person's answer to a held edit.
public enum EditConflictChoice: Equatable, Sendable {
    /// Send this phone's edit over the newer version.
    case keepMine
    /// Drop this phone's edit and keep what the server has.
    case keepNewer
}

public enum EditConflict {
    /// Whether sending `mine` would overwrite a change made elsewhere.
    ///
    /// With no `base` (an edit kept by an older version of the app, or one made before the night's
    /// first save landed) or no `server` night (it was deleted) there is nothing to compare, and the
    /// edit goes as it always has.
    ///
    /// A stop the server has that this phone never knew is not a conflict: it is kept
    /// (`stopOrder(mine:server:removed:)`). `stopsMayBeMissing`: the night's first save left stops
    /// behind, so one the server lacks was not necessarily deleted elsewhere.
    public static func decide(base: NightEditSnapshot?, sent: [NightEditSnapshot], mine: NightEditSnapshot,
                              server: NightEditSnapshot?, stopsMayBeMissing: Bool = false) -> QueuedEditDecision {
        guard let base, let server else { return .send }
        // Every version of the night this phone knows about.
        let known = [base, mine] + sent

        func changed<T: Equatable>(_ value: (NightEditSnapshot) -> T) -> Bool {
            let theirs = value(server)
            return !known.contains { value($0) == theirs }
        }
        if changed({ $0.title }) || changed({ $0.person }) || changed({ $0.date }) { return .hold }

        func stop(_ id: String, _ s: NightEditSnapshot) -> NightEditSnapshot.Stop? { s.stops.first { $0.id == id } }

        for started in base.stops {
            let id = started.id
            let versions = known.map { stop(id, $0) }
            guard let theirs = stop(id, server) else {
                // Deleted elsewhere. Fine if this phone deleted it too; sending would bring it back.
                if !stopsMayBeMissing && versions.allSatisfy({ $0 != nil }) { return .hold }
                continue
            }
            // Changed elsewhere, whether this edit keeps the stop (it would be patched back) or
            // removes it (it would be deleted).
            let values = versions.compactMap { $0 }
            func differs<T: Equatable>(_ value: (NightEditSnapshot.Stop) -> T) -> Bool {
                let t = value(theirs)
                return !values.contains { value($0) == t }
            }
            if differs({ $0.name }) || differs({ $0.category }) || differs({ $0.subtype }) || differs({ $0.area })
                || differs({ $0.highlight }) || differs({ $0.timeMinutes }) { return .hold }
            // None there can also mean a server that doesn't keep it yet, so only another time counts.
            if theirs.leftMinutes != nil, differs({ $0.leftMinutes }) { return .hold }
        }

        // The order of the stops everyone has.
        let common = Set(base.stops.map(\.id))
            .intersection(server.stops.map(\.id))
            .intersection(mine.stops.map(\.id))
        if changed({ s in s.stops.map(\.id).filter(common.contains) }) { return .hold }
        return .send
    }

    /// The stop ids to send, in order: this phone's, with each stop only the server has (added on
    /// another device, or by a friend) kept after the stop it followed there. Only a stop in
    /// `removed` is left out, and so deleted.
    public static func stopOrder(mine: [String], server: [String], removed: Set<String>) -> [String] {
        let have = Set(mine.map { $0.lowercased() })
        let gone = Set(removed.map { $0.lowercased() })
        var order = mine
        var before: String? = nil
        for sid in server {
            let key = sid.lowercased()
            if have.contains(key) {
                before = key
            } else if !gone.contains(key) {
                let at = before.flatMap { b in order.firstIndex { $0.lowercased() == b } }.map { $0 + 1 } ?? 0
                order.insert(sid, at: at)
                before = key
            }
        }
        return order
    }
}
