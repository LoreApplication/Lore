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
                                   fetchCircle: { _ in circleCalls += 1; return nil })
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
                                   fetchCircle: { id in asked.append(id); return circle })
        await model.load()
        XCTAssertEqual(asked, [me])
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Sam"])
        XCTAssertTrue(model.sections.notOnLore.isEmpty)
    }

    /// Both calls fail: an empty list (the "Log a night" state), never an error.
    func testNothingLoadsIsEmptyNotAnError() async {
        struct Offline: Error {}
        let model = OwnPeopleModel(userId: me, fetchOwn: { throw Offline() }, fetchCircle: { _ in throw Offline() })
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
                                   fetchCircle: { _ in throw Offline() })
        await model.load()
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Ben", "Jake"])
        online = false
        await model.load()
        XCTAssertEqual(model.sections.onLore.map(\.name), ["Ben", "Jake"], "still your people, not the empty state")
        XCTAssertEqual(model.sections.notOnLore.map(\.name), ["Leo"])
    }

    func testFixtureNeverLoads() async {
        var calls = 0
        let model = OwnPeopleModel(userId: me, fixture: own,
                                   fetchOwn: { calls += 1; return nil }, fetchCircle: { _ in calls += 1; return nil })
        XCTAssertTrue(model.loaded)
        await model.load()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.sections.onLore.count, 2)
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
