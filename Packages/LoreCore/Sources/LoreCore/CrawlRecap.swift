import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the morning after, on the crawl's own page.
// Everyone's take, one roll of everyone's photos, and a card to share.
// docs/universe/bar-crawls.md, sections 3 (G6, G7) and 5.8.
//
// Pure: `LocalCrawlStore` applies it (LocalCrawlStore+Recap.swift), and the draft SQL mirrors it
// (0004_crawl_recap.sql).
//
// The rules, each one a test in `CrawlRecapTests`:
//   1. The recap opens when the night is over (`CrawlLiveEngine.isOver`) and goes with the plan,
//      two days after the crawl starts. A crawl that was called off has none.
//   2. It's for the people who were going, and nobody else: not a bar, not someone holding the link.
//   3. A take is a gut and a favorite stop. Someone else's Fine or Meh never leaves `make`: it
//      reads as "added their side" (the rule in NightTakes.swift).
//   4. The crawl's favorite is the stop most people picked, the earlier one on a tie. A name,
//      never a count.
//   5. The roll is photos by stop, then by time, each with whose it is. Thirty each
//      (`CrawlRules.photosEach`) and no more.
//   6. Only your own photo can be taken back. The host can hide one from the roll: it's out of
//      the roll for everyone else, and still its owner's.
//   7. On a bar's crawl, who's in stays private: takes and photos only from the people this
//      viewer may see (`CrawlVisibility`), for whoever set it up too.
//   8. Nothing here writes a night for anyone. The crawl only keeps which night each person
//      saved, by their own taps, so the recap can say whose sides are in (G7).

// MARK: - What can be done

public enum CrawlRecapAction: Equatable, Sendable {
    /// "How was the crawl?": a gut and a favorite stop. A second one replaces the first.
    case give(CrawlTake)
    /// "Add yours": one photo onto the roll, by the person whose it is.
    case addPhoto(CrawlPhoto)
    /// "Take it back": only ever your own.
    case takeBack(photoId: String, by: String)
    /// The host: out of the roll, and still its owner's.
    case hide(photoId: String, by: String)
    /// Someone saved their own night, filled in from the crawl. Theirs, by their own taps.
    case savedNight(personId: String, nightId: String)

    /// Whoever is acting.
    public var actorId: String {
        switch self {
        case .give(let take): return take.personId
        case .addPhoto(let photo): return photo.personId
        case .takeBack(_, let by), .hide(_, let by): return by
        case .savedNight(let personId, _): return personId
        }
    }
}

/// What came of it. A refusal is an answer, not an error.
public enum CrawlRecapOutcome: Equatable, Sendable {
    case done
    /// It was already so: the same take, a photo that's already there or already gone.
    case unchanged
    /// The night isn't over yet, the crawl was called off, or it's gone.
    case notOpen
    /// Not someone who was going.
    case notOnIt
    /// Thirty photos each is as many as the roll takes.
    case rollFull
    /// Someone else's photo to take back, or not the host's to hide.
    case notYours
}

/// What a crawl keeps for its morning after.
public struct CrawlRecapBook: Equatable, Sendable {
    public var photos: [CrawlPhoto]
    public var takes: [CrawlTake]
    public var nights: [CrawlSavedNight]

    public init(photos: [CrawlPhoto] = [], takes: [CrawlTake] = [], nights: [CrawlSavedNight] = []) {
        self.photos = photos
        self.takes = takes
        self.nights = nights
    }
}

public enum CrawlRecapRules {
    public typealias Result = (book: CrawlRecapBook, outcome: CrawlRecapOutcome)

    /// The recap is open: the night is over, the crawl wasn't called off, and it isn't gone yet.
    public static func isOpen(_ plan: CrawlPlan, live: CrawlLiveState?, now: Date) -> Bool {
        !plan.isCancelled && !plan.isGone(now: now) && CrawlLiveEngine.isOver(live, plan: plan, now: now)
    }

