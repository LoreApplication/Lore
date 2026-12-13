import XCTest
import LoreCore
@testable import LoreApp

/// Overlapping nights, app side (behind `FeatureFlags.overlappingNights`, off): with the flag off
/// every screen keeps its old view; the add-to-my-night flow, the shared night model and the
/// morning suggestions run on `FakeOverlapService` (no network); per-stop people become
/// `night_tags` writes for the people who weren't at every stop.
@MainActor
final class OverlapAppTests: XCTestCase {
    private let me = OverlapDemo.me

    // MARK: Flag off: the old views

    func testTheFlagIsOff() {
        XCTAssertFalse(FeatureFlags.overlappingNights)
    }

    func testFlagOffKeepsRankItTooOnTheFeedCard() {
        XCTAssertEqual(OverlapUI.taggedNightLink(ranked: false), .rankItToo)
        XCTAssertEqual(OverlapUI.title(.rankItToo), "You were there. Rank it too →")
        XCTAssertEqual(OverlapUI.taggedNightLink(ranked: true), .compare)
        XCTAssertEqual(OverlapUI.title(.compare), "Compare your ranks →")
    }

    func testFlagOffShowsNoPerStopLinkSharedSectionOrSuggestions() {
        XCTAssertFalse(OverlapUI.offersPerStopPeople(stopCount: 4))
        let display = OverlapDemo.diverging.display(for: me)
        XCTAssertTrue(display.hasLinkedFriends)
        XCTAssertFalse(OverlapUI.showsSharedSection(display), "the night page stays as it is")
        XCTAssertFalse(OverlapUI.showsMorningSuggestions())
        XCTAssertEqual(OverlapUI.claimedNightMessage(), "It's in your feed. Rank it too when you're ready.")
    }

    func testFlagOnUsesTheNewViews() {
        XCTAssertEqual(OverlapUI.taggedNightLink(ranked: false, flag: true), .addToMyNight)
        XCTAssertEqual(OverlapUI.title(.addToMyNight), "+ Add to my night")
        XCTAssertEqual(OverlapUI.taggedNightLink(ranked: true, flag: true), .compare)
        XCTAssertTrue(OverlapUI.offersPerStopPeople(stopCount: 2, flag: true))
        XCTAssertFalse(OverlapUI.offersPerStopPeople(stopCount: 1, flag: true), "one stop has nothing to split")
        XCTAssertFalse(OverlapUI.offersPerStopPeople(stopCount: 3, peopleCount: 0, flag: true), "nobody to split yet")
        XCTAssertTrue(OverlapUI.showsSharedSection(OverlapDemo.diverging.display(for: me), flag: true))
        XCTAssertFalse(OverlapUI.showsSharedSection(nil, flag: true))
        XCTAssertTrue(OverlapUI.showsMorningSuggestions(flag: true))
    }

