import XCTest
@testable import LoreCore

/// Profile v2's People tab as a ranked list (PeopleList.swift): friends on Lore by nights
/// together, "Not on Lore yet" with Invite, the lock on private accounts, a friend's list from
/// `circle`, and the words.
final class PeopleListTests: XCTestCase {

    private var own: OwnPeople {
        OwnPeople(userId: "u-noah", lore: [
            OwnLorePerson(userId: "u-sam", username: "sam", displayName: "Sam", nightsTogether: 4,
                          lastNightAt: "2026-11-21"),
            OwnLorePerson(userId: "u-ben", username: "ben", displayName: "Ben Wilson", nightsTogether: 12,
                          lastNightAt: "2026-12-12"),
            OwnLorePerson(userId: "u-theo", username: "theo", displayName: "Theo", nightsTogether: 2, isPrivate: true),
            OwnLorePerson(userId: "u-jake", username: "jake", displayName: "Jake", nightsTogether: 7,
                          isPrivate: true, iFollow: true),
            OwnLorePerson(userId: "u-nina", username: "nina", nightsTogether: 1),
            OwnLorePerson(userId: "u-ghost", username: "ghost", nightsTogether: 0),
        ], notOnLore: [
            OwnNamedPerson(name: "Leo", nightsTogether: 1, canResend: true, inviteToken: "tok", inviteNightId: "n2"),
            OwnNamedPerson(name: "Maya", nightsTogether: 3),
        ])
    }

    // MARK: - Your own list

    func testFriendsOnLoreAreRankedByNightsTogether() {
        let sections = PeopleList.sections(own: own)
        XCTAssertEqual(sections.onLore.map(\.name), ["Ben Wilson", "Jake", "Sam", "Theo", "nina"])
        XCTAssertEqual(sections.onLore.first?.nightsTogether, 12)
        XCTAssertFalse(sections.isEmpty)
    }

    func testTheWebGetsEveryoneAndTheLastNightTitle() {
        let json = OwnPeople(userId: "u-noah", lore: [
            OwnLorePerson(userId: "u-ben", username: "ben", nightsTogether: 12, lastNightTitle: " WV Holiday Bar Crawl "),
            OwnLorePerson(userId: "u-sam", username: "sam", nightsTogether: 2, lastNightTitle: "  "),
        ], notOnLore: [OwnNamedPerson(name: "Leo", nightsTogether: 1)])
        let sections = PeopleList.sections(own: json)
        XCTAssertEqual(sections.all.map(\.name), ["ben", "sam", "Leo"])
        XCTAssertEqual(sections.onLore[0].lastNightTitle, "WV Holiday Bar Crawl")
        XCTAssertNil(sections.onLore[1].lastNightTitle, "a blank title is no title")
    }

    func testOneNightIsEnoughAndNoneIsNot() {
        let rows = PeopleList.sections(own: own).onLore
        XCTAssertTrue(rows.contains { $0.userId == "u-nina" }, "one night together is enough")
        XCTAssertFalse(rows.contains { $0.userId == "u-ghost" })
    }

    func testPrivateAccountYouDontFollowIsLocked() {
        let rows = PeopleList.sections(own: own).onLore
        XCTAssertEqual(rows.first { $0.userId == "u-theo" }?.kind, .privateAccount)
        // Private, but you follow them: an ordinary row.
        XCTAssertEqual(rows.first { $0.userId == "u-jake" }?.kind, .lore)
        XCTAssertEqual(rows.first { $0.userId == "u-ben" }?.kind, .lore)
    }

    func testNotOnLoreHaveTheirNightsAndInvite() throws {
        let names = PeopleList.sections(own: own).notOnLore
        XCTAssertEqual(names.map(\.name), ["Maya", "Leo"])
        let leo = try XCTUnwrap(names.last)
        XCTAssertEqual(leo.kind, .notOnLore)
        XCTAssertEqual(leo.id, "name:leo")
        XCTAssertNil(leo.userId)
        XCTAssertTrue(leo.invited)
        XCTAssertEqual(leo.inviteToken, "tok")
        XCTAssertEqual(leo.inviteNightId, "n2")
        XCTAssertFalse(names[0].invited)
    }

