import SwiftUI
import LoreCore

#if DEBUG
/// Part 2's screens for the screenshot harness: planning a crawl, its route and its page. Each name
/// is a `crawl-…` screen; a `-dark` one sets its own color scheme (`CrawlShot`).
///
/// The made-up world (`CrawlSeed`) a week before its first crawl, on a New York clock. No session,
/// no store that keeps anything, no map: the route is the sketch, and the walks are the grid rule's.
/// Every switch a screen depends on is passed in, so they draw with the shipping flags off.
enum CrawlPlanShots {
    static let names = ["crawl-row-dark", "crawl-make-empty-dark", "crawl-make-dark", "crawl-make-eight-dark",
                        "crawl-make-problem-dark", "crawl-stop-dark", "crawl-host-pick-dark", "crawl-page-dark",
                        "crawl-page-hosted-dark", "crawl-page-owner-dark", "crawl-make", "crawl-page"]

    private typealias S = CrawlSeed

    /// Saturday Jan 9 2027, 3 PM in New York: the first crawl is next Saturday.
    static let now = CrawlSeed.Moment.weekBefore.date
    private static let world = CrawlSeed.world(now: now)

    /// A crawl as one of the seed's people sees it.
    static func seen(_ plan: CrawlPlan, as person: CrawlPerson) -> CrawlSnapshot {
        CrawlVisibility.snapshot(of: plan, in: world, for: .person(person.id), now: now) ?? CrawlSnapshot(plan: plan)
    }

    /// Noah's own list, soonest first.
    static var yours: [CrawlSnapshot] {
        world.plans.filter { CrawlVisibility.isListed($0, in: world, for: .person(S.noah.id), now: now) }
            .sorted { $0.startsAt < $1.startsAt }
            .map { seen($0, as: S.noah) }
    }

    /// A draft with these bars, timed by the grid rule's walks.
    static func draft(_ places: [CrawlPlace], startsAt: Date, name: String = "", look: PlanLook = .midnight,
                      host: CrawlHost = .person(CrawlSeed.noah)) -> CrawlDraft {
        var draft = CrawlDraft(startsAt: startsAt, host: host, look: look, timeZoneId: S.timeZoneId)
        draft.name = name
        for place in places { draft.add(place) }
        draft.retime(legs: (try? GridWalkEstimator.legs(between: draft.crawlStops)) ?? [])
        return draft
    }

    static var westVillage: CrawlDraft {
        draft(S.westVillage.stops.map(\.place), startsAt: S.westVillage.startsAt, name: S.westVillage.name)
    }

    static var eight: CrawlDraft {
        draft(S.eightStop.stops.map(\.place), startsAt: S.eightStop.startsAt, name: S.eightStop.name, look: .dawn)
    }

    /// Employees Only set two minutes after Dante, six minutes' walk away: the line says so.
    static var tooTight: CrawlDraft {
        var draft = westVillage
        draft.setArrival("s3", to: S.at(16, 20, 53), calendar: S.calendar)
        return draft
    }

    /// Juniper Room's own crawl, as the one who set it up is changing it.
    static var hosted: CrawlDraft { CrawlDraft(changing: S.juniper) }

    /// Nothing these screens do is kept.
    @MainActor private static var center: CrawlCenter { CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .signedOut }) }

    @MainActor static func model(_ draft: CrawlDraft) -> CrawlMakerModel {
        let bars = [S.juniperRoom], venues = S.venues
        return CrawlMakerModel(draft: draft, hostBars: bars, venues: venues, center: center, routes: { GridWalkEstimator() },
                               me: { S.noah }, readHostBars: { _ in bars }, readVenues: { venues })
    }

    @MainActor private static func maker(_ draft: CrawlDraft) -> some View {
        CrawlMakerView(model: model(draft), showsHosts: true, sketch: true, onClose: {})
    }

    @MainActor private static func page(_ plan: CrawlPlan, as person: CrawlPerson) -> some View {
        CrawlPageView(snapshot: seen(plan, as: person), center: center, onClose: {}, now: { now }, me: { person }, sketch: true)
    }

    @MainActor @ViewBuilder
    static func screen(_ name: String) -> some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "crawl-row":
            // Under "Plan a night", where Explore puts it.
            ScrollView {
                VStack(spacing: 10) {
                    PlanMakeRow().padding(.horizontal, 16)
                    CrawlExploreRows(crawls: yours, canMake: true, showsHosts: true, onOpen: { _ in })
                }
                .padding(.top, 12)
            }
            .background(Facelift.Colors.background)
        case "crawl-make-empty":
            maker(draft([], startsAt: S.westVillage.startsAt))
        case "crawl-make":
            maker(westVillage)
        case "crawl-make-eight":
            maker(eight)
        case "crawl-make-problem":
            maker(tooTight)
        case "crawl-stop":
            // Half Moon Social on Juniper Room's crawl: a bar Lore knows, asked and not yet answered.
            let draft = hosted
            if let line = draft.lines().dropFirst(2).first, let stop = draft.stops.dropFirst(2).first {
                CrawlStopSheet(line: line, arrivesAt: stop.arrivesAt, isFirst: false, calendar: S.calendar,
                               partner: CrawlStopSheet.Partner(stop: stop, venue: S.halfMoonSocial),
                               onTime: { _ in }, onPartner: { _ in }, onRemove: {}, onDone: {})
                    .background(LN.card)
            }
        case "crawl-host-pick":
            CrawlHostPicker(choices: CrawlHostRules.choices(for: S.noah, bars: [S.juniperRoom]), picked: .bar(S.juniperRoom),
                            onPick: { _ in }, onDone: {})
                .background(LN.card)
        case "crawl-page-hosted":
            page(S.juniper, as: S.sam)
        case "crawl-page-owner":
            page(S.westVillage, as: S.noah)
        default:
            page(S.westVillage, as: S.sam)
        }
    }
}
#endif
