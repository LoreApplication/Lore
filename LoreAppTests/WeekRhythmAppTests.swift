import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The week's rhythm in the app (`LaunchFlags.weekRhythm`): the feed's posts read as
/// week nights, the PR screenshots' made-up week gives the mockup's copy on a fixed clock, Explore's
/// sections, the seen store, saved places and their dots, the draft writer, and the views at
/// standard and XL text. Offline: no session, no network.
@MainActor
final class WeekRhythmAppTests: XCTestCase {

    func testTheFlagIsOn() {
        XCTAssertTrue(LaunchFlags.weekRhythm)
        XCTAssertEqual(FeedView.postSpacing, 12, "the week's feed sets cards 12 pt apart, as the mockup does")
    }

    // MARK: - The feed's posts

    func testAPostReadsAsAWeekNight() {
        var post = WeekShots.post("x01", "Sam", "Friday at Attaboy", "2026-12-18", with: "Jake, Nia and 2 more",
                                  stops: ["attaboy", "dcp"], photo: "highline", star: "dcp")
        post.ownerId = "sam-id"
        let n = post.weekNight(me: "me")
        XCTAssertFalse(n.isMine)
        XCTAssertEqual(n.ownerName, "Sam")
        XCTAssertEqual(n.withNames, ["Jake", "Nia"], "\"2 more\" isn't a name")
        XCTAssertEqual(n.nightDate, "2026-12-18")
        XCTAssertEqual(n.stops.map(\.name), ["Attaboy", "Double Chicken Please"])
        XCTAssertEqual(n.stops.map(\.area), ["Lower East Side", "Lower East Side"])
        XCTAssertEqual(n.stops.map(\.highlight), [false, true])
        XCTAssertTrue(post.weekNight(me: "SAM-ID").isMine)
        XCTAssertFalse(post.weekNight(me: nil).isMine)
    }

    // MARK: - The made-up week reads like the mockup (fixed clock)

    private func feedPlan(_ day: String, quiet: Bool = false) -> WeekFeedPlan {
        let f = WeekShots.feed(day, quiet: quiet)
        let mine = WeekFeedPlan.ranked(WeekShots.mine(day, quiet: quiet).map { $0.weekNight(me: WeekShots.me) })
        let publics = f.publics.map { WeekPublicNight(night: $0.0.weekNight(me: WeekShots.me), source: $0.1) }
        return WeekFeedPlan.make(nights: f.posts.map { $0.weekNight(me: WeekShots.me) }, mine: mine, saved: WeekShots.saved(day),
                                 seen: Set(WeekShots.history.map { $0.id.lowercased() }), publicNights: publics,
                                 catalog: WeekShots.catalog, trend: quiet ? WeekShots.trend : nil, finished: true,
                                 now: WeekShots.now("week-\(day)"), calendar: WeekShots.ny)
    }

    func testMondayIsYourWeekend() throws {
        let plan = feedPlan("mon")
        let recap = try XCTUnwrap(plan.recap)
        XCTAssertEqual(recap.title, "Your weekend")
        XCTAssertEqual(recap.dates, "fri, dec 11 \u{2013} sun, dec 13")
        XCTAssertEqual(recap.line, "Your crawl with Sam and Ava made #2 of your nights. Your friends posted six more.")
        XCTAssertEqual(recap.tiles.map(\.title), ["WV Holiday Bar Crawl", "Dinner at Dante", "Westlight till close"])
        XCTAssertEqual(recap.footLead + recap.footRest, "Jake's Sunday and 3 more")
        XCTAssertEqual(recap.allLabel, "All 7")
        XCTAssertEqual(plan.dayRow?.title, "Your crawl, as a card")
        XCTAssertEqual(plan.onThisDay?.title, "Late one at Smalls")
        XCTAssertEqual(plan.onThisDay.flatMap(WeekFeed.onThisDayRank), "#4 of your nights")
        XCTAssertEqual(plan.picks.map(\.name), ["Dante", "Via Carota", "Lucien", "Baby's All Right"])
        XCTAssertEqual(plan.items.last, .caughtUp)
        XCTAssertEqual(WeekRhythm.kicker(at: WeekShots.monday, calendar: WeekShots.ny), "monday \u{00B7} dec 14")
        // The day's row lands after the 6th post, under the public label.
        let i = try XCTUnwrap(plan.items.firstIndex(of: .dayRow))
        XCTAssertEqual(plan.items[i - 1], .label(WeekCopy.labelPublic))
    }

