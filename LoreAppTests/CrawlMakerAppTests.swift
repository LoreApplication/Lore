import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Making a crawl (`CrawlMakerModel`): the bars get their times from the walks, a time set by hand
/// is kept, a late answer never overwrites a newer one, and a saved crawl joins Your crawls. Offline:
/// `FixedRouteEstimator` for the walks, and a `LocalCrawlStore` in memory over the made-up world.
@MainActor
final class CrawlMakerAppTests: XCTestCase {

    private typealias S = CrawlSeed

    private let now = CrawlSeed.Moment.weekBefore.date
    private let ny = CrawlSeed.calendar

    // MARK: Fixtures

    /// The store a center reads, swappable mid-test.
    private final class Door: @unchecked Sendable {
        var store: any CrawlPlanStoring
        init(_ store: any CrawlPlanStoring) { self.store = store }
    }

    /// Holds whoever waits until it's opened, and counts who has arrived.
    private actor Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        private(set) var arrivals = 0

        func wait() async {
            arrivals += 1
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// The first ask waits at the gate and then says every walk is 30 minutes; every later ask says 5 at once.
    private final class Staged: CrawlRouteEstimating, @unchecked Sendable {
        let gate = Gate()
        private let lock = NSLock()
        private var asked = 0

        private func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            asked += 1
            return asked
        }

        var asks: Int {
            lock.lock()
            defer { lock.unlock() }
            return asked
        }

        func legs(between stops: [CrawlStop]) async throws -> [CrawlLeg] {
            if next() == 1 {
                await gate.wait()
                return try await FixedRouteEstimator(fallback: 30).legs(between: stops)
            }
            return try await FixedRouteEstimator(fallback: 5).legs(between: stops)
        }
    }

    private func local() -> LocalCrawlStore {
        let now = self.now
        return LocalCrawlStore(world: S.world(now: now), now: { now }, makeId: CrawlSerialIds().maker)
    }

    private func center(_ door: Door, as person: CrawlPerson = CrawlSeed.sam) -> CrawlCenter {
        CrawlCenter(plans: { door.store }, viewer: { .person(person.id) })
    }

    private func empty(host: CrawlPerson = CrawlSeed.sam) -> CrawlDraft {
        CrawlDraft(startsAt: S.at(23, 20), host: .person(host), timeZoneId: S.timeZoneId)
    }

    private func maker(_ draft: CrawlDraft? = nil, routes: any CrawlRouteEstimating = FixedRouteEstimator(minutes: [6, 9, 4]),
                       center: CrawlCenter? = nil, me: CrawlPerson? = CrawlSeed.sam, changing: String? = nil, going: Int = 1,
                       bars: [CrawlVenue] = [], venues: [CrawlVenue] = CrawlSeed.venues) -> CrawlMakerModel {
        CrawlMakerModel(draft: draft ?? empty(), changing: changing, going: going,
                        center: center ?? self.center(Door(FailingCrawlStore())), routes: { routes }, me: { me },
                        readHostBars: { _ in bars }, readVenues: { venues })
    }

    private func times(_ model: CrawlMakerModel) -> [String] { model.lines.map(\.time) }
    private func names(_ model: CrawlMakerModel) -> [String] { model.lines.map(\.name) }

