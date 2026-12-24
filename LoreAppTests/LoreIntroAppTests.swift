import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// The full first pages on the phone (`LoreIntroStore`): when they play and never play, every way
/// out, what they settle into, and that nothing made up gets anywhere real.
@MainActor
final class LoreIntroAppTests: XCTestCase {
    private let suite = "lore-intro-tests"
    private var defaults: UserDefaults!
    private var user: String? = "u1"
    private var reduceMotion = false
    private var voiceOver = false
    private var said: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        user = "u1"
        reduceMotion = false
        voiceOver = false
        said = []
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    /// `plays`: the waits are over at once, so it plays through. Otherwise it holds its first stage.
    private func store(plays: Bool = false) -> LoreIntroStore {
        LoreIntroStore(defaults: defaults, userId: { self.user }, ownName: { "Casey" },
                       reduceMotion: { self.reduceMotion }, voiceOver: { self.voiceOver },
                       announce: { self.said.append($0) },
                       sleep: { _ in
                           if plays { await Task.yield() } else { try? await Task.sleep(nanoseconds: 60_000_000_000) }
                       })
    }

    /// Someone whose first run just ended, on You.
    private func newcomer(plays: Bool = false, nights: Int = 0) -> LoreIntroStore {
        let s = store(plays: plays)
        s.firstRunFinished(isNewAccount: true)
        s.show(tab: .profile, covered: false)
        s.openedYou(nightCount: nights)
        return s
    }

    private func wait(for done: @escaping () -> Bool, _ what: String, line: UInt = #line) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done(), what, line: line)
    }

    // MARK: You

    func testANewAccountsFirstYouIsFullThenTheirs() async {
        let s = newcomer(plays: true)
        XCTAssertEqual(s.you, .full, "from the first frame")
        XCTAssertEqual(s.person.firstName, "Riley")
        XCTAssertEqual(s.landing, .people)
        await wait(for: { s.you == nil }, "it ends by itself")
        XCTAssertTrue(s.asks)
        XCTAssertEqual(s.landing, .people)
        s.show(tab: .explore, covered: false)
        XCTAssertFalse(s.asks, "the question goes when they leave")
        s.show(tab: .profile, covered: false)
        XCTAssertFalse(s.openedYou(nightCount: 0))
        XCTAssertNil(s.you)
        XCTAssertFalse(store().openedYou(nightCount: 0), "nor after a relaunch")
    }

    func testNightsAlreadyAddedAreWhatItSettlesInto() async {
        let s = newcomer(plays: true, nights: 1)
        XCTAssertEqual(s.you, .full)
        XCTAssertEqual(s.landing, .nights)
        await wait(for: { s.you == nil }, "it ends by itself")
        XCTAssertTrue(s.asks)
    }

    func testItNeverPlaysForAnAccountThatWasAlreadyThere() {
        let s = store()
        s.show(tab: .profile, covered: false)
        XCTAssertFalse(s.openedYou(nightCount: 0), "no first run on this phone")
        s.firstRunFinished(isNewAccount: false)
        XCTAssertFalse(s.openedYou(nightCount: 0), "signed in on a new phone")
        s.show(tab: .feed, covered: false)
        s.feedKnows(isEmpty: true)
        XCTAssertNil(s.feed)
        XCTAssertNil(s.landing)
        XCTAssertFalse(s.showsQuestion)
    }

    func testFirstRunAgainDoesntBringItBack() {
        let s = newcomer()
        s.show(tab: .feed, covered: false)
        s.feedKnows(isEmpty: true)
        s.firstRunFinished(isNewAccount: true)
        XCTAssertEqual(s.pending, [])
    }

    func testSomeoneWithAFewNightsIsPastIt() {
        let s = newcomer(nights: LoreIntro.nightsToSkip)
        XCTAssertNil(s.you)
        XCTAssertNil(s.landing)
        XCTAssertFalse(s.pending.contains(.you))
    }

    func testAnotherAccountOnThePhoneHasItsOwn() {
        let s = newcomer()
        s.end()
        user = "u2"
        XCTAssertEqual(s.pending, [])
        XCTAssertFalse(s.openedYou(nightCount: 0))
        user = nil
        s.firstRunFinished(isNewAccount: true)
        XCTAssertFalse(s.openedYou(nightCount: 0), "signed out")
    }

    /// First run ended on a friend's night or New Year's Eve: it waits for the first tap on You.
    func testItWaitsWhenFirstRunEndsSomewhereElse() {
        let s = store()
        s.firstRunFinished(isNewAccount: true)
        s.show(tab: .profile, covered: true)
        s.show(tab: .profile, covered: false)
        XCTAssertNil(s.you)
        XCTAssertTrue(s.pending.contains(.you))
        s.openedYou(nightCount: 1)
        XCTAssertEqual(s.you, .full)
        XCTAssertEqual(s.landing, .nights)
    }

    // MARK: Ways out

    func testATouchLetsGoAndAnotherIsTheEnd() {
        let s = newcomer()
        s.touched()
        XCTAssertEqual(s.you, .lately)
        XCTAssertFalse(s.asks)
        s.touched()
        XCTAssertNil(s.you)
        XCTAssertTrue(s.asks)
        s.touched()
        XCTAssertTrue(s.asks, "a touch on their own page does nothing here")
    }

    func testLeavingEndsIt() {
        let ways: [@MainActor (LoreIntroStore) -> Void] = [
            { $0.show(tab: .explore, covered: false) }, { $0.show(tab: .profile, covered: true) }, { $0.end() },
        ]
        for leave in ways {
            defaults.removePersistentDomain(forName: suite)
            let s = newcomer()
            XCTAssertEqual(s.you, .full)
            leave(s)
            XCTAssertNil(s.you)
            XCTAssertFalse(s.showsQuestion)
            XCTAssertFalse(s.pending.contains(.you), "it had its turn")
        }
    }

