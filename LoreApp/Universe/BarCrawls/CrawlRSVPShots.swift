import SwiftUI
import LoreCore

#if DEBUG
/// Part 3's screens for the screenshot harness: joining, the waitlist, 21 and over, asking to join,
/// the host's list and the room. Each name is a `crawl-…` screen; a `-dark` one sets its own color
/// scheme (`CrawlShot`).
///
/// Each draws the mount's own views over a fixed snapshot of the made-up world (`CrawlSeed`), a
/// week before its first crawl: under the crawl's name and time for the join bar (so it reads as
/// the page it sits on), and on a sheet's own ground for the three sheets. The RSVP switch is
/// passed in as on, so they draw with the shipping flags off. No session, and a store that keeps nothing.
enum CrawlRSVPShots {
    /// The plan's thirteen (Part 3), and the host's own row, which none of them shows.
    static let names = ["crawl-join-dark", "crawl-join-21-dark", "crawl-join-full-dark", "crawl-in-dark", "crawl-waiting-dark",
                        "crawl-waiting-next-dark", "crawl-moved-up-dark", "crawl-asked-dark", "crawl-roster-dark",
                        "crawl-roster-asked-dark", "crawl-cap-dark", "crawl-join", "crawl-roster", "crawl-host-row-dark"]

    private typealias S = CrawlSeed

    /// Saturday Jan 9 2027, 3 PM in New York.
    static let now = CrawlSeed.Moment.weekBefore.date
    static let world = CrawlSeed.world(now: now)

    /// Someone on none of the seed's crawls.
    static let kit = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000063", name: "Kit Lam")

    static func ask(_ person: CrawlPerson) -> CrawlRSVPAction { .ask(person, confirmed21: true, via: .app) }

    /// The world after some RSVPs on one crawl, by the engine's own rules.
    static func changed(_ crawlId: String, cap: Int?? = nil, after actions: [CrawlRSVPAction]) -> CrawlWorld {
        var world = Self.world
        guard let at = world.plans.firstIndex(where: { $0.id == crawlId }) else { return world }
        if let cap { world.plans[at].spotCap = cap }
        var roster = world.roster(of: crawlId)
        for action in actions {
            roster = CrawlRSVPEngine.apply(action, to: roster, plan: world.plans[at], now: now).roster
        }
        world.rosters[crawlId] = roster
        return world
    }

    /// The West Village crawl with room for twelve: six going.
    static let roomy = changed(S.westVillageId, cap: 12, after: [])
    /// The same crawl with room for six: full, with Jordan and Nia waiting.
    static let full = changed(S.westVillageId, cap: 6, after: [ask(S.jordan), ask(S.nia)])
    /// Juniper Room's crawl after Sam couldn't make it: Morgan, who'd waited longest, is in.
    static let opened = changed(S.juniperId, after: [.leave(personId: S.sam.id)])

    /// A crawl as someone sees it.
    static func seen(_ crawlId: String, as person: CrawlPerson, in world: CrawlWorld = CrawlRSVPShots.world) -> CrawlSnapshot {
        guard let plan = world.plan(id: crawlId) else { return CrawlSnapshot(plan: S.westVillage) }
        return CrawlVisibility.snapshot(of: plan, in: world, for: .person(person.id), now: now) ?? CrawlSnapshot(plan: plan)
    }

    /// Nothing these screens do is kept.
    @MainActor private static var center: CrawlCenter { CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .signedOut }) }

    /// The mount itself, with the RSVP switch on.
    @MainActor static func mount(_ snapshot: CrawlSnapshot, as person: CrawlPerson, movedUp: Bool = false) -> CrawlRSVPMount {
        CrawlRSVPMount(snapshot: snapshot, center: center, rsvpOn: true, now: { now }, me: { person },
                       store: { FailingCrawlStore() }, ageBand: { nil }, seen: CrawlSeenPlaces(defaults: nil), movedUp: movedUp)
    }

    /// The mount under the crawl's own name and time, on the page's night ground.
    @MainActor private static func page(_ crawlId: String, as person: CrawlPerson, in world: CrawlWorld = CrawlRSVPShots.world,
                                        movedUp: Bool = false) -> some View {
        let snapshot = seen(crawlId, as: person, in: world)
        let content = CrawlPageContent(snapshot, now: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let host = content.hostLine {
                    CrawlHostBadge(text: host)
                } else {
                    Text(content.kicker).font(WeekType.mono(14)).foregroundColor(Color(red: 0.96, green: 0.87, blue: 0.89))
                }
                Text(content.title)
                    .font(WeekType.serif(40, .largeTitle)).tracking(-0.8).foregroundColor(WeekDark.text)
                    .minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Text(content.when).font(WeekType.mono(16)).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                mount(snapshot, as: person, movedUp: movedUp).padding(.top, 28)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 28)
        }
        .background(CrawlPageView.ground.ignoresSafeArea())
        // Night in light mode too, like the page.
        .environment(\.colorScheme, .dark)
    }

    @MainActor private static func roster(_ crawlId: String, as person: CrawlPerson, in world: CrawlWorld = CrawlRSVPShots.world) -> some View {
        CrawlRosterSheet(content: CrawlRosterContent(seen(crawlId, as: person, in: world), now: now),
                         onYes: { _ in }, onNotThisTime: { _ in }, onTakeOff: { _ in })
            .background(LN.card)
    }

    @MainActor @ViewBuilder
    static func screen(_ name: String) -> some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "crawl-join-21":
            Crawl21Sheet(onConfirm: {}, onNotNow: {}).background(LN.card)
        case "crawl-join-full":
            // Juniper Room's crawl is full. Kit isn't on it.
            page(S.juniperId, as: kit)
        case "crawl-in":
            page(S.westVillageId, as: S.sam, in: roomy)
        case "crawl-waiting":
            page(S.juniperId, as: S.ben)
        case "crawl-waiting-next":
            page(S.juniperId, as: S.morgan)
        case "crawl-moved-up":
            page(S.juniperId, as: S.morgan, in: opened, movedUp: true)
        case "crawl-asked":
            // Jo's birthday crawl: Theo asked, and Jo hasn't answered.
            page(S.birthdayId, as: S.theo)
        case "crawl-roster":
            // Noah's own crawl, full: who's going, and who's waiting.
            roster(S.westVillageId, as: S.noah, in: full)
        case "crawl-roster-asked":
            // Jo's birthday crawl, as Jo: Theo and Dev are waiting on an answer.
            roster(S.birthdayId, as: S.jo)
        case "crawl-cap":
            CrawlCapSheet(cap: 12, going: 6, onDone: { _ in }).background(LN.card)
        case "crawl-host-row":
            page(S.birthdayId, as: S.jo)
        default:
            // "crawl-join": a crawl with room, and someone who isn't on it yet.
            page(S.westVillageId, as: S.ben, in: roomy)
        }
    }
}
#endif