    /// How many more photos someone can add. A hidden one is still theirs, and still counts.
    public static func photosLeft(for personId: String, in photos: [CrawlPhoto]) -> Int {
        max(0, CrawlRules.photosEach - photos.filter { crawlSameId($0.personId, personId) }.count)
    }

    /// The stop a photo goes under, from when it was taken: the last bar the plan had the crawl
    /// at by then. Nil (it goes under "Along the way") before the first bar's time, or after the
    /// night was over by the clock. The phone's location is never read.
    public static func stopId(forPhotoAt time: Date, plan: CrawlPlan) -> String? {
        guard let first = plan.stops.first, time >= first.arrivesAt, time < CrawlLiveEngine.endsAt(plan) else { return nil }
        return plan.stops.last { $0.arrivesAt <= time }?.id
    }

    /// One action, applied. A tap that isn't allowed changes nothing, and says why.
    public static func apply(_ action: CrawlRecapAction, to book: CrawlRecapBook, plan: CrawlPlan, roster: CrawlRoster,
                             live: CrawlLiveState?, now: Date) -> Result {
        func answer(_ outcome: CrawlRecapOutcome) -> Result { (book, outcome) }
        guard isOpen(plan, live: live, now: now) else { return answer(.notOpen) }
        func isStop(_ id: String?) -> Bool { id.map { id in plan.stops.contains { $0.id == id } } ?? false }
        var next = book

        switch action {
        case .give(let given):
            guard roster.isGoing(given.personId) else { return answer(.notOnIt) }
            // A favorite is one of the crawl's own bars, or nothing.
            let take = CrawlTake(personId: given.personId, gut: given.gut,
                                 favoriteStopId: isStop(given.favoriteStopId) ? given.favoriteStopId : nil)
            if let at = next.takes.firstIndex(where: { crawlSameId($0.personId, take.personId) }) {
                guard next.takes[at].gut != take.gut || next.takes[at].favoriteStopId != take.favoriteStopId else {
                    return answer(.unchanged)
                }
                next.takes[at] = take
            } else {
                next.takes.append(take)
            }
            return (next, .done)

        case .addPhoto(let added):
            guard roster.isGoing(added.personId) else { return answer(.notOnIt) }
            guard !next.photos.contains(where: { crawlSameId($0.id, added.id) }) else { return answer(.unchanged) }
            guard photosLeft(for: added.personId, in: next.photos) > 0 else { return answer(.rollFull) }
            // Under one of the crawl's own bars, or along the way. Never hidden as it arrives.
            next.photos.append(CrawlPhoto(id: added.id, personId: added.personId, stopId: isStop(added.stopId) ? added.stopId : nil,
                                          takenAt: added.takenAt, ref: added.ref))
            return (next, .done)

        case .takeBack(let photoId, let by):
            guard let at = next.photos.firstIndex(where: { crawlSameId($0.id, photoId) }) else { return answer(.unchanged) }
            guard crawlSameId(next.photos[at].personId, by) else { return answer(.notYours) }
            next.photos.remove(at: at)
            return (next, .done)

        case .hide(let photoId, let by):
            guard crawlSameId(plan.organizerId, by) else { return answer(.notYours) }
            guard let at = next.photos.firstIndex(where: { crawlSameId($0.id, photoId) }), !next.photos[at].isHidden else {
                return answer(.unchanged)
            }
            next.photos[at].hiddenAt = now
            return (next, .done)

        case .savedNight(let personId, let nightId):
            guard roster.isGoing(personId) else { return answer(.notOnIt) }
            let id = nightId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !next.nights.contains(where: { crawlSameId($0.personId, personId) && crawlSameId($0.nightId, id) }) else {
                return answer(.unchanged)
            }
            next.nights.removeAll { crawlSameId($0.personId, personId) }
            next.nights.append(CrawlSavedNight(personId: personId, nightId: id, savedAt: now))
            return (next, .done)
        }
    }
}

