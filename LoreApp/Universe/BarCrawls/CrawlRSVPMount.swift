import SwiftUI
import LoreCore

/// Where joining goes on a crawl's page: the cap, the waitlist, the 21 and over tap, asking to join,
/// and for the host, who's coming and how much room there is. Part 2's page places this.
///
/// With the RSVP switch off it's the plain "I'm in" of a night people can join, and nothing for
/// the host. With it on, a guest gets the one button (`CrawlJoinBar`), and the host gets the way
/// into their list (`CrawlRosterSheet`) and the room (`CrawlCapSheet`).
///
/// Every tap is one `CrawlRSVPAction` through `CrawlCenter.rsvp`: shown at once, and put back with
/// a line if the store didn't take it. What a viewer may see is never decided here: it's whatever
/// the snapshot holds (`CrawlVisibility`).
struct CrawlRSVPMount: View {
    let snapshot: CrawlSnapshot
    @ObservedObject var center: CrawlCenter
    var rsvpOn: Bool
    var now: () -> Date
    var me: () -> CrawlPerson?
    var store: () -> any CrawlRSVPStoring
    var ageBand: () -> Int?
    var seen: CrawlSeenPlaces
    /// The crawl as it reads after a change here, for the page around this to follow.
    var onChange: (CrawlSnapshot) -> Void

    /// The crawl after a change made here, until the page hands down one that's newer.
    @State private var fresh: CrawlSnapshot?
    @State private var working = false
    @State private var problem: String?
    /// "A spot opened. You're in.": said once.
    @State private var spotOpened: Bool
    @State private var sheet: Sheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Sheet: String, Identifiable {
        case over21, roster, room
        var id: String { rawValue }
    }

    init(snapshot: CrawlSnapshot, center: CrawlCenter, rsvpOn: Bool = CrawlSwitch.isOn(.rsvp),
         now: @escaping () -> Date = { CrawlServices.now() }, me: @escaping () -> CrawlPerson? = { CrawlServices.me() },
         store: @escaping () -> any CrawlRSVPStoring = { CrawlServices.rsvps },
         ageBand: @escaping () -> Int? = { CrawlServices.ageBandLowerBound() },
         seen: CrawlSeenPlaces = CrawlServices.seenPlaces, movedUp: Bool = false,
         onChange: @escaping (CrawlSnapshot) -> Void = { _ in }) {
        self.snapshot = snapshot
        self.center = center
        self.rsvpOn = rsvpOn
        self.now = now
        self.me = me
        self.store = store
        self.ageBand = ageBand
        self.seen = seen
        self.onChange = onChange
        _spotOpened = State(initialValue: movedUp)
    }

    private var current: CrawlSnapshot { fresh ?? snapshot }

    /// What a guest reads. Empty for the host, and on a crawl that's over or off.
    static func join(_ snapshot: CrawlSnapshot, now: Date, rsvp: Bool, me: CrawlPerson?, ageBand: Int?, movedUp: Bool) -> CrawlJoinContent {
        CrawlJoinContent(snapshot, now: now, rsvp: rsvp, signedIn: me != nil, ageBandLowerBound: ageBand, movedUp: movedUp)
    }