    /// Regression: people hidden from "Your people" in v1 (Settings > Hidden from your people,
    /// ids "u:<account id>" and "n:<name>") came back on Profile v2's People tab.
    func testPeopleYouHidStayHidden() {
        // The store's ids as v1's profilePeople makes them: the account id, a lowercased name.
        let hidden: Set<String> = ["u:U-SAM", "n:maya", "u:u-nobody"]
        let sections = PeopleList.sections(own: own, hidden: hidden)
        XCTAssertEqual(sections.onLore.map(\.name), ["Ben Wilson", "Jake", "Theo", "nina"])
        XCTAssertEqual(sections.notOnLore.map(\.name), ["Leo"])
        // A name hidden with other spacing is the same name.
        XCTAssertEqual(PeopleList.sections(own: own, hidden: ["n:  maya "]).notOnLore.map(\.name), ["Leo"])
        // An account id never hides a name, or the other way round.
        XCTAssertEqual(PeopleList.sections(own: own, hidden: ["n:u-sam", "u:leo"]), PeopleList.sections(own: own))
        // Hiding everyone leaves the empty state.
        let everyone = Set(own.lore.map { "u:" + $0.userId } + own.notOnLore.map { "n:" + $0.name.lowercased() })
        XCTAssertTrue(PeopleList.sections(own: own, hidden: everyone).isEmpty)
    }

    func testNobodyIsEmpty() {
        XCTAssertTrue(PeopleList.sections(own: .empty).isEmpty)
        let onlyZero = OwnPeople(userId: nil, lore: [OwnLorePerson(userId: "u-x", username: "x", nightsTogether: 0)],
                                 notOnLore: [])
        XCTAssertTrue(PeopleList.sections(own: onlyZero).isEmpty)
    }

    func testTiesGoToTheLatestNightThenName() {
        let rows = PeopleList.ranked([
            PeopleRow(id: "c", userId: "c", name: "Zed", kind: .lore, nightsTogether: 3, lastNightAt: "2026-10-01"),
            PeopleRow(id: "a", userId: "a", name: "Bo", kind: .lore, nightsTogether: 3, lastNightAt: "2026-12-12"),
            PeopleRow(id: "b", userId: "b", name: "Amy", kind: .lore, nightsTogether: 3, lastNightAt: "2026-12-12"),
            PeopleRow(id: "A", userId: "A", name: "Bo", kind: .lore, nightsTogether: 3),
        ])
        XCTAssertEqual(rows.map(\.name), ["Amy", "Bo", "Zed"], "each person once")
    }

    func testTheLockAndTitleAreReadWhenTheServerSendsThem() throws {
        let json = """
        {"user_id": "u-noah",
         "lore": [{"user_id": "u-theo", "username": "theo", "nights_together": 2, "is_private": true,
                   "i_follow": false, "last_night_title": "Dante"},
                  {"user_id": "u-ben", "username": "ben", "nights_together": 12}],
         "not_on_lore": []}
        """
        let people = try XCTUnwrap(ownPeople(fromRPCBody: Data(json.utf8)))
        XCTAssertTrue(people.lore[0].isPrivate)
        XCTAssertFalse(people.lore[0].iFollow)
        XCTAssertEqual(people.lore[0].lastNightTitle, "Dante")
        // Today's server sends neither: an ordinary row.
        XCTAssertFalse(people.lore[1].isPrivate)
        XCTAssertEqual(PeopleList.sections(own: people).onLore.map(\.kind), [.lore, .privateAccount])
    }