// MARK: - The recap, as one person may see it

public struct CrawlRecap: Equatable, Sendable {

    /// Someone else's side. Their gut is here only when it's a Loved.
    public struct Side: Equatable, Identifiable, Sendable {
        public let person: CrawlPerson
        /// True only for a Loved. A Fine or a Meh reads as "added their side", and isn't kept here at all.
        public let lovedIt: Bool
        public let favoriteStopId: String?

        public var id: String { person.id }

        public init(person: CrawlPerson, lovedIt: Bool, favoriteStopId: String? = nil) {
            self.person = person
            self.lovedIt = lovedIt
            self.favoriteStopId = favoriteStopId
        }
    }

    /// One photo on the roll, with whose it is.
    public struct Tile: Equatable, Identifiable, Sendable {
        public var photo: CrawlPhoto
        public let owner: CrawlPerson
        public let isMine: Bool

        public var id: String { photo.id }

        public init(photo: CrawlPhoto, owner: CrawlPerson, isMine: Bool) {
            self.photo = photo
            self.owner = owner
            self.isMine = isMine
        }
    }

    /// The photos from one bar, or from along the way (`stop` nil).
    public struct Section: Equatable, Identifiable, Sendable {
        public let stop: CrawlStop?
        /// 1 for the first bar: the number on its pin.
        public let number: Int?
        public let tiles: [Tile]

        public var id: String { stop?.id ?? "along-the-way" }

        public init(stop: CrawlStop?, number: Int?, tiles: [Tile]) {
            self.stop = stop
            self.number = number
            self.tiles = tiles
        }
    }

    /// The crawl, as this viewer holds it.
    public var plan: CrawlPlan
    public var me: CrawlPerson
    public var isHost: Bool
    /// The viewer's own take, whatever it was.
    public var mine: CrawlTake?
    /// The night the viewer saved from this crawl. Nobody else's id is ever here.
    public var myNightId: String?
    /// Everyone else whose side is in, as far as this viewer may see, in the order they joined.
    public var sides: [Side]
    /// The stop most people picked.
    public var favorite: CrawlStop?
    /// Every photo this viewer may see, in no order: `roll` puts them by stop and by time.
    public var tiles: [Tile]
    /// Who was there, as far as this viewer may see, the viewer first. For the card.
    public var there: [CrawlPerson]
    /// How many more photos the viewer can add.
    public var photosLeft: Int

    public init(plan: CrawlPlan, me: CrawlPerson, isHost: Bool = false, mine: CrawlTake? = nil, myNightId: String? = nil,
                sides: [Side] = [], favorite: CrawlStop? = nil, tiles: [Tile] = [], there: [CrawlPerson] = [],
                photosLeft: Int = CrawlRules.photosEach) {
        self.plan = plan
        self.me = me
        self.isHost = isHost
        self.mine = mine
        self.myNightId = myNightId
        self.sides = sides
        self.favorite = favorite
        self.tiles = tiles
        self.there = there
        self.photosLeft = photosLeft
    }

    public var crawlId: String { plan.id }

    /// On a bar's crawl the viewer only ever sees friends, and only friends see them.
    public var friendsOnly: Bool { plan.host.venue != nil }

