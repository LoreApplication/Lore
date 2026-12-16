import XCTest
import LoreCore
@testable import LoreApp

/// Overlapping nights, app side (behind `LaunchFlags.overlappingNights`, off): with the flag off
/// every screen keeps its old view; "New group from here" becomes one `set_stop_people` write per
/// stop; a friend's night has ONE add action, optimistic with Undo and quiet retries; a linked
/// night shows its moment once; morning suggestions add with Undo and "Not me" never comes back.
/// Everything runs on `FakeOverlapService` (no network).
@MainActor
final class OverlapAppTests: XCTestCase {
    private let me = OverlapDemo.me

    private func freshSeen() -> OverlapSeen {
        let name = "overlap-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return OverlapSeen(defaults: defaults)
    }

    // MARK: Flag off: the old views

    func testTheFlagIsOff() {
        XCTAssertFalse(LaunchFlags.overlappingNights)
    }

    func testFlagOffKeepsRankItTooOnTheFeedCard() {
        XCTAssertEqual(OverlapUI.taggedNightLink(ranked: false), .rankItToo)
        XCTAssertEqual(OverlapUI.title(.rankItToo), "You were there. Rank it too →")
        XCTAssertEqual(OverlapUI.taggedNightLink(ranked: true), .compare)
        XCTAssertEqual(OverlapUI.title(.compare), "Compare your ranks →")
    }