    func testInviteFindsTheNewestNightNamingThem() {
        let nights: [(id: String, date: String, title: String, person: String)] = [
            ("n1", "2026-11-01", "Dante", "Maya and Leo"),
            ("n2", "2026-12-12", "WV Holiday Bar Crawl", "Ben, leo & Sam"),
            ("n3", "2026-12-14", "Employees Only", "Leonardo"),
        ]
        XCTAssertEqual(PeopleList.latestNight(naming: "Leo", in: nights)?.id, "n2")
        XCTAssertEqual(PeopleList.latestNight(naming: "Leo", in: nights)?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(PeopleList.latestNight(naming: " maya ", in: nights)?.id, "n1")
        XCTAssertNil(PeopleList.latestNight(naming: "Jake", in: nights))
        XCTAssertNil(PeopleList.latestNight(naming: "", in: nights))
    }

    // MARK: - A friend's list

    func testFriendsListIsLoreUsersYouAsYouAndPrivateAsACount() {
        let circle = CirclePayload(userId: "u-ben", members: [
            CircleMember(userId: "u-jake", username: "jake", displayName: "Jake", nightsTogether: 6, weight: 8,
                         isMutual: true),
            CircleMember(userId: "U-NOAH", username: "noah", displayName: "Noah Butler", nightsTogether: 12,
                         weight: 20, isMutual: true),
            CircleMember(userId: "u-zoe", username: "zoe", nightsTogether: 0, weight: 0),
        ], edges: [], privateCount: 3)
        let list = PeopleList.friend(circle: circle, myId: "u-noah")
        XCTAssertEqual(list.rows.map(\.name), ["You", "Jake"])
        XCTAssertEqual(list.rows.first?.kind, .you)
        // Your circle has your own letter, as everywhere else (audit #335, 179): not "Y" for "You".
        XCTAssertEqual(list.rows.map(\.initial), ["N", "J"])
        XCTAssertFalse(list.rows.first?.isMutual ?? true, "you are never marked mutual")
        XCTAssertTrue(list.rows[1].isMutual)
        XCTAssertFalse(list.rows.contains { $0.kind == .notOnLore || $0.kind == .privateAccount })
        XCTAssertEqual(list.privateCount, 3)
        XCTAssertFalse(PeopleList.friend(circle: CirclePayload(userId: nil, members: [], edges: [], privateCount: 2),
                                         myId: nil).isEmpty)
        XCTAssertTrue(PeopleList.friend(circle: .empty, myId: nil).isEmpty)
    }

    // MARK: - Words

    func testRowWords() {
        let ben = PeopleRow(id: "u-ben", userId: "u-ben", name: "Ben", kind: .lore, nightsTogether: 12)
        let nina = PeopleRow(id: "u-nina", userId: "u-nina", name: "Nina", kind: .lore, nightsTogether: 1)
        let maya = PeopleRow(id: "name:maya", userId: nil, name: "Maya", kind: .notOnLore, nightsTogether: 3)
        let leo = PeopleRow(id: "name:leo", userId: nil, name: "Leo", kind: .notOnLore, nightsTogether: 1, invited: true)
        XCTAssertEqual(PeopleListCopy.detail(ben), "12 nights")
        XCTAssertEqual(PeopleListCopy.detail(nina), "1 night")
        XCTAssertEqual(PeopleListCopy.detail(maya), "3 nights")
        XCTAssertEqual(PeopleListCopy.detail(leo), "1 night · invited")
        XCTAssertEqual(PeopleListCopy.heading(isOwn: true, firstName: "Noah"), "Your people")
        XCTAssertEqual(PeopleListCopy.heading(isOwn: false, firstName: "Ben"), "Ben\u{2019}s people")
        XCTAssertEqual(PeopleListCopy.privateRow(3), "+3 private")
        XCTAssertEqual(PeopleListCopy.privateRowLabel(1), "1 private person")
        XCTAssertEqual(PeopleListCopy.privateRowLabel(3), "3 private people")
    }

    func testVoiceOverLabels() {
        let jake = PeopleRow(id: "u-jake", userId: "u-jake", name: "Jake", kind: .lore, nightsTogether: 12)
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(jake), "Jake, 12 nights together")
        let locked = PeopleRow(id: "u-jake", userId: "u-jake", name: "Jake", kind: .privateAccount, nightsTogether: 3)
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(locked), "Jake, private account")
        let leo = PeopleRow(id: "name:leo", userId: nil, name: "Leo", kind: .notOnLore, nightsTogether: 1)
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(leo), "Leo, not on Lore yet, invite")
        let you = PeopleRow(id: "u-noah", userId: "u-noah", name: "You", kind: .you, nightsTogether: 1)
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(you), "You, 1 night together")
        let mutual = PeopleRow(id: "u-sam", userId: "u-sam", name: "Sam", kind: .lore, nightsTogether: 4, isMutual: true)
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(mutual), "Sam, 4 nights together, mutual")
    }
}