    /// The photos by stop in the route's order, then by time, then what's from along the way.
    public var roll: [Section] {
        let byId = Dictionary(tiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Self.roll(photos: tiles.map(\.photo), stops: plan.stops).map { group in
            Section(stop: group.stop, number: group.stop.flatMap { stop in plan.stops.firstIndex { $0.id == stop.id } }.map { $0 + 1 },
                    tiles: group.photos.compactMap { byId[$0.id] })
        }
    }

    // MARK: The pieces

    /// The stop most people picked as their favorite: the earlier one on the route on a tie.
    /// Nil when nobody picked one. Everyone's pick counts, whatever their gut was.
    public static func favorite(of takes: [CrawlTake], stops: [CrawlStop]) -> CrawlStop? {
        var picks: [String: Int] = [:]
        for take in takes { if let id = take.favoriteStopId { picks[id, default: 0] += 1 } }
        var best: (stop: CrawlStop, picks: Int)?
        // In route order, and only a strictly bigger count wins: the earlier stop keeps a tie.
        for stop in stops {
            guard let count = picks[stop.id], count > (best?.picks ?? 0) else { continue }
            best = (stop, count)
        }
        return best?.stop
    }

    /// Photos by stop in the route's order, then by when they were taken. What has no stop (or
    /// one that isn't on the route) comes last, under `stop` nil. A bar with no photos isn't listed.
    public static func roll(photos: [CrawlPhoto], stops: [CrawlStop]) -> [(stop: CrawlStop?, photos: [CrawlPhoto])] {
        func inTime(_ list: [CrawlPhoto]) -> [CrawlPhoto] { list.sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) } }
        var out: [(stop: CrawlStop?, photos: [CrawlPhoto])] = []
        for stop in stops {
            let here = photos.filter { $0.stopId == stop.id }
            if !here.isEmpty { out.append((stop, inTime(here))) }
        }
        let along = photos.filter { photo in !stops.contains { $0.id == photo.stopId } }
        if !along.isEmpty { out.append((nil, inTime(along))) }
        return out
    }

    // MARK: Making one

    /// The recap as `viewer` may see it at `now`. Nil while the night isn't over, once the crawl
    /// is gone, and for anyone who wasn't going: a bar gets no recap at all.
    /// `onABarsCrawl` is the host-visibility rule (`CrawlVisibility.organizerOfABarsCrawlSees`),
    /// passed in only so a test can see both sides.
    public static func make(of plan: CrawlPlan, in world: CrawlWorld, for viewer: CrawlViewer, now: Date,
                            onABarsCrawl rule: CrawlOrganizerView = CrawlVisibility.organizerOfABarsCrawlSees) -> CrawlRecap? {
        guard case .person(let personId) = viewer else { return nil }
        let live = world.live.first { crawlSameId($0.key, plan.id) }?.value
        guard CrawlRecapRules.isOpen(plan, live: live, now: now) else { return nil }
        // Who this viewer may see is decided in one place.
        guard let snapshot = CrawlVisibility.snapshot(of: plan, in: world, for: viewer, now: now, onABarsCrawl: rule),
              let mine = snapshot.mine, mine.status == .going else { return nil }
        let me = mine.person
        let seen = snapshot.people
        func isMe(_ id: String) -> Bool { crawlSameId(id, personId) }
        func person(_ id: String) -> CrawlPerson? { seen.first { crawlSameId($0.id, id) } }
        func isStop(_ id: String?) -> Bool { id.map { id in plan.stops.contains { $0.id == id } } ?? false }

        let book = world.recapBook(of: plan.id)
        func take(of id: String) -> CrawlTake? { book.takes.first { crawlSameId($0.personId, id) } }
        func saved(by id: String) -> CrawlSavedNight? { book.nights.first { crawlSameId($0.personId, id) } }

        let sides = seen.filter { !isMe($0.id) }.compactMap { other -> Side? in
            let theirs = take(of: other.id)
            guard theirs != nil || saved(by: other.id) != nil else { return nil }
            // A Fine or a Meh stops here.
            return Side(person: other, lovedIt: theirs?.gut == .loved,
                        favoriteStopId: isStop(theirs?.favoriteStopId) ? theirs?.favoriteStopId : nil)
        }
        let tiles = book.photos.compactMap { photo -> Tile? in
            guard let owner = person(photo.personId) else { return nil }
            // Hidden by the host: out of the roll, and still its owner's.
            guard !photo.isHidden || isMe(photo.personId) else { return nil }
            return Tile(photo: photo, owner: owner, isMine: isMe(photo.personId))
        }
        // Saying yes is never being on the night (G7): there is someone who tapped "I'm here",
        // said how it was, saved their night or added a photo. And the viewer, whose recap it is.
        let there = [me] + seen.filter { other in
            guard !isMe(other.id) else { return false }
            return CrawlConversion.tappedIn(other.id, live: live) || take(of: other.id) != nil || saved(by: other.id) != nil
                || book.photos.contains { crawlSameId($0.personId, other.id) && !$0.isHidden }
        }
        return CrawlRecap(plan: snapshot.plan, me: me, isHost: snapshot.isHost, mine: take(of: personId),
                          myNightId: saved(by: personId)?.nightId, sides: sides,
                          favorite: favorite(of: book.takes, stops: plan.stops), tiles: tiles, there: there,
                          photosLeft: CrawlRecapRules.photosLeft(for: personId, in: book.photos))
    }

    // MARK: What the phone shows at once

    /// The recap as it should read the moment a button is tapped, before the store has answered:
    /// the same rules, over what this viewer can see. The store's reading is the truth and
    /// replaces it; if the store says no, the page goes back.
    public func after(_ action: CrawlRecapAction, now: Date) -> CrawlRecap {
        func isMe(_ id: String) -> Bool { crawlSameId(id, me.id) }
        func isStop(_ id: String?) -> Bool { id.map { id in plan.stops.contains { $0.id == id } } ?? false }
        var out = self
        switch action {
        case .give(let take):
            guard isMe(take.personId) else { return self }
            out.mine = CrawlTake(personId: me.id, gut: take.gut, favoriteStopId: isStop(take.favoriteStopId) ? take.favoriteStopId : nil)
            // The crawl's favorite is everyone's picks, which this phone doesn't hold. Until the
            // store answers, a first pick is the favorite and anything else leaves it be.
            if out.favorite == nil, let id = out.mine?.favoriteStopId { out.favorite = plan.stops.first { $0.id == id } }
        case .addPhoto(let photo):
            guard isMe(photo.personId), photosLeft > 0, !tiles.contains(where: { crawlSameId($0.id, photo.id) }) else { return self }
            out.tiles.append(Tile(photo: CrawlPhoto(id: photo.id, personId: me.id, stopId: isStop(photo.stopId) ? photo.stopId : nil,
                                                    takenAt: photo.takenAt, ref: photo.ref), owner: me, isMine: true))
            out.photosLeft -= 1
        case .takeBack(let photoId, let by):
            guard isMe(by), let at = tiles.firstIndex(where: { crawlSameId($0.id, photoId) && $0.isMine }) else { return self }
            out.tiles.remove(at: at)
            out.photosLeft = min(CrawlRules.photosEach, photosLeft + 1)
        case .hide(let photoId, let by):
            guard isHost, isMe(by), let at = tiles.firstIndex(where: { crawlSameId($0.id, photoId) }),
                  !tiles[at].photo.isHidden else { return self }
            // Their own stays in front of them, marked. Anyone else's leaves the roll.
            if tiles[at].isMine { out.tiles[at].photo.hiddenAt = now } else { out.tiles.remove(at: at) }
        case .savedNight(let personId, let nightId):
            guard isMe(personId), !nightId.isEmpty else { return self }
            out.myNightId = nightId
        }
        return out
    }
}