    func testAQuietMondayOffersAddItAndTheTrend() throws {
        let plan = feedPlan("mon", quiet: true)
        let recap = try XCTUnwrap(plan.recap)
        XCTAssertTrue(recap.showsAddRow)
        XCTAssertEqual(recap.title, "Last weekend")
        XCTAssertEqual(recap.line, "Ava, Ben, Sam and Jake posted six nights, most of them in the West Village.")
        XCTAssertEqual(plan.dayRow?.title, "The Lower East Side was up")
        XCTAssertEqual(plan.dayRow?.line, "Attaboy and Double Chicken Please")
    }

    func testThursdayIsYourSavedPlaces() {
        let plan = feedPlan("thu")
        XCTAssertNil(plan.recap)
        XCTAssertEqual(plan.lead?.kicker, "from your saved places")
        XCTAssertEqual(plan.lead?.title, "Build your night")
        XCTAssertEqual(plan.lead?.line, "Joe's Pub, then Jake's favorite, Amor y Amargo")
        XCTAssertEqual(plan.dayRow?.title, "Or start at Dante")
        XCTAssertEqual(plan.dayRow?.line, "then Ava's favorite, Smalls")
        XCTAssertEqual(plan.onThisDay?.title, "Holiday party at Dante")
        XCTAssertEqual(plan.onThisDay.flatMap(WeekFeed.onThisDayRank), "#6 of your nights")
        XCTAssertEqual(Array(plan.items.prefix(4)), [.label("latest"), .night(id: WeekShots.thuRecent[0].id, band: .recent),
                                                      .night(id: WeekShots.thuRecent[1].id, band: .recent),
                                                      .night(id: WeekShots.thuRecent[2].id, band: .recent)])
        XCTAssertTrue(plan.items.contains(.label(WeekCopy.labelUnseen)))
        XCTAssertEqual(plan.sources[WeekShots.publicPosts["nico"]!.0.id], "from people who go to Joe's Pub")
    }

    func testSaturdayIsTonight() {
        let plan = feedPlan("sat")
        XCTAssertEqual(plan.lead?.title, "An idea for tonight")
        XCTAssertEqual(plan.lead?.line, "Bar Pisellino, then Employees Only and Smalls")
        XCTAssertEqual(plan.dayRow?.title, "Or start at Westlight")
        XCTAssertEqual(plan.dayRow?.line, "then Union Pool and Baby's All Right")
        XCTAssertEqual(plan.onThisDay.flatMap(WeekFeed.onThisDayRank), "#3 of your nights")
        XCTAssertEqual(plan.items.last, .caughtUp)
    }

    func testTheDraftAndThePlanCard() throws {
        let plan = try XCTUnwrap(feedPlan("sat").lead?.plan)
        let nights = WeekShots.feed("sat", quiet: false).posts.map { $0.weekNight(me: WeekShots.me) }
        let draft = WeekDraft(plan: plan, favorites: WeekPlaces.favorites(nights), weekday: "Saturday", dateLabel: "Sat, Dec 19",
                              hour: 21, photos: WeekShots.placePhotos)
        XCTAssertEqual(draft.title, "Saturday in the West Village")
        XCTAssertEqual(plan.subtitle(dateLabel: draft.dateLabel, hour: draft.hour), "Sat, Dec 19 \u{00B7} starts around 9 PM at Bar Pisellino")
        XCTAssertEqual((0..<3).map { plan.draftMeta($0, favorites: draft.favorites) }, ["saved", "Sam's favorite", "Ava's favorite"])
        XCTAssertEqual(NightPlan.cardKicker(dateLabel: draft.dateLabel, hour: draft.hour), "sat, dec 19 \u{00B7} from 9 pm")
        XCTAssertEqual(plan.listMeta(0, favorites: draft.favorites), "saved \u{00B7} wine bar")
    }

    // MARK: - Explore

    private func exploreData(_ day: String, crowd: [String]) -> WeekExploreData {
        let now = WeekShots.now("week-\(day)")
        let lens = WeekRhythm.lens(at: now, calendar: WeekShots.ny)
        let nights = (WeekShots.feed(day, quiet: false).posts + [WeekShots.myCrawl]).map { $0.weekNight(me: WeekShots.me) }
        return WeekExploreData.make(lens: lens, weekday: WeekRhythm.weekdayName(at: now, calendar: WeekShots.ny), nights: nights,
                                    weekend: WeekRhythm.lastWeekend(before: now, calendar: WeekShots.ny),
                                    crowd: crowd.map(WeekShots.place), picks: [], saved: WeekShots.saved(day),
                                    photos: WeekShots.placePhotos, trend: lens == .yourWeekend ? WeekShots.trend : nil)
    }

