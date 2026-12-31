import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Sign-up that ends on one night (`SimpleStartModel`), on made-up photos and places. No photo library,
/// Apple Maps or network.
@MainActor
final class SimpleStartAppTests: XCTestCase {
    private let suite = "SimpleStartAppTests"
    private var defaults: UserDefaults!
    private var saved: [(flow: FlowState, take: Bucket)] = []

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        saved = []
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    private func model(_ photos: SimpleStartShots.Photos = .init(), places: SimpleStartShots.Places? = nil,
                       saves: Bool = true) -> SimpleStartModel {
        SimpleStartShots.model(photos: photos, places: places, defaults: defaults) { [weak self] flow, take in
            self?.saved.append((flow, take))
            return saves ? SimpleStartShots.first : nil
        }
    }

    private var store: SimpleStartStore { SimpleStartStore(defaults: defaults, userId: { "shot" }) }
    private var shelf: FoundNightsStore { FoundNightsStore(defaults: defaults, userId: { "shot" }) }

    private func offered(_ m: SimpleStartModel) -> ImportCard? {
        guard m.page == .found, case .card(let card) = m.imports.phase else { return nil }
        return card
    }

    // MARK: The best night, added

    func testTheBestNightIsAddedInOneTapWithItsPhotos() async throws {
        let m = model()
        await m.find()
        let card = try XCTUnwrap(offered(m))
        XCTAssertEqual(card.date, "2026-12-19", "three places")
        XCTAssertEqual(card.stops.map(\.place.name), ["Dante", "Bar Pisellino", "Employees Only"])
        m.add()
        XCTAssertEqual(m.page, .rank)
        await m.rank(.loved)
        XCTAssertEqual(m.page, .card)
        let night = try XCTUnwrap(saved.first)
        XCTAssertEqual(night.take, .loved)
        XCTAssertEqual(night.flow.date, "2026-12-19")
        XCTAssertEqual(night.flow.title, "Saturday night")
        XCTAssertFalse(night.flow.onlyMe)
        XCTAssertEqual(night.flow.stops.map(\.photos.count), [1, 1, 1], "the three on the card, and no others")
        XCTAssertEqual(shelf.offer(logged: ["2026-12-19"]), .waiting(FoundNights(dates: ["2026-12-10", "2026-12-01"])),
                       "the others wait on the profile")
        XCTAssertEqual(store.start, .done, "closed now, it's over")
        m.send(.finish)
        XCTAssertEqual(m.page, .done)
    }

    func testThreeAreOfferedBestFirstThenItAsksAboutLastNight() async throws {
        var photos = SimpleStartShots.Photos()
        photos.nights.append((25, [0]))
        let m = model(photos)
        await m.find()
        var dates: [String] = []
        while let card = offered(m), dates.count < 5 {
            dates.append(card.date)
            await m.pass()
        }
        XCTAssertEqual(dates, ["2026-12-19", "2026-12-10", "2026-12-01"], "three at most")
        // The 19th was last night, and it was passed on: asking again would ask twice.
        XCTAssertEqual(m.page, .friends)
        guard case .waiting(let left) = shelf.offer(logged: []) else { return XCTFail("they wait on the profile") }
        XCTAssertEqual(left.dates.count, 4, "passed on isn't put away for good")
        XCTAssertEqual(saved.count, 0)
    }

    func testOlderNightsPassedOnAskAboutLastNight() async {
        var photos = SimpleStartShots.Photos()
        photos.nights = [(10, [0, 3])]
        let m = model(photos)
        await m.find()
        await m.pass()
        XCTAssertEqual(m.page, .last)
        XCTAssertEqual(m.lastNight, "2026-12-19")
    }

    func testAFailedSaveStaysAndCanBeTriedAgain() async {
        let m = model(saves: false)
        await m.find()
        m.add()
        await m.rank(.fine)
        XCTAssertEqual(m.page, .rank)
        XCTAssertTrue(m.couldNotSave)
        XCTAssertNil(m.saving, "the buttons work again")
        await m.rank(.meh)
        XCTAssertEqual(saved.map(\.take), [.fine, .meh])
        XCTAssertEqual(store.start, .photos, "nothing was saved")
    }

