import XCTest
import LoreCore
@testable import LoreApp

/// Profile v2's People list on the app side (PeopleListView.swift): your own list loads from
/// `own_people`, falls back to your circle while that function isn't on the server, never shows an
/// error, and a screenshot fixture never loads. Offline: the loader is handed its fetches.
@MainActor
final class PeopleListAppTests: XCTestCase {

    private let me = "0de00000-0000-4000-8000-0000000000a0"

    private var own: OwnPeople {
        OwnPeople(userId: me, lore: [
            OwnLorePerson(userId: "0de00000-0000-4000-8000-0000000000a1", username: "ben", displayName: "Ben",
                          nightsTogether: 12),
            OwnLorePerson(userId: "0de00000-0000-4000-8000-0000000000a2", username: "jake", displayName: "Jake",
                          nightsTogether: 1),
        ], notOnLore: [OwnNamedPerson(name: "Leo", nightsTogether: 2)])
    }

    func testLoadsOwnPeople() async {
        var circleCalls = 0
        let model = OwnPeopleModel(userId: me, fetchOwn: { self.own },
                                   fetchCircle: { _ in circleCalls += 1; return nil }, fetchFollows: { [] })
        XCTAssertFalse(model.loaded)
        await model.load()
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Ben", "Jake"])
        XCTAssertEqual(model.sections.notOnLore.map(\.name), ["Leo"])
        XCTAssertEqual(circleCalls, 0)
    }

    /// `own_people` not applied yet (or offline): your circle's Lore users, as before.
    func testFallsBackToYourCircle() async {
        struct Missing: Error {}
        var asked: [String] = []
        let circle = CirclePayload(userId: me, members: [
            CircleMember(userId: "0de00000-0000-4000-8000-0000000000a3", username: "sam", displayName: "Sam",
                         nightsTogether: 4, weight: 6),
        ], edges: [], privateCount: 1)
        let model = OwnPeopleModel(userId: me, fetchOwn: { throw Missing() },
                                   fetchCircle: { id in asked.append(id); return circle }, fetchFollows: { [] })
        await model.load()
        XCTAssertEqual(asked, [me])
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Sam"])
        XCTAssertTrue(model.sections.notOnLore.isEmpty)
    }

    /// Both calls fail: an empty list (the "Log a night" state), never an error.
    func testNothingLoadsIsEmptyNotAnError() async {
        struct Offline: Error {}
        let model = OwnPeopleModel(userId: me, fetchOwn: { throw Offline() }, fetchCircle: { _ in throw Offline() },
                                   fetchFollows: { throw Offline() })
        await model.load()
        XCTAssertTrue(model.loaded)
        XCTAssertTrue(model.sections.isEmpty)
    }

    /// Launch bug bash: coming back to Profile offline wiped your people to the empty state.
    func testAnOfflineReloadKeepsWhatWasShown() async {
        struct Offline: Error {}
        var online = true
        let model = OwnPeopleModel(userId: me,
                                   fetchOwn: { if online { return self.own }; throw Offline() },
                                   fetchCircle: { _ in throw Offline() },
                                   fetchFollows: { if online { return [self.follow(1, "Dana")] }; throw Offline() })
        await model.load()
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Ben", "Jake"])
        online = false
        await model.load()
        XCTAssertEqual(model.shown.followed.map(\.name), ["Dana"], "and the people you follow")
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Ben", "Jake"], "still your people, not the empty state")
        XCTAssertEqual(model.sections.notOnLore.map(\.name), ["Leo"])
    }

    /// One read failing while the circle answers took "Not on Lore yet" and its Invite buttons away.
    func testOneFailedReadKeepsWhoIsntOnLore() async {
        struct Dropped: Error {}
        var works = true
        let circle = CirclePayload(userId: me, members: [
            CircleMember(userId: "0de00000-0000-4000-8000-0000000000a1", username: "ben", displayName: "Ben",
                         nightsTogether: 12, weight: 6),
        ], edges: [], privateCount: 0)
        let model = OwnPeopleModel(userId: me, fetchOwn: { if works { return self.own }; throw Dropped() },
                                   fetchCircle: { _ in circle }, fetchFollows: { [] }, hidden: { [] })
        await model.load()
        works = false
        await model.load()
        XCTAssertEqual(model.sections.notOnLore.map(\.name), ["Leo"])
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Ben", "Jake"])
    }

