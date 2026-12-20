import XCTest
@testable import LoreCore

/// The people you follow on your own People tab (PeopleList.addingFollows): anyone you follow you
/// haven't logged a night with joins the web on the outer ring at 20, after everyone with nights,
/// as "Dana · No nights yet". Follows never count as "people from your nights".
final class PeopleFollowsTests: XCTestCase {

    private let me = "u-noah"

    private func follow(_ id: String, _ name: String, isPrivate: Bool = false) -> OwnLorePerson {
        OwnLorePerson(userId: id, username: name.lowercased(), displayName: name, nightsTogether: 0,
                      isPrivate: isPrivate, iFollow: true)
    }

    /// Two people from your nights (Ben 12, Sam 1) and Maya not on Lore.
    private var nights: OwnPeopleSections {
        PeopleList.sections(own: OwnPeople(userId: me, lore: [
            OwnLorePerson(userId: "u-ben", username: "ben", displayName: "Ben", nightsTogether: 12),
            OwnLorePerson(userId: "u-sam", username: "sam", displayName: "Sam", nightsTogether: 1),
        ], notOnLore: [OwnNamedPerson(name: "Maya", nightsTogether: 3)]))
    }

    func testFollowsJoinAfterEveryoneWithNightsByName() {
        let shown = PeopleList.addingFollows([follow("u-zoe", "Zoe"), follow("u-dana", "Dana"), follow("u-omar", "Omar")],
                                             to: nights, myId: me)
        XCTAssertEqual(shown.onLore.map(\.name), ["Ben", "Sam"])
        XCTAssertEqual(shown.followed.map(\.name), ["Dana", "Omar", "Zoe"])
        XCTAssertEqual(shown.lore.map(\.name), ["Ben", "Sam", "Dana", "Omar", "Zoe"])
        XCTAssertEqual(shown.notOnLore.map(\.name), ["Maya"])
        XCTAssertTrue(shown.followed.allSatisfy { $0.nightsTogether == 0 && $0.kind == .lore && $0.hasNoNights })
    }

    /// Someone already there from your nights stays as they are; you never follow yourself onto it;
    /// each person once (ids compared ignoring case).
    func testFollowsAreDeduped() {
        let shown = PeopleList.addingFollows([follow("U-BEN", "Ben"), follow(me, "Noah"), follow("u-dana", "Dana"),
                                              follow("U-DANA", "Dana"), follow("", "Nobody")],
                                             to: nights, myId: "U-NOAH")
        XCTAssertEqual(shown.followed.map(\.userId), ["u-dana"])
        XCTAssertEqual(shown.onLore.first { $0.userId == "u-ben" }?.nightsTogether, 12)
        XCTAssertEqual(shown.all.count, 4)
    }

    /// Regression: someone you hid from your people but still follow came back as "No nights yet".
    func testPeopleYouHidStayHiddenWhenYouFollowThem() {
        let own = OwnPeople(userId: me, lore: [
            OwnLorePerson(userId: "u-ben", username: "ben", displayName: "Ben", nightsTogether: 12),
            OwnLorePerson(userId: "u-sam", username: "sam", displayName: "Sam", nightsTogether: 1),
        ], notOnLore: [])
        let follows = [follow("u-sam", "Sam"), follow("u-dana", "Dana"), follow("u-zoe", "Zoe")]
        let hidden: Set<String> = ["u:U-SAM", "u:u-dana"]
        let shown = PeopleList.addingFollows(follows, to: PeopleList.sections(own: own, hidden: hidden),
                                             myId: me, hidden: hidden)
        XCTAssertEqual(shown.all.map(\.name), ["Ben", "Zoe"])
        // Unhidden: Sam is back with his night, Dana as someone you follow.
        let unhidden = PeopleList.addingFollows(follows, to: PeopleList.sections(own: own), myId: me)
        XCTAssertEqual(unhidden.all.map(\.name), ["Ben", "Sam", "Dana", "Zoe"])
    }

    /// A private account you follow isn't locked: you follow it.
    func testPrivateAccountYouFollowIsNotLocked() throws {
        let shown = PeopleList.addingFollows([follow("u-dana", "Dana", isPrivate: true)], to: nights, myId: me)
        let dana = try XCTUnwrap(shown.followed.first)
        XCTAssertEqual(dana.kind, .lore)
        XCTAssertFalse(dana.isLocked)
    }