    func testPlacesThatCannotBeLookedUpHaveAWayOn() async {
        let m = model(places: .init(fails: true))
        await m.find()
        XCTAssertEqual(m.imports.phase, .lookupFailed)
        await m.tryAgain()
        XCTAssertEqual(m.page, .found)
        m.goOnWithoutNight()
        XCTAssertEqual(m.page, .last)
    }

    // MARK: No photo night

    func testANoToPhotosAsksAboutLastNightAndThePhotosWait() async {
        let m = model(.init(answer: .denied))
        await m.find()
        XCTAssertEqual(m.page, .last)
        XCTAssertEqual(shelf.offer(logged: []), .notLooked)
        XCTAssertEqual(store.start, .last, "closed here, it goes on here")
    }

    func testYesAddsOnePlace() async throws {
        let m = model()
        m.skipPhotos()
        m.wentOut(true)
        XCTAssertFalse(m.canAddPlaces)
        m.stops = [StopDraft(tmpId: "a", name: "Dante", category: .drinks, pending: true)]
        XCTAssertFalse(m.canAddPlaces, "still being looked up")
        m.stops[0].pending = false
        m.addPlaces()
        await m.rank(.fine)
        XCTAssertEqual(m.page, .card)
        let night = try XCTUnwrap(saved.first).flow
        XCTAssertEqual([night.date, night.title], ["2026-12-19", "Saturday night"])
        XCTAssertEqual(night.stops.map(\.name), ["Dante"])
    }

    /// The feed would ask the same thing a moment later.
    func testNoIsAnAnswerForTheFeedToo() {
        let m = model()
        m.skipPhotos()
        m.wentOut(false)
        XCTAssertEqual(m.page, .friends)
        XCTAssertEqual(LogNightCardStore(defaults: defaults, userId: "shot").skippedNight, "2026-12-19")
        XCTAssertEqual(LastNightReminderScheduler.debriefShownNight(defaults: defaults), "2026-12-19")
        m.send(.finish)
        XCTAssertEqual(m.page, .done)
    }

    // MARK: One take, nothing asked

    /// Against nights and bars that are there already it would ask which was better: here nothing does.
    func testOneTapPlacesTheNightWhateverIsThere() throws {
        var db = AppDatabase()
        for (i, take) in [Bucket.loved, .loved, .fine, .meh].enumerated() {
            var flow = FlowState(night: "2026-11-0\(i + 1)", stops: [StopDraft(tmpId: "s\(i)", name: "Bar \(i)", category: .drinks)])
            flow.title = "Night \(i)"
            let session = RankSession(flow: flow, db: db)
            XCTAssertNotNil(OneTapNight.place(session, take: take), "\(i)")
            db = session.work
        }
        for take in [Bucket.loved, .fine, .meh] {
            let places = ["Dante", "Smalls", "Employees Only"].map { StopDraft(tmpId: $0, name: $0, category: .drinks) }
            let session = RankSession(flow: FlowState(night: "2026-12-19", stops: places), db: db)
            let result = try XCTUnwrap(OneTapNight.place(session, take: take))
            XCTAssertEqual(result.total, 5)
            XCTAssertEqual(session.work.eveningBucket[result.nightId], take)
            XCTAssertEqual(session.newStops.map { session.work.items[$0.id]?.bucket }, [take, take, take])
        }
    }

    // MARK: Who will see it

    /// "Only people you approve" is said once the server says so, never before.
    func testApprovedIsSaidOnlyOnceItIsSaved() async {
        var isOnline = false, isPrivate = false
        let core = FollowRuleSaving(save: { on in
            guard isOnline else { throw URLError(.notConnectedToInternet) }
            isPrivate = on
            return on
        }, read: {
            guard isOnline else { throw URLError(.notConnectedToInternet) }
            return isPrivate
        }, userId: { "shot" }, unsaved: UnsavedPrivateChoice(defaults: defaults))
        let saver = FollowRuleSaver(core: core)
        let follow = FirstRunFollowModel(saver: saver, isNewAccount: true)
        let row = SimpleWhoSees(follow: follow, saver: saver)
        XCTAssertEqual(row.line, "People who follow you will see it.")
        XCTAssertFalse(row.retries)

        follow.page.pick(.approved)
        _ = await follow.page.goOn()
        XCTAssertEqual(row.line, FollowRuleCopy.notPrivateYet)
        XCTAssertTrue(row.retries)

        isOnline = true
        _ = await follow.page.goOn()
        XCTAssertTrue(isPrivate)
        XCTAssertEqual(row.line, "Only people you approve will see it.")
        XCTAssertFalse(row.retries)

        follow.page.pick(.anyone)
        _ = await follow.page.goOn()
        XCTAssertFalse(isPrivate)
        XCTAssertEqual(row.line, "People who follow you will see it.")
    }