    /// The People tab's loader stood until the web's tiers had been read and saved, up to 110
    /// seconds on dead Wi-Fi. Here they aren't done until your people show.
    func testYourPeopleDontWaitForTheTiers() async {
        let model = OwnPeopleModel(userId: me, fetchOwn: { self.own }, fetchCircle: { _ in nil }, fetchFollows: { [] })
        /// `@unchecked`: only touched on the main actor.
        final class Seen: @unchecked Sendable { var shownFirst = false }
        let seen = Seen()
        await model.load(beside: { @MainActor in
            for _ in 0..<200 where !model.loaded { try? await Task.sleep(nanoseconds: 10_000_000) }
            seen.shownFirst = model.loaded
        })
        XCTAssertTrue(seen.shownFirst)
        XCTAssertTrue(model.loaded)
    }

    func testFixtureNeverLoads() async {
        var calls = 0
        let model = OwnPeopleModel(userId: me, fixture: own,
                                   fetchOwn: { calls += 1; return nil }, fetchCircle: { _ in calls += 1; return nil },
                                   fetchFollows: { calls += 1; return [] })
        XCTAssertTrue(model.loaded)
        await model.load()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.sections.onLore.count, 2)
    }

    // MARK: - People you follow

    private func follow(_ n: Int, _ name: String, isPrivate: Bool = false) -> OwnLorePerson {
        OwnLorePerson(userId: "0de00000-0000-4000-8000-0000000000b\(n)", username: name.lowercased(),
                      displayName: name, nightsTogether: 0, isPrivate: isPrivate, iFollow: true)
    }

    /// Noah's phone: `own_people` not on the server, the circle has one person you share a public
    /// night with, and you follow three people. The web has all of them; the follows come after
    /// Sam with no nights; Profile's "has people from nights" still counts only Sam.
    func testFallbackPathPlusFollows() async {
        struct Missing: Error {}
        let sam = "0de00000-0000-4000-8000-0000000000a3"
        let circle = CirclePayload(userId: me, members: [
            CircleMember(userId: sam, username: "sam", displayName: "Sam", nightsTogether: 1, weight: 1),
        ], edges: [], privateCount: 0)
        var followCalls = 0
        let model = OwnPeopleModel(userId: me, fetchOwn: { throw Missing() }, fetchCircle: { _ in circle },
                                   fetchFollows: {
                                       followCalls += 1
                                       return [self.follow(1, "Zoe"), self.follow(2, "Dana", isPrivate: true),
                                               OwnLorePerson(userId: sam, username: "sam", displayName: "Sam",
                                                             nightsTogether: 0, iFollow: true)]
                                   })
        await model.load()
        XCTAssertEqual(followCalls, 1)
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Sam"], "follows stay out of the nights sections")
        XCTAssertTrue(model.hasNightPeople)
        XCTAssertEqual(model.shown.lore.map(\.name), ["Sam", "Dana", "Zoe"])
        XCTAssertEqual(model.shown.lore.first?.nightsTogether, 1, "Sam keeps his night")
        XCTAssertEqual(model.shown.followed.map(\.kind), [.lore, .lore], "you follow Dana: no lock")
        XCTAssertEqual(PeopleWeb.layout(people: model.shown.all, width: 353).nodes.count, 3)
    }

    /// Only follows, no nights: the web shows them, but Profile still opens on Nights.
    func testOnlyFollowsShowButDontCountAsNightPeople() async {
        let model = OwnPeopleModel(userId: me, fetchOwn: { nil }, fetchCircle: { _ in nil },
                                   fetchFollows: { [self.follow(1, "Dana"), self.follow(2, "Omar"), self.follow(3, "Zoe")] })
        await model.load()
        XCTAssertTrue(model.sections.isEmpty)
        XCTAssertFalse(model.hasNightPeople)
        XCTAssertFalse(model.shown.isEmpty)
        XCTAssertEqual(model.shown.all.map(\.name), ["Dana", "Omar", "Zoe"])
        XCTAssertEqual(model.shown.all.map { PeopleListCopy.detail($0) }, Array(repeating: "No nights yet", count: 3))
    }

    /// Nobody at all (no nights, no follows): loaded and empty, which draws the web with just you
    /// and "Your people show up here", never an error.
    func testNobodyAtAll() async {
        let model = OwnPeopleModel(userId: me, fetchOwn: { nil }, fetchCircle: { _ in nil }, fetchFollows: { [] })
        await model.load()
        XCTAssertTrue(model.loaded)
        XCTAssertTrue(model.shown.isEmpty)
        XCTAssertFalse(model.hasNightPeople)
        XCTAssertTrue(PeopleWeb.layout(people: model.shown.all, width: 353).nodes.isEmpty)
    }

    /// The follows call failing never hides your people from nights.
    func testFollowsFailingKeepsYourPeople() async {
        struct Offline: Error {}
        let model = OwnPeopleModel(userId: me, fetchOwn: { self.own }, fetchCircle: { _ in nil },
                                   fetchFollows: { throw Offline() })
        await model.load()
        XCTAssertEqual(model.shown.all.map(\.name), ["Ben", "Jake", "Leo"])
        XCTAssertTrue(model.shown.followed.isEmpty)
    }

    /// Someone you hid stays off People even when you follow them, and an unhide shows at once,
    /// without asking the server again.
    func testHiddenPeopleStayHiddenWhenFollowed() async {
        var hidden: Set<String> = ["u:0de00000-0000-4000-8000-0000000000a2", "u:0de00000-0000-4000-8000-0000000000b1"]
        var calls = 0
        let jake = OwnLorePerson(userId: "0de00000-0000-4000-8000-0000000000a2", username: "jake", displayName: "Jake",
                                 nightsTogether: 0, iFollow: true)
        let model = OwnPeopleModel(userId: me, fetchOwn: { calls += 1; return self.own }, fetchCircle: { _ in nil },
                                   fetchFollows: { [jake, self.follow(1, "Dana"), self.follow(2, "Omar")] },
                                   hidden: { hidden })
        await model.load()
        XCTAssertEqual(model.shown.all.map(\.name), ["Ben", "Omar", "Leo"])
        hidden = []
        model.hiddenChanged()
        XCTAssertEqual(model.shown.all.map(\.name), ["Ben", "Jake", "Dana", "Omar", "Leo"])
        XCTAssertEqual(calls, 1)
    }

    /// A screenshot's follows show without loading anything.
    func testFixtureFollows() async {
        var calls = 0
        let model = OwnPeopleModel(userId: me, fixture: .empty, fixtureFollows: [follow(1, "Dana")],
                                   fetchOwn: { calls += 1; return nil }, fetchCircle: { _ in calls += 1; return nil },
                                   fetchFollows: { calls += 1; return [] })
        await model.load()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.shown.followed.map(\.name), ["Dana"])
        XCTAssertFalse(model.hasNightPeople)
    }

    func testCircleBecomesLoreUsersOnly() {
        let circle = CirclePayload(userId: me, members: [
            CircleMember(userId: "0de00000-0000-4000-8000-0000000000a3", username: "sam", displayName: "Sam",
                         avatarUrl: "https://example.invalid/s.jpg", nightsTogether: 4, weight: 6,
                         lastNightAt: "2026-12-12"),
        ], edges: [], privateCount: 2)
        let people = OwnPeopleModel.fromCircle(circle)
        XCTAssertEqual(people.lore.map(\.username), ["sam"])
        XCTAssertEqual(people.lore.first?.avatarUrl, "https://example.invalid/s.jpg")
        XCTAssertEqual(people.lore.first?.lastNightAt, "2026-12-12")
        XCTAssertTrue(people.notOnLore.isEmpty)
    }

    /// Invite is about the night the server named, else your newest night naming them.
    func testInviteNightComesFromYourNights() {
        let nights = [
            Evening(id: "n1", title: "Dante", person: "Leo and Maya", date: "2026-11-01", stopIds: []),
            Evening(id: "n2", title: "WV Holiday Bar Crawl", person: "Leo", date: "2026-12-12", stopIds: []),
        ]
        let found = PeopleList.latestNight(naming: "Leo",
                                           in: nights.map { (id: $0.id, date: $0.date, title: $0.title, person: $0.person) })
        XCTAssertEqual(found?.id, "n2")
        XCTAssertEqual(found?.title, "WV Holiday Bar Crawl")
    }
}
