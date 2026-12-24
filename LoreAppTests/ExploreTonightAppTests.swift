import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Explore's lead and "Try this night" on the app side: what a load turns into, what the phone
/// remembers, and the plan as your draft night. The rules are in LoreCore's ExploreLeadTests.
/// Offline: fixtures only.
@MainActor
final class ExploreTonightAppTests: XCTestCase {
    private func nights(_ json: String) throws -> [SBNight] {
        try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
    }

    private var lastNight: String {
        let tonight = ExploreTimeWindow.currentNight(now: Date())
        return storedDayString(Calendar.current.date(byAdding: .day, value: -1, to: tonight) ?? tonight)
    }

    private func loadedModel() throws -> ExploreModel {
        let rows = try nights(#"""
        [{"id":"n1","user_id":"u-ben","title":"Late one","person":"","date":"DATE","score":9.0,"rank_index":30,
          "created_at":"2026-12-13T10:00:00+00:00","stops":[
            {"id":"s1","name":"Lucien","category":"Dinner","highlight":false,"sort_order":0,"latitude":40.7232,"longitude":-73.9878},
            {"id":"s2","name":"Veselka","category":"Dinner","highlight":false,"sort_order":1,"latitude":40.7290,"longitude":-73.9871}]},
         {"id":"n2","user_id":"u-ava","title":"Last call","person":"","date":"DATE","score":9.4,"rank_index":1,
          "created_at":"2026-12-13T10:00:00+00:00","stops":[
            {"id":"s3","name":"Dante","category":"Drinks","highlight":false,"sort_order":0,"latitude":40.7296,"longitude":-74.0006},
            {"id":"s4","name":"Ava's place","category":"Other","subtype":"Someone's place","highlight":false,"sort_order":1},
            {"id":"s5","name":"Leo's","category":"Other","place_kind":"private","highlight":false,"sort_order":2},
            {"id":"s6","name":"Smalls","category":"Activity","highlight":false,"sort_order":3,"latitude":40.7346,"longitude":-74.0027}]}]
        """#.replacingOccurrences(of: "DATE", with: lastNight))
        let ava = SBProfile(id: "u-ava", username: "ava", phone: nil, displayName: "Ava Chen", bio: nil, avatarUrl: nil,
                            tasteTags: nil, inviteCode: nil)
        let model = ExploreModel()
        model.server = FixedExploreServer(value: .none)
        model.nightsSource = { _ in ExploreNightsPage(nights: rows, owners: ["u-ava": ava]) }
        model.closeness = { ["u-ava": 6] }
        model.look(at: ExploreHome.manhattan.reach)
        return model
    }

    private func lists(_ model: ExploreModel) -> ExploreRouteLists {
        let app = AppModel()
        app.db = AppDatabase()
        return ExploreListsCache().lists(ExploreListsCache.key(model: app, explore: model),
                                         model: app, explore: model)
    }

    func testExploreOpensLedByAClosePersonsNight() async throws {
        let model = try loadedModel()
        XCTAssertNil(lists(model).lead, "nothing leads while the first load is out")
        await model.load()
        let lead = try XCTUnwrap(lists(model).lead)
        XCTAssertEqual(lead.nightId, "n2")
        XCTAssertEqual(lists(model).latest.window, .lastNight)
        XCTAssertEqual(lists(model).browse.first?.id, lead.id)
        XCTAssertEqual(lead.stopNames, ["Dante", "Smalls"], "nobody's home is on Explore, not even by name")
        XCTAssertEqual(NightPlan.copy(of: lead)?.stops.map(\.name), ["Dante", "Smalls"])
        // Blocking Ava takes it away at once.
        model.removeBlocked(["u-ava"])
        XCTAssertFalse(lists(model).browse.contains { $0.nightId == "n2" })
    }

    func testOfflineALorePickLeadsAndNothingIsInvented() async {
        let model = ExploreModel()
        model.server = FixedExploreServer(value: .none)
        model.closeness = { nil }
        model.nightsSource = { _ in throw URLError(.notConnectedToInternet) }
        model.look(at: ExploreHome.manhattan.reach)
        await model.load()
        XCTAssertTrue(model.loadFailed)
        XCTAssertEqual(lists(model).lead?.kind, .pick)
        XCTAssertTrue(lists(model).people.isEmpty)
        XCTAssertTrue(lists(model).places.isEmpty)
        XCTAssertFalse(model.nearbyRecommendations.all.isEmpty, "the suggested spots still show")
    }

    func testWhatYouOpenedStaysOnThisPhoneUntilYouSignOut() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ExploreTonightAppTests"))
        defaults.removePersistentDomain(forName: "ExploreTonightAppTests")
        let store = ExploreLeadStore(defaults: defaults)
        store.opened("N1")
        XCTAssertNotNil(ExploreLeadStore(defaults: defaults).memory.opened["n1"])
        store.clear()
        XCTAssertTrue(ExploreLeadStore(defaults: defaults).memory.opened.isEmpty)
    }

    // MARK: Try this night

    private func post(_ stops: [FeedStop]) -> FeedPost {
        FeedPost(id: "7a7a7a7a-0000-4000-8000-000000000001", who: "ava", initials: "A", when: "2h", title: "Ava's birthday",
                 person: "", score: 9, stops: stops, rankContext: "", comments: 0, ownerId: "u-ava")
    }

    private func stop(_ name: String, subtype: String? = nil) -> FeedStop {
        FeedStop(name: name, category: .drinks, subtype: subtype, highlight: false, repeatCount: 1, area: "West Village",
                 latitude: 40.73, longitude: -74.0)
    }

    func testAFriendsPageMakesAPlanWithoutAnyonesHome() throws {
        let plan = try XCTUnwrap(post([stop("Dante"), stop("Ava's", subtype: PrivatePlace.subtype), stop("Smalls")]).plan)
        XCTAssertEqual(plan.stops.map(\.name), ["Dante", "Smalls"])
        XCTAssertNil(post([stop("Ava's", subtype: PrivatePlace.subtype)]).plan)
    }

    func testTryingANightIsADraftThatNeverReplacesYours() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("try-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LogDraftStore(folder: folder, ownerId: { "me" })
        let first = try XCTUnwrap(post([stop("Dante"), stop("Smalls")]).plan)
        let second = try XCTUnwrap(post([stop("Attaboy"), stop("Bar Pisellino")]).plan)

        XCTAssertTrue(WeekDraft.trying(first, store: store).isKept)
        XCTAssertEqual(store.savedDraft()?.stops.map(\.name), ["Dante", "Smalls"])
        XCTAssertTrue(WeekDraft.trying(second, store: store).isKept, "an untouched try gives way to the next")
        XCTAssertEqual(store.savedDraft()?.stops.map(\.name), ["Attaboy", "Bar Pisellino"])

        var flow = FlowState()
        flow.title = "My own night"
        flow.stops = [StopDraft(tmpId: "s", name: "Employees Only", category: .drinks)]
        XCTAssertTrue(store.save(flow))
        let draft = WeekDraft.trying(first, store: store)
        XCTAssertFalse(draft.isKept, "the plan still opens, and your night stays")
        XCTAssertEqual(draft.plan.stops.map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(store.savedDraft()?.title, "My own night")
    }

    func testTheButtonAndThePlanFitAtEverySize() throws {
        let plan = try XCTUnwrap(post([stop("Dante"), stop("Smalls")]).plan)
        for size in [DynamicTypeSize.large, .accessibility3] {
            let button = XLLayoutProbe.fittingSize(TryNightButton {}, width: 320, size: size)
            XCTAssertGreaterThanOrEqual(button.height, 44, "\(size)")
            XCTAssertLessThanOrEqual(button.width, 320.5, "\(size)")
            let maps = XLLayoutProbe.fittingSize(PlanMapsButton(plan: plan), width: 320, size: size)
            XCTAssertGreaterThanOrEqual(maps.height, 44, "\(size)")
            XCTAssertLessThanOrEqual(maps.width, 320.5, "\(size)")
        }
    }
}
