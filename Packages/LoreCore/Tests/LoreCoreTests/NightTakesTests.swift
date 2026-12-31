import XCTest
@testable import LoreCore

final class NightTakesTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let noah = "0de00000-0000-4000-8000-0000000000a1"
    private let ben = "0de00000-0000-4000-8000-0000000000a2"
    private let n1 = "0de00000-0000-4000-8000-000000000001"
    private let n2 = "0de00000-0000-4000-8000-000000000002"

    private var newYork: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    // MARK: What shows

    func testDecodesTakesAndSkipsRowsItCantRead() throws {
        let takes = try NightTake.decodeList(Data("""
            [{"user_id":"\(ben.uppercased())","name":"Ben Wilson","avatar_url":null,"gut":"loved","favorite_stop":" Smalls "},
             {"name":"nobody"},
             {"user_id":"\(noah)","name":"noah","gut":null,"favorite_stop":""}]
            """.utf8))
        XCTAssertEqual(takes.map(\.userId), [ben, noah])
        XCTAssertEqual(takes.map(\.name), ["Ben", "noah"])
        XCTAssertEqual(takes.map(\.line), ["Loved it · Smalls", "added their side"])
    }

    /// Someone else's take shows only when it flatters the night, even if the server sent more.
    func testAFineOrMehIsNeverNamed() {
        for gut in [ClipGut.fine, .meh] {
            XCTAssertEqual(NightTake(userId: ben, name: "Ben", gut: gut, favoriteStop: "Dante").line, "added their side · Dante")
        }
    }

    func testOthersLeavesOutYouAndAnyoneBlocked() {
        let takes = [me, ben, noah, ben].map { NightTake(userId: $0, name: "X", gut: .loved) }
        XCTAssertEqual(NightTakes.others(takes, meId: me.uppercased(), blockedIds: [noah.uppercased()]).map(\.userId), [ben])
    }

    func testOnlyPeopleOnTheNightHaveARole() {
        XCTAssertEqual(NightTakes.role(viewerId: noah.uppercased(), ownerId: noah, taggedIds: []), .owner)
        XCTAssertEqual(NightTakes.role(viewerId: me, ownerId: noah, taggedIds: [ben, me.uppercased()]), .onNight)
        XCTAssertEqual(NightTakes.role(viewerId: me, ownerId: noah, taggedIds: [ben]), .none, "a follower isn't on it")
        XCTAssertEqual(NightTakes.role(viewerId: nil, ownerId: noah, taggedIds: [me]), .none)
    }

    // MARK: Your take for theirs

    func testTheirsWaitForYoursOnlyWhenYouWereThere() {
        func open(_ role: NightTakes.Role, given: Bool = false, canAdd: Bool? = true, wait: Bool = true) -> Bool {
            NightTakes.areOpen(role: role, given: given, canAdd: canAdd, wait: wait)
        }
        XCTAssertFalse(open(.onNight))
        XCTAssertFalse(open(.onNight, canAdd: nil), "nothing flashes up before the server has answered")
        XCTAssertTrue(open(.onNight, given: true))
        XCTAssertTrue(open(.onNight, canAdd: false), "there's no way to add one, so nothing is held back")
        XCTAssertTrue(open(.owner))
        XCTAssertTrue(open(.none))
        XCTAssertTrue(open(.onNight, wait: false), "the switch")
    }

    func testWhoIsWaiting() {
        XCTAssertEqual(NightTakes.waiting(["Sam", "Ava"]), "Sam and Ava ranked this night. Say how it was to see theirs.")
        XCTAssertEqual(NightTakes.waiting(["Sam"]), "Sam ranked this night. Say how it was to see theirs.")
        XCTAssertEqual(NightTakes.waiting(["Sam", "Ava", "Jo", "Mia"]),
                       "Sam, Ava and 2 others ranked this night. Say how it was to see theirs.")
        XCTAssertNil(NightTakes.waiting([]))
    }

    // MARK: A friend already built last night

    private func pick(_ rows: [TaggedNightRow], logged: Set<String> = [], copies: Set<String> = [],
                      blocked: Set<String> = []) -> String? {
        FriendsLastNight.pick(rows, night: "2026-12-19", me: me, loggedNightDates: logged,
                              hasCopy: { copies.contains($0) }, blockedIds: blocked, calendar: newYork)
    }

    func testAFriendsLastNightOpensInPlaceOfYourDraft() {
        let theirs = TaggedNightRow(id: n1, ownerId: noah, date: "2026-12-19", createdAt: "2026-12-20T14:00:00Z")
        XCTAssertEqual(pick([theirs]), n1)
        XCTAssertNil(pick([theirs], logged: ["2026-12-19"]), "you have your own")
        XCTAssertNil(pick([theirs], copies: [n1]), "you ranked theirs already")
        XCTAssertNil(pick([theirs], blocked: [noah]))
        XCTAssertNil(pick([TaggedNightRow(id: n1, ownerId: noah, date: "2026-12-12")]), "an older night")
        XCTAssertNil(pick([TaggedNightRow(id: n1, ownerId: me, date: "2026-12-19")]), "your own night")
    }

    func testANightLoggedAtTwoInTheMorningIsLastNight() {
        // 2 AM on the 20th in New York, dated the 20th: still the night of the 19th.
        XCTAssertEqual(pick([TaggedNightRow(id: n1, ownerId: noah, date: "2026-12-20", createdAt: "2026-12-20T07:00:00Z")]), n1)
        XCTAssertNil(pick([TaggedNightRow(id: n1, ownerId: noah, date: "2026-12-20", createdAt: "2026-12-20T17:00:00Z")]))
    }

    func testTheNewestOfTwoWins() {
        let rows = [TaggedNightRow(id: n1, ownerId: noah, date: "2026-12-19", createdAt: "2026-12-20T13:00:00Z"),
                    TaggedNightRow(id: n2, ownerId: ben, date: "2026-12-19", createdAt: "2026-12-20T14:00:00Z")]
        XCTAssertEqual(pick(rows), n2)
    }
}