    /// Follows make the tab non-empty, but never count as people from your nights (Profile opens on
    /// Nights until it has someone from a night).
    func testFollowsDontCountAsNightPeople() {
        let onlyFollows = PeopleList.addingFollows([follow("u-dana", "Dana")], to: PeopleList.sections(own: .empty),
                                                   myId: me)
        XCTAssertFalse(onlyFollows.isEmpty)
        XCTAssertFalse(onlyFollows.hasNightPeople)
        XCTAssertTrue(nights.hasNightPeople)
        let nobody = PeopleList.addingFollows([], to: PeopleList.sections(own: .empty), myId: me)
        XCTAssertTrue(nobody.isEmpty)
        XCTAssertFalse(nobody.hasNightPeople)
    }

    /// On the web: the outer ring, 20 across (20 + 2.5 × 0), after everyone with nights.
    func testFollowsSitOnTheOuterRingSmallestAndLast() throws {
        let shown = PeopleList.addingFollows([follow("u-dana", "Dana"), follow("u-omar", "Omar"), follow("u-zoe", "Zoe")],
                                             to: nights, myId: me)
        XCTAssertEqual(PeopleWeb.ordered(shown.all).map(\.name), ["Ben", "Maya", "Sam", "Dana", "Omar", "Zoe"])
        let layout = PeopleWeb.layout(people: shown.all, width: 353)
        XCTAssertEqual(layout.nodes.count, 6)
        for id in ["u-dana", "u-omar", "u-zoe"] {
            let node = try XCTUnwrap(layout.node(id))
            XCTAssertEqual(node.ring, .outer, id)
            XCTAssertEqual(node.diameter, 20, id)
            XCTAssertTrue(node.showsLabel, id)
        }
        XCTAssertLessThan(PeopleWeb.noNightsDiameter, PeopleWeb.diameter(nights: 1))
    }

    /// Three follows and nothing else: a web with three faces (Noah's phone).
    func testOnlyFollowsStillMakeAWeb() {
        let shown = PeopleList.addingFollows([follow("u-dana", "Dana"), follow("u-omar", "Omar"), follow("u-zoe", "Zoe")],
                                             to: PeopleList.sections(own: .empty), myId: me)
        let layout = PeopleWeb.layout(people: shown.all, width: 353)
        XCTAssertEqual(layout.nodes.map(\.id).sorted(), ["u-dana", "u-omar", "u-zoe"])
        XCTAssertTrue(layout.bubbles.isEmpty)
        XCTAssertTrue(layout.nodes.allSatisfy { $0.ring == .outer })
    }

    func testFollowWords() throws {
        let shown = PeopleList.addingFollows([follow("u-dana", "Dana")], to: nights, myId: me)
        let dana = try XCTUnwrap(shown.followed.first)
        XCTAssertEqual(PeopleListCopy.detail(dana), "No nights yet")
        XCTAssertEqual(PeopleListCopy.accessibilityLabel(dana), "Dana, no nights together yet")
        XCTAssertEqual(PeopleWebCopy.cardLine(dana, isOwn: true, ownerFirstName: "Noah"), "No nights together yet")
        // Everyone with nights reads as before.
        let ben = try XCTUnwrap(shown.onLore.first)
        XCTAssertEqual(PeopleListCopy.detail(ben), "12 nights")
        XCTAssertEqual(PeopleWebCopy.cardLine(ben, isOwn: true, ownerFirstName: "Noah"), "12 nights together")
        XCTAssertFalse(ben.hasNoNights)
    }

    /// The list (not the web) still drops anyone with no nights from `own_people`.
    func testListRankingStillNeedsANight() {
        let zero = PeopleRow(id: "u-x", userId: "u-x", name: "X", kind: .lore, nightsTogether: 0)
        XCTAssertTrue(PeopleList.ranked([zero]).isEmpty)
        XCTAssertEqual(PeopleList.ranked([zero], keepsNoNights: true).map(\.id), ["u-x"])
    }
}
