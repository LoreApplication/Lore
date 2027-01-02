import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): making a crawl. All of the maker's behavior is
// here, so it's tested without a view (`CrawlMakerAppTests`). The rules are LoreCore's `CrawlDraft`.
// docs/universe/bar-crawls.md, section 10, Part 2.

extension CrawlServices {
    /// The bars this person may name as a crawl's host (`CrawlHostRules`). On this branch that's
    /// read from the world on the phone; the day crawls have a server, it's the server's answer.
    static var hostBars: (CrawlPerson) async -> [CrawlVenue] = { person in
        CrawlHostRules.bars(for: person.id, in: await local.world)
    }

    /// The bars Lore knows: the ones a stop can name as a partner.
    static var venues: () async -> [CrawlVenue] = { await local.world.venues }
}

/// The crawl being made, and everything the making screen does to it.
///
/// After every change to the stops it asks the route door for the walks (`CrawlServices.routes`).
/// The newest ask wins: an older answer that arrives late is dropped, so the times on screen are
/// always the ones for the route as it is now.
@MainActor
final class CrawlMakerModel: ObservableObject {
    @Published private(set) var draft: CrawlDraft
    /// An ask for the walks is on its way.
    @Published private(set) var isRouting = false
    @Published private(set) var isSaving = false
    /// The one line under the form: why it wasn't sent, or why a place was refused.
    @Published var line: String?
    /// The bars you may pick as host. Empty: the host is you, and the picker isn't shown.
    @Published private(set) var hostBars: [CrawlVenue]
    /// The bars Lore knows, for "Partner bar".
    @Published private(set) var venues: [CrawlVenue]

    /// The crawl's id, when it's one of yours being changed.
    let changing: String?
    /// How many are going already, the host included: room can't be set under it.
    let going: Int

    /// Where a saved crawl joins Your crawls.
    let center: CrawlCenter
    private let routes: () -> any CrawlRouteEstimating
    private let me: () -> CrawlPerson?
    private let readHostBars: (CrawlPerson) async -> [CrawlVenue]
    private let readVenues: () async -> [CrawlVenue]
    /// Counts the asks, so a late answer knows it's late.
    private var asks = 0
    /// The newest ask, for a test or a save to wait on.
    private(set) var routing: Task<Void, Never>?

    init(draft: CrawlDraft, changing: String? = nil, going: Int = 1, hostBars: [CrawlVenue] = [], venues: [CrawlVenue] = [],
         center: CrawlCenter? = nil, routes: @escaping () -> any CrawlRouteEstimating = { CrawlServices.routes },
         me: @escaping () -> CrawlPerson? = { CrawlServices.me() },
         readHostBars: @escaping (CrawlPerson) async -> [CrawlVenue] = { await CrawlServices.hostBars($0) },
         readVenues: @escaping () async -> [CrawlVenue] = { await CrawlServices.venues() }) {
        self.draft = draft
        self.changing = changing
        self.going = max(1, going)
        self.hostBars = hostBars
        self.venues = venues
        self.center = center ?? .shared
        self.routes = routes
        self.me = me
        self.readHostBars = readHostBars
        self.readVenues = readVenues
        // A draft that arrives without its walks (stops copied in from somewhere) gets them.
        if !draft.hasAllLegs { reroute() }
    }

    /// A new crawl: this evening while it's still ahead, else tomorrow's, hosted by you.
    static func new(now: Date = CrawlServices.now(), calendar: Calendar = .current, center: CrawlCenter? = nil,
                    me: @escaping () -> CrawlPerson? = { CrawlServices.me() }) -> CrawlMakerModel {
        let host = CrawlHost.person(me() ?? CrawlPerson(id: "", name: ""))
        let draft = CrawlDraft(startsAt: CrawlDraft.usualStart(now: now, calendar: calendar), host: host,
                               timeZoneId: calendar.timeZone.identifier)
        return CrawlMakerModel(draft: draft, center: center, me: me)
    }

    /// One of yours, to change it.
    static func change(_ snapshot: CrawlSnapshot, center: CrawlCenter? = nil) -> CrawlMakerModel {
        CrawlMakerModel(draft: CrawlDraft(changing: snapshot.plan), changing: snapshot.plan.id,
                        going: snapshot.headcount ?? snapshot.people.count, center: center)
    }

    // MARK: What the screen reads

    var isChanging: Bool { changing != nil }

    /// The calendar the crawl's times are written in: its own time zone's.
    var calendar: Calendar { draft.calendar }

    /// The stops as rows: number, name, time, mark, and the walk on to the next.
    var lines: [CrawlPageContent.StopLine] { draft.lines() }

    /// Everything that stops it being sent, with the walks it was last timed with.
    var problems: [CrawlDraftProblem] { draft.problems(legs: draft.legs, going: going) }

    /// A problem worth saying before anyone taps Send. Too few bars isn't one: that's just a crawl
    /// that isn't finished yet, and `hint` says what it needs.
    var standingProblem: String? {
        problems.first { $0 != .tooFewStops }.map { CrawlCopy.line(for: $0, in: draft) }
    }

    /// "One more bar makes it a crawl."
    var hint: String? { CrawlCopy.barsToGo(have: draft.stops.count) }

