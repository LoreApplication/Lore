import SwiftUI
import LoreCore

#if DEBUG
/// Part 4's screens for the screenshot harness: the night itself. Each name is a `crawl-…` screen;
/// a `-dark` one sets its own color scheme (`CrawlShot`).
///
/// Each draws the mount's own views over a fixed snapshot of the made-up world (`CrawlSeed`) at one
/// minute of its first crawl's night, Saturday Jan 16 2027, under the crawl's name and time so it
/// reads as the page it sits on. The live switch is passed in as on, so they draw with the shipping
/// flags off. No session, and a store that keeps nothing.
enum CrawlLiveShots {
    /// The plan's eleven (Part 4).
    static let names = ["crawl-live-before-dark", "crawl-live-stop-dark", "crawl-live-here-dark", "crawl-live-walking-dark",
                        "crawl-live-move-dark", "crawl-live-late-dark", "crawl-live-host-dark", "crawl-live-last-dark",
                        "crawl-live-pill-dark", "crawl-live-stop", "crawl-live-host"]

    private typealias S = CrawlSeed

    /// One screen: whose phone, and what minute of the night.
    struct Scene: Equatable {
        let person: CrawlPerson
        let time: Date
        /// "Running late" is showing its two choices.
        var lateOpen = false
        /// The host's "Time to move" is across the top.
        var banner = false
        /// The pill over the tab bar, not the crawl's page.
        var pill = false
    }

    static func scene(_ name: String) -> Scene {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "crawl-live-before":
            // 7:30 PM, half an hour before. Noah hosts, so "Start the crawl" is there too.
            return Scene(person: S.noah, time: S.at(16, 19, 30))
        case "crawl-live-here":
            // Ava tapped "I'm here" at Dante.
            return Scene(person: S.ava, time: S.Moment.atStopTwo.date)
        case "crawl-live-walking":
            // 9:08 PM: on the way to Dante.
            return Scene(person: S.maya, time: S.at(16, 21, 8))
        case "crawl-live-move":
            // 9:06 PM: Noah said it's time to move a minute ago.
            return Scene(person: S.maya, time: S.at(16, 21, 6), banner: true)
        case "crawl-live-late":
            return Scene(person: S.maya, time: S.Moment.atStopTwo.date, lateOpen: true)
        case "crawl-live-host":
            // 10:20 PM at Dante: it's about time to head to Employees Only, so the button is lit.
            return Scene(person: S.noah, time: S.at(16, 22, 20))
        case "crawl-live-last":
            // 11:50 PM at Smalls, the last stop.
            return Scene(person: S.noah, time: S.at(16, 23, 50))
        case "crawl-live-pill":
            return Scene(person: S.maya, time: S.Moment.atStopTwo.date, pill: true)
        default:
            // "crawl-live-stop": 9:40 PM, stop 2 of 4. Maya hasn't tapped anything tonight.
            return Scene(person: S.maya, time: S.Moment.atStopTwo.date)
        }
    }

    /// The first crawl as someone sees it at one minute of its night.
    static func seen(as person: CrawlPerson, at time: Date) -> CrawlSnapshot {
        CrawlVisibility.snapshot(of: S.westVillage, in: S.world(now: time), for: .person(person.id), now: time)
            ?? CrawlSnapshot(plan: S.westVillage)
    }

    static func seen(_ scene: Scene) -> CrawlSnapshot { seen(as: scene.person, at: scene.time) }

    /// The banner a scene shows: the latest "Time to move", while it's up.
    static func banner(_ scene: Scene) -> CrawlMoveNote? {
        let snapshot = seen(scene)
        return CrawlMoveRules.current(snapshot.live, plan: snapshot.plan, going: snapshot.people, now: scene.time)
    }

    /// Nothing these screens do is kept.
    @MainActor private static var center: CrawlCenter { CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .signedOut }) }

    /// The mount itself, with the live switch on.
    @MainActor static func mount(_ scene: Scene) -> CrawlLiveMount {
        CrawlLiveMount(snapshot: seen(scene), center: center, liveOn: true, now: { scene.time }, me: { scene.person },
                       store: { FailingCrawlStore() }, moves: RecordingCrawlMoves(), lateOpen: scene.lateOpen)
    }

    /// The mount under the crawl's own name and time, on the page's night ground.
    @MainActor private static func page(_ scene: Scene) -> some View {
        let snapshot = seen(scene)
        let content = CrawlPageContent(snapshot, now: scene.time)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(content.kicker).font(WeekType.mono(14)).foregroundColor(Color(red: 0.96, green: 0.87, blue: 0.89))
                Text(content.title)
                    .font(WeekType.serif(40, .largeTitle)).tracking(-0.8).foregroundColor(WeekDark.text)
                    .minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Text(content.when).font(WeekType.mono(16)).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                mount(scene).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, scene.banner ? 22 : 36).padding(.bottom, 28)
        }
        // On the real page the banner floats over the sky. Here there's no sky, so the words
        // start under it, however tall it is at this text size.
        .safeAreaInset(edge: .top, spacing: 0) {
            if scene.banner, let note = banner(scene) {
                CrawlMoveBanner(note: note).padding(.horizontal, 16).padding(.top, 14)
            }
        }
        .background(CrawlPageView.ground.ignoresSafeArea())
        // Night in light mode too, like the page.
        .environment(\.colorScheme, .dark)
    }

    /// The pill where it sits in the app: over the tab bar, on Explore's crawl rows.
    @MainActor private static func pill(_ scene: Scene) -> some View {
        let snapshot = seen(scene)
        let found = CrawlLivePillHost.pick(from: [snapshot], now: scene.time, live: true)
        return ScrollView {
            CrawlExploreRows(crawls: [snapshot], canMake: true, showsHosts: false, onOpen: { _ in })
                .padding(.top, 24)
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TabBarView(tab: .explore, onTab: { _ in }, onAdd: {})
        }
        .overlay(alignment: .bottom) {
            if let found {
                CrawlLivePill(text: found.text, action: {})
                    .padding(.horizontal, 24).padding(.bottom, CrawlLivePillHost.lift)
            }
        }
        .modifier(TabSkyHost(following: 5))
    }

    @MainActor @ViewBuilder
    static func screen(_ name: String) -> some View {
        let scene = Self.scene(name)
        if scene.pill { pill(scene) } else { page(scene) }
    }
}
#endif