// MARK: - The world's side of it

extension CrawlWorld {
    /// What a crawl keeps for its morning after, whatever the case of its key.
    func recapBook(of crawlId: String) -> CrawlRecapBook {
        CrawlRecapBook(photos: photos.first { crawlSameId($0.key, crawlId) }?.value ?? [],
                       takes: takes.first { crawlSameId($0.key, crawlId) }?.value ?? [],
                       nights: nights.first { crawlSameId($0.key, crawlId) }?.value ?? [])
    }

    /// Keeps it under the keys it already has.
    mutating func setRecapBook(_ book: CrawlRecapBook, of crawlId: String) {
        photos[photos.keys.first { crawlSameId($0, crawlId) } ?? crawlId] = book.photos
        takes[takes.keys.first { crawlSameId($0, crawlId) } ?? crawlId] = book.takes
        nights[nights.keys.first { crawlSameId($0, crawlId) } ?? crawlId] = book.nights
    }

    /// A recap goes with its plan: two days after the crawl starts (`CrawlRules.keptFor`), or
    /// when the plan is no longer there at all.
    mutating func forgetGoneRecaps(now: Date) {
        func stays(_ key: String) -> Bool { plan(id: key).map { !$0.isGone(now: now) } ?? false }
        photos = photos.filter { stays($0.key) }
        takes = takes.filter { stays($0.key) }
        nights = nights.filter { stays($0.key) }
    }
}