    func testFlagOffTheNightPageNeverAsksTheServer() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        let model = SharedNightModel(service: service)
        await model.load(nightId: OverlapDemo.diverging.nightId, meId: me)
        XCTAssertNil(model.display)
        XCTAssertEqual(service.fetches, 0)
    }

    // MARK: Per-stop people → night_tags writes

    func testEachStopGetsItsWholeListOfLoreUsers() {
        let sam = WhoIcon(lore: OverlapShots.sam), ben = WhoIcon(lore: OverlapShots.ben)
        let dev = WhoIcon(pending: "Dev")
        var plan = StopPeoplePlan(everyone: [sam.id, ben.id, dev.id], stopCount: 3)
        plan.left(ben.id, at: 2)
        plan.toggle(dev.id, at: 0)
        let writes = stopPeopleWrites(plan, icons: [sam, ben, dev], sortOrders: [2, 0, 1])
        XCTAssertEqual(writes, [StopPeopleWrite(sortOrder: 2, userIds: [OverlapDemo.sam, OverlapDemo.ben]),
                                StopPeopleWrite(sortOrder: 0, userIds: [OverlapDemo.sam, OverlapDemo.ben]),
                                StopPeopleWrite(sortOrder: 1, userIds: [OverlapDemo.sam])],
                       "Dev isn't on Lore (he stays on the typed person); the plan's order maps to sort_order")
    }

    func testEveryoneEverywhereWritesNothing() {
        let sam = WhoIcon(lore: OverlapShots.sam)
        XCTAssertEqual(stopPeopleWrites(StopPeoplePlan(everyone: [sam.id], stopCount: 3), icons: [sam]), [])
    }

    func testStopDraftsComeInNightOrderKeepingTheirSavedPlace() {
        var a = StopDraft(tmpId: "a", name: "Pacha", category: .club)
        a.timeMinutes = 75
        var b = StopDraft(tmpId: "b", name: "Le Bain", category: .drinks)
        b.timeMinutes = 23 * 60
        XCTAssertEqual(StopPeopleDraft.from([a, b]).map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(StopPeopleDraft.from([a, b]).map(\.id), [1, 0])
    }

    func testAppModelWritesStopPeopleThroughTheService() async throws {
        let service = FakeOverlapService()
        let model = AppModel()
        let writes = [StopPeopleWrite(sortOrder: 1, userIds: [OverlapDemo.ben])]
        model.setStopPeople(nightId: "n1", writes: writes, service: service)
        for _ in 0..<50 where service.stopPeople["n1"] == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(service.stopPeople["n1"], writes)
        model.setStopPeople(nightId: "n2", writes: [], service: service)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(service.stopPeople["n2"], "nothing to write, no call")
    }

    // MARK: "+ Add to my night"

    private func addModel(_ service: FakeOverlapService, night: OverlapNight = OverlapDemo.samsNight,
                          as viewer: String = OverlapDemo.me) -> AddToMyNightModel {
        AddToMyNightModel(sourceNightId: night.nightId, ownerName: "Sam", service: service, meId: { viewer })
    }

    func testAFriendsNightOffersTheStopsYouWereTaggedAt() async {
        let model = addModel(FakeOverlapService(nights: [OverlapDemo.samsNight]))
        await model.load()
        XCTAssertEqual(model.myStops.map(\.name), ["Bar Pisellino", "Le Bain"])
        XCTAssertEqual(model.display?.stops.count, 4, "stops you weren't at still show, with no button")
        XCTAssertEqual(model.headline, "You were at 2 of Sam's stops")
    }

    func testAddAllAddsEachStopOnceThenSaysWhichNight() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = addModel(service)
        await model.load()
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino", "s-lebain"])
        XCTAssertTrue(service.added.allSatisfy { $0.nightId == OverlapDemo.samsNight.nightId })
        XCTAssertTrue(model.allAdded)
        XCTAssertEqual(model.message, "Added to your Friday night")
        await model.addAll()
        XCTAssertEqual(service.added.count, 2, "an added stop isn't added again")
    }

    func testOneStopAtATime() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = addModel(service)
        await model.load()
        await model.add([model.myStops[1]])
        XCTAssertEqual(model.state(of: model.myStops[1]), .added)
        XCTAssertEqual(model.state(of: model.myStops[0]), .idle)
        XCTAssertFalse(model.allAdded)
    }

    func testAFailedAddSaysSoAndCanBeTriedAgain() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.failAdds = true
        let model = addModel(service)
        await model.load()
        await model.add([model.myStops[0]])
        XCTAssertEqual(model.state(of: model.myStops[0]), .failed("Couldn't add it. Try again."))
        XCTAssertNil(model.message)
        service.failAdds = false
        await model.add([model.myStops[0]])
        XCTAssertEqual(model.state(of: model.myStops[0]), .added)
    }

    func testANightTheServerCantShowFallsBackToRankItToo() async {
        let model = addModel(FakeOverlapService(nights: []))
        await model.load()
        XCTAssertTrue(model.fallbackToRankItToo, "shared_night answered nothing")
    }

    func testAStopAlreadyOnYourNightCountsAsAdded() async {
        var night = OverlapDemo.samsNight
        night.stops[1].isOnMyNight = true
        night.stops[2].addStopId = "source-lebain"
        let service = FakeOverlapService(nights: [night])
        let model = addModel(service, night: night)
        await model.load()
        XCTAssertEqual(model.state(of: model.myStops[0]), .added)
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["source-lebain"], "sends the server's source stop")
    }

    func testANewNightIsLinkedOnlyWithTheFlagOn() {
        let model = AppModel()
        model.linkAfterSave(nightId: "n1")
        XCTAssertFalse(model.willLink("n1"), "flag off: no link_my_night")
        model.linkAfterSave(nightId: "n2", flag: true)
        XCTAssertTrue(model.willLink("n2"))
    }

    func testMissingServerFunctionFallsBackToRankItToo() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.missingFunctions = true
        let model = addModel(service)
        await model.load()
        XCTAssertTrue(model.fallbackToRankItToo, "no fetch_shared_night yet: the whole night, as before")

        let preloaded = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                          service: service, meId: { OverlapDemo.me },
                                          preloaded: OverlapDemo.samsNight.display(for: OverlapDemo.me))
        await preloaded.addAll()
        XCTAssertTrue(preloaded.fallbackToRankItToo)
        XCTAssertEqual(preloaded.state(of: preloaded.myStops[0]), .idle)
        XCTAssertNil(preloaded.message)
        XCTAssertTrue(service.added.isEmpty)
    }

    func testAPrivatePlaceIsOneTapForThoseTaggedThere() async {
        let service = FakeOverlapService(nights: [OverlapDemo.kemisNight])
        let model = addModel(service, night: OverlapDemo.kemisNight)
        await model.load()
        let stop = try? XCTUnwrap(model.myStops.first)
        XCTAssertEqual(stop?.name, "Kemi's place")
        XCTAssertEqual(stop?.area, "Bed-Stuy")
        if let stop { await model.add([stop]) }
        XCTAssertEqual(service.added.map { $0.stopId }, ["k-place"])

        var notTagged = OverlapDemo.kemisNight
        notTagged.stops[0].peopleIds.removeAll { $0 == OverlapDemo.me }
        let other = addModel(FakeOverlapService(nights: [notTagged]), night: notTagged)
        await other.load()
        XCTAssertEqual(other.display?.stops, [], "its name, area and people are only for those tagged there")
    }

    // MARK: Shared night model: two groups, private copies

    func testTwoGroupsOnlySeeWhatTheyShared() async {
        let service = FakeOverlapService(nights: [OverlapDemo.twoGroups])
        let samModel = SharedNightModel(service: service)
        await samModel.load(nightId: OverlapDemo.twoGroups.nightId, meId: OverlapDemo.sam, flag: true)
        let samView = try? XCTUnwrap(samModel.display)
        XCTAssertEqual(samView?.stops.map(\.name), ["Pacha", "Joe's Pizza"])
        XCTAssertEqual(samView?.title, "Pacha, then Joe's Pizza")
        let names = samView?.people.map(\.id) ?? []
        XCTAssertFalse(names.contains(OverlapDemo.mom) || names.contains(OverlapDemo.dad))

        let momModel = SharedNightModel(service: service)
        await momModel.load(nightId: OverlapDemo.twoGroups.nightId, meId: OverlapDemo.mom, flag: true)
        XCTAssertEqual(momModel.display?.stops.map(\.name), ["Lucien"])
        XCTAssertFalse(momModel.display?.peopleLine.contains("Sam") ?? true)

        let mine = SharedNightModel(service: service)
        await mine.load(nightId: OverlapDemo.twoGroups.nightId, meId: me, flag: true)
        XCTAssertEqual(mine.display?.people.count, 5)
        XCTAssertEqual(mine.display?.title, "Dad's 60th, then Pacha")
    }

    func testAPrivateCopyStaysAnonymous() async {
        var night = OverlapDemo.together
        night.people.append(OverlapPerson(id: "u-private", name: "Jordan Hidden", isPrivateCopy: true,
                                              rankPosition: 1))
        night.stops[0].peopleIds.append("u-private")
        let model = SharedNightModel(service: FakeOverlapService(nights: [night]))
        await model.load(nightId: night.nightId, meId: me, flag: true)
        let display = try? XCTUnwrap(model.display)
        XCTAssertEqual(display?.anonymousCount, 1)
        XCTAssertFalse(display?.peopleLine.contains("Jordan") ?? true)
        let labels = display.map { d in d.stops.map { d.accessibilityLabel(for: $0) }.joined() } ?? ""
        XCTAssertFalse(labels.contains("Jordan"))
        XCTAssertFalse(display?.pathsDiffer ?? true, "a private copy never makes paths differ")
        if let display {
            let storyPeople = display.stops.indices.flatMap { display.story(at: $0) }.flatMap(\.people)
            XCTAssertFalse(storyPeople.contains("u-private"), "never in the story")
        }
    }

    func testANightWithNobodyElseKeepsThePageAsToday() async {
        let alone = OverlapNight(nightId: "solo", title: "Solo", date: "2026-12-11", ownerId: me,
                                people: [OverlapPerson(id: me, name: "Riley", isMe: true)],
                                stops: [OverlapStop(id: "a", name: "Bar", peopleIds: [me])])
        let model = SharedNightModel(service: FakeOverlapService(nights: [alone]))
        await model.load(nightId: "solo", meId: me, flag: true)
        XCTAssertNil(model.display)
    }

    // MARK: Morning suggestions

    func testAcceptingASuggestionAddsTheStop() async {
        let service = FakeOverlapService()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion])
        await model.accept(OverlapDemo.suggestion)
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertEqual(model.message, "Added to your Friday night")
        XCTAssertEqual(OverlapDemo.suggestion.text, "Sam logged Bar Pisellino at 10:15 PM. You too?")
    }

    func testNotMeHidesTheSuggestion() {
        let model = MorningSuggestionsModel(service: FakeOverlapService(), preloaded: [OverlapDemo.suggestion])
        model.dismiss(OverlapDemo.suggestion)
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    // MARK: The server's shared night

    func testThePayloadDecodesIntoTheScreensModel() throws {
        let json = """
        {"night_id":"n1","title":"Fri","date":"2026-12-11","owner_id":"u1","partial":false,
         "people":[{"user_id":"u1","name":"Sam","rank_position":3,"ranked":true,"has_own_night":true},
                   {"user_id":null,"is_private":true},
                   {"user_id":"me","name":"Riley","is_me":true}],
         "stops":[{"id":"g1","stop_id":"s1","name":"Dante","category":"Drinks","time_minutes":1260,
                   "place_kind":"venue","people":["u1","me"],"mine":false,"add_source_stop_id":"s1","added_by":"u1"},
                  {"id":"g2","stop_id":"s2","name":null,"area":"Bed-Stuy","place_kind":"private","people":["u1"],
                   "mine":false,"added_by":"u1"}],
         "lanes":[]}
        """
        let payload = try JSONDecoder().decode(SharedNightPayload.self, from: Data(json.utf8))
        let night = OverlapNight(payload: payload, me: "me")
        XCTAssertEqual(night.people.map(\.isPrivateCopy), [false, true, false])
        XCTAssertTrue(night.people[2].isMe)
        XCTAssertEqual(night.people[0].rankChip, "#3")
        XCTAssertEqual(night.stops[0].category, .drinks)
        XCTAssertEqual(night.stops[0].addStopId, "s1")
        XCTAssertEqual(night.stops[1].name, "A private place in Bed-Stuy")
        let display = night.display(for: "me")
        XCTAssertEqual(display.anonymousCount, 1)
        XCTAssertEqual(display.stops.map(\.name), ["A private place in Bed-Stuy", "Dante"])
    }
}
