import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// "Not a night out" stays said (#370): the same night isn't drafted again from the
/// same photos. Fixture photos only; the store is a throwaway UserDefaults suite.
@MainActor
final class NotANightOutTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let night = "2026-12-12"
    private let leBain = (lat: 40.7410, lon: -74.0080)
    private var suite: String = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "NotANightOutTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func at(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }

    private func photos(_ prefix: String, _ n: Int, from start: Date) -> [DraftPhoto] {
        (0..<n).map { DraftPhoto(id: "\(prefix)-\($0)", takenAt: start.addingTimeInterval(Double($0) * 300),
                                 latitude: leBain.lat, longitude: leBain.lon) }
    }

    private func sources(_ list: [DraftPhoto]) -> FixtureNightDraftSources {
        FixtureNightDraftSources(visits: [], photos: list,
                                 places: [DraftPlaceCandidate(name: "Le Bain", category: .club, latitude: leBain.lat,
                                                              longitude: leBain.lon, area: "New York, NY")])
    }

    /// The night the draft offers at 10:42 the morning after.
    private func offered(_ src: FixtureNightDraftSources, _ store: NightDraftDismissalStore) async -> String? {
        await AutoDraftModel.hasMaterialAsync(nightDate: night, sources: src, calendar: calendar, now: at(13, 10, 42),
                                              dismissals: store) ? night : nil
    }

    /// The bug: the draft → "Not a night out" → the same draft offered again.
    func testNotANightOutIsNotOfferedAgain() async {
        let store = NightDraftDismissalStore(defaults: defaults)
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        let first = await offered(src, store)
        XCTAssertEqual(first, night, "last night, from its photos")

        let draft = AutoDraftModel(nightDate: night, sources: src, calendar: calendar,
                                   now: { self.at(13, 10, 43) }, dismissals: store)
        draft.notANightOut()

        let again = await offered(src, store)
        XCTAssertNil(again, "not the night you said wasn't one")
        XCTAssertFalse(AutoDraftModel.hasMaterial(nightDate: night, sources: src, calendar: calendar,
                                                  now: at(13, 10, 45), dismissals: store),
                       "nor the morning debrief")
    }

    /// The X on the feed's "Out last night?" says the same, with the photos read off the main thread.
    func testClosingTheFeedsCardCountsAsNotANightOut() async {
        let store = NightDraftDismissalStore(defaults: defaults)
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        await store.dismissFromFeed(nightDate: night, sources: src, calendar: calendar, now: at(13, 10, 43))
        XCTAssertEqual(store.all.byNight[night]?.photoIds.count, 6)
        let again = await offered(src, store)
        XCTAssertNil(again)
    }

    /// Per account, on this phone.
    func testTheFeedsCardRemembersWhatWasClosed() {
        let mine = LogNightCardStore(defaults: defaults, userId: "User-A")
        XCTAssertNil(mine.skippedNight)
        mine.skip(night)
        mine.closeInvitation(on: "2026-12-13")
        let relaunched = LogNightCardStore(defaults: defaults, userId: "user-a")
        XCTAssertEqual(relaunched.skippedNight, night)
        XCTAssertEqual(relaunched.invitationClosedOn, "2026-12-13")
        XCTAssertNil(LogNightCardStore(defaults: defaults, userId: "user-b").skippedNight)
        LogNightCardStore(defaults: defaults, userId: nil).skip(night)
        XCTAssertNil(LogNightCardStore(defaults: defaults, userId: nil).skippedNight)
    }

    /// Kept on the phone: a new store over the same defaults (the app relaunched) still knows.
    func testTheAnswerIsKeptOnThePhone() async {
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        NightDraftDismissalStore(defaults: defaults).dismiss(nightDate: night, sources: src, calendar: calendar,
                                                             now: at(13, 10, 43))
        let relaunched = NightDraftDismissalStore(defaults: defaults)
        XCTAssertTrue(relaunched.isDismissed(nightDate: night, sources: src, calendar: calendar))
        let again = await offered(src, relaunched)
        XCTAssertNil(again)
        XCTAssertFalse(NightDraftDismissalStore(defaults: defaults)
            .isDismissed(nightDate: "2026-12-11", sources: src, calendar: calendar), "only that night")
    }

    /// New photos in that night's window (three or more) bring it back; one or two don't.
    func testNewPhotosInTheWindowBringItBack() async {
        let store = NightDraftDismissalStore(defaults: defaults)
        let before = photos("bain", 6, from: at(12, 23, 10))
        store.dismiss(nightDate: night, sources: sources(before), calendar: calendar, now: at(13, 10, 43))

        let twoMore = await offered(sources(before + photos("late", 2, from: at(13, 1, 0))), store)
        XCTAssertNil(twoMore, "two new photos aren't a new night")
        let threeMore = await offered(sources(before + photos("late", 3, from: at(13, 1, 0))), store)
        XCTAssertEqual(threeMore, night, "new photos in the window: offered again")
        // Photos from outside the window (the next afternoon) don't count.
        let outside = await offered(sources(before + photos("brunch", 5, from: at(13, 9, 0))), store)
        XCTAssertNil(outside)
    }

    /// The card's "Not a night out" is the one that records it.
    func testTheCardsNotANightOutRecordsIt() {
        let store = NightDraftDismissalStore(defaults: defaults)
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        let draft = AutoDraftModel(nightDate: night, sources: src, calendar: calendar,
                                   now: { self.at(13, 10, 43) }, dismissals: store)
        XCTAssertFalse(store.isDismissed(nightDate: night, sources: src, calendar: calendar))
        draft.notANightOut()
        XCTAssertTrue(store.isDismissed(nightDate: night, sources: src, calendar: calendar))
        XCTAssertEqual(store.all.byNight[night]?.photoIds.count, 6)
    }
}