// MARK: - The card

/// The recap card's lines, as text: the name, the day, the stops numbered in order, how far it
/// was on foot, who by first name, and the favorite. No score, no rank, and no count of people.
/// `CrawlRecapCardView` draws it at 1080 by 1920.
public struct CrawlRecapCardContent: Equatable, Sendable {

    public struct Stop: Equatable, Identifiable, Sendable {
        /// 1 for the first bar.
        public let number: Int
        public let name: String
        public let isFavorite: Bool

        public var id: Int { number }

        public init(number: Int, name: String, isFavorite: Bool = false) {
            self.number = number
            self.name = name
            self.isFavorite = isFavorite
        }
    }

    /// The longest a name is drawn before it's cut. Cut, so the card's type never shrinks away.
    public static let titleLimit = 44
    public static let stopLimit = 26

    /// "a bar crawl", or "Hosted by Juniper Room" on a bar's crawl.
    public let kicker: String
    public let title: String
    /// "Saturday, January 16".
    public let day: String
    public let stops: [Stop]
    /// "1.2 miles on foot", from the walks between the stops. Nil until every walk is known.
    public let distance: String?
    /// "Noah, Sam and Ava", "Noah, Sam and others". First names, never a number.
    public let who: String?
    /// "Favorite: Dante".
    public let favorite: String?
    public let mark: String
    /// The whole card for VoiceOver, and the words that go with the image.
    public let spoken: String

    public init(_ recap: CrawlRecap, calendar: Calendar? = nil) {
        self.init(plan: recap.plan, there: recap.there, favorite: recap.favorite, calendar: calendar)
    }

    public init(plan: CrawlPlan, there: [CrawlPerson], favorite: CrawlStop?, calendar: Calendar? = nil) {
        let calendar = calendar ?? plan.calendar
        kicker = plan.host.venue.map { PlanInviteCopy.hosted($0.name) } ?? CrawlRecapCopy.cardKicker
        title = CrawlRecapCopy.cut(plan.name, to: Self.titleLimit)
        day = WeekRhythm.format("EEEE, MMMM d", plan.startsAt, calendar)
        stops = plan.stops.enumerated().map { i, stop in
            Stop(number: i + 1, name: CrawlRecapCopy.cut(stop.place.name, to: Self.stopLimit), isFavorite: stop.id == favorite?.id)
        }
        distance = CrawlPageContent.distance(stops: plan.stops, legs: plan.legs)
        who = CrawlRecapCopy.who(there)
        self.favorite = favorite.map { CrawlRecapCopy.favoriteLine(CrawlRecapCopy.cut($0.place.name, to: Self.stopLimit)) }
        mark = CrawlRecapCopy.cardMark
        var lines = [title, day] + stops.map { "\($0.number). \($0.name)" }
        lines += [distance, who.map(CrawlRecapCopy.with), self.favorite].compactMap { $0 }
        spoken = lines.joined(separator: ". ") + "."
    }
}
