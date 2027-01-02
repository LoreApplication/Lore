import SwiftUI
import LoreCore

#if DEBUG
/// Part 5's screens for the screenshot harness: the morning after. Each name is a `crawl-…` screen;
/// a `-dark` one sets its own color scheme (`CrawlShot`).
///
/// Each draws the mount's own views over the made-up world (`CrawlSeed`) the morning after its
/// first crawl, Sunday Jan 17 2027 at 10:30 AM, under the crawl's name and time so it reads as the
/// page it sits on. The recap switch is passed in as on, so they draw with the shipping flags off.
/// No session, a store that keeps nothing, and photos that are drawn, not files.
enum CrawlRecapShots {
    /// The plan's ten (Part 5).
    static let names = ["crawl-morning-log-dark", "crawl-recap-ask-dark", "crawl-recap-dark", "crawl-recap-takes-dark",
                        "crawl-recap-roll-dark", "crawl-recap-roll-empty-dark", "crawl-recap-photo-dark",
                        "crawl-recap-card-dark", "crawl-recap", "crawl-recap-card"]

    private typealias S = CrawlSeed

    /// One screen: whose phone, and which part of the morning after.
    struct Scene: Equatable {
        enum Kind: Equatable { case page, log, photo, card }
        let person: CrawlPerson
        var kind = Kind.page
        var parts = Set(CrawlRecapView.Part.allCases)
        /// Nobody has added a photo.
        var rollIsEmpty = false
    }

    /// The morning after, by the seed's own clock.
    static let morning = S.Moment.morningAfter.date

    static func scene(_ name: String) -> Scene {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "crawl-morning-log":
            // Sam tapped in at three of the four bars: the log opens with those three.
            return Scene(person: S.sam, kind: .log)
        case "crawl-recap-ask":
            // Maya went and hasn't said how it was.
            return Scene(person: S.maya, parts: [.takes])
        case "crawl-recap-takes":
            return Scene(person: S.sam, parts: [.takes])
        case "crawl-recap-roll":
            return Scene(person: S.noah, parts: [.roll])
        case "crawl-recap-roll-empty":
            return Scene(person: S.noah, parts: [.roll], rollIsEmpty: true)
        case "crawl-recap-photo":
            // Noah hosts, and is looking at Jo's photo: "Hide from the roll" is there.
            return Scene(person: S.noah, kind: .photo)
        case "crawl-recap-card":
            return Scene(person: S.noah, kind: .card)
        default:
            // "crawl-recap": the whole morning after, on the host's phone.
            return Scene(person: S.noah)
        }
    }

    /// The made-up world that morning.
    static func world(_ scene: Scene) -> CrawlWorld {
        var world = S.world(at: .morningAfter)
        if scene.rollIsEmpty { world.photos[S.westVillageId] = [] }
        return world
    }

    static func seen(_ scene: Scene) -> CrawlSnapshot {
        CrawlVisibility.snapshot(of: S.westVillage, in: world(scene), for: .person(scene.person.id), now: morning)
            ?? CrawlSnapshot(plan: S.westVillage)
    }

    /// The first crawl's morning after as this person sees it.
    static func recap(_ scene: Scene) -> CrawlRecap? {
        CrawlRecap.make(of: S.westVillage, in: world(scene), for: .person(scene.person.id), now: morning)
    }

    /// What the log opens with for this person.
    static func seed(_ scene: Scene) -> CrawlNightSeed? {
        CrawlConversion.seeds(for: scene.person.id, in: world(scene), now: morning).first
    }

    /// The log as it opens that morning: the crawl's name, and the bars this person was at.
    static func log(_ scene: Scene) -> FlowState {
        var flow = FlowState()
        guard let seed = seed(scene) else { return flow }
        flow.date = seed.nightDate
        flow.fill(from: seed)
        return flow
    }

    /// The photo the pager opens on: the first that isn't the viewer's own.
    static func shownPhoto(_ content: CrawlRecapContent) -> String {
        (content.tiles.first { !$0.isMine } ?? content.tiles.first)?.id ?? ""
    }

    /// Nothing these screens do is kept.
    @MainActor private static var center: CrawlCenter { CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .signedOut }) }

    /// Drawn photos only: a folder with nothing in it.
    static var files: CrawlPhotoFiles {
        CrawlPhotoFiles(folder: FileManager.default.temporaryDirectory.appendingPathComponent("universe-bar-crawls-shots/photos"))
    }

    /// The mount itself, with the recap switch on.
    @MainActor static func mount(_ scene: Scene) -> CrawlRecapMount {
        CrawlRecapMount(snapshot: seen(scene), center: center, recapOn: true, now: { morning }, me: { scene.person },
                        store: { FailingCrawlStore() }, files: files, recap: recap(scene), parts: scene.parts,
                        // The line about the log goes with the take you've given.
                        logIsFilled: { $0.mine != nil })
    }

    /// The mount under the crawl's own name and time, on the page's night ground.
    @MainActor private static func page(_ scene: Scene) -> some View {
        let content = CrawlPageContent(seen(scene), now: morning)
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
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 28)
        }
        .background(CrawlPageView.ground.ignoresSafeArea())
        // Night in light mode too, like the page.
        .environment(\.colorScheme, .dark)
    }

    /// The roll's pager, open on someone else's photo.
    @MainActor @ViewBuilder private static func photo(_ scene: Scene) -> some View {
        if let recap = recap(scene) {
            let content = CrawlRecapMount.content(recap)
            CrawlPhotoPager(tiles: content.tiles, files: files, start: shownPhoto(content),
                            onTakeBack: { _ in }, onHide: { _ in }, onClose: {})
        }
    }

    /// The recap card, as it's shared: the whole card, fitted to the screen.
    @MainActor @ViewBuilder private static func card(_ scene: Scene) -> some View {
        if let recap = recap(scene) {
            GeometryReader { room in
                let size = CrawlRecapCardView.size
                let scale = min((room.size.width - 40) / size.width, (room.size.height - 40) / size.height)
                CrawlRecapCardView(card: CrawlRecapCardContent(recap), look: recap.plan.look)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .scaleEffect(max(scale, 0.1))
                    .frame(width: room.size.width, height: room.size.height)
            }
            .background(Facelift.Colors.background.ignoresSafeArea())
        }
    }

    @MainActor @ViewBuilder
    static func screen(_ name: String) -> some View {
        let scene = Self.scene(name)
        switch scene.kind {
        case .page: page(scene)
        case .log: CrawlMorningLogShot(flow: log(scene))
        case .photo: photo(scene)
        case .card: card(scene)
        }
    }
}

/// The log, opened filled in from the crawl. No session, and a draft store of its own, so nothing
/// typed on the phone shows and nothing here is kept.
private struct CrawlMorningLogShot: View {
    let flow: FlowState
    @StateObject private var model = AppModel()
    @StateObject private var auth = AuthModel()
    @State private var isPresented = true
    @State private var didLog = false

    var body: some View {
        AddFlowView(model: model, auth: auth, isPresented: $isPresented, didLogNight: $didLog, prefill: flow,
                    draftStore: LogDraftStore(folder: FileManager.default.temporaryDirectory
                        .appendingPathComponent("universe-bar-crawls-shots/log-\(UUID().uuidString)"), ownerId: { nil }))
    }
}
#endif
