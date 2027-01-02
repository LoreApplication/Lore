import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Bar crawls (universe/bar-crawls, not in 1.1), in the app: with the shipping flags, every hook is
/// inert. Nothing shows on Explore, a crawl's link is left alone, and the log opens as it does today.
/// Offline: the made-up world (`CrawlSeed`), and no store but the one in memory.
@MainActor
final class CrawlHooksAppTests: XCTestCase {

    private let token = "0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a"

    private func seen(_ plan: CrawlPlan = CrawlSeed.westVillage, as viewer: CrawlViewer = .person(CrawlSeed.noah.id),
                          at moment: CrawlSeed.Moment = .atStopTwo) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: CrawlSeed.world(at: moment), for: viewer, now: moment.date))
    }

    private func size<V: View>(_ view: V) -> CGSize { XLLayoutProbe.fittingSize(view, width: 393, size: .large) }

    /// The height a view adds to a column that already has a line in it. (Measured alone, a hosted
    /// `EmptyView` is given a sliver of its own, so "nothing" is measured beside something.)
    private func added<V: View>(_ view: V) -> CGFloat {
        let line = Text("Plan a night").padding(20)
        return size(VStack(spacing: 0) { line; view }).height - size(VStack(spacing: 0) { line }).height
    }

    // MARK: The switch

    func testWithTheShippingFlagsEveryPieceIsOff() {
        for feature in CrawlFeature.allCases {
            XCTAssertFalse(CrawlSwitch.isOn(feature), "\(feature)")
        }
        XCTAssertFalse(CrawlSwitch.debugOverride, "the tests aren't launched with -LoreUniverseBarCrawls YES")
        XCTAssertNil(CrawlSwitch.debugMoment)
        XCTAssertFalse(CrawlSwitch.isSeeded)
    }

    func testOnlyTheLaunchArgumentTurnsTheWalkThroughOn() {
        XCTAssertTrue(CrawlSwitch.override(in: ["LoreUniverseBarCrawls": "YES"]))
        XCTAssertTrue(CrawlSwitch.override(in: ["LoreUniverseBarCrawls": "1"]))
        XCTAssertTrue(CrawlSwitch.override(in: ["LoreUniverseBarCrawls": true]))
        XCTAssertFalse(CrawlSwitch.override(in: ["LoreUniverseBarCrawls": "NO"]))
        XCTAssertFalse(CrawlSwitch.override(in: ["LoreUniverseBarCrawls": "maybe"]))
        XCTAssertFalse(CrawlSwitch.override(in: [:]))
        XCTAssertFalse(CrawlSwitch.override(in: ["LoreShotScreen": "plan-row"]))
        // A value left in the app's own defaults isn't a launch argument, and turns nothing on.
        UserDefaults.standard.set(true, forKey: CrawlSwitch.launchArgument)
        defer { UserDefaults.standard.removeObject(forKey: CrawlSwitch.launchArgument) }
        XCTAssertFalse(CrawlSwitch.override(in: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)))
        XCTAssertFalse(CrawlSwitch.isOn(.planning))
    }

    func testTheWalkThroughsClockIsOneOfTheSeedsMoments() {
        func moment(_ clock: String?, on: String = "YES") -> CrawlSeed.Moment? {
            var arguments: [String: Any] = ["LoreUniverseBarCrawls": on]
            arguments["LoreUniverseBarCrawlsClock"] = clock
            return CrawlSwitch.moment(in: arguments)
        }
        XCTAssertEqual(moment("before"), .weekBefore)
        XCTAssertEqual(moment("tonight"), .atStopTwo)
        XCTAssertEqual(moment("Morning"), .morningAfter)
        XCTAssertNil(moment(nil), "no clock named: the real one")
        XCTAssertNil(moment("yesterday"))
        XCTAssertNil(moment("tonight", on: "NO"), "the clock means nothing without the walk through")
    }

    // MARK: The doors

    func testWithTheFlagsOffNobodyIsLookingAndNothingIsKept() async {
        XCTAssertNil(CrawlServices.me())
        XCTAssertEqual(CrawlServices.viewer, .signedOut)
        XCTAssertTrue(CrawlServices.routes is GridWalkEstimator, "the grid rule under tests: the map is never asked")
        XCTAssertTrue((CrawlServices.plans as? LocalCrawlStore) === CrawlServices.local)
        let world = await CrawlServices.local.world
        XCTAssertEqual(world, .empty, "no seed without the walk through")
        XCTAssertFalse(FileManager.default.fileExists(atPath: CrawlWorldFile.standard.url.path), "and nothing on disk")
        XCTAssertLessThan(abs(CrawlServices.now().timeIntervalSinceNow), 5, "the real clock")
    }

    func testTheWorldsFileIsInApplicationSupport() {
        let url = CrawlWorldFile.standard.url
        XCTAssertEqual(url.lastPathComponent, "universe-bar-crawls.json")
        XCTAssertTrue(url.deletingLastPathComponent().path.hasSuffix("Application Support"), url.path)
    }

    func testTheWorldSurvivesItsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crawl-file-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = CrawlWorldFile(url: folder.appendingPathComponent("deep/\(CrawlWorldFile.name)"))
        XCTAssertNil(file.read(), "no file yet")
        let world = CrawlSeed.world(at: .morningAfter)
        file.write(world)
        XCTAssertEqual(file.read(), world)
        file.write(.empty)
        XCTAssertEqual(file.read(), .empty)
        // A file that isn't a world reads as nothing, and doesn't crash the launch.
        try Data("not json".utf8).write(to: file.url)
        XCTAssertNil(file.read())
        file.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        file.remove()
    }

    func testSigningOutTakesThePhonesCrawlsWithIt() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crawl-file-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = CrawlWorldFile(url: folder.appendingPathComponent(CrawlWorldFile.name))
        let now = CrawlSeed.Moment.weekBefore.date
        let store = LocalCrawlStore(world: CrawlSeed.world(now: now), now: { now }, onChange: { file.write($0) })
        try? await store.cancel(id: CrawlSeed.eightStopId, by: CrawlSeed.noah.id)
        XCTAssertEqual(file.read()?.plans.count, 4, "every change is written")
        await CrawlServices.signedOut(store: store, file: file)
        let world = await store.world
        XCTAssertEqual(world, .empty)
        XCTAssertNil(file.read())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
    }

    // MARK: Explore

    func testTheExploreSectionHasNothingToShow() {
        XCTAssertFalse(CrawlSwitch.isOn(.planning), "so Explore never makes it")
        // Part 1's stub was a literal EmptyView and this compared the two. Filled in, it's an `if`
        // that's false, which asks for no room at all.
        XCTAssertEqual(size(CrawlExploreSection()), .zero)
        XCTAssertEqual(size(CrawlExploreSection(isOn: false)), .zero)
        XCTAssertEqual(added(CrawlExploreSection()), 0, "it adds nothing to the page it's on")
        XCTAssertGreaterThan(added(Text("Plan a crawl")), 10, "and the measure does see a row")
    }

    // MARK: A crawl's link

    func testACrawlLinkIsLeftAlone() throws {
        for address in ["lore://crawl?t=\(token)", "https://loreapplication.github.io/Lore/crawl.html?t=\(token)"] {
            let url = try XCTUnwrap(URL(string: address))
            // The hook's own condition: the switch, then the link.
            XCTAssertNotNil(CrawlLink.parse(url))
            XCTAssertFalse(CrawlSwitch.isOn(.planning))
            // And nothing that comes before it in `openIncoming` takes a crawl link for its own.
            XCTAssertFalse(PasswordResetLink.isResetLink(url), address)
            XCTAssertFalse(PlanLink.isPlanLink(url), address)
            XCTAssertNil(PlanPageLink.planId(from: url), address)
            XCTAssertNil(IncomingLinks.mapsPlace(url), address)
            XCTAssertNil(InviteLink.parse(url), address)
        }
        XCTAssertNil(CrawlRouter.shared.link, "nothing has been handed to the router")
    }

    func testTheRouterHoldsALinkUntilItsPageCloses() throws {
        let router = CrawlRouter()
        XCTAssertNil(router.link)
        let link = try XCTUnwrap(CrawlLink(token: token))
        router.open(link)
        XCTAssertEqual(router.link, link)
        router.close()
        XCTAssertNil(router.link)
        XCTAssertNil(CrawlRouter.shared.link, "one of its own: the app's was never handed anything")
    }

    func testALinkThatOpensNothingSaysSoAndACrawlsLinkOpensItsPage() async throws {
        let now = CrawlSeed.Moment.weekBefore.date
        let store = LocalCrawlStore(world: CrawlSeed.world(now: now), now: { now })
        let center = CrawlCenter(plans: { store }, viewer: { .signedOut })
        // What the page is made from: the crawl as someone holding only the link may see it.
        let opened = await center.open(try XCTUnwrap(CrawlLink(token: CrawlSeed.juniperToken)))
        let snapshot = try XCTUnwrap(opened)
        XCTAssertEqual(snapshot.people, [], "nobody's name")
        XCTAssertNil(snapshot.mine)
        XCTAssertFalse(snapshot.isHost)
        XCTAssertNil(CrawlPageContent(snapshot, now: now).shareText, "and no link to pass on")
        let nothing = await center.open(try XCTUnwrap(CrawlLink(token: String(repeating: "f", count: 32))))
        XCTAssertNil(nothing, "the page says: This link isn't a crawl.")
        XCTAssertEqual(CrawlCopy.notACrawl, "This link isn't a crawl.")
    }

    func testTheLinkHostIsTheContentUntouchedWhenOff() {
        let content = Text("Plan a night").padding(20)
        XCTAssertEqual(size(content.modifier(CrawlLinkHost(isOn: false))), size(content))
        // On, it still takes no room of its own: a crawl's page opens over the app, and Part 4's pill is
        // drawn over the tab bar, only with the live switch on (`CrawlLiveAppTests`).
        XCTAssertEqual(size(content.modifier(CrawlLinkHost(isOn: true))), size(content))
        XCTAssertEqual(added(CrawlLiveMount.overTabBar()), 0, "nothing with the shipping flags")
    }

    // MARK: The morning after

    /// Part 5 filled the seed in (`CrawlMorningAppTests`). With the shipping flags it's still nil.
    func testThereIsNoCrawlToFillTheLogFrom() {
        XCTAssertFalse(CrawlSwitch.isOn(.recap), "so the log never asks")
        XCTAssertNil(CrawlMorning.seed(for: "2027-01-16"))
        XCTAssertNil(CrawlRecapMount.morningSeed(for: "2027-01-16"))
    }

    func testTheLogFillsInFromACrawl() {
        let seed = CrawlNightSeed(crawlId: CrawlSeed.westVillageId, nightDate: "2027-01-16", title: "West Village Winter Crawl", stops: [
            .init(place: CrawlSeed.barPisellino, minutes: 20 * 60 + 4),
            .init(place: CrawlSeed.employeesOnly, minutes: 22 * 60 + 34),
            .init(place: CrawlSeed.smalls, minutes: 23 * 60 + 47),
            .init(place: CrawlPlace(name: "Somewhere after", category: .other), minutes: 30),
        ], people: [CrawlSeed.noah, CrawlSeed.ava])
        var flow = FlowState()
        flow.date = "2027-01-16"
        flow.fill(from: seed)
        XCTAssertEqual(flow.title, "West Village Winter Crawl")
        XCTAssertEqual(flow.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls", "Somewhere after"], "in the crawl's order")
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [20 * 60 + 4, 22 * 60 + 34, 23 * 60 + 47, 30], "at the times they got there")
        XCTAssertEqual(flow.stops.map(\.category), [.drinks, .drinks, .activity, .other])
        XCTAssertEqual(flow.stops.map(\.area), ["West Village", "West Village", "West Village", nil])
        XCTAssertEqual(flow.stops.map(\.latitude), [40.7330, 40.7325, 40.7346, nil])
        XCTAssertEqual(flow.stops.map(\.subtype), [nil, nil, nil, nil], "a crawl stop is never someone's place")
        XCTAssertTrue(flow.stops.allSatisfy { !$0.pending && $0.hasTime })
        XCTAssertEqual(Set(flow.stops.map(\.id)).count, 4)
        XCTAssertTrue(flow.nightOnly, "one tap for how it was")
        XCTAssertEqual(flow.tagged, [], "nobody is tagged until the person saving taps")
        XCTAssertEqual(flow.person, "", "nobody is on it until you save")
        XCTAssertEqual(flow.phase, "log", "it opens on the log, there to change")
        XCTAssertNil(flow.nightTake, "how it was is theirs to say")
        XCTAssertFalse(flow.onlyMe)
        XCTAssertEqual(flow.date, "2027-01-16")
        // Lore filled it in, so it goes with its night; what you change is yours.
        XCTAssertFalse(LogDateChange.stays(flow.stops[0].fill, on: "2027-01-17"))
        flow.stops[0].name = "Dante"
        XCTAssertTrue(LogDateChange.stays(flow.stops[0].fill, on: "2027-01-17"))
    }

    func testFillingFromACrawlKeepsWhoYouHadAlreadyTagged() {
        let sam = CrawlSeed.sam.friend
        var flow = FlowState()
        flow.tagged = [sam]
        flow.fill(from: CrawlNightSeed(crawlId: "c", nightDate: "2027-01-16", title: "A crawl",
                                       stops: [.init(place: CrawlSeed.dante, minutes: 21 * 60)], people: [CrawlSeed.ava]))
        XCTAssertEqual(flow.tagged, [sam], "it adds nobody, and takes nobody off")
    }

    // MARK: The mounts and the screens

    /// Parts 3, 4 and 5 filled the RSVP, live and recap mounts in. With the shipping flags they still
    /// add nothing to the page: the switches are off and nobody's signed in (`CrawlRSVPAppTests`,
    /// `CrawlLiveAppTests` and `CrawlRecapAppTests` have what they draw when they're on).
    func testTheMountsDrawNothingYet() throws {
        let center = CrawlCenter(plans: { FailingCrawlStore() }, viewer: { .signedOut })
        for moment in CrawlSeed.Moment.allCases {
            let snapshot = try seen(at: moment)
            XCTAssertEqual(added(CrawlRSVPMount(snapshot: snapshot, center: center)), 0, "\(moment)")
            XCTAssertEqual(added(CrawlLiveMount(snapshot: snapshot, center: center)), 0, "\(moment)")
            XCTAssertEqual(added(CrawlRecapMount(snapshot: snapshot, center: center)), 0, "\(moment)")
        }
    }

    /// Part 1 pinned every list empty "until its part". Parts 2 to 5 are in, so each list is the plan's
    /// (`CrawlPlanShotTests`, `CrawlRSVPShotTests`, `CrawlLiveShotTests`, `CrawlRecapShotTests`).
    func testOnlyThePartsThatAreInHaveScreensToShoot() {
        XCTAssertEqual(CrawlPlanShots.names.count, 12)
        XCTAssertEqual(CrawlRSVPShots.names.count, 14, "the plan's thirteen, and the host's own row")
        XCTAssertEqual(CrawlLiveShots.names.count, 11)
        XCTAssertEqual(CrawlRecapShots.names.count, 10)
        XCTAssertEqual(CrawlShot.screens,
                       CrawlPlanShots.names + CrawlRSVPShots.names + CrawlLiveShots.names + CrawlRecapShots.names,
                       "so the harness takes no other name for a crawl screen")
        XCTAssertFalse(CrawlShot.screens.contains("plan-row-dark"))
        XCTAssertTrue(CrawlShot.isDark("crawl-page-dark"))
        XCTAssertFalse(CrawlShot.isDark("crawl-page"))
        XCTAssertEqual(CrawlShot.ny.timeZone.identifier, "America/New_York")
        XCTAssertEqual(added(CrawlShot(name: "crawl-nothing")), 0, "a name that isn't a crawl screen draws nothing")
    }
}