    func testMondaysExploreIsFriendsFirstThenTheCrowd() {
        let d = exploreData("mon", crowd: ["amor", "deathco", "attaboy", "dcp", "babys"])
        XCTAssertEqual(d.hoods.map(\.area), ["West Village", "Williamsburg", "East Village", "Lower East Side"])
        XCTAssertEqual(d.hoods.first?.who, "You, Ava, Sam and Jake")
        XCTAssertEqual(d.trend?.bucket, "10+", "one quiet bucket")
        XCTAssertEqual(d.rising.prefix(2).map(\.name), ["Attaboy", "Double Chicken Please"])
        XCTAssertTrue(d.rising.allSatisfy { $0.why == "rising" })
        XCTAssertTrue(d.starts.isEmpty, "no plan on Monday")
    }

    func testThursdaysExploreBuildsYourNight() {
        let d = exploreData("thu", crowd: ["deathco", "attaboy", "dante"])
        XCTAssertEqual(d.savedCount, 9)
        XCTAssertEqual(WeekCopy.fromSaved(count: d.savedCount), "from your 9 saved places")
        XCTAssertEqual(d.starts.first?.name, "Joe's Pub")
        XCTAssertEqual(d.plans["joe's pub"]?.stops.map(\.name), ["Joe's Pub", "Amor y Amargo", "Death & Co"])
        XCTAssertEqual(d.ideas.first?.why, "Jake's favorite", "friends' favorites first")
        XCTAssertTrue(d.ideas.contains { $0.why == "good on Thursdays" })
        XCTAssertEqual(d.pillAreas, ["East Village", "Lower East Side", "West Village"])
    }

    func testSaturdaysExploreHasTheIdeaAndTonight() {
        let d = exploreData("sat", crowd: ["westlight", "employees", "attaboy", "dcp"])
        XCTAssertEqual(d.starts.first?.name, "Bar Pisellino")
        XCTAssertTrue(d.ideas.contains { $0.why == "loved on Saturdays" })
        XCTAssertEqual(WeekCopy.pillsCaption(weekday: d.weekday, lens: d.lens), "neighborhoods people love on a Saturday")
    }

    // MARK: - Saved places, dots, the seen store and the draft

    func testSavingAndRemovingAPlaceOffline() async {
        let saved = WeekSavedPlaces(rows: WeekShots.savedRows("sat"), live: false)
        XCTAssertEqual(saved.dots.count, 9)
        XCTAssertTrue(saved.keys.contains("bar pisellino"))
        let removed = await saved.toggle(name: "Bar Pisellino")
        XCTAssertEqual(removed, "Removed from Want to try")
        XCTAssertFalse(saved.keys.contains("bar pisellino"))
        let added = await saved.toggle(name: "Smalls", latitude: 40.7344, longitude: -74.0027)
        XCTAssertEqual(added, "Saved Smalls to Want to try")
        XCTAssertTrue(saved.keys.contains("smalls"))
        XCTAssertTrue(saved.dots.contains { $0.name == "Smalls" })
    }

    func testTheSeenStoreKeepsTheLatestAndLowercases() {
        let defaults = UserDefaults(suiteName: "WeekRhythmAppTests.seen")!
        defaults.removePersistentDomain(forName: "WeekRhythmAppTests.seen")
        let store = WeekSeenStore(defaults: defaults)
        store.markSeen("ABC")
        store.markSeen("abc")
        XCTAssertEqual(store.seen, ["abc"])
        for i in 0..<(WeekSeenStore.limit + 5) { store.markSeen("n\(i)") }
        XCTAssertEqual(store.seen.count, WeekSeenStore.limit)
        XCTAssertFalse(store.seen.contains("abc"), "the oldest goes first")
        XCTAssertEqual(WeekSeenStore(defaults: defaults).seen.count, WeekSeenStore.limit, "kept on the phone")
        store.clear()
        XCTAssertTrue(store.seen.isEmpty)
    }