    private func arrived(at gate: Gate, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if await gate.arrivals > 0 { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("the route was never asked for", file: file, line: line)
    }

    // MARK: The walks set the times

    func testThreeStopsGetTheirTimesFromTheLegs() async {
        let model = maker()
        XCTAssertEqual(model.lines, [])
        XCTAssertEqual(model.hint, "A crawl is three bars or more.")
        XCTAssertFalse(model.isRouting)

        XCTAssertTrue(model.add(S.barPisellino))
        XCTAssertFalse(model.isRouting, "one bar has no walk to ask about")
        XCTAssertTrue(model.add(S.dante))
        XCTAssertTrue(model.isRouting, "two bars: the walk between them is on its way")
        XCTAssertEqual(times(model), ["8 PM", "8:45 PM"], "a usual stay apart until the walk is in")
        XCTAssertTrue(model.add(S.smalls))
        await model.settle()

        XCTAssertFalse(model.isRouting)
        XCTAssertEqual(names(model), ["Bar Pisellino", "Dante", "Smalls"])
        XCTAssertEqual(times(model), ["8 PM", "8:51 PM", "9:45 PM"], "each a usual stay and the walk after the one before")
        XCTAssertEqual(model.lines.map(\.walk), ["6 min walk", "9 min walk", nil], "from the map, so no about")
        XCTAssertEqual(model.draft.legs.map(\.walkMinutes), [6, 9])
        XCTAssertEqual(model.draft.distance, "0.7 miles on foot")
        XCTAssertEqual(model.problems, [])
        XCTAssertNil(model.hint)
        XCTAssertNil(model.standingProblem)
        XCTAssertNil(model.line)
        XCTAssertEqual(model.troubled, [])
    }

    func testAnEstimatedWalkSaysAbout() async {
        let model = maker(routes: GridWalkEstimator())
        for place in [S.barPisellino, S.dante, S.employeesOnly, S.smalls] { model.add(place) }
        await model.settle()
        XCTAssertEqual(model.lines.map(\.walk), ["about 6 min walk", "about 6 min walk", "about 8 min walk", nil])
        XCTAssertEqual(times(model), ["8 PM", "8:51 PM", "9:42 PM", "10:35 PM"])
        XCTAssertEqual(model.draft.distance, "0.9 miles on foot")
    }

    func testAHandSetTimeIsKept() async {
        let model = maker()
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        await model.settle()

        model.setArrival("s2", to: S.at(23, 21, 30))
        XCTAssertEqual(times(model), ["8 PM", "9:30 PM", "10:24 PM"], "the one after follows on from it")
        XCTAssertTrue(model.draft.stops[1].timeIsSet)

        // Another bar asks for the walks again: the time set by hand is still there when they land.
        model.add(S.employeesOnly)
        await model.settle()
        XCTAssertEqual(times(model), ["8 PM", "9:30 PM", "10:24 PM", "11:13 PM"])
        XCTAssertEqual(model.draft.legs.map(\.walkMinutes), [6, 9, 4])

        // The first bar's time is the start: the whole night moves, the hand-set one with it.
        model.setArrival("s1", to: S.at(23, 19, 30))
        XCTAssertEqual(times(model), ["7:30 PM", "9 PM", "9:54 PM", "10:43 PM"])
        XCTAssertEqual(PlanTime.label(model.draft.startsAt, ny), "7:30 PM")

        // So does picking another day.
        model.start(at: S.at(24, 19, 30))
        XCTAssertEqual(times(model), ["7:30 PM", "9 PM", "9:54 PM", "10:43 PM"])
        XCTAssertEqual(PlanTime.day(model.draft.startsAt, ny), "Sun, Jan 24")
    }

    func testATimeThatLeavesNoTimeToWalkIsSaidAtOnce() async {
        let model = maker()
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        await model.settle()
        model.setArrival("s3", to: S.at(23, 20, 55))
        XCTAssertEqual(model.problems, [.notEnoughTimeToWalk(stopId: "s3", walkMinutes: 9)])
        XCTAssertEqual(model.standingProblem, "Smalls is a 9 minute walk from the bar before it. Give it a little longer.")
        XCTAssertEqual(model.troubled, ["s3"])
        XCTAssertNil(model.line, "it's said on the form; nothing was sent")
        model.setArrival("s3", to: S.at(23, 20, 30))
        XCTAssertEqual(model.problems, [.outOfOrder(stopId: "s3")])
        XCTAssertEqual(model.standingProblem, "Smalls is set before the bar before it. Give it a later time, or move it up.")
    }

    // MARK: The newest ask wins

    func testAnAnswerThatArrivesLateDoesNotOverwriteANewerOne() async {
        let staged = Staged()
        let model = maker(routes: staged)
        model.add(S.barPisellino)
        model.add(S.dante)
        // The first ask is out, and held.
        let first = model.routing
        XCTAssertNotNil(first)
        await arrived(at: staged.gate)
        XCTAssertTrue(model.isRouting)
        XCTAssertEqual(times(model), ["8 PM", "8:45 PM"])

        // A third bar: a second ask, answered at once.
        model.add(S.smalls)
        await model.settle()
        XCTAssertEqual(staged.asks, 2)
        XCTAssertFalse(model.isRouting)
        XCTAssertEqual(model.draft.legs.map(\.walkMinutes), [5, 5])
        XCTAssertEqual(times(model), ["8 PM", "8:50 PM", "9:40 PM"])

        // Now the first answer arrives: thirty minutes, for a route of two bars that's gone.
        await staged.gate.open()
        await first?.value
        XCTAssertEqual(model.draft.legs.map(\.walkMinutes), [5, 5], "the late answer is dropped")
        XCTAssertEqual(times(model), ["8 PM", "8:50 PM", "9:40 PM"])
        XCTAssertFalse(model.isRouting)
    }

    func testSavingWaitsForTheWalksOnTheirWay() async throws {
        let staged = Staged()
        let store = local()
        let center = self.center(Door(store))
        let model = maker(routes: staged, center: center)
        model.add(S.barPisellino)
        model.add(S.dante)
        await arrived(at: staged.gate)
        XCTAssertTrue(model.isRouting)
        // Three would send; it's the walks the save is waiting on.
        let third = CrawlLeg(fromStopId: "s1", toStopId: "s2", meters: 400, walkMinutes: 5)
        XCTAssertEqual(third.source, .estimate)

        let saving = Task { await model.save() }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(model.isSaving, "held until the walks are in")
        await staged.gate.open()
        let saved = await saving.value
        XCTAssertNil(saved, "two bars isn't a crawl")
        XCTAssertEqual(model.line, "A crawl is three bars or more. Add another.")
        XCTAssertEqual(model.draft.legs.map(\.walkMinutes), [30], "and the walk it waited for is in")
        XCTAssertFalse(model.isSaving)
    }

    // MARK: Changing the order

    func testMovingAStopAsksForTheWalksAgain() async {
        let model = maker()
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        await model.settle()

        model.moveDown("s1")
        XCTAssertTrue(model.isRouting)
        await model.settle()
        XCTAssertEqual(names(model), ["Dante", "Bar Pisellino", "Smalls"])
        XCTAssertEqual(times(model), ["8 PM", "8:51 PM", "9:45 PM"], "the first bar is always the start")
        XCTAssertEqual(model.draft.legs.map(\.fromStopId), ["s2", "s1"])

        model.moveUp("s3")
        await model.settle()
        XCTAssertEqual(names(model), ["Dante", "Smalls", "Bar Pisellino"])

        // Dragging one row over another puts it there.
        model.move("s1", onto: "s2")
        await model.settle()
        XCTAssertEqual(names(model), ["Bar Pisellino", "Dante", "Smalls"])
        XCTAssertEqual(model.draft.legs.map(\.walkMinutes), [6, 9])

        // Nowhere to go: nothing is asked.
        let before = model.routing
        model.moveUp("s1")
        model.moveDown("s3")
        model.move("s2", onto: "s2")
        model.move("nothing", onto: "s1")
        XCTAssertFalse(model.isRouting)
        XCTAssertEqual(names(model), ["Bar Pisellino", "Dante", "Smalls"])
        XCTAssertTrue(before == model.routing)
    }

    func testTakingAStopOff() async {
        let model = maker()
        for place in [S.barPisellino, S.dante, S.smalls, S.employeesOnly] { model.add(place) }
        await model.settle()
        model.remove("s2")
        await model.settle()
        XCTAssertEqual(names(model), ["Bar Pisellino", "Smalls", "Employees Only"])
        XCTAssertEqual(times(model), ["8 PM", "8:51 PM", "9:45 PM"])
        model.remove("s1")
        model.remove("s3")
        await model.settle()
        XCTAssertEqual(names(model), ["Employees Only"])
        XCTAssertEqual(times(model), ["8 PM"], "what's left keeps the night's start")
        XCTAssertEqual(model.draft.legs, [])
        XCTAssertFalse(model.isRouting)
        XCTAssertEqual(model.hint, "Two more bars make it a crawl.")
    }

    // MARK: What can't be a stop

    func testAPrivatePlaceIsRefusedWithOneLine() async {
        let model = maker()
        XCTAssertFalse(model.add(InviteStop(name: "Sam's place", latitude: 40.73, longitude: -74, category: .other, isPrivate: true)))
        XCTAssertEqual(model.line, "Someone's place can't be on a crawl. Pick a bar.")
        XCTAssertEqual(model.lines, [], "and it isn't on the route")
        XCTAssertNil(model.routing)
        // A bar from the same search is.
        XCTAssertTrue(model.add(InviteStop(name: "Dante", area: "West Village", latitude: 40.7352, longitude: -74.0060, category: .drinks)))
        XCTAssertNil(model.line, "the line goes once something's added")
        XCTAssertEqual(model.draft.stops.map(\.place), [S.dante])
        XCTAssertFalse(model.add(InviteStop(name: "   ")), "a place with no name isn't one")
    }

    func testANinthBarIsRefused() async {
        let model = maker(CrawlDraft(changing: S.eightStop))
        XCTAssertFalse(model.isRouting, "a saved crawl arrives with its walks")
        XCTAssertFalse(model.add(S.dante))
        XCTAssertEqual(model.line, "Eight bars is as long as a crawl gets.")
        XCTAssertEqual(model.lines.count, 8)
    }

    // MARK: Sending it

    func testSavingShowsTheCrawlInCrawlCenter() async throws {
        let store = local()
        let center = self.center(Door(store))
        await center.refresh()
        XCTAssertEqual(center.crawls.map(\.plan.name), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "East Village, All Eight"])

        let model = maker(center: center)
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        model.setName("Sam's Saturday")
        model.setLook(.dusk)
        let saved = await model.save()
        let plan = try XCTUnwrap(saved)
        XCTAssertNil(model.line)
        XCTAssertFalse(model.isSaving)
        XCTAssertEqual(plan.name, "Sam's Saturday")
        XCTAssertEqual(plan.look, .dusk)
        XCTAssertEqual(plan.host, .person(S.sam))
        XCTAssertEqual(plan.organizerId, S.sam.id)
        XCTAssertEqual(plan.stops.map(\.place.name), ["Bar Pisellino", "Dante", "Smalls"])
        XCTAssertEqual(plan.stops.map { PlanTime.label($0.arrivesAt, ny) }, ["8 PM", "8:51 PM", "9:45 PM"])
        XCTAssertEqual(plan.legs.map(\.walkMinutes), [6, 9], "the walks it was timed with are the ones kept")
        XCTAssertEqual(plan.legs.map(\.source), [.maps, .maps])
        XCTAssertEqual(plan.timeZoneId, "America/New_York")

        XCTAssertEqual(center.crawls.map(\.plan.name), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Sam's Saturday",
                                                       "East Village, All Eight"], "on Your crawls, in its place by when it starts")
        let mine = try XCTUnwrap(center.open(plan.id))
        XCTAssertTrue(mine.isHost)
        XCTAssertEqual(mine.people, [S.sam], "whoever makes it is going")
        XCTAssertNotNil(CrawlPageContent(mine, now: now).shareText, "and holds the link to send")
        let world = await store.world
        XCTAssertEqual(world.plans.count, 5)
    }

    func testAnUnnamedCrawlIsNamedForItsDay() async throws {
        let store = local()
        let model = maker(center: center(Door(store)))
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        let saved = await model.save()
        XCTAssertEqual(saved?.name, "Saturday's crawl")
    }

    func testAFailedSaveKeepsTheDraftAndSaysOneLine() async throws {
        let store = local()
        let door = Door(FailingCrawlStore())
        let center = self.center(door)
        let model = maker(center: center)
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        model.setName("Sam's Saturday")
        await model.settle()
        let before = model.draft

        let failed = await model.save()
        XCTAssertNil(failed)
        XCTAssertEqual(model.line, "Couldn't save the crawl. Try again.")
        XCTAssertEqual(model.draft, before, "everything that was typed and picked is still there")
        XCTAssertFalse(model.isSaving)
        XCTAssertEqual(center.crawls, [])

        // Tapping again once the store is back sends it, and the line goes.
        door.store = store
        let saved = await model.save()
        XCTAssertEqual(saved?.name, "Sam's Saturday")
        XCTAssertNil(model.line)
        XCTAssertEqual(center.crawls.map(\.plan.name).contains("Sam's Saturday"), true)
    }

    func testTheSecondStopCantBeSent() async {
        let store = local()
        let center = self.center(Door(store))
        let model = maker(center: center)
        model.add(S.barPisellino)
        model.add(S.dante)
        await model.settle()
        XCTAssertEqual(model.problems, [.tooFewStops])
        XCTAssertNil(model.standingProblem, "a crawl that isn't finished isn't told off for it")
        XCTAssertEqual(model.hint, "One more bar makes it a crawl.")

        let saved = await model.save()
        XCTAssertNil(saved, "two stops isn't a crawl")
        XCTAssertEqual(model.line, "A crawl is three bars or more. Add another.", "said once Send is tapped")
        XCTAssertEqual(names(model), ["Bar Pisellino", "Dante"], "the draft is kept")
        let world = await store.world
        XCTAssertEqual(world.plans.count, 4, "nothing reached the store")

        // The third makes it one.
        model.add(S.smalls)
        XCTAssertNil(model.line)
        let sent = await model.save()
        XCTAssertNotNil(sent)
    }

    func testNobodyCantSaveACrawl() async {
        let store = local()
        let model = maker(center: center(Door(store)), me: nil)
        for place in [S.barPisellino, S.dante, S.smalls] { model.add(place) }
        let saved = await model.save()
        XCTAssertNil(saved)
        XCTAssertEqual(model.line, "Sign in to plan a crawl.")
        let world = await store.world
        XCTAssertEqual(world.plans.count, 4)
    }

    // MARK: Changing one of yours

    func testChangingOneOfYours() async throws {
        let store = local()
        let center = self.center(Door(store), as: S.noah)
        await center.refresh()
        let snapshot = try XCTUnwrap(center.open(S.westVillageId))

        let me = CrawlServices.me
        defer { CrawlServices.me = me }
        CrawlServices.me = { S.noah }
        let model = CrawlMakerModel.change(snapshot, center: center)
        XCTAssertTrue(model.isChanging)
        XCTAssertEqual(model.changing, S.westVillageId)
        XCTAssertEqual(model.going, 6, "everyone going, the host included")
        XCTAssertNil(model.routing, "its walks came with it: nothing is asked")
        XCTAssertEqual(times(model), ["8 PM", "9:15 PM", "10:30 PM", "11:45 PM"])
        XCTAssertEqual(model.problems, [])

        model.setName("West Village, Take Two")
        model.setArrival("s4", to: S.at(16, 23, 30))
        let saved = await model.save()
        XCTAssertEqual(saved?.id, S.westVillageId, "the same crawl, not another")
        XCTAssertEqual(saved?.token, S.westVillageToken, "and the same link")
        XCTAssertEqual(center.open(S.westVillageId)?.plan.name, "West Village, Take Two")
        XCTAssertEqual(center.open(S.westVillageId)?.plan.stops.last.map { PlanTime.label($0.arrivesAt, ny) }, "11:30 PM")
        XCTAssertEqual(center.crawls.count, 4)

        // On a bar's crawl the count is the bar's number, since the names are friends only.
        let juniper = try XCTUnwrap(center.open(S.juniperId))
        XCTAssertEqual(CrawlMakerModel.change(juniper, center: center).going, 12)
    }

    // MARK: Who hosts, and partner bars

    func testPickingABarYouSpeakFor() async {
        let model = maker(center: nil, me: S.noah, bars: [S.juniperRoom])
        XCTAssertFalse(model.showsHostPicker, "not until it's read who you speak for")
        await model.load()
        XCTAssertTrue(model.showsHostPicker)
        XCTAssertEqual(model.hostChoices, [.person(S.noah), .bar(S.juniperRoom)])

        for place in [S.barPisellino, S.theLantern.place, S.nightHeron.place] { model.add(place) }
        await model.settle()
        model.pick(.bar(S.juniperRoom))
        XCTAssertEqual(model.draft.host, .bar(S.juniperRoom))
        XCTAssertEqual(model.draft.access, .link)
        XCTAssertEqual(model.standingProblem, "Juniper Room hosts this crawl, so it has to be one of the stops.")

        model.add(S.juniperRoom.place)
        await model.settle()
        XCTAssertNil(model.standingProblem)
        XCTAssertEqual(model.lines.map(\.mark), [nil, nil, nil, "Host"])
        model.pick(.person(S.noah))
        XCTAssertEqual(model.lines.map(\.mark), [nil, nil, nil, nil])
    }

    func testSomeoneWithNoBarIsTheHostAndIsNotAsked() async {
        let model = maker()
        await model.load()
        XCTAssertFalse(model.showsHostPicker)
        XCTAssertEqual(model.hostChoices, [.person(S.sam)])
        XCTAssertEqual(model.draft.host, .person(S.sam))
    }

    func testNamingAPartnerBar() async {
        let model = maker(center: nil, me: S.noah, bars: [S.juniperRoom])
        for place in [S.juniperRoom.place, S.theLantern.place, S.barPisellino] { model.add(place) }
        XCTAssertNil(model.partnerVenue(at: "s2"), "not until it's read which bars Lore knows")
        await model.load()
        await model.settle()
        XCTAssertEqual(model.partnerVenue(at: "s2"), S.theLantern)
        XCTAssertNil(model.partnerVenue(at: "s3"), "Bar Pisellino has no page of its own: it can't be named a partner")
        XCTAssertEqual(model.partnerVenue(at: "s1"), S.juniperRoom, "while a person hosts, any bar Lore knows can be asked")
        XCTAssertNil(model.partnerVenue(at: "s9"))

        model.setPartner(true, at: "s2")
        XCTAssertEqual(model.draft.stops[1].partner, CrawlPartnerSlot(venue: S.theLantern), "asked, with no code until it's saved")
        XCTAssertEqual(model.lines.map(\.mark), [nil, "Partner, asked", nil])
        // A place that isn't a known bar stays as it is, switch or no switch.
        model.setPartner(true, at: "s3")
        XCTAssertNil(model.draft.stops[2].partner)

        model.pick(.bar(S.juniperRoom))
        XCTAssertNil(model.partnerVenue(at: "s1"), "the host bar isn't its own partner")
        XCTAssertEqual(model.lines.map(\.mark), ["Host", "Partner, asked", nil])

        model.setPartner(false, at: "s2")
        XCTAssertNil(model.draft.stops[1].partner)
        XCTAssertEqual(model.lines.map(\.mark), ["Host", nil, nil])
    }

    func testASavedPartnerGetsItsOwnCode() async throws {
        let store = local()
        let model = maker(center: center(Door(store), as: S.noah), me: S.noah, bars: [S.juniperRoom])
        await model.load()
        for place in [S.juniperRoom.place, S.theLantern.place, S.nightHeron.place] { model.add(place) }
        model.pick(.bar(S.juniperRoom))
        model.setPartner(true, at: "s2")
        let saved = await model.save()
        let plan = try XCTUnwrap(saved)
        XCTAssertEqual(plan.host, .bar(S.juniperRoom))
        XCTAssertEqual(plan.stops[1].partner?.status, .asked)
        XCTAssertNotNil(plan.stops[1].partner.flatMap { CrawlLink(token: $0.token) }, "the bar's own link code")
        XCTAssertNil(CrawlHostRules.mark(for: plan.stops[1], in: plan), "asked says nothing on the page")
    }

    // MARK: A new one

    func testANewCrawlStartsThisEveningHostedByYou() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = S.timeZone
        let model = CrawlMakerModel.new(now: now, calendar: calendar, center: center(Door(FailingCrawlStore())), me: { S.sam })
        XCTAssertFalse(model.isChanging)
        XCTAssertEqual(model.draft.host, .person(S.sam))
        XCTAssertEqual(model.draft.timeZoneId, "America/New_York")
        XCTAssertEqual(model.draft.startsAt, CrawlDraft.usualStart(now: now, calendar: calendar))
        XCTAssertGreaterThan(model.draft.startsAt, now)
        XCTAssertEqual(model.draft.access, .link)
        XCTAssertEqual(model.going, 1)
        XCTAssertEqual(model.lines, [])
        // Nobody signed in: there's a draft to look at, and Send says why it can't.
        XCTAssertEqual(CrawlMakerModel.new(now: now, calendar: calendar, me: { nil }).draft.host, .person(CrawlPerson(id: "", name: "")))
    }

    // MARK: The screen

    func testTheMakerLaysOutAtStandardAndAtTheBiggestText() async {
        let model = maker(routes: GridWalkEstimator(), me: S.noah, bars: [S.juniperRoom])
        for place in [S.barPisellino, S.dante, S.employeesOnly, S.smalls] { model.add(place) }
        await model.settle()
        var heights: [CGFloat] = []
        for size in [DynamicTypeSize.large, .accessibility3] {
            let view = CrawlMakerView(model: model, showsHosts: true, sketch: true, onClose: {})
            let scroll = XLLayoutProbe.scrollViews(view, size: size, settle: 0.1).first
            XCTAssertNotNil(scroll, "\(size)")
            XCTAssertGreaterThan(scroll?.contentHeight ?? 0, 600, "\(size): the route, the list, the sky and Send")
            heights.append(scroll?.contentHeight ?? 0)
        }
        XCTAssertGreaterThan(heights[1], heights[0], "the list grows with the text")
    }
}