    func testFlagOffShowsNoNewGroupSharedSectionOrSuggestions() {
        XCTAssertFalse(OverlapUI.offersNewGroup(stopCount: 4))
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
        XCTAssertTrue(OverlapUI.offersNewGroup(stopCount: 2, flag: true))
        XCTAssertFalse(OverlapUI.offersNewGroup(stopCount: 1, flag: true), "one stop has nothing to split")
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

    func testFlagOffTheMorningNeverAsksTheServer() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = MorningSuggestionsModel(service: service, seen: freshSeen())
        await model.load(myNightId: OverlapDemo.samsNight.nightId, myStopNames: [], meId: me, autoLink: true)
        XCTAssertEqual(service.fetches, 0)
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    func testFlagOffANewNightIsNeverLinked() {
        let model = AppModel()
        model.linkAfterSave(nightId: "n1")
        XCTAssertFalse(model.willLink("n1"), "flag off: no link_my_night")
        model.linkAfterSave(nightId: "n2", flag: true)
        XCTAssertTrue(model.willLink("n2"))
    }

    // MARK: "New group from here" → one write per stop

    func testTwoGroupsWriteEachStopItsGroup() {
        let mom = WhoIcon(lore: OverlapShots.mom), dad = WhoIcon(lore: OverlapShots.dad)
        let sam = WhoIcon(lore: OverlapShots.sam), ben = WhoIcon(lore: OverlapShots.ben)
        let dev = WhoIcon(pending: "Dev")
        var groups = NightGroups()
        groups.split(at: 1, everyone: [mom.id, dad.id])
        for id in [sam.id, ben.id, dev.id] { groups.add(id, to: .second) }
        let stops = [StopPeopleDraft(id: 2, name: "Lucien", timeMinutes: 19 * 60),
                     StopPeopleDraft(id: 0, name: "Pacha", timeMinutes: 23 * 60),
                     StopPeopleDraft(id: 1, name: "Joe's Pizza", timeMinutes: 120)]
        let writes = stopPeopleWrites(groups, icons: [mom, dad, sam, ben, dev], stops: stops)
        XCTAssertEqual(writes, [StopPeopleWrite(sortOrder: 2, userIds: [OverlapDemo.mom, OverlapDemo.dad]),
                                StopPeopleWrite(sortOrder: 0, userIds: [OverlapDemo.sam, OverlapDemo.ben]),
                                StopPeopleWrite(sortOrder: 1, userIds: [OverlapDemo.sam, OverlapDemo.ben])],
                       "one write per stop; Dev isn't on Lore (he stays on the typed person)")
    }

    func testOneGroupAllNightWritesNothing() {
        let sam = WhoIcon(lore: OverlapShots.sam)
        XCTAssertEqual(stopPeopleWrites(NightGroups(), icons: [sam], stops: OverlapShots.stops), [])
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

    // MARK: A friend's night: one action

    private func addModel(_ service: FakeOverlapService, night: OverlapNight = OverlapDemo.samsNight,
                          as viewer: String = OverlapDemo.me) -> AddToMyNightModel {
        let model = AddToMyNightModel(sourceNightId: night.nightId, ownerName: "Sam", service: service,
                                      meId: { viewer })
        model.undoWindow = 0
        model.retryDelays = [0]
        return model
    }

    func testAFriendsNightOffersOneButtonForTheStopsYouWereTaggedAt() async {
        let model = addModel(FakeOverlapService(nights: [OverlapDemo.samsNight]))
        await model.load()
        XCTAssertEqual(model.myStops.map(\.name), ["Bar Pisellino", "Le Bain"])
        XCTAssertEqual(model.display?.stops.count, 4, "stops you weren't at still show, with no control")
        XCTAssertEqual(model.buttonTitle, "Add the 2 stops I was at")
        XCTAssertEqual(model.phase, .ready)
    }

    func testAddingShowsAtOnceThenAddsJustYourStops() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = addModel(service)
        var committed = 0
        model.onCommitted = { committed += 1 }
        await model.load()
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino", "s-lebain"])
        XCTAssertTrue(service.added.allSatisfy { $0.nightId == OverlapDemo.samsNight.nightId })
        XCTAssertEqual(model.phase, .added)
        XCTAssertEqual(model.message, "Added to your Saturday night")
        XCTAssertEqual(model.moment?.text, "You and Sam were both at Bar Pisellino")
        XCTAssertFalse(model.canUndo, "written: nothing left to undo")
        XCTAssertEqual(committed, 1, "your nights reload")
        await model.addAll()
        XCTAssertEqual(service.added.count, 2, "an added stop isn't added again")
    }

    func testUndoBeforeTheWriteSendsNothing() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = addModel(service)
        model.undoWindow = 300_000_000
        await model.load()
        let adding = Task { await model.addAll() }
        for _ in 0..<100 where model.phase != .added { await Task.yield() }
        XCTAssertEqual(model.phase, .added, "shown as added straight away")
        XCTAssertTrue(model.canUndo)
        model.undo()
        await adding.value
        XCTAssertTrue(service.added.isEmpty)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.message)
        XCTAssertNil(model.moment)
    }

    func testAFailedAddRetriesQuietly() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.failAddsFirst = 1
        let model = addModel(service)
        await model.load()
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino", "s-lebain"])
        XCTAssertEqual(model.phase, .added, "the retry went through; nothing to see")
    }

    func testWhenEveryRetryFailsThereIsOneNextAction() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.failAdds = true
        let model = addModel(service)
        await model.load()
        await model.addAll()
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(model.error, "Couldn't add them yet.")
        service.failAdds = false
        await model.addAll()
        XCTAssertEqual(model.phase, .added, "Try again")
        XCTAssertEqual(service.added.count, 2)
    }

    func testANightTheServerCantShowFallsBackToRankItToo() async {
        let model = addModel(FakeOverlapService(nights: []))
        await model.load()
        XCTAssertTrue(model.fallbackToRankItToo, "shared_night answered nothing")
    }

    func testAStopAlreadyOnYourNightIsLeftOut() async {
        var night = OverlapDemo.samsNight
        night.stops[1].isOnMyNight = true
        night.stops[2].addStopId = "source-lebain"
        let service = FakeOverlapService(nights: [night])
        let model = addModel(service, night: night)
        await model.load()
        XCTAssertEqual(model.buttonTitle, "Add the stop I was at")
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["source-lebain"], "sends the server's source stop")
    }

    func testEveryStopAlreadyOnYourNightShowsAsAdded() async {
        var night = OverlapDemo.samsNight
        night.stops[1].isOnMyNight = true
        night.stops[2].isOnMyNight = true
        let model = addModel(FakeOverlapService(nights: [night]), night: night)
        await model.load()
        XCTAssertEqual(model.phase, .added)
        XCTAssertNil(model.moment, "nothing new linked")
    }

    func testMissingServerFunctionFallsBackToRankItToo() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.missingFunctions = true
        let model = addModel(service)
        await model.load()
        XCTAssertTrue(model.fallbackToRankItToo, "no shared_night yet: the whole night, as before")

        let preloaded = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                          service: service, meId: { OverlapDemo.me },
                                          preloaded: OverlapDemo.samsNight.display(for: OverlapDemo.me))
        preloaded.undoWindow = 0
        await preloaded.addAll()
        XCTAssertTrue(preloaded.fallbackToRankItToo)
        XCTAssertEqual(preloaded.phase, .ready)
        XCTAssertNil(preloaded.message)
        XCTAssertTrue(service.added.isEmpty)
    }

    func testAPrivatePlaceIsAddedLikeAnyStop() async {
        let service = FakeOverlapService(nights: [OverlapDemo.kemisNight])
        let model = addModel(service, night: OverlapDemo.kemisNight)
        await model.load()
        XCTAssertEqual(model.myStops.first?.name, "Kemi's place")
        XCTAssertEqual(model.myStops.first?.area, "Bed-Stuy")
        XCTAssertEqual(model.buttonTitle, "Add the stop I was at")
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["k-place"])

        var notTagged = OverlapDemo.kemisNight
        notTagged.stops[0].peopleIds.removeAll { $0 == OverlapDemo.me }
        let other = addModel(FakeOverlapService(nights: [notTagged]), night: notTagged)
        await other.load()
        XCTAssertEqual(other.display?.stops, [], "its name, area and people are only for those tagged there")
    }

    // MARK: The moment, after link_my_night

    func testALinkedNightShowsItsMomentOnce() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        let model = AppModel()
        model.overlapService = service
        let seen = freshSeen()
        await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: seen, autoLink: true)
        XCTAssertEqual(service.linked, [OverlapDemo.diverging.nightId])
        XCTAssertEqual(model.overlapMoment?.text, "You and Sam were both at Bar Pisellino")
        model.overlapMoment = nil
        await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: seen, autoLink: true)
        XCTAssertNil(model.overlapMoment, "never twice")
    }

    func testNothingLinkedNoMoment() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        service.linkCount = 0
        let model = AppModel()
        model.overlapService = service
        await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: freshSeen(), autoLink: true)
        XCTAssertNil(model.overlapMoment)
        XCTAssertEqual(service.fetches, 0)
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
        XCTAssertEqual(mine.display?.verdict, "Sam's #2. Your #3.")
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
        XCTAssertFalse(display?.verdict?.contains("Jordan") ?? false)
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

    func testRankAccessibility() {
        let d = OverlapDemo.diverging.display(for: me)
        XCTAssertEqual(d.people.map(overlapRankAccessibility),
                       ["You, number 2 of 24 nights", "Sam, number 1 of 31 nights", "Ben, ranked",
                        "Maya, number 4 of 9 nights"])
        XCTAssertEqual(overlapRankAccessibility(OverlapPerson(id: "m", name: "Mom")), "Mom, not ranked yet")
    }

    // MARK: Morning suggestions

    private func morning(_ service: FakeOverlapService, seen: OverlapSeen) -> MorningSuggestionsModel {
        let model = MorningSuggestionsModel(service: service, seen: seen)
        model.undoWindow = 0
        model.retryDelays = []
        return model
    }

    func testAddingASuggestionIsInstantThenWrites() async {
        let service = FakeOverlapService()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen())
        model.undoWindow = 0
        await model.accept(OverlapDemo.suggestion)
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertEqual(model.done?.message, "Added to your Saturday night")
        XCTAssertEqual(model.done?.canUndo, false, "written")
        XCTAssertEqual(OverlapDemo.suggestion.text, "Sam logged Bar Pisellino. You too?")
    }

    func testUndoASuggestionBeforeItGoesOut() async {
        let service = FakeOverlapService()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen())
        model.undoWindow = 300_000_000
        let adding = Task { await model.accept(OverlapDemo.suggestion) }
        for _ in 0..<100 where model.done == nil { await Task.yield() }
        XCTAssertTrue(model.suggestions.isEmpty, "gone at once")
        model.undo()
        await adding.value
        XCTAssertTrue(service.added.isEmpty)
        XCTAssertEqual(model.suggestions, [OverlapDemo.suggestion])
        XCTAssertNil(model.done)
    }

    func testAFailedSuggestionComesBackWithItsAddButton() async {
        let service = FakeOverlapService()
        service.failAdds = true
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen())
        model.undoWindow = 0
        model.retryDelays = [0]
        await model.accept(OverlapDemo.suggestion)
        XCTAssertEqual(model.suggestions, [OverlapDemo.suggestion])
        XCTAssertEqual(model.note, "Couldn't add Bar Pisellino yet.")
        XCTAssertNil(model.done)
    }

    func testNotMeNeverAsksTwice() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let seen = freshSeen()
        let first = morning(service, seen: seen)
        await first.load(myNightId: OverlapDemo.samsNight.nightId, myStopNames: ["Le Bain"], meId: me, autoLink: true, flag: true)
        XCTAssertEqual(first.suggestions.map(\.placeName), ["Bar Pisellino"])
        let s = first.suggestions[0]
        first.dismiss(s)
        XCTAssertTrue(first.suggestions.isEmpty)
        XCTAssertEqual(first.done?.kind, .hidden)

        let later = morning(service, seen: seen)
        await later.load(myNightId: OverlapDemo.samsNight.nightId, myStopNames: ["Le Bain"], meId: me, autoLink: true, flag: true)
        XCTAssertTrue(later.suggestions.isEmpty, "not asked again")

        first.undo()
        XCTAssertEqual(first.suggestions, [s])
        let again = morning(service, seen: seen)
        await again.load(myNightId: OverlapDemo.samsNight.nightId, myStopNames: ["Le Bain"], meId: me, autoLink: true, flag: true)
        XCTAssertEqual(again.suggestions.map(\.placeName), ["Bar Pisellino"], "undone")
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
    // MARK: Linking automatically, Leave and the setting (Ben's pick, Dec 13)

    private func autoLinkDefaults() -> UserDefaults {
        let name = "autolink-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testFlagOffHidesTheSettingAndLeave() {
        XCTAssertFalse(OverlapUI.showsAutoLinkSetting())
        XCTAssertTrue(OverlapUI.showsAutoLinkSetting(flag: true))
    }

    func testTheSettingIsOnUntilTurnedOff() async {
        let defaults = autoLinkDefaults()
        let me = self.me
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me), "default on")
        var written: [Bool] = []
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { true },
                                        write: { written.append($0); return $0 })
        await model.load()
        XCTAssertTrue(model.isOn)
        XCTAssertTrue(model.available)
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertEqual(written, [false])
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me),
                       "kept on this phone for the save path")
    }

    func testAFailedSaveSwitchesTheSettingBack() async {
        let defaults = autoLinkDefaults()
        let me = self.me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { true },
                                        write: { _ in throw OverlapServiceError.failed("offline") })
        await model.set(false)
        XCTAssertTrue(model.isOn)
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me))
        XCTAssertEqual(model.failure, "Couldn't save that. Try again.")
    }

    // Bug bash (#278, bug 4): the setting was kept once per phone, so after signing in as someone
    // else on the same phone, their nights linked (or didn't) by the first person's choice.

    func testTheSettingIsKeptPerAccount() async {
        let defaults = autoLinkDefaults()
        let me = self.me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { true }, write: { $0 })
        await model.load()
        await model.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: OverlapDemo.sam),
                      "another account on this phone keeps its own value (default on)")
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: nil), "signed out: on")
        // The same account's next model (Settings opened again) starts from its own value.
        XCTAssertFalse(AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { nil },
                                           write: { $0 }).isOn)
    }

    func testAModelKeptAcrossAnAccountSwitchFollowsTheNewAccount() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                        fetch: { nil }, write: { $0 })
        defaults.set(false, forKey: autoLinkNightsKey(for: me))
        await model.load()
        XCTAssertFalse(model.isOn)
        signedIn = OverlapDemo.sam
        await model.load()
        XCTAssertTrue(model.isOn, "Sam's value, not the last account's")
    }

    // #292 review 3: there's no telling whose the old phone-wide value was, so no account takes it
    // over. It's removed, and each account's value comes from the server (per user).
    func testThePhoneWideValueFromBeforeIsRemovedAndNoAccountTakesItOver() async {
        let defaults = autoLinkDefaults()
        defaults.set(false, forKey: autoLinkNightsStorageKey)
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me), "not this account's")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsStorageKey), "removed")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: me)), "not copied to the account")
        defaults.set(false, forKey: autoLinkNightsStorageKey)
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: nil), "signed out: on")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsStorageKey), "removed signed out too")
        // The account's own value comes from the server.
        let me = self.me
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { false }, flag: true)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: OverlapDemo.sam))
    }

    func testTheAccountKeyIgnoresLetterCase() async {
        let defaults = autoLinkDefaults()
        let upper = me.uppercased()
        XCTAssertNotEqual(autoLinkNightsKey(for: me), autoLinkNightsKey(for: OverlapDemo.sam))
        XCTAssertEqual(autoLinkNightsKey(for: upper), autoLinkNightsKey(for: me))
        let model = AutoLinkNightsModel(defaults: defaults, userId: { upper }, fetch: { true }, write: { $0 })
        await model.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me),
                       "the same account however its id is spelled")
    }

    // #292 review 2: an account that starts on this phone gets its value from the server, without
    // Settings being opened first.
    func testAnAccountThatStartsHereGetsItsValueFromTheServer() async {
        let defaults = autoLinkDefaults()
        let me = self.me
        var fetches = 0
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { fetches += 1; return false }, flag: true)
        XCTAssertEqual(fetches, 1)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me), "off, as the server has it")

        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { nil },
                                                         fetch: { fetches += 1; return false }, flag: true)
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { fetches += 1; return true }, flag: false)
        XCTAssertEqual(fetches, 1, "not signed in, or the flag off: no request")
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))

        // No server column yet, or offline: the value this phone knew stays.
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { nil }, flag: true)
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { throw URLError(.notConnectedToInternet) },
                                                         flag: true)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))
    }

    // #292 review 1: an account switch while a request is out kept the answer under the new account.
    func testAnAccountSwitchDuringALoadDropsTheAnswer() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                        fetch: { signedIn = OverlapDemo.sam; return false }, write: { $0 })
        await model.load()
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)),
                     "the first account's answer isn't kept for Sam")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: me)), "dropped")
        XCTAssertTrue(model.isOn, "shows Sam's value (default on)")
        XCTAssertTrue(model.available)
    }

    func testAnAccountSwitchDuringASaveKeepsItWithTheFirstAccount() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn }, fetch: { true },
                                        write: { signedIn = OverlapDemo.sam; return $0 })
        await model.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me), "saved for the first account")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)), "not for Sam")
        XCTAssertTrue(model.isOn, "shows Sam's value")
    }

    func testAnAccountSwitchDuringAFailedSavePutsTheFirstAccountsValueBack() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn }, fetch: { true },
                                        write: { _ in
                                            signedIn = OverlapDemo.sam
                                            throw OverlapServiceError.failed("offline")
                                        })
        defaults.set(false, forKey: autoLinkNightsKey(for: OverlapDemo.sam))
        await model.set(false)
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me), "not saved: back on")
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: OverlapDemo.sam), "Sam's untouched")
        XCTAssertFalse(model.isOn, "shows Sam's value")
        XCTAssertNil(model.failure, "the line was about the first account's switch")
    }

    // #292 review 5: signed out, nothing is kept on this phone.
    func testSignedOutTheSwitchMovesButNothingIsKept() async {
        let defaults = autoLinkDefaults()
        let model = AutoLinkNightsModel(defaults: defaults, userId: { nil }, fetch: { true }, write: { $0 })
        await model.load()
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(autoLinkNightsStorageKey) }
                        .isEmpty, "no value kept for no one")
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: nil))
    }

    /// The real UserDefaults and SupabaseAPI's signed-in user, put back afterwards.
    private func withSignedInUser(_ id: String?, extraKeys: [String] = [],
                                  _ body: () async throws -> Void) async rethrows {
        let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                    autoLinkNightsStorageKey, autoLinkNightsKey(for: me),
                    autoLinkNightsKey(for: OverlapDemo.sam)] + extraKeys
        let standard = UserDefaults.standard
        var saved: [String: Any] = [:]
        for k in keys { saved[k] = standard.object(forKey: k) }
        defer {
            for k in keys {
                if let v = saved[k] { standard.set(v, forKey: k) } else { standard.removeObject(forKey: k) }
            }
        }
        for k in keys { standard.removeObject(forKey: k) }
        if let id { standard.set(id, forKey: "sb.uid") }
        try await body()
    }

    // #292 review 5: the defaults the app uses (UserDefaults.standard, SupabaseAPI's user id).
    func testTheAppsDefaultsUseTheSignedInAccount() async {
        await withSignedInUser(me) {
            XCTAssertEqual(SupabaseAPI.shared.userId, me)
            XCTAssertTrue(AutoLinkNightsModel.cachedValue(), "default on")
            let model = AutoLinkNightsModel(fetch: { false }, write: { $0 })
            await model.load()
            XCTAssertFalse(model.isOn)
            XCTAssertEqual(UserDefaults.standard.object(forKey: autoLinkNightsKey(for: me)) as? Bool, false,
                           "kept under the signed-in account")
            XCTAssertFalse(AutoLinkNightsModel.cachedValue())
            UserDefaults.standard.set(OverlapDemo.sam, forKey: "sb.uid")
            XCTAssertTrue(AutoLinkNightsModel.cachedValue(), "Sam signed in: Sam's value")
            await model.load()
            XCTAssertFalse(model.isOn, "the server's answer for Sam")
            XCTAssertEqual(UserDefaults.standard.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)) as? Bool,
                           false)
        }
    }

    // #292 review 4: the account's value leaves the phone with the session (log out, delete
    // account and a refused session all clear it).
    func testClearingTheSessionForgetsTheAccountsValue() async {
        await withSignedInUser(me) {
            UserDefaults.standard.set(false, forKey: autoLinkNightsKey(for: me))
            UserDefaults.standard.set(false, forKey: autoLinkNightsKey(for: OverlapDemo.sam))
            UserDefaults.standard.set(false, forKey: autoLinkNightsStorageKey)
            SupabaseAPI.shared.clearSession()
            XCTAssertNil(SupabaseAPI.shared.userId)
            XCTAssertNil(UserDefaults.standard.object(forKey: autoLinkNightsKey(for: me)))
            XCTAssertNil(UserDefaults.standard.object(forKey: autoLinkNightsStorageKey))
            XCTAssertNotNil(UserDefaults.standard.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)),
                            "only the account that signed out")
        }
        let defaults = autoLinkDefaults()
        defaults.set(true, forKey: autoLinkNightsKey(for: me))
        AutoLinkNightsModel.forget(userId: nil, defaults: defaults)
        XCTAssertNotNil(defaults.object(forKey: autoLinkNightsKey(for: me)), "signed out: no one to forget")
        AutoLinkNightsModel.forget(userId: me.uppercased(), defaults: defaults)
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: me)))
    }

    func testWithoutTheServerColumnTheSettingIsUnavailable() async {
        let me = self.me
        let model = AutoLinkNightsModel(defaults: autoLinkDefaults(), userId: { me }, fetch: { nil },
                                        write: { $0 })
        await model.load()
        XCTAssertFalse(model.available)
        await model.set(false)
        XCTAssertTrue(model.isOn, "can't switch until the server has it")
    }

    func testWithTheSettingOffNothingLinksOnItsOwn() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        let model = AppModel()
        model.overlapService = service
        await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: freshSeen(),
                                     autoLink: false)
        XCTAssertTrue(service.linked.isEmpty, "no link_my_night call")
        XCTAssertNil(model.overlapMoment)
        await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: freshSeen(),
                                     autoLink: true)
        XCTAssertEqual(service.linked, [OverlapDemo.diverging.nightId], "on: links with no prompt")
    }

    private func sharedModel(_ service: FakeOverlapService) async -> SharedNightModel {
        let model = SharedNightModel(service: service)
        model.retryDelays = []
        await model.load(nightId: OverlapDemo.diverging.nightId, meId: me, flag: true)
        return model
    }

    func testLeaveIsOneTapThenGoesOut() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        let model = await sharedModel(service)
        XCTAssertNotNil(model.display)
        model.undoWindow = 0
        await model.leave(nightId: OverlapDemo.diverging.nightId)
        XCTAssertNil(model.display, "the shared part is gone")
        XCTAssertEqual(service.left, [OverlapDemo.diverging.nightId])
        XCTAssertEqual(model.leftMessage, "You left this shared night")
        XCTAssertFalse(model.canUndoLeave, "written")
        XCTAssertNil(model.note)
    }

    func testUndoLeaveBeforeItGoesOutSendsNothing() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        let model = await sharedModel(service)
        model.undoWindow = 300_000_000
        let leaving = Task { await model.leave(nightId: OverlapDemo.diverging.nightId) }
        for _ in 0..<100 where !model.canUndoLeave { await Task.yield() }
        XCTAssertNil(model.display, "gone at once")
        model.undoLeave()
        await leaving.value
        XCTAssertTrue(service.left.isEmpty)
        XCTAssertNotNil(model.display, "back as it was")
        XCTAssertNil(model.leftMessage)
    }

    func testAFailedLeaveBringsTheSharedNightBack() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        service.failLeaves = true
        let model = await sharedModel(service)
        model.undoWindow = 0
        await model.leave(nightId: OverlapDemo.diverging.nightId)
        XCTAssertNotNil(model.display, "Leave is there again")
        XCTAssertNil(model.leftMessage)
        XCTAssertEqual(model.note, "Couldn't leave yet. Try again.")
    }

    func testTheMorningAsksFirstOnlyWhenTheSettingIsOff() async {
        // Sam logged Pacha and tagged you there; you logged Pacha too (not linked yet).
        let night = OverlapNight(nightId: "m", title: "", date: "2026-12-12", ownerId: me,
                                 people: [OverlapPerson(id: me, name: "Riley", isMe: true),
                                          OverlapPerson(id: OverlapDemo.sam, name: "Sam")],
                                 stops: [OverlapStop(id: "p", name: "Pacha", timeMinutes: 60,
                                                     peopleIds: [OverlapDemo.sam, me], addedBy: OverlapDemo.sam)])
        let service = FakeOverlapService(nights: [night])
        let on = morning(service, seen: freshSeen())
        await on.load(myNightId: "m", myStopNames: ["Pacha"], meId: me, autoLink: true, flag: true)
        XCTAssertTrue(on.suggestions.isEmpty, "on: it linked on its own, nothing to ask")
        let off = morning(service, seen: freshSeen())
        await off.load(myNightId: "m", myStopNames: ["Pacha"], meId: me, autoLink: false, flag: true)
        XCTAssertEqual(off.suggestions.map(\.text), ["Sam logged Pacha. You too?"])
    }
}
