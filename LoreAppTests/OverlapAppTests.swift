import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Overlapping nights, app side (behind `LaunchFlags.overlappingNights`, on since Dec 16): the
/// defaults follow the flag, so the new views show; with the flag passed off every screen keeps
/// its old view; "New group from here" becomes one `set_stop_people` write per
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

    // MARK: The flag is on (Ben, Dec 16): the defaults use the new views

    func testTheFlagIsOn() {
        XCTAssertTrue(LaunchFlags.overlappingNights)
    }

    func testTheDefaultsFollowTheFlag() {
        XCTAssertTrue(OverlapUI.offersNewGroup(stopCount: 4))
        XCTAssertTrue(OverlapUI.showsSharedSection(OverlapDemo.diverging.display(for: me)))
        XCTAssertTrue(OverlapUI.showsMorningSuggestions())
        XCTAssertTrue(OverlapUI.showsAutoLinkSetting())
        XCTAssertEqual(OverlapUI.claimedNightMessage, "It's in your feed. Add your side when you're ready.")
        XCTAssertTrue(AppModel().overlapLinkingOn)
    }

    // MARK: Flag off: the old views

    /// One button (Noah, Dec 29 2026). It ranks the night as yours, unless you have a night of your own that
    /// date: then its stops go on that one, so nobody ends up with two nights on one date.
    func testIWasThereGoesWhereItShould() {
        XCTAssertEqual(OverlapUI.title(ranked: false), "I was there")
        XCTAssertEqual(OverlapUI.title(ranked: true), "Compare your ranks")
        var db = AppDatabase()
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-19", in: db), .rank)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante", person: "", date: "2026-12-19", stopIds: [])
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-19", in: db), .addToMyNight)
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-18", in: db), .rank)
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: nil, in: db), .rank)
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-19", in: db, flag: false), .rank)
    }

    /// You logged two stops that date; the friend tagged you on a night with one. "I was there"
    /// adds onto yours, so your extra stop stays.
    func testIWasThereAddsOntoYourNightWhenYouHaveMoreStops() {
        var db = AppDatabase()
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "mine", timeMinutes: 21 * 60)
        db.items["b"] = Venue(id: "b", name: "Smalls", category: .drinks, eveningId: "mine", timeMinutes: 23 * 60)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante, then Smalls", person: "", date: "2026-12-19",
                                      stopIds: ["a", "b"])
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-19", in: db), .addToMyNight)
        XCTAssertEqual(OverlapUI.ownStops(on: "2026-12-19", in: db).map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(OverlapUI.ownNightId(on: "2026-12-19", in: db), "mine")
    }

    func testIWasThereWhenTheFriendHasMoreStops() {
        var db = AppDatabase()
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "mine", timeMinutes: 21 * 60)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante", person: "", date: "2026-12-19", stopIds: ["a"])
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-19", in: db), .addToMyNight)
        XCTAssertEqual(OverlapUI.ownStops(on: "2026-12-19", in: db).map(\.name), ["Dante"])
    }

    func testIWasThereWhenYouHaveTheSameStops() {
        var db = AppDatabase()
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "mine", timeMinutes: 21 * 60)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante", person: "", date: "2026-12-19", stopIds: ["a"])
        XCTAssertEqual(OverlapUI.ownStops(on: "2026-12-19", in: db).map(\.name), ["Dante"])
        XCTAssertEqual(OverlapUI.wasThereRoute(nightDate: "2026-12-18", in: db), .rank, "another date is a new copy")
    }

    /// Two nights that date: the one that shares a place with the friend's night, not whichever
    /// `evenings.values` happens to yield first.
    func testOwnNightPicksTheNightThatSharesAStop() {
        var db = AppDatabase()
        db.items["l"] = Venue(id: "l", name: "Lucien", category: .dinner, eveningId: "other", timeMinutes: 19 * 60)
        db.evenings["other"] = Evening(id: "other", title: "Lucien", person: "", date: "2026-12-19", stopIds: ["l"])
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "mine", timeMinutes: 21 * 60)
        db.items["b"] = Venue(id: "b", name: "Smalls", category: .drinks, eveningId: "mine", timeMinutes: 23 * 60)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante, then Smalls", person: "", date: "2026-12-19",
                                      stopIds: ["a", "b"])
        let friend = [SharedNightJoinStop(name: "Dante", timeMinutes: 21 * 60)]
        XCTAssertEqual(OverlapUI.ownNightId(on: "2026-12-19", in: db, friendStops: friend), "mine")
        XCTAssertEqual(OverlapUI.ownStops(on: "2026-12-19", in: db, friendStops: friend).map(\.name),
                       ["Dante", "Smalls"])
    }

    /// Already broken: short copy on Lore, your own night still has Smalls. Repair puts the union
    /// on yours, in time order.
    func testAPreBrokenShortCopyRepairsOntoYourNight() {
        var db = AppDatabase()
        db.items["c"] = Venue(id: "c", name: "Dante", category: .drinks, eveningId: "short", timeMinutes: 21 * 60)
        db.evenings["short"] = Evening(id: "short", title: "Friday at Dante", person: "", date: "2026-12-19",
                                       stopIds: ["c"])
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "mine", timeMinutes: 21 * 60)
        db.items["b"] = Venue(id: "b", name: "Smalls", category: .drinks, eveningId: "mine", timeMinutes: 23 * 60)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante, then Smalls", person: "", date: "2026-12-19",
                                      stopIds: ["a", "b"])
        let post = FeedPost(id: "grace", who: "Grace", initials: "G", when: "", title: "Friday at Dante",
                            person: "", score: 0,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false,
                                             repeatCount: 1, timeMinutes: 21 * 60)],
                            rankContext: "", comments: 0, nightDate: "2026-12-19", nightId: "grace")
        let repair = OverlapUI.brokenJoin(copyId: "short", post: post, in: db)
        XCTAssertEqual(repair?.ownNightId, "mine")
        XCTAssertEqual(OverlapUI.repairBrokenJoin(copyId: "short", ownNightId: "mine", in: &db),
                       ["Dante", "Smalls"])
        XCTAssertEqual(db.evenings["mine"]?.stopIds.compactMap { db.items[$0]?.name }, ["Dante", "Smalls"])
    }

    /// The short copy has a place your night doesn't: repair clones it onto yours, in time order.
    func testRepairClonesACopyStopYourNightLacks() {
        var db = AppDatabase()
        db.items["c1"] = Venue(id: "c1", name: "Dante", category: .drinks, eveningId: "short", timeMinutes: 21 * 60)
        db.items["c2"] = Venue(id: "c2", name: "Lucien", category: .dinner, eveningId: "short", timeMinutes: 19 * 60)
        db.evenings["short"] = Evening(id: "short", title: "Friday", person: "", date: "2026-12-19",
                                       stopIds: ["c2", "c1"])
        db.items["a"] = Venue(id: "a", name: "Dante", category: .drinks, eveningId: "mine", timeMinutes: 21 * 60)
        db.items["b"] = Venue(id: "b", name: "Smalls", category: .drinks, eveningId: "mine", timeMinutes: 23 * 60)
        db.evenings["mine"] = Evening(id: "mine", title: "Dante, then Smalls", person: "", date: "2026-12-19",
                                      stopIds: ["a", "b"])
        XCTAssertEqual(OverlapUI.repairBrokenJoin(copyId: "short", ownNightId: "mine", in: &db),
                       ["Lucien", "Dante", "Smalls"])
    }

    /// Tagged at some of the stops, only those are ranked as yours. All of them when nobody can say.
    func testOnlyTheStopsYouWereAtAreYours() {
        func stop(_ name: String) -> FeedStop { FeedStop(name: name, category: .drinks, subtype: nil, highlight: false, repeatCount: 1) }
        let night = OverlapDemo.diverging.display(for: me)
        let all = night.stops.map { stop($0.name) }
        let mine = night.stops.filter { $0.peopleIds.contains(me) }.map(\.name)
        XCTAssertLessThan(mine.count, all.count, "the demo night splits up")
        XCTAssertEqual(OverlapUI.stopsIWasAt(all, in: night).map(\.name), mine)
        XCTAssertEqual(OverlapUI.stopsIWasAt(all, in: nil).count, all.count)
        XCTAssertEqual(OverlapUI.stopsIWasAt([stop("Smalls")], in: night).map(\.name), ["Smalls"])
    }

    func testFlagOffShowsNoNewGroupSharedSectionOrSuggestions() {
        XCTAssertFalse(OverlapUI.offersNewGroup(stopCount: 4, flag: false))
        let display = OverlapDemo.diverging.display(for: me)
        XCTAssertTrue(display.hasLinkedFriends)
        XCTAssertFalse(OverlapUI.showsSharedSection(display, flag: false), "the night page stays as it is")
        XCTAssertFalse(OverlapUI.showsMorningSuggestions(flag: false))
    }

    func testFlagOnUsesTheNewViews() {
        XCTAssertTrue(OverlapUI.offersNewGroup(stopCount: 2, flag: true))
        XCTAssertFalse(OverlapUI.offersNewGroup(stopCount: 1, flag: true), "one stop has nothing to split")
        XCTAssertTrue(OverlapUI.showsSharedSection(OverlapDemo.diverging.display(for: me), flag: true))
        XCTAssertFalse(OverlapUI.showsSharedSection(nil, flag: true))
        XCTAssertTrue(OverlapUI.showsMorningSuggestions(flag: true))
    }

    func testFlagOffTheNightPageNeverAsksTheServer() async {
        let service = FakeOverlapService(nights: [OverlapDemo.diverging])
        let model = SharedNightModel(service: service)
        await model.load(nightId: OverlapDemo.diverging.nightId, meId: me, flag: false)
        XCTAssertNil(model.display)
        XCTAssertEqual(service.fetches, 0)
    }

    func testFlagOffTheMorningNeverAsksTheServer() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = MorningSuggestionsModel(service: service, seen: freshSeen())
        await model.load(myNightId: OverlapDemo.samsNight.nightId, myStopNames: [], meId: me, autoLink: true, flag: false)
        XCTAssertEqual(service.fetches, 0)
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    func testFlagOffANewNightIsNeverLinked() {
        let model = AppModel()
        model.overlapLinkingOn = false
        model.linkAfterSave(nightId: "n1")
        XCTAssertFalse(model.willLink("n1"), "flag off: no link_my_night")
        model.linkAfterSave(nightId: "n2", flag: true)
        XCTAssertTrue(model.willLink("n2"))
    }

    func testFlagOnANewNightIsLinkedByDefault() {
        let model = AppModel()
        model.linkAfterSave(nightId: "n1")
        XCTAssertTrue(model.willLink("n1"), "flag on: link_my_night once it saves")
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

    /// The night is saved in time order, not in the order its stops were added, so a stop's place
    /// (its `sort_order`) is its place in that list.
    func testStopDraftsComeInNightOrderNumberedAsTheNightIsSaved() {
        var a = StopDraft(tmpId: "a", name: "Pacha", category: .club)
        a.timeMinutes = 75
        var b = StopDraft(tmpId: "b", name: "Le Bain", category: .drinks)
        b.timeMinutes = 23 * 60
        XCTAssertEqual(StopPeopleDraft.from([a, b]).map(\.name), ["Le Bain", "Pacha"])
        XCTAssertEqual(StopPeopleDraft.from([a, b]).map(\.id), [0, 1])
        var flow = FlowState()
        flow.stops = [a, b]
        let saved = RankSession(flow: flow, db: emptyDatabase())
        let order = (saved.work.evenings[saved.eveningId]?.stopIds ?? []).compactMap { saved.work.items[$0]?.name }
        XCTAssertEqual(order, StopPeopleDraft.from([a, b]).map(\.name))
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

    /// Grace logged one stop. You logged that place and Smalls. The route keeps both, and the
    /// button only adds the stop of hers that isn't on your night yet.
    func testAFriendsShorterNightKeepsYourExtraStop() async {
        let model = addModel(FakeOverlapService(nights: [OverlapDemo.graceNight]),
                             night: OverlapDemo.graceNight)
        await model.load()
        XCTAssertEqual(model.display?.stops.map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(model.myStops.map(\.name), ["Dante", "Smalls"])
        XCTAssertEqual(model.toAdd.map(\.name), ["Dante"])
        XCTAssertEqual(model.buttonTitle, "Add the stop I was at")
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
        XCTAssertEqual(service.linked, ["my-night"], "linked so extra stops of yours show on the shared night")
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

    /// "Rank it" doesn't wait out the undo window: the stops go out once, and your night is known.
    func testRankingRightAwaySendsTheStopsNow() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let model = addModel(service)
        model.undoWindow = 300_000_000
        await model.load()
        let adding = Task { await model.addAll() }
        for _ in 0..<100 where model.phase != .added { await Task.yield() }
        XCTAssertNil(model.myNightId)
        await model.addNow()
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino", "s-lebain"])
        XCTAssertEqual(model.myNightId, "my-night")
        XCTAssertFalse(model.canUndo)
        await adding.value
        await model.addNow()
        XCTAssertEqual(service.added.count, 2, "never sent twice")
        XCTAssertEqual(model.phase, .added)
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
        XCTAssertEqual(overlapRankAccessibility(OverlapPerson(id: "one", name: "Sam",
                                                              rankPosition: 1, rankedNightCount: 1)),
                       "Sam, number 1 of 1 night")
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
        XCTAssertFalse(OverlapUI.showsAutoLinkSetting(flag: false))
        XCTAssertTrue(OverlapUI.showsAutoLinkSetting(flag: true))
    }

    func testTheSettingIsOnUntilTurnedOff() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me), "default on")
        var written: [Bool] = []
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { _ in true },
                                        write: { _, on in written.append(on); return on })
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
        let me = self.me
        let defaults = autoLinkDefaults()
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { _ in true },
                                        write: { _, _ in throw OverlapServiceError.failed("offline") })
        await model.set(false)
        XCTAssertTrue(model.isOn)
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me))
        XCTAssertEqual(model.failure, "Couldn't save that. Try again.")
    }

    // Bug bash (#278, bug 4): the setting was kept once per phone, so after signing in as someone
    // else on the same phone, their nights linked (or didn't) by the first person's choice.

    func testTheSettingIsKeptPerAccount() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { _ in true }, write: { $1 })
        await model.load()
        await model.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: OverlapDemo.sam),
                      "another account on this phone keeps its own value (default on)")
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: nil), "signed out: on")
        // The same account's next model (Settings opened again) starts from its own value.
        XCTAssertFalse(AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { _ in nil },
                                           write: { $1 }).isOn)
    }

    func testAModelKeptAcrossAnAccountSwitchFollowsTheNewAccount() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                        fetch: { _ in nil }, write: { $1 })
        defaults.set(false, forKey: autoLinkNightsKey(for: me))
        await model.load()
        XCTAssertFalse(model.isOn)
        signedIn = OverlapDemo.sam
        await model.load()
        XCTAssertTrue(model.isOn, "Sam's value, not the last account's")
    }

    // #292 review 3: there's no telling whose the old phone-wide value was, so no account takes it
    // over. Each account's value comes from the server (per user). #292 N5: reading never removes
    // it; the start of a session (and clearing one) removes it, once.
    func testThePhoneWideValueFromBeforeIsRemovedAndNoAccountTakesItOver() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        defaults.set(false, forKey: autoLinkNightsStorageKey)
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: me), "not this account's")
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: nil), "signed out: on")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: me)), "not copied to the account")
        XCTAssertNotNil(defaults.object(forKey: autoLinkNightsStorageKey), "a read writes nothing")
        // The account's own value comes from the server, and the old value goes as the session starts.
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { _ in false }, flag: true)
        XCTAssertNil(defaults.object(forKey: autoLinkNightsStorageKey), "removed")
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: OverlapDemo.sam))
        // Removed signed out and with the flag off too (it's only tidying).
        defaults.set(false, forKey: autoLinkNightsStorageKey)
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { nil },
                                                         fetch: { _ in false }, flag: false)
        XCTAssertNil(defaults.object(forKey: autoLinkNightsStorageKey))
    }

    func testTheAccountKeyIgnoresLetterCase() async {
        let defaults = autoLinkDefaults()
        let upper = me.uppercased()
        XCTAssertNotEqual(autoLinkNightsKey(for: me), autoLinkNightsKey(for: OverlapDemo.sam))
        XCTAssertEqual(autoLinkNightsKey(for: upper), autoLinkNightsKey(for: me))
        let model = AutoLinkNightsModel(defaults: defaults, userId: { upper }, fetch: { _ in true }, write: { $1 })
        await model.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me),
                       "the same account however its id is spelled")
    }

    // #292 review 2: an account that starts on this phone gets its value from the server, without
    // Settings being opened first.
    func testAnAccountThatStartsHereGetsItsValueFromTheServer() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        var fetches = 0
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { _ in fetches += 1; return false }, flag: true)
        XCTAssertEqual(fetches, 1)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me), "off, as the server has it")

        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { nil },
                                                         fetch: { _ in fetches += 1; return false }, flag: true)
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { _ in fetches += 1; return true }, flag: false)
        XCTAssertEqual(fetches, 1, "not signed in, or the flag off: no request")
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))

        // No server column yet, or offline: the value this phone knew stays.
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { _ in nil }, flag: true)
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { _ in throw URLError(.notConnectedToInternet) },
                                                         flag: true)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me))
    }

    // #292 review 1: an account switch while a request is out kept the answer under the new account.
    // #292 N3: the answer is the first account's own value, so it's kept for that account.
    func testAnAccountSwitchDuringALoadKeepsTheAnswerForTheFirstAccount() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        var asked: [String] = []
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                        fetch: { id in asked.append(id); signedIn = OverlapDemo.sam; return false },
                                        write: { $1 })
        await model.load()
        XCTAssertEqual(asked, [me], "asked for the account signed in when it went out")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)),
                     "the first account's answer isn't kept for Sam")
        XCTAssertEqual(defaults.object(forKey: autoLinkNightsKey(for: me)) as? Bool, false,
                       "kept for the first account")
        XCTAssertTrue(model.isOn, "shows Sam's value (default on)")
        XCTAssertTrue(model.available)
    }

    func testAnAccountSwitchDuringASaveKeepsItWithTheFirstAccount() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn }, fetch: { _ in true },
                                        write: { _, on in signedIn = OverlapDemo.sam; return on })
        await model.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(defaults, userId: me), "saved for the first account")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)), "not for Sam")
        XCTAssertTrue(model.isOn, "shows Sam's value")
    }

    func testAnAccountSwitchDuringAFailedSavePutsTheFirstAccountsValueBack() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn }, fetch: { _ in true },
                                        write: { _, _ in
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
        let model = AutoLinkNightsModel(defaults: defaults, userId: { nil }, fetch: { _ in true }, write: { $1 })
        await model.load()
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(autoLinkNightsStorageKey) }
                        .isEmpty, "no value kept for no one")
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(defaults, userId: nil))
    }

    /// The real UserDefaults and SupabaseAPI's signed-in user (a `TestSession`: an in-memory
    /// Keychain), put back afterwards. `session` is the test's session while `body` runs, so a
    /// test can sign another account in with `session?.signIn(...)`.
    private var session: TestSession?

    private func withSignedInUser(_ id: String?, extraKeys: [String] = [],
                                  _ body: () async throws -> Void) async rethrows {
        let keys = [autoLinkNightsStorageKey, autoLinkNightsKey(for: me),
                    autoLinkNightsKey(for: OverlapDemo.sam)] + extraKeys
        let session = TestSession.begin(also: keys)
        self.session = session
        defer {
            session.end()
            self.session = nil
        }
        if let id { session.signIn(id) }
        try await body()
    }

    // #292 review 5: the defaults the app uses (UserDefaults.standard, SupabaseAPI's user id).
    func testTheAppsDefaultsUseTheSignedInAccount() async {
        await withSignedInUser(me) {
            XCTAssertEqual(SupabaseAPI.shared.userId, me)
            XCTAssertTrue(AutoLinkNightsModel.cachedValue(), "default on")
            let model = AutoLinkNightsModel(fetch: { _ in false }, write: { $1 })
            await model.load()
            XCTAssertFalse(model.isOn)
            XCTAssertEqual(UserDefaults.standard.object(forKey: autoLinkNightsKey(for: me)) as? Bool, false,
                           "kept under the signed-in account")
            XCTAssertFalse(AutoLinkNightsModel.cachedValue())
            session?.signIn(OverlapDemo.sam)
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

    // MARK: #292 second review (N1–N6)

    /// Counts every write, so a test can show a read writes nothing.
    private final class CountingDefaults: UserDefaults {
        var writes = 0
        override func set(_ value: Any?, forKey defaultName: String) {
            writes += 1
            super.set(value, forKey: defaultName)
        }
        override func set(_ value: Bool, forKey defaultName: String) {
            writes += 1
            super.set(value, forKey: defaultName)
        }
        override func removeObject(forKey defaultName: String) {
            writes += 1
            super.removeObject(forKey: defaultName)
        }
    }

    private func countingDefaults() throws -> CountingDefaults {
        let name = "autolink-count-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(CountingDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defaults.writes = 0
        return defaults
    }

    // N1: a failed load after an account switch kept showing the previous account's value.
    func testAFailedLoadAfterAnAccountSwitchShowsTheNewAccountsValue() async {
        let defaults = autoLinkDefaults()
        defaults.set(false, forKey: autoLinkNightsKey(for: me))
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                        fetch: { _ in
                                            signedIn = OverlapDemo.sam
                                            throw URLError(.notConnectedToInternet)
                                        }, write: { $1 })
        XCTAssertFalse(model.isOn)
        await model.load()
        XCTAssertTrue(model.isOn, "Sam's value on this phone (none yet: the default), not the first account's")
        XCTAssertNil(model.failure)

        // Sam's own value on this phone, when there is one.
        defaults.set(true, forKey: autoLinkNightsKey(for: me))
        defaults.set(false, forKey: autoLinkNightsKey(for: OverlapDemo.sam))
        signedIn = me
        let second = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                         fetch: { _ in
                                             signedIn = OverlapDemo.sam
                                             throw URLError(.timedOut)
                                         }, write: { $1 })
        XCTAssertTrue(second.isOn)
        await second.load()
        XCTAssertFalse(second.isOn, "Sam's value")
        XCTAssertEqual(defaults.object(forKey: autoLinkNightsKey(for: me)) as? Bool, true, "the first account's untouched")
    }

    func testAFailedLoadForTheSameAccountKeepsItsValue() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        defaults.set(false, forKey: autoLinkNightsKey(for: me))
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me },
                                        fetch: { _ in throw URLError(.notConnectedToInternet) }, write: { $1 })
        await model.load()
        XCTAssertFalse(model.isOn)
        XCTAssertTrue(model.available, "the switch still works; the save says if it can't")
    }

    // N2: the save path and the morning wait for the account's value instead of using the default.
    /// What the two tasks in `testLinkingWaitsForTheRefreshAlreadyOut` share.
    private final class RefreshGate {
        var release: CheckedContinuation<Void, Never>?
        var answer: Bool?
        var fetches = 0
    }

    func testLinkingWaitsForTheRefreshAlreadyOut() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        // A value from before, which the server has since changed.
        defaults.set(true, forKey: autoLinkNightsKey(for: me))
        let gate = RefreshGate()
        let refresh = Task {
            await AutoLinkNightsModel.refreshSignedInAccount(
                defaults: defaults, userId: { me },
                fetch: { _ in
                    await withCheckedContinuation { gate.release = $0 }
                    return false
                }, flag: true)
        }
        for _ in 0..<1000 where gate.release == nil { await Task.yield() }
        XCTAssertNotNil(gate.release, "the refresh is out")
        let use = Task {
            gate.answer = await AutoLinkNightsModel.valueForLinking(
                defaults: defaults, userId: { me },
                fetch: { _ in gate.fetches += 1; return true }, flag: true)
        }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertNil(gate.answer, "waits for the refresh")
        gate.release?.resume()
        await use.value
        await refresh.value
        XCTAssertEqual(gate.answer, false, "the server's value, not the one from before")
        XCTAssertEqual(gate.fetches, 0, "no second request")
    }

    func testLinkingWithNothingKnownAsksTheServerFirst() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        var fetches = 0
        let off = await AutoLinkNightsModel.valueForLinking(defaults: defaults, userId: { me },
                                                            fetch: { _ in fetches += 1; return false }, flag: true)
        XCTAssertFalse(off, "off, as the server has it")
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(defaults.object(forKey: autoLinkNightsKey(for: me)) as? Bool, false, "kept")
        // Known now: no request.
        let again = await AutoLinkNightsModel.valueForLinking(defaults: defaults, userId: { me },
                                                              fetch: { _ in fetches += 1; return true }, flag: true)
        XCTAssertFalse(again)
        XCTAssertEqual(fetches, 1)
        // Known on.
        defaults.set(true, forKey: autoLinkNightsKey(for: me))
        let on = await AutoLinkNightsModel.valueForLinking(defaults: defaults, userId: { me },
                                                           fetch: { _ in fetches += 1; return false }, flag: true)
        XCTAssertTrue(on)
        XCTAssertEqual(fetches, 1)
    }

    func testLinkingIsOffUntilTheValueIsKnown() async {
        let me = self.me
        var fetches = 0
        // Offline, or no server column yet.
        let offline = await AutoLinkNightsModel.valueForLinking(
            defaults: autoLinkDefaults(), userId: { me },
            fetch: { _ in fetches += 1; throw URLError(.notConnectedToInternet) }, flag: true)
        XCTAssertFalse(offline)
        let noColumn = await AutoLinkNightsModel.valueForLinking(
            defaults: autoLinkDefaults(), userId: { me }, fetch: { _ in fetches += 1; return nil }, flag: true)
        XCTAssertFalse(noColumn)
        XCTAssertEqual(fetches, 2)
        // Signed out, or the flag off: no request, off.
        let signedOut = await AutoLinkNightsModel.valueForLinking(
            defaults: autoLinkDefaults(), userId: { nil }, fetch: { _ in fetches += 1; return true }, flag: true)
        XCTAssertFalse(signedOut)
        let flagOff = await AutoLinkNightsModel.valueForLinking(
            defaults: autoLinkDefaults(), userId: { me }, fetch: { _ in fetches += 1; return true }, flag: false)
        XCTAssertFalse(flagOff)
        XCTAssertEqual(fetches, 2)
        // The account changed while it waited.
        var signedIn: String? = me
        let switched = await AutoLinkNightsModel.valueForLinking(
            defaults: autoLinkDefaults(), userId: { signedIn },
            fetch: { _ in signedIn = OverlapDemo.sam; return true }, flag: true)
        XCTAssertFalse(switched)
    }

    /// The server's `users` row for `me` only, with `auto_link_nights` set to `value`.
    private func stubAutoLink(_ value: Bool) {
        let me = self.me
        StubNetwork.start { rq in
            let url = rq.url?.absoluteString ?? ""
            guard url.contains("/rest/v1/users"), url.contains("eq.\(me)") else { return (500, "") }
            return (200, #"[{"auto_link_nights":\#(value)}]"#)
        }
    }

    func testTheSavePathAndTheMorningUseTheAccountsValueFromTheServer() async throws {
        try await withSignedInUser(me) {
            defer { StubNetwork.stop() }
            stubAutoLink(false)
            let service = FakeOverlapService(nights: [OverlapDemo.diverging])
            let model = AppModel()
            model.overlapService = service
            model.overlapLinkingOn = true
            await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: freshSeen())
            XCTAssertTrue(service.linked.isEmpty, "off on the server: nothing links before Settings is opened")
            XCTAssertEqual(StubNetwork.requests.count, 1)

            UserDefaults.standard.removeObject(forKey: autoLinkNightsKey(for: me))
            stubAutoLink(true)
            await model.linkAndCelebrate(nightId: OverlapDemo.diverging.nightId, meId: me, seen: freshSeen())
            XCTAssertEqual(service.linked, [OverlapDemo.diverging.nightId], "on: links")
            XCTAssertEqual(UserDefaults.standard.object(forKey: autoLinkNightsKey(for: me)) as? Bool, true)

            // The morning, with nothing known yet and the server off: it asks first.
            UserDefaults.standard.removeObject(forKey: autoLinkNightsKey(for: me))
            stubAutoLink(false)
            let night = OverlapNight(nightId: "m", title: "", date: "2026-12-12", ownerId: me,
                                     people: [OverlapPerson(id: me, name: "Riley", isMe: true),
                                              OverlapPerson(id: OverlapDemo.sam, name: "Sam")],
                                     stops: [OverlapStop(id: "p", name: "Pacha", timeMinutes: 60,
                                                         peopleIds: [OverlapDemo.sam, me], addedBy: OverlapDemo.sam)])
            let off = morning(FakeOverlapService(nights: [night]), seen: freshSeen())
            await off.load(myNightId: "m", myStopNames: ["Pacha"], meId: me, flag: true)
            XCTAssertEqual(off.suggestions.map(\.text), ["Sam logged Pacha. You too?"])
            XCTAssertEqual(StubNetwork.requests.count, 1)
        }
    }

    // N3: answers for the previous account are kept for it, unless its session was cleared.
    func testAnAccountSwitchDuringASaveKeepsTheServersAnswerForTheFirstAccount() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn }, fetch: { _ in true },
                                        write: { _, _ in signedIn = OverlapDemo.sam; return true })
        await model.set(false)
        XCTAssertEqual(defaults.object(forKey: autoLinkNightsKey(for: me)) as? Bool, true,
                       "the value the server ended on, not the optimistic one")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)))
        XCTAssertTrue(model.isOn)
    }

    func testAnAnswerForAnAccountThatSignedOutIsNotKept() async {
        let me = self.me
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        let load = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                       fetch: { _ in
                                           AutoLinkNightsModel.forget(userId: me, defaults: defaults)
                                           signedIn = OverlapDemo.sam
                                           return false
                                       }, write: { $1 })
        await load.load()
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: me)), "left the phone with the session")

        signedIn = me
        let save = AutoLinkNightsModel(defaults: defaults, userId: { signedIn }, fetch: { _ in true },
                                       write: { _, _ in
                                           AutoLinkNightsModel.forget(userId: me, defaults: defaults)
                                           signedIn = OverlapDemo.sam
                                           throw URLError(.notConnectedToInternet)
                                       })
        await save.set(false)
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: me)), "a failed save doesn't put it back")
        XCTAssertNil(defaults.object(forKey: autoLinkNightsKey(for: OverlapDemo.sam)))
        XCTAssertTrue(save.isOn, "Sam's value")
        XCTAssertNil(save.failure)
    }

    // N4: the request is for the account taken before it went out, and the app never sends one
    // for an account that isn't signed in.
    func testTheRequestIsForTheAccountItWasTakenFor() async {
        let defaults = autoLinkDefaults()
        var signedIn: String? = me
        var fetched: [String] = []
        var written: [String] = []
        let model = AutoLinkNightsModel(defaults: defaults, userId: { signedIn },
                                        fetch: { id in fetched.append(id); return true },
                                        write: { id, on in written.append(id); return on })
        await model.load()
        await model.set(false)
        signedIn = OverlapDemo.sam
        await model.load()
        XCTAssertEqual(fetched, [me, OverlapDemo.sam])
        XCTAssertEqual(written, [me])
        signedIn = nil
        await model.load()
        XCTAssertEqual(fetched.count, 2, "signed out: no request")
    }

    func testTheServerCallsRefuseAnotherAccount() async throws {
        try await withSignedInUser(OverlapDemo.sam) {
            StubNetwork.start { rq in
                let url = rq.url?.absoluteString ?? ""
                if url.contains("eq.\(OverlapDemo.sam)") { return (200, #"[{"auto_link_nights":false}]"#) }
                return (200, "[]")
            }
            defer { StubNetwork.stop() }
            do {
                _ = try await SupabaseAPI.shared.fetchAutoLinkNights(for: me)
                XCTFail("another account's value")
            } catch {}
            do {
                _ = try await SupabaseAPI.shared.setAutoLinkNights(false, for: me)
                XCTFail("saved for another account")
            } catch {}
            XCTAssertTrue(StubNetwork.requests.isEmpty, "nothing sent")
            let value = try await SupabaseAPI.shared.fetchAutoLinkNights(for: OverlapDemo.sam)
            XCTAssertEqual(value, false, "the signed-in account, asked for by its own id")
            XCTAssertEqual(StubNetwork.requests.count, 1)
        }
    }

    func testNoRowBackIsAFailureNotTheDefault() async throws {
        try await withSignedInUser(me) {
            StubNetwork.start { _ in (200, "[]") }
            defer { StubNetwork.stop() }
            do {
                let value = try await SupabaseAPI.shared.fetchAutoLinkNights(for: me)
                XCTFail("got \(String(describing: value))")
            } catch {}
        }
    }

    // N5: reads never write; the old phone-wide value is removed once.
    func testReadingTheSettingWritesNothing() async throws {
        let me = self.me
        let defaults = try countingDefaults()
        defaults.set(false, forKey: autoLinkNightsStorageKey)
        defaults.set(false, forKey: autoLinkNightsKey(for: me))
        defaults.writes = 0
        _ = AutoLinkNightsModel.cachedValue(defaults, userId: me)
        _ = AutoLinkNightsModel.cachedValue(defaults, userId: nil)
        _ = AutoLinkNightsModel.knownValue(defaults, userId: me)
        let model = AutoLinkNightsModel(defaults: defaults, userId: { me }, fetch: { _ in false }, write: { $1 })
        XCTAssertFalse(model.isOn)
        let used = await AutoLinkNightsModel.valueForLinking(defaults: defaults, userId: { me },
                                                             fetch: { _ in false }, flag: true)
        XCTAssertFalse(used)
        XCTAssertEqual(defaults.writes, 0, "reads only")
        // The server says what the phone already has: nothing to write.
        await model.load()
        XCTAssertEqual(defaults.writes, 0)
        XCTAssertNotNil(defaults.object(forKey: autoLinkNightsStorageKey))
        // The cleanup writes once.
        AutoLinkNightsModel.dropPhoneWideValue(defaults)
        let afterCleanup = defaults.writes
        XCTAssertGreaterThan(afterCleanup, 0)
        XCTAssertNil(defaults.object(forKey: autoLinkNightsStorageKey))
        AutoLinkNightsModel.dropPhoneWideValue(defaults)
        await AutoLinkNightsModel.refreshSignedInAccount(defaults: defaults, userId: { me },
                                                         fetch: { _ in false }, flag: true)
        XCTAssertEqual(defaults.writes, afterCleanup, "once: nothing left to remove, nothing changed")
    }

    func testWithoutTheServerColumnTheSettingIsUnavailable() async {
        let me = self.me
        let model = AutoLinkNightsModel(defaults: autoLinkDefaults(), userId: { me }, fetch: { _ in nil },
                                        write: { $1 })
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

    // MARK: "I was there" from a night opened over a sheet

    private final class SheetBox: ObservableObject { @Published var shown = true }

    private struct SheetHost: View {
        @ObservedObject var box: SheetBox
        var body: some View {
            Color.clear.sheet(isPresented: $box.shown) { Text("Sam's profile").closesForRanking() }
        }
    }

    /// Regression: from a night opened in Sam's profile, on a place or in a list, the button closed the night
    /// and then nothing came up: ranking can't be presented over the sheet that was still there.
    func testASheetClosesWhenRankingIsAskedFor() throws {
        let box = SheetBox()
        defer { RankTooRouter.shared.request = nil }
        try ScreenElements.onScreen(SheetHost(box: box)) { view in
            func spin(until done: () -> Bool) {
                let end = Date().addingTimeInterval(5)
                while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            }
            let root = try XCTUnwrap(view.window?.rootViewController)
            spin { root.presentedViewController?.isBeingPresented == false }
            XCTAssertNotNil(root.presentedViewController, "the sheet is up")
            XCTAssertTrue(box.shown)
            RankTooRouter.shared.request = AddedNightShots.demo.rankPost
            spin { !box.shown && root.presentedViewController == nil }
            XCTAssertFalse(box.shown)
            XCTAssertNil(root.presentedViewController)
        }
    }
}
