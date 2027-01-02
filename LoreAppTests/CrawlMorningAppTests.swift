import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 5 in the app: the morning after a crawl, the log opens filled in from it. The seed the
/// log's hook asks for (`CrawlMorning.seed(for:)`, answered by `CrawlRecapMount.morningSeed`), and
/// what the log starts as from it: the crawl's name, the bars you were at, at your own times, one
/// tap for how it was, and nobody tagged. With the recap switch off, or no crawl, the log opens as
/// it does today. Offline: the made-up world (`CrawlSeed`) on a fixed clock.
@MainActor
final class CrawlMorningAppTests: XCTestCase {

    private typealias S = CrawlSeed

    /// Sunday Jan 17 2027, 10:30 AM in New York: the first crawl was last night.
    private let morning = CrawlSeed.Moment.morningAfter.date
    private let night = "2027-01-16"
    private let ny = CrawlSeed.calendar

    private func seeds(for person: CrawlPerson, at time: Date? = nil) -> [CrawlNightSeed] {
        let now = time ?? morning
        return CrawlConversion.seeds(for: person.id, in: S.world(now: now), now: now)
    }

    private func seed(for person: CrawlPerson, asking date: String? = nil, at time: Date? = nil, recapOn: Bool = true,
                      clockIsStopped: Bool = false) -> CrawlNightSeed? {
        CrawlRecapMount.morningSeed(for: date ?? night, recapOn: recapOn, seeds: seeds(for: person), now: time ?? morning,
                                    calendar: ny, clockIsStopped: clockIsStopped)
    }

    // MARK: What the log starts as