    var body: some View {
        let join = Self.join(current, now: now(), rsvp: rsvpOn, me: me(), ageBand: ageBand(), movedUp: spotOpened)
        let host = CrawlHostJoinContent(current, now: now(), rsvp: rsvpOn)
        Group {
            if !host.isEmpty {
                CrawlHostJoinRow(content: host, working: working, problem: sheet == nil ? problem : nil,
                                 onRoster: { open(.roster) }, onRoom: { open(.room) })
            } else if !join.isEmpty {
                CrawlJoinBar(content: join, working: working, problem: problem,
                             onTap: { tapped(join) }, onLeave: leave)
            }
        }
        .onAppear(perform: look)
        .onChange(of: snapshot) { _, _ in fresh = nil }
        .onChange(of: current.mine?.status) { _, _ in look() }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .over21:
                    Crawl21Sheet(onConfirm: { sheet = nil; ask(confirmed21: true) }, onNotNow: { sheet = nil })
                case .roster:
                    CrawlRosterSheet(content: CrawlRosterContent(current, now: now()), working: working, problem: problem,
                                     onYes: { person in asHost { .approve(personId: person.id, by: $0) } },
                                     onNotThisTime: { person in asHost { .turnDown(personId: person.id, by: $0) } },
                                     onTakeOff: { person in asHost { .takeOff(personId: person.id, by: $0) } })
                case .room:
                    CrawlCapSheet(cap: current.plan.spotCap, going: current.goingCount) { cap in
                        sheet = nil
                        if cap != current.plan.spotCap { asHost { .setCap(cap, by: $0) } }
                    }
                }
            }
        }
    }

    // MARK: What's been seen

    /// Notes where they stand, and whether a spot opened for them since this phone last showed the crawl.
    private func look() {
        let status = current.mine?.status
        if seen.spotOpened(on: current) {
            spotOpened = true
            UIAccessibility.post(notification: .announcement, argument: CrawlRSVPCopy.movedUp)
        } else if status != .going {
            spotOpened = false
        }
        seen.note(status, for: current.id)
    }

    // MARK: Taps

    private func open(_ which: Sheet) {
        FaceliftHaptics.play(.open)
        problem = nil
        sheet = which
    }

    private func tapped(_ join: CrawlJoinContent) {
        guard let me = me(), let tap = join.tap else { return }
        switch tap {
        case .joinPlainly:
            run(.joinPlainly(me), failed: CrawlRSVPCopy.failed)
        case .ask:
            // The crawl's one question comes first. Not now keeps nothing, and says nothing.
            if join.needs21 { open(.over21) } else { ask(confirmed21: false) }
        }
    }

    /// `confirmed21` is the tap just now. A yes kept from before, or an age band of 21 and up,
    /// answers without one (`Crawl21Gate`).
    private func ask(confirmed21: Bool) {
        guard let me = me() else { return }
        let plan = current.plan
        let kept = current.mine?.confirmed21At != nil
        let passes = Crawl21Gate.passes(asks21: plan.asks21, confirmed: confirmed21 || kept, ageBandLowerBound: ageBand())
        run(.ask(me, confirmed21: passes && plan.asks21, via: .app), failed: CrawlRSVPCopy.failed)
    }

    private func leave() {
        guard let me = me() else { return }
        run(.leave(personId: me.id), failed: CrawlRSVPCopy.failed)
    }

    /// One of the host's own changes.
    private func asHost(_ action: (String) -> CrawlRSVPAction) {
        guard let me = me() else { return }
        run(action(me.id), failed: CrawlRSVPCopy.changeFailed)
    }

    private func show(_ next: CrawlSnapshot) {
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { fresh = next }
        onChange(next)
    }

    private func run(_ action: CrawlRSVPAction, failed: String) {
        guard !working else { return }
        let before = current
        working = true
        problem = nil
        // At once, by the same rules the store will use. The store's answer replaces it.
        show(CrawlRSVPEngine.preview(action, on: before, now: now()).snapshot)
        Task { @MainActor in
            defer { working = false }
            do {
                let result = try await center.rsvp(action, on: before, through: store(), now: now())
                show(result.snapshot)
                switch result.outcome {
                case .going, .waitlisted, .asked, .done:
                    FaceliftHaptics.success()
                case .closed, .notOpen:
                    // The page now says why itself, when it can. Here too, for the tap that found out.
                    if CrawlRSVPMount.join(result.snapshot, now: now(), rsvp: rsvpOn, me: me(), ageBand: ageBand(), movedUp: false).quiet == nil {
                        problem = CrawlRSVPCopy.line(for: result.outcome)
                    }
                case .needs21:
                    sheet = .over21
                case .unchanged:
                    break
                }
                if let line = CrawlRSVPCopy.line(for: result.outcome) {
                    UIAccessibility.post(notification: .announcement, argument: line)
                }
            } catch {
                // The store didn't take it: back to how it was, with a line.
                show(before)
                FaceliftHaptics.error()
                problem = failed
                UIAccessibility.post(notification: .announcement, argument: failed)
            }
        }
    }
}