    func testAddToMyNightWritesADraftButNeverReplacesOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("week-draft-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LogDraftStore(folder: folder, ownerId: { "me" })
        let plan = try XCTUnwrap(feedPlan("sat").lead?.plan)
        let draft = WeekDraft(plan: plan, favorites: [:], weekday: "Saturday", dateLabel: "Sat, Dec 19", hour: 21, photos: [:])
        XCTAssertTrue(WeekDraftWriter.save(draft, date: "2026-12-19", store: store))
        let saved = try XCTUnwrap(store.savedDraft())
        XCTAssertEqual(saved.title, "Saturday in the West Village")
        XCTAssertEqual(saved.date, "2026-12-19")
        XCTAssertEqual(saved.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls"])
        XCTAssertEqual(saved.stops.map(\.timeMinutes), [21 * 60, 21 * 60 + 75, 21 * 60 + 150])
        let other = WeekDraft(plan: NightPlan(start: WeekPlace(name: "Dante"), next: [WeekPlace(name: "Smalls")]), favorites: [:],
                              weekday: "Saturday", dateLabel: "Sat, Dec 19", hour: 21, photos: [:])
        XCTAssertFalse(WeekDraftWriter.save(other, date: "2026-12-19", store: store), "a half-logged night is never replaced")
        XCTAssertEqual(store.savedDraft()?.title, "Saturday in the West Village")
    }

    // MARK: - Your plans

    private struct Offline: Error {}

    private func plansSource(fails: Bool = false, calls: @escaping (String) -> Void = { _ in }) -> WeekPlansSource {
        let later = Date().addingTimeInterval(3600)
        let sam = PlanJoiner(userId: "sam", friend: SBFriend(id: "sam", username: "sam", displayName: "Sam", avatarUrl: nil))
        let ava = PlanJoiner(userId: "ava", friend: SBFriend(id: "ava", username: "ava", displayName: "Ava", avatarUrl: nil))
        func change(_ what: String) throws {
            calls(what)
            if fails { throw Offline() }
        }
        return WeekPlansSource(
            sent: { [SentPlan(id: "p1", ownerId: "me", title: "Saturday in the West Village", startsAt: later, expiresAt: later,
                              stops: ["Smalls"], joiners: [sam, ava]),
                     SentPlan(id: "old", ownerId: "me", title: "Over", startsAt: nil, expiresAt: Date().addingTimeInterval(-1),
                              stops: ["Dante"], joiners: [])] },
            joined: { [JoinedPlan(id: "p2", title: "Dinner at Dante", startsAt: later, expiresAt: later, stops: ["Dante"],
                                  ownerName: "Noah")] },
            remove: { try change("remove \($1) from \($0)") },
            leave: { try change("leave \($0)") },
            cancel: { try change("cancel \($0)") })
    }

    func testYourPlansCanLoseAPersonBeLeftAndBeCancelled() async throws {
        var calls: [String] = []
        let plans = WeekPlans(source: plansSource { calls.append($0) })
        await plans.refresh()
        XCTAssertEqual(plans.sent.map(\.id), ["p1"], "an expired plan never shows")
        XCTAssertEqual(plans.joined.map(\.id), ["p2"])
        let sam = try XCTUnwrap(plans.sent.first?.joiners.first)
        let removed = await plans.remove(sam, from: "p1")
        XCTAssertNil(removed)
        XCTAssertEqual(plans.sent.first?.joiners.map(\.userId), ["ava"])
        let left = await plans.leave(planId: "p2")
        XCTAssertNil(left)
        XCTAssertTrue(plans.joined.isEmpty)
        let cancelled = await plans.cancel(planId: "p1")
        XCTAssertNil(cancelled)
        XCTAssertTrue(plans.sent.isEmpty)
        XCTAssertEqual(calls, ["remove sam from p1", "leave p2", "cancel p1"])
    }

    func testAPlanChangeThatFailsIsPutBackAndSaysSo() async throws {
        let plans = WeekPlans(source: plansSource(fails: true))
        await plans.refresh()
        let sam = try XCTUnwrap(plans.sent.first?.joiners.first)
        let removed = await plans.remove(sam, from: "p1")
        XCTAssertEqual(removed, PlanCopy.removeFailed)
        XCTAssertEqual(plans.sent.first?.joiners.map(\.userId), ["sam", "ava"], "back where they were")
        let left = await plans.leave(planId: "p2")
        XCTAssertEqual(left, PlanCopy.leaveFailed)
        XCTAssertEqual(plans.joined.count, 1)
        let cancelled = await plans.cancel(planId: "p1")
        XCTAssertEqual(cancelled, PlanCopy.cancelFailed)
        XCTAssertEqual(plans.sent.count, 1)
        plans.clear()
        XCTAssertTrue(plans.sent.isEmpty && plans.joined.isEmpty)
    }

    func testYourPlansDrawAtStandardAndXLText() async {
        let plans = WeekPlans(source: plansSource())
        await plans.refresh()
        for size in [DynamicTypeSize.large, .accessibility3] {
            let s = fits(WeekPlansSection(sent: plans.sent, joined: plans.joined, onOpen: { _ in }), size: size)
            // The fitted size is rounded up to a whole pixel (a third of a point), so a section that
            // fills the width exactly can come back as 393.33. Half a point allows that and no more.
            XCTAssertLessThanOrEqual(s.width, 393 + 0.5, "\(size)")
            XCTAssertGreaterThan(s.height, 44 * 2, "\(size)")
        }
    }

    // MARK: - The views

    private func fits<V: View>(_ view: V, width: CGFloat = 393, size: DynamicTypeSize = .large) -> CGSize {
        XLLayoutProbe.fittingSize(view, width: width, size: size)
    }

    func testTheRecapAndRowsDrawAtStandardAndXLText() throws {
        let recap = try XCTUnwrap(feedPlan("mon").recap)
        for size in [DynamicTypeSize.large, .accessibility3] {
            for scheme in [ColorScheme.dark, .light] {
                let card = WeekendRecapCard(recap: recap, photos: [:]).environment(\.colorScheme, scheme)
                let s = fits(card.frame(width: 369), size: size)
                XCTAssertGreaterThan(s.height, 134 * 2, "the recap fits its two rows of tiles (\(size), \(scheme))")
            }
            XCTAssertGreaterThan(fits(WeekLeadRow(kicker: WeekCopy.fromSaved, title: WeekCopy.buildTitle,
                                                  line: "Joe's Pub, then Jake's favorite, Amor y Amargo", photos: [nil, nil],
                                                  action: {}).frame(width: 369), size: size).height, 76)
            XCTAssertGreaterThan(fits(WeekCaughtUp(onExplore: {}).frame(width: 345), size: size).height, 46 + 56)
            XCTAssertGreaterThan(fits(WeekAddRow(meName: "you", onAdd: {}).frame(width: 369), size: size).height, 44)
        }
    }

    func testEveryButtonIsAtLeast44Points() {
        XCTAssertGreaterThanOrEqual(fits(WeekPill(title: "All 7", action: {}).fixedSize()).height, 44)
        XCTAssertGreaterThanOrEqual(fits(WeekPill(title: WeekCopy.sendButton, gradient: true, action: {}).fixedSize()).height, 44)
        XCTAssertGreaterThanOrEqual(fits(WeekCTA(title: WeekCopy.addToNight, action: {}).frame(width: 330)).height, 54)
        let card = WeekPlaceCardView(name: "Attaboy", area: "Lower East Side", why: "rising", whyIsPersonal: false,
                                     photoURL: nil, saved: false, onOpen: {}, onSave: {})
        XCTAssertEqual(fits(card).width, 158)
    }

    func testTheExploreSectionsAndTheDraftDraw() throws {
        for (day, crowd) in [("mon", ["amor", "attaboy"]), ("thu", ["deathco", "attaboy"]), ("sat", ["westlight", "dcp"])] {
            let d = exploreData(day, crowd: crowd)
            let s = fits(WeekExploreSections(data: d, start: .constant(nil)), size: .accessibility3)
            XCTAssertGreaterThan(s.height, 300, day)
        }
        let plan = try XCTUnwrap(feedPlan("sat").lead?.plan)
        let draft = WeekDraft(plan: plan, favorites: [:], weekday: "Saturday", dateLabel: "Sat, Dec 19", hour: 21, photos: [:])
        XCTAssertGreaterThan(fits(WeekPlanShareCard(draft: draft)).width, 280)
        XCTAssertGreaterThan(fits(WeekSendPlanSheet(draft: draft, onClose: {}, onSendInMessages: {}, onMore: {}).frame(width: 377)).height, 400)
    }

    func testTheHarnessHasEveryMockupScreen() {
        // The mockup's 20, and "nights you've seen" (Dec 23) light and dark.
        XCTAssertEqual(WeekShots.screens.count, 22)
        XCTAssertEqual(Set(WeekShots.screens).count, 22)
        XCTAssertEqual(WeekShots.screens.filter { $0.hasSuffix("-dark") }.count, 16)
        XCTAssertEqual(WeekShots.photoFiles.count, 10, "the mockup's ten place photos")
    }
}
