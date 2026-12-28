import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// The guide and the unlit pieces on the phone (`FirstStepsStore`): answers move the card on and
/// open the right thing, a filled piece glows once, and each account has its own record.
@MainActor
final class FirstStepsAppTests: XCTestCase {
    private let suite = "first-steps-tests"
    private var defaults: UserDefaults!
    private var clock = Date()
    private var asked: String?
    private var hasPlace: Bool?

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        // A Saturday, 10 AM.
        clock = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 10)))
        asked = nil
        hasPlace = false
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    private func store(_ user: String = "u1") async -> FirstStepsStore {
        let s = FirstStepsStore(defaults: defaults, now: { self.clock }, calendar: calendar,
                                askedNight: { self.asked }, fetchHasPlace: { self.hasPlace })
        s.open(userId: user)
        s.update(FirstStepsFacts(hasPerson: false))
        await s.loadPlaces()
        return s
    }

    /// One extra at a time in the feed: off its turn the guide still asks about real nights, but not
    /// about people or a plan (Noah and Ben, Dec 28).
    func testSettingUpWaitsForItsTurn() async {
        let s = await store()
        s.setupTurn(false)
        XCTAssertEqual(s.card?.question, .lastNight("2026-11-20"))
        XCTAssertFalse(s.wantsSetup, "a real night first")
        s.answer(false)
        XCTAssertEqual(s.card, FirstStepsStore.Card(question: nil, reply: FirstStepsCopy.closing), "it doesn't move on to people")
        XCTAssertTrue(s.wantsSetup)
        s.settle()
        XCTAssertNil(s.card)
        s.setupTurn(true)
        XCTAssertEqual(s.card?.question, .people)
    }

    func testNoMovesOnInPlaceUntilItRests() async {
        let s = await store()
        XCTAssertEqual(s.card?.question, .lastNight("2026-11-20"))
        XCTAssertEqual(s.breathing, .night)
        s.answer(false)
        XCTAssertEqual(s.card, FirstStepsStore.Card(question: .people, reply: "Fair enough."))
        XCTAssertEqual(s.breathing, .person)
        XCTAssertEqual(LastNightReminderScheduler.debriefShownNight(defaults: defaults), "2026-11-20",
                       "the morning draft won't ask about it again")
        s.answer(false)
        XCTAssertEqual(s.card?.question, .plan(.tonight))
        XCTAssertEqual(s.breathing, .place)
        s.answer(false)
        XCTAssertEqual(s.card, FirstStepsStore.Card(question: nil, reply: FirstStepsCopy.closing))
        XCTAssertNil(s.errand)
        s.settle()
        XCTAssertNil(s.card)
        let again = await store()
        XCTAssertNil(again.card, "a relaunch the same day doesn't ask again")
    }

    func testYesOpensTheRightThing() async {
        let s = await store()
        s.answer(true)
        XCTAssertEqual(s.errand, .log("2026-11-20"))
        XCTAssertNil(s.card?.question, "no new question under what's opening")
        s.settle()
        XCTAssertEqual(s.card?.question, .lastNight("2026-11-20"), "the log was closed: still there")
        let again = await store()
        XCTAssertEqual(again.card?.question, .lastNight("2026-11-20"), "after a relaunch too")
        s.update(FirstStepsFacts(loggedNights: ["2026-11-20"], nightCount: 1, hasPerson: false))
        s.settle()
        XCTAssertEqual(s.card?.question, .people, "logged: on to the next")
        s.answer(true)
        XCTAssertEqual(s.sheet, .people)
        s.settle()
        s.answer(true)
        XCTAssertEqual(s.errand, .explore)
    }

    func testTheWeekendOpensOnItsSaturday() async throws {
        clock = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 15)))
        let s = await store()
        s.answer(true)
        XCTAssertEqual(s.errand, .log("2026-11-14"))
    }

    // MARK: Last weekend's people

    private let picked = [WeekendPicks.Person(name: "Sam Park", contactId: "c1")]

    /// Yes opens the log and leaves the way back until the night is built. Not now puts it away.
    func testBuildYourNight() async throws {
        clock = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 15)))
        let s = await store()
        let nights = ["2026-11-13", "2026-11-14", "2026-11-15"]
        s.update(FirstStepsFacts(hasPerson: false,
                                 weekendPicks: WeekendPicks(people: picked, now: clock, calendar: calendar)))
        XCTAssertEqual(s.card?.question, .build(with: "Sam", nights: nights))
        s.answer(true)
        XCTAssertEqual(s.errand, .build(nights))
        s.settle()
        XCTAssertEqual(s.card?.question, .build(with: "Sam", nights: nights), "closed halfway: still there")
        s.answer(false)
        XCTAssertEqual(s.card?.question, .people)
    }

    func testPicksAreTakenOnceAndForgotten() throws {
        let picks = WeekendPicksStore(defaults: defaults)
        let kept = WeekendPicks(people: picked, now: clock, calendar: calendar)
        picks.save(kept, userId: "u1")
        XCTAssertNil(picks.load(userId: "u2", now: clock, calendar: calendar), "another account's")
        XCTAssertNil(picks.take(for: "2026-11-19", userId: "u1", now: clock, calendar: calendar), "a Thursday isn't their night")
        XCTAssertEqual(picks.take(for: "2026-11-14", userId: "u1", now: clock, calendar: calendar), kept)
        XCTAssertNil(picks.take(for: "2026-11-14", userId: "u1", now: clock, calendar: calendar), "once")

        picks.save(kept, userId: "u1")
        XCTAssertNil(picks.load(userId: "u1", now: clock.addingTimeInterval(8 * 86_400), calendar: calendar))
        XCTAssertNil(defaults.data(forKey: try XCTUnwrap(WeekendPicks.key(userId: "u1"))), "expired: gone")

        picks.save(kept, userId: "u1")
        picks.forget(userId: "u1")
        XCTAssertNil(picks.load(userId: "u1", now: clock, calendar: calendar), "log out")
    }

    /// Regression (#412 review): an Only me night used the picks up without adding anyone, so the
    /// weekend's next night had nobody on it.
    func testAnOnlyMeNightLeavesThePicksForTheNextOne() {
        let picks = WeekendPicksStore(defaults: defaults)
        let kept = WeekendPicks(people: picked, now: clock, calendar: calendar)
        picks.save(kept, userId: "u1")
        func take(_ flow: FlowState, on night: String) -> WeekendPicks? {
            AddFlowView.takeWeekendPicks(for: flow, on: night, from: picks, userId: "u1", now: clock, calendar: calendar)
        }
        var onlyMe = FlowState()
        onlyMe.onlyMe = true
        XCTAssertNil(take(onlyMe, on: "2026-11-13"))
        var friends = FlowState()
        friends.taggedFromNightId = "night-1"
        XCTAssertNil(take(friends, on: "2026-11-13"))
        XCTAssertEqual(take(FlowState(), on: "2026-11-14"), kept, "still there for Saturday")
        XCTAssertNil(take(FlowState(), on: "2026-11-14"), "once")
    }

    func testAFilledPieceGlowsOnceWhereItIs() async {
        let s = await store()
        XCTAssertTrue(s.isDrawn(.night))
        s.show(tab: .profile, covered: false, newYearsCard: false)
        s.update(FirstStepsFacts(loggedNights: ["2026-11-20"], nightCount: 1, hasPerson: false), nightTitle: "Smalls")
        XCTAssertTrue(s.isDrawn(.night), "it waits to be seen")
        XCTAssertFalse(s.isLighting(.night), "not while you're on Profile")
        s.show(tab: .feed, covered: true, newYearsCard: false)
        XCTAssertFalse(s.isLighting(.night), "nor under a sheet")
        s.show(tab: .feed, covered: false, newYearsCard: false)
        XCTAssertTrue(s.isLighting(.night))
        XCTAssertEqual(s.nightTitle, "Smalls")
        s.seen(.night)
        XCTAssertFalse(s.isDrawn(.night))
        s.update(FirstStepsFacts(hasPerson: false))
        XCTAssertFalse(s.isDrawn(.night), "the night deleted: it stays lit")
    }

    /// Explore lights its neighborhoods instead of a star, so nothing may wait for a place's glow.
    func testAFirstPlaceOnlyEndsThePlanQuestion() async {
        let s = await store()
        s.answer(false)
        s.answer(false)
        XCTAssertEqual(s.card?.question, .plan(.tonight))
        s.settle()
        hasPlace = true
        await s.loadPlaces()
        XCTAssertTrue(s.record.lit.contains(.place))
        XCTAssertTrue(s.justLit.isEmpty)
        XCTAssertFalse(s.isDrawn(.place))
        s.settle()
        XCTAssertNil(s.card)
    }

    func testNothingShowsBeforeItsKnown() async {
        let s = FirstStepsStore(defaults: defaults, now: { self.clock }, calendar: calendar,
                                askedNight: { nil }, fetchHasPlace: { nil })
        s.open(userId: "u1")
        s.update(FirstStepsFacts())
        XCTAssertNil(s.card)
        XCTAssertFalse(s.isDrawn(.night))
        s.open(userId: nil)
        s.update(FirstStepsFacts(hasPerson: false))
        XCTAssertFalse(s.ready, "signed out")
    }

    func testAnAccountWithNightsNeverSeesIt() async {
        let s = FirstStepsStore(defaults: defaults, now: { self.clock }, calendar: calendar,
                                askedNight: { nil }, fetchHasPlace: { false })
        s.open(userId: "u1")
        s.update(FirstStepsFacts(nightCount: 60, hasPerson: true))
        XCTAssertNil(s.card)
        XCTAssertFalse(s.showsPeopleSky)
        XCTAssertTrue(FirstPiece.allCases.allSatisfy { !s.isDrawn($0) })
    }

    func testEachAccountHasItsOwn() async {
        let first = await store()
        first.answer(false)
        first.open(userId: "u2")
        XCTAssertNil(first.card)
        first.update(FirstStepsFacts(hasPerson: false))
        XCTAssertEqual(first.card?.question, .lastNight("2026-11-20"))
    }

    /// The card and the unlit night fit a small phone at the largest text.
    func testTheyFitASmallPhoneAtTheLargestText() {
        let width: CGFloat = 288
        let views: [AnyView] = [
            AnyView(GuideCard(card: .init(question: .plan(.nextWeekend), reply: "Fair enough."), onAnswer: { _ in })),
            AnyView(FirstPeopleSky(owner: CircleOwner(id: "u1", firstName: "Maya", initial: "M", avatarURL: nil),
                                   people: [], onOpen: { _ in }, onLogNight: {}, onReturn: {})),
            AnyView(FirstNightSpot(lit: false, title: "", breathes: true, action: {})),
        ]
        for view in views {
            let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .accessibility5))
            let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(size.width, width + 1)
            XCTAssertGreaterThan(size.height, 150)
        }
    }
}