    func testTheLogOpensWithTheBarsYouWereAt() throws {
        // Sam tapped in at Bar Pisellino, Employees Only and Smalls, and never at Dante.
        let seed = try XCTUnwrap(seed(for: S.sam))
        XCTAssertEqual(seed.crawlId, S.westVillageId)
        XCTAssertEqual(seed.nightDate, night)
        var flow = FlowState()
        flow.date = seed.nightDate
        flow.fill(from: seed)
        XCTAssertEqual(flow.title, "West Village Winter Crawl")
        XCTAssertEqual(flow.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls"], "in the crawl's order")
        XCTAssertEqual(flow.stops.map(\.timeMinutes), seed.stops.map(\.minutes), "at the times they got there")
        XCTAssertEqual(flow.stops.compactMap(\.timeMinutes).sorted(), flow.stops.compactMap(\.timeMinutes), "one evening, in order")
        XCTAssertTrue(flow.stops.allSatisfy { !$0.pending && $0.hasTime })
        XCTAssertTrue(flow.nightOnly, "one tap for how it was")
        XCTAssertEqual(flow.tagged, [], "nobody is tagged until the person saving taps")
        XCTAssertEqual(flow.person, "", "nobody is on it until you save")
        XCTAssertNil(flow.nightTake, "how it was is theirs to say")
        XCTAssertEqual(flow.phase, "log", "it opens on the log, there to change")
        XCTAssertEqual(flow.date, night)
    }

    func testSomeoneWhoNeverTappedGetsEveryBarAtThePlansTimes() throws {
        let seed = try XCTUnwrap(seed(for: S.maya))
        var flow = FlowState()
        flow.fill(from: seed)
        XCTAssertEqual(flow.stops.map(\.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [20 * 60, 21 * 60 + 15, 22 * 60 + 30, 23 * 60 + 45], "the plan's own times")
        XCTAssertEqual(flow.tagged, [])
    }

    func testTheSeedsPeopleAreFacesToTapAndNobodyIsTagged() throws {
        let seed = try XCTUnwrap(seed(for: S.sam))
        XCTAssertFalse(seed.people.isEmpty, "people who were at the same bars")
        XCTAssertFalse(seed.people.contains(S.sam), "never yourself")
        XCTAssertTrue(Set(seed.prepickedIds).isSubset(of: Set(seed.people.map(\.id))), "only from the people who were there")
        var flow = FlowState()
        flow.fill(from: seed)
        XCTAssertEqual(flow.tagged, [], "a face lit up is still a tap away from a tag")
    }

    // MARK: When the log asks

    func testNeverTonights() {
        let held = seeds(for: S.sam)
        func answer(at time: Date) -> CrawlNightSeed? {
            CrawlRecapMount.morningSeed(for: night, recapOn: true, seeds: held, now: time, calendar: ny)
        }
        XCTAssertNil(answer(at: S.at(16, 23, 50)), "the evening itself")
        XCTAssertNil(answer(at: S.at(17, 3, 30)), "3:30 AM is still last night: the day turns at five")
        XCTAssertNotNil(answer(at: S.at(17, 5, 30)))
        XCTAssertNotNil(answer(at: morning))
    }

    func testOnlyForTheCrawlsOwnEvening() {
        XCTAssertNotNil(seed(for: S.sam, asking: "2027-01-16"))
        XCTAssertNil(seed(for: S.sam, asking: "2027-01-15"))
        XCTAssertNil(seed(for: S.sam, asking: "2027-01-17"))
        XCTAssertNil(seed(for: S.sam, asking: ""))
    }

    func testWithTheRecapSwitchOffTheLogOpensAsItDoesToday() {
        XCTAssertNil(seed(for: S.sam, recapOn: false))
        XCTAssertNil(seed(for: S.maya, recapOn: false))
    }

    /// The shipping flags: even with seeds held ready, the hook's own call answers with nothing.
    func testTheShippingFlagsKeepTheLogAsItIs() {
        XCTAssertFalse(CrawlSwitch.isOn(.recap))
        CrawlServices.mornings.keep(seeds(for: S.sam))
        defer { CrawlServices.mornings.clear() }
        XCTAssertFalse(CrawlServices.mornings.seeds.isEmpty)
        XCTAssertNil(CrawlMorning.seed(for: night))
        XCTAssertNil(CrawlRecapMount.morningSeed(for: night))
    }

    /// A plan of your own for the same night, and no crawl: the crawl's hook has nothing, and the
    /// plan's own fills the log in as it always has (`PlanInviteAppTests`).
    func testAPlanOfYourOwnAndNoCrawlIsThePlans() throws {
        XCTAssertNil(CrawlRecapMount.morningSeed(for: night, recapOn: true, seeds: [], now: morning, calendar: ny))
        let start = S.at(16, 20)
        let plan = SentPlan(id: "p", ownerId: "me", title: "Saturday at Dante", startsAt: start, expiresAt: .distantFuture, stops: [],
                            joiners: [], places: [InviteStop(name: "Dante", at: start, latitude: 40.7, longitude: -74, category: .drinks)])
        let mine = PlanMorning.plan(for: night, in: [plan], ownerId: "me", now: morning, calendar: ny)
        XCTAssertEqual(mine?.id, "p")
        var flow = FlowState()
        flow.date = night
        flow.fill(from: try XCTUnwrap(mine), calendar: ny)
        XCTAssertEqual(flow.title, "Saturday at Dante")
        XCTAssertEqual(flow.stops.map(\.name), ["Dante"])
        XCTAssertFalse(flow.nightOnly, "a plan's log is the plan's, as before")
    }

    func testSomeoneWhoWasntGoingHasNothing() {
        let stranger = CrawlPerson(id: "9f9f9f9f-0000-4000-8000-000000000009", name: "Pat", username: "pat")
        XCTAssertEqual(CrawlConversion.seeds(for: stranger.id, in: S.world(at: .morningAfter), now: morning), [])
        XCTAssertEqual(seeds(for: S.sam, at: S.Moment.atStopTwo.date), [], "and nobody has one while the night is still going")
    }

    /// The Debug walk through stops the clock at one of the seed's moments. The log still asks
    /// about the real last night, so the answer is for the evening before the stopped clock.
    func testAStoppedClockAnswersForItsOwnLastNight() {
        XCTAssertNotNil(seed(for: S.sam, asking: "2026-12-31", clockIsStopped: true))
        XCTAssertNil(seed(for: S.sam, asking: "2026-12-31", clockIsStopped: false))
        XCTAssertNil(seed(for: S.sam, asking: "2026-12-31", recapOn: false, clockIsStopped: true), "only with the switch on")
        XCTAssertNil(CrawlRecapMount.morningSeed(for: night, recapOn: true, seeds: seeds(for: S.sam), now: S.at(16, 23, 50),
                                                 calendar: ny, clockIsStopped: true), "stopped on the night itself: not yet")
    }

    // MARK: The seeds held ready

    func testTheSeedsAreReadAheadAndKeptUntilSignOut() async {
        let morning = self.morning
        let store = LocalCrawlStore(world: S.world(at: .morningAfter), now: { morning })
        let held = CrawlMorningSeeds()
        XCTAssertEqual(held.seeds, [])
        await held.refresh(from: store, viewer: .person(S.sam.id))
        XCTAssertEqual(held.seeds.map(\.crawlId), [S.westVillageId])
        XCTAssertEqual(held.seed(for: night, now: morning, calendar: ny)?.stops.count, 3)
        XCTAssertNil(held.seed(for: night, now: S.at(16, 23, 50), calendar: ny), "never tonight's")
        // A store that can't be reached leaves what was held.
        await held.refresh(from: FailingCrawlStore(), viewer: .person(S.sam.id))
        XCTAssertEqual(held.seeds.map(\.crawlId), [S.westVillageId])
        // Someone signed out has none.
        await held.refresh(from: store, viewer: .signedOut)
        XCTAssertEqual(held.seeds, [])
        held.keep(seeds(for: S.sam))
        held.clear()
        XCTAssertEqual(held.seeds, [])
    }

    func testOpeningTheAppReadsThemOnlyWithTheSwitchOn() async {
        let morning = self.morning
        let store = LocalCrawlStore(world: S.world(at: .morningAfter), now: { morning })
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crawl-morning-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = CrawlPhotoFiles(folder: folder)
        let held = CrawlMorningSeeds()
        await CrawlRecapMount.atLaunch(recapOn: false, store: store, recaps: store, files: files, mornings: held, viewer: .person(S.sam.id))
        XCTAssertEqual(held.seeds, [], "nothing is read with the switch off")
        await CrawlRecapMount.atLaunch(recapOn: true, store: store, recaps: store, files: files, mornings: held, viewer: .person(S.sam.id))
        XCTAssertEqual(held.seeds.map(\.crawlId), [S.westVillageId])
    }

    func testTheRecapSaysTheLogIsWaitingOnlyWhileItIs() throws {
        let recap = try XCTUnwrap(CrawlRecap.make(of: S.westVillage, in: S.world(at: .morningAfter), for: .person(S.sam.id), now: morning))
        let held = CrawlMorningSeeds()
        XCTAssertFalse(CrawlRecapMount.logIsFilled(recap, seeds: held, now: morning, calendar: ny))
        held.keep(seeds(for: S.sam))
        XCTAssertTrue(CrawlRecapMount.logIsFilled(recap, seeds: held, now: morning, calendar: ny))
        XCTAssertFalse(CrawlRecapMount.logIsFilled(recap, seeds: held, now: S.at(17, 3), calendar: ny), "not before the day turns")
        XCTAssertEqual(CrawlRecapMount.content(recap, logIsFilled: true).logLine, CrawlRecapCopy.logWaiting)
        XCTAssertNil(CrawlRecapMount.content(recap, logIsFilled: false).logLine)
    }
}