    func testReduceMotionIsOneFade() {
        reduceMotion = true
        let s = newcomer()
        XCTAssertEqual(s.you, .full)
        s.touched()
        XCTAssertNil(s.you)
        XCTAssertTrue(s.asks)
    }

    func testVoiceOverHearsOneSentenceOnTheRealPage() async {
        voiceOver = true
        let s = newcomer(plays: true)
        XCTAssertNil(s.you)
        XCTAssertFalse(s.showsQuestion)
        XCTAssertEqual(s.landing, .people)
        await wait(for: { !self.said.isEmpty }, "the sentence")
        XCTAssertEqual(said, [LoreIntroCopy.spoken(.you)])
    }

    // MARK: The feed

    private func onFeed(plays: Bool = false) -> LoreIntroStore {
        let s = store(plays: plays)
        s.firstRunFinished(isNewAccount: true)
        s.show(tab: .feed, covered: false)
        return s
    }

    func testTheFirstEmptyFeedIsFullOnce() async {
        let s = onFeed(plays: true)
        XCTAssertNil(s.feed, "not before it knows")
        s.feedKnows(isEmpty: nil)
        XCTAssertNil(s.feed)
        s.feedKnows(isEmpty: true)
        XCTAssertEqual(s.feed, .two)
        await wait(for: { s.feed == nil }, "it ends by itself")
        s.show(tab: .profile, covered: false)
        s.show(tab: .feed, covered: false)
        XCTAssertNil(s.feed)
        XCTAssertEqual(s.pending, [.you], "You still has its own")
    }

    func testAFeedWithNightsSkipsItForGood() {
        let s = onFeed()
        s.feedKnows(isEmpty: false)
        XCTAssertNil(s.feed)
        s.feedKnows(isEmpty: true)
        XCTAssertNil(s.feed)
    }

    func testTheFeedWaitsUntilItsOnScreen() {
        let s = store()
        s.firstRunFinished(isNewAccount: true)
        s.show(tab: .profile, covered: false)
        s.feedKnows(isEmpty: true)
        XCTAssertNil(s.feed)
        s.show(tab: .feed, covered: true)
        XCTAssertNil(s.feed, "a friend's night is over it")
        s.show(tab: .feed, covered: false)
        XCTAssertEqual(s.feed, .two)
    }

    func testEveryWayOutOfTheFeeds() {
        let ways: [@MainActor (LoreIntroStore) -> Void] = [
            { $0.touched() }, { $0.feedKnows(isEmpty: false) }, { $0.show(tab: .lists, covered: false) },
            { $0.show(tab: .feed, covered: true) }, { $0.end() },
        ]
        for leave in ways {
            defaults.removePersistentDomain(forName: suite)
            let s = onFeed()
            s.feedKnows(isEmpty: true)
            XCTAssertEqual(s.feed, .two)
            leave(s)
            XCTAssertNil(s.feed)
            XCTAssertFalse(s.pending.contains(.feed))
        }
    }

    // MARK: Nothing gets out

    /// All it ever writes is which page is still to come.
    func testItKeepsNothingButItsTurn() async {
        let before = MyNightsSnapshot.shared.db.evenings.count
        let s = newcomer(plays: true)
        await wait(for: { s.you == nil }, "it ends by itself")
        s.show(tab: .feed, covered: false)
        s.feedKnows(isEmpty: true)
        await wait(for: { s.feed == nil }, "the feed's too")
        let kept = defaults.persistentDomain(forName: suite) ?? [:]
        XCTAssertEqual(Array(kept.keys), ["lore.fullPages.u1"])
        XCTAssertEqual(kept["lore.fullPages.u1"] as? [String], [])
        XCTAssertEqual(MyNightsSnapshot.shared.db.evenings.count, before)
    }

    /// The pages are drawn from values alone: no library, model or request in their files.
    func testTheirFilesTouchNothingReal() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let views = try String(contentsOf: root.appendingPathComponent("LoreApp/Views/LoreIntroViews.swift"), encoding: .utf8)
        for name in ["SupabaseAPI", "AppModel", "MyNightsSnapshot", "UNUserNotificationCenter", "WidgetCenter", "URLSession", "sheet("] {
            XCTAssertFalse(views.contains(name), name)
        }
    }

    func testAPictureNeverHasARealLink() {
        for n in 1...LoreIntroExamples.photoCount {
            XCTAssertEqual(IntroPhotoAddress.number(IntroPhotoAddress.of(n)), n)
        }
        XCTAssertNil(IntroPhotoAddress.number("https://example.com/lore-intro:1.jpg"))
        XCTAssertNil(IntroPhotoAddress.number(nil))
        for night in LoreIntroExamples().nights {
            let brief = NightBrief(night, isFriends: true)
            XCTAssertTrue(brief.pins.isEmpty, "no map is asked for")
            XCTAssertTrue(brief.photos.allSatisfy { IntroPhotoAddress.number($0) != nil })
        }
    }

    // MARK: Fit

    func testTheyFitASmallPhoneAtTheLargestText() {
        let views: [AnyView] = [
            AnyView(IntroLine(text: LoreIntroCopy.theirs(.riley), isExample: true).overTile()),
            AnyView(FeedIntroCards(stage: .two, person: .riley)),
            AnyView(IntroTile(name: "Riley Park", username: "rileypark", initial: "R", stats: [])),
        ]
        for view in views {
            let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .accessibility5))
            let size = host.sizeThatFits(in: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(size.width, 321)
        }
    }
}