    /// The stops a problem is about, so their rows can say so.
    var troubled: Set<String> {
        Set(problems.compactMap { problem -> String? in
            switch problem {
            case .outOfOrder(let id), .noSpot(let id), .notEnoughTimeToWalk(let id, _): return id
            default: return nil
            }
        })
    }

    /// You, then each bar you speak for.
    var hostChoices: [CrawlHost] {
        let mine = me().map { CrawlHost.person($0) } ?? (draft.host.person != nil ? draft.host : .person(CrawlPerson(id: "", name: "")))
        return [mine] + hostBars.map { .bar($0) }
    }

    var showsHostPicker: Bool { CrawlHostRules.showsPicker(bars: hostBars) }

    /// The bar that can be named a partner at this stop. Nil: the stop has no "Partner bar" switch.
    func partnerVenue(at id: String) -> CrawlVenue? {
        guard let stop = draft.stops.first(where: { $0.id == id }) else { return nil }
        return CrawlHostRules.partnerVenue(at: stop.place, host: draft.host, venues: venues)
    }

    // MARK: Changing it

    func setName(_ name: String) { draft.name = name }

    func setLook(_ look: PlanLook) { draft.look = look }

    /// A place from the search. Someone's place is refused, with one line.
    @discardableResult
    func add(_ stop: InviteStop) -> Bool {
        guard let place = CrawlPlace(stop) else {
            line = CrawlCopy.privatePlace
            return false
        }
        return add(place)
    }

    @discardableResult
    func add(_ place: CrawlPlace) -> Bool {
        guard !draft.isFull else {
            line = CrawlCopy.routeFull
            return false
        }
        guard draft.add(place) != nil else { return false }
        line = nil
        reroute()
        return true
    }

    func remove(_ id: String) {
        draft.remove(id)
        line = nil
        reroute()
    }

    /// Puts a stop at `index` in the order.
    func move(_ id: String, to index: Int) {
        guard let from = draft.stops.firstIndex(where: { $0.id == id }), from != max(0, min(draft.stops.count - 1, index)) else { return }
        draft.move(id, to: index)
        line = nil
        reroute()
    }

    /// Puts a stop where another one is: what dragging a row over another does.
    func move(_ id: String, onto other: String) {
        guard let to = draft.stops.firstIndex(where: { $0.id == other }) else { return }
        move(id, to: to)
    }

    func moveUp(_ id: String) {
        guard let at = draft.stops.firstIndex(where: { $0.id == id }), at > 0 else { return }
        move(id, to: at - 1)
    }

    func moveDown(_ id: String) {
        guard let at = draft.stops.firstIndex(where: { $0.id == id }), at < draft.stops.count - 1 else { return }
        move(id, to: at + 1)
    }

    /// The whole night moves with its start. The walks don't change.
    func start(at date: Date) {
        draft.start(at: date)
        line = nil
    }

    /// A stop's time, set by hand: it's kept whatever the walks turn out to be.
    func setArrival(_ id: String, to clock: Date) {
        draft.setArrival(id, to: clock, calendar: calendar)
        line = nil
    }

    /// Names the bar at this stop a partner, or takes that back.
    func setPartner(_ on: Bool, at id: String) {
        draft.setPartner(on ? partnerVenue(at: id) : nil, at: id)
    }

    /// Who hosts. A bar makes it a link crawl (`CrawlHostRules.pick`).
    func pick(_ host: CrawlHost) {
        CrawlHostRules.pick(host, for: &draft)
        line = nil
    }

    // MARK: The walks

    /// Asks for the walks between the stops as they are now. The newest ask wins.
    private func reroute() {
        asks += 1
        let mine = asks
        let stops = draft.crawlStops
        guard stops.count > 1 else {
            routing = nil
            isRouting = false
            draft.retime(legs: [])
            return
        }
        isRouting = true
        let estimator = routes()
        routing = Task { [weak self] in
            let legs = try? await estimator.legs(between: stops)
            guard let self, mine == self.asks else { return }   // a newer ask is out: this answer is for a route that's gone
            self.isRouting = false
            // No answer (a stop with no spot on the map): the walks it had, for the stops still side by side.
            if let legs { self.draft.retime(legs: legs) }
        }
    }

    /// Waits for the walks that are on their way.
    func settle() async {
        await routing?.value
    }

    // MARK: The doors

    /// Reads which bars you may pick as host, and which can be partners.
    func load() async {
        venues = await readVenues()
        if let me = me() { hostBars = await readHostBars(me) }
    }

    // MARK: Sending it

    /// Saves the crawl. Nil when it wasn't: the draft is kept as it is, and `line` says why in one line.
    func save() async -> CrawlPlan? {
        guard !isSaving else { return nil }
        line = nil
        guard let me = me() else {
            line = CrawlCopy.nobodyToSave
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        // The times stand on the walks: wait for the ones on their way.
        await settle()
        if let first = problems.first {
            line = CrawlCopy.line(for: first, in: draft)
            return nil
        }
        do {
            return try await center.save(draft, id: changing, by: me)
        } catch CrawlStoreError.problems(let found) {
            line = found.first.map { CrawlCopy.line(for: $0, in: draft) } ?? CrawlCopy.saveFailed
        } catch {
            line = CrawlCopy.saveFailed
        }
        return nil
    }
}