    // MARK: Accounts halfway through the sign-up before this one

    func testAnAccountHalfwayThroughTheOldStepsGoesOn() {
        for (old, page) in [("style", SimpleStart.Page.photos), ("nights", .photos), ("follow", .friends), ("permissions", .friends)] {
            defaults.set(old, forKey: "lore.firstRunStage.shot")
            XCTAssertTrue(store.hasBegun)
            XCTAssertEqual(model().page, page, old)
        }
        XCTAssertFalse(SimpleStartStore(defaults: defaults, userId: { "someone" }).hasBegun, "another account's is its own")
        XCTAssertFalse(SimpleStartStore(defaults: defaults, userId: { nil }).hasBegun)
        // The key the old steps write.
        let session = TestSession.signedIn("0de00000-0000-4000-8000-0000000000d7",
                                           also: ["lore.firstRunStage.0de00000-0000-4000-8000-0000000000d7"])
        defer { session.end() }
        FirstRunStage.permissions.save()
        XCTAssertEqual(SimpleStartStore().start, .friends)
    }

    // MARK: The feed

    func testTheNewNightIsFirstOnTheFeed() {
        let posts = ["a", "b", "c"].map { id in
            FeedPost(id: id, who: "jo", initials: "J", when: "2h", title: "Out", person: "", score: 0, stops: [],
                     rankContext: "", comments: 0, nightId: id)
        }
        let arrival = FirstNightArrival()
        XCTAssertEqual(arrival.onTop(posts).map(\.id), ["a", "b", "c"])
        arrival.nightId = "nowhere"
        XCTAssertEqual(arrival.onTop(posts).map(\.id), ["a", "b", "c"])
        XCTAssertFalse(posts.contains(where: arrival.isIt))
        arrival.nightId = "B"
        XCTAssertEqual(arrival.onTop(posts).map(\.id), ["b", "a", "c"], "ids come back in either case")
    }

    // MARK: On screen

    private func check<V: View>(_ view: V, has titles: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(view, size: size) { elements in
                for title in titles {
                    let button = ScreenElements.button(title, in: elements)
                    XCTAssertNotNil(button, "\(title): \(ScreenElements.labels(elements))", file: file, line: line)
                    if let button {
                        XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 43.5, title, file: file, line: line)
                    }
                }
            }
        }
    }

    func testEveryPageHasItsButtons() throws {
        let m = model()
        try check(SimplePhotosPage(model: m), has: [SimpleStartCopy.photosAction])
        // App Review 5.1.1(iv): one button on each, and it goes to iOS's prompt.
        try ScreenElements.read(SimplePhotosPage(model: m)) { elements in
            XCTAssertNil(ScreenElements.button(SimpleStartCopy.notNow, in: elements))
        }
        try ScreenElements.read(SimpleFriendsPage(myName: "Jo", onDone: {})) { elements in
            XCTAssertNil(ScreenElements.button(SimpleStartCopy.openLore, in: elements))
        }
        m.skipPhotos()
        try check(SimpleLastNightPage(model: m), has: [SimpleStartCopy.yes, SimpleStartCopy.no])
        try check(SimpleFriendsPage(myName: "Jo", onDone: {}), has: [SimpleStartCopy.friendsAction])
        try check(NightOutAskPage {}, has: [PermissionStepsCopy.notifyAction])
        m.wentOut(true)
        m.stops = [StopDraft(tmpId: "a", name: "Dante", category: .drinks)]
        m.addPlaces()
        try check(SimpleRankPage(model: m), has: ["Loved it", "Good", "Meh"])
    }

    func testTheNamePageMakesTheAccount() throws {
        try check(LoginView(auth: AuthModel(), startsOn: .signUp, asksName: true),
                  has: [SimpleStartCopy.email, AccountForm.switchTitle(.signUp)])
    }
}
