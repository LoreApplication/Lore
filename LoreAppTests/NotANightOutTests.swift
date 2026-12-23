import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// "Not a night out" stays said (#370): tapping + again after it doesn't offer the same night
/// from the same photos. Fixture photos only; the store is a throwaway UserDefaults suite.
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

    /// What "+" opens at 10:42 the morning after.
    private func plus(_ src: FixtureNightDraftSources, _ store: NightDraftDismissalStore) async -> String? {
        await AutoDraftModel.nightToDraft(fromPlus: true, now: at(13, 10, 42), calendar: calendar,
                                          loggedNightDates: [], libraryApplied: true, sources: src,
                                          dismissals: store)
    }

    /// The bug: + → the draft → "Not a night out" → + again offered the same draft.
    func testTappingPlusAgainAfterNotANightOutDoesNotOfferItAgain() async {
        let store = NightDraftDismissalStore(defaults: defaults)
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        let first = await plus(src, store)
        XCTAssertEqual(first, night, "+ offers last night from its photos")

        let draft = AutoDraftModel(nightDate: night, sources: src, calendar: calendar,
                                   now: { self.at(13, 10, 43) }, dismissals: store)
        draft.notANightOut()

        let again = await plus(src, store)
        XCTAssertNil(again, "+ again: New night out as usual, not the night you said wasn't one")
        let lastNight = await AutoDraftModel.nightToDraft(fromPlus: false, now: at(13, 10, 44), calendar: calendar,
                                                          loggedNightDates: [], libraryApplied: true, sources: src,
                                                          dismissals: store)
        XCTAssertNil(lastNight, "Log last night doesn't offer it either")
        XCTAssertFalse(AutoDraftModel.hasMaterial(nightDate: night, sources: src, calendar: calendar,
                                                  now: at(13, 10, 45), dismissals: store),
                       "nor the morning debrief")
    }

    /// A night you were typing in when Lore was closed comes before the one the phone worked out.
    func testANightTypedEarlierComesBeforeTheDraft() async {
        let store = NightDraftDismissalStore(defaults: defaults)
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        func opens(fromPlus: Bool) async -> String? {
            await AutoDraftModel.nightToDraft(fromPlus: fromPlus, hasTypedDraft: true, now: at(13, 10, 42),
                                              calendar: calendar, loggedNightDates: [], libraryApplied: true,
                                              sources: src, dismissals: store)
        }
        let plus = await opens(fromPlus: true)
        XCTAssertNil(plus, "+ picks up where you left off")
        let lastNight = await opens(fromPlus: false)
        XCTAssertEqual(lastNight, night, "Log last night asks for last night")
    }

    /// Kept on the phone: a new store over the same defaults (the app relaunched) still knows.
    func testTheAnswerIsKeptOnThePhone() async {
        let src = sources(photos("bain", 6, from: at(12, 23, 10)))
        NightDraftDismissalStore(defaults: defaults).dismiss(nightDate: night, sources: src, calendar: calendar,
                                                             now: at(13, 10, 43))
        let relaunched = NightDraftDismissalStore(defaults: defaults)
        XCTAssertTrue(relaunched.isDismissed(nightDate: night, sources: src, calendar: calendar))
        let offered = await plus(src, relaunched)
        XCTAssertNil(offered)
        XCTAssertFalse(NightDraftDismissalStore(defaults: defaults)
            .isDismissed(nightDate: "2026-12-11", sources: src, calendar: calendar), "only that night")
    }

    /// New photos in that night's window (three or more) bring it back; one or two don't.
    func testNewPhotosInTheWindowBringItBack() async {
        let store = NightDraftDismissalStore(defaults: defaults)
        let before = photos("bain", 6, from: at(12, 23, 10))
        store.dismiss(nightDate: night, sources: sources(before), calendar: calendar, now: at(13, 10, 43))

        let twoMore = await plus(sources(before + photos("late", 2, from: at(13, 1, 0))), store)
        XCTAssertNil(twoMore, "two new photos aren't a new night")
        let threeMore = await plus(sources(before + photos("late", 3, from: at(13, 1, 0))), store)
        XCTAssertEqual(threeMore, night, "new photos in the window: offered again")
        // Photos from outside the window (the next afternoon) don't count.
        let outside = await plus(sources(before + photos("brunch", 5, from: at(13, 9, 0))), store)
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
