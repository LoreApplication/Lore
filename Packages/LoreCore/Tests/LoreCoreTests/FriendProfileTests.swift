import XCTest
@testable import LoreCore

/// Someone else's profile (FriendProfile.swift): small first or whole, the card for the two of you,
/// and everyone they go out with.
final class FriendProfileTests: XCTestCase {

    // MARK: - Small or whole

    func testATapOpensYourNightsTogetherFirst() {
        XCTAssertEqual(ProfileOpening.of(nightsTogether: 1, asked: false), .popup)
        XCTAssertEqual(ProfileOpening.of(nightsTogether: 12, asked: false), .popup)
    }

    func testViewFullProfileIsTheWholeProfile() {
        XCTAssertEqual(ProfileOpening.of(nightsTogether: 12, asked: true), .full)
        XCTAssertEqual(ProfileOpening.of(nightsTogether: 0, asked: false), .full, "nothing to show small")
        XCTAssertEqual(ProfileOpening.of(nightsTogether: 3, asked: false, isMe: true), .full)
        XCTAssertEqual(ProfileOpening.of(nightsTogether: 3, asked: false, blocked: true), .full)
    }

    func testTheSmallSheetIsNeverForLargeTextOrVoiceOver() {
        XCTAssertTrue(ProfileOpening.popupFits(accessibilitySize: false, voiceOver: false))
        XCTAssertFalse(ProfileOpening.popupFits(accessibilitySize: true, voiceOver: false))
        XCTAssertFalse(ProfileOpening.popupFits(accessibilitySize: false, voiceOver: true))
        XCTAssertEqual(FriendProfileCopy.popupTitle(nights: 12), "12 nights together")
        XCTAssertEqual(FriendProfileCopy.popupTitle(nights: nil), "Your nights together", "no number until it's known")
    }

    // MARK: - You & Sam

    func testManyNights() {
        let s = TogetherSummary(friendFirstName: "Sam", phase: .ready, nights: 12, lastDate: "2026-12-12")
        XCTAssertEqual(s.title, "12 nights together")
        XCTAssertEqual(s.caption, "You & Sam · last on Dec 12")
        XCTAssertEqual(s.action, "See all")
        XCTAssertEqual(s.tap, .allNights)
        XCTAssertEqual(TogetherSummary(friendFirstName: "Sam", phase: .ready, nights: 300).caption, "You & Sam")
    }

    func testOneNightOpensIt() {
        let s = TogetherSummary(friendFirstName: "Sam", phase: .ready, nights: 1, onlyTitle: "WV Holiday Bar Crawl")
        XCTAssertEqual(s.title, "1 night together")
        XCTAssertEqual(s.caption, "WV Holiday Bar Crawl")
        XCTAssertEqual(s.tap, .onlyNight)
        XCTAssertEqual(TogetherSummary(friendFirstName: "Sam", phase: .ready, nights: 1, onlyTitle: " ").caption, "You & Sam")
    }

    func testNoNightsYetOffersToLogOne() {
        let s = TogetherSummary(friendFirstName: "Dana", phase: .ready, nights: 0, mutualFirstNames: ["Kemi", "Jess"])
        XCTAssertEqual(s.title, "You both go out with Kemi and Jess")
        XCTAssertEqual(s.caption, "Log a night with Dana")
        XCTAssertEqual(s.tap, .logNight)
        XCTAssertEqual(TogetherSummary(friendFirstName: "Dana", phase: .ready, nights: 0).title, "No nights together yet")
    }

    /// Loading and failing never read as "none"; offline, the nights on this phone still show.
    func testLoadingAndFailedNeverSayThereAreNone() {
        let loading = TogetherSummary(friendFirstName: "Dana", phase: .loading, nights: 0)
        XCTAssertEqual(loading.tap, .nothing)
        let failed = TogetherSummary(friendFirstName: "Dana", phase: .failed, nights: 0)
        XCTAssertEqual(failed.tap, .retry)
        for s in [loading, failed] {
            XCTAssertEqual(s.title, "You & Dana")
            XCTAssertFalse(s.caption.lowercased().contains("no nights"))
        }
        XCTAssertEqual(TogetherSummary(friendFirstName: "Dana", phase: .failed, nights: 4).title, "4 nights together")
    }

    // MARK: - Everyone

    /// `profile_people`'s members have no weight and no edges: everyone is kept, once, never the
    /// profile's own person, most nights first.
    func testEveryoneFromProfilePeople() throws {
        var members = (1...30).map { n in
            "{\"user_id\": \"u\(n)\", \"username\": \"u\(n)\", \"display_name\": null, \"avatar_url\": null, "
                + "\"nights_together\": \(n), \"last_night_at\": \"2026-12-01\", \"is_mutual\": false}"
        }
        members.append("{\"user_id\": \"SAM\", \"username\": \"sam\", \"nights_together\": 99}")
        members.append("{\"user_id\": \"U3\", \"username\": \"again\", \"nights_together\": 1}")
        let body = "{\"user_id\": \"sam\", \"members\": [" + members.joined(separator: ",") + "], \"private_count\": 2}"
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(body.utf8)))
        let all = payload.everyone(owner: "sam")
        XCTAssertEqual(all.members.count, 30)
        XCTAssertEqual(all.members.first?.userId, "u30")
        XCTAssertEqual(all.privateCount, 2)
        let list = PeopleList.friend(circle: all, myId: "u1")
        XCTAssertEqual(list.rows.count, 30, "one night is enough")
        XCTAssertEqual(list.rows.last?.kind, .you)
        XCTAssertEqual(payload.normalized(owner: "sam").members.count, CircleLayout.maxMembers, "circle's own limit stays")
    }

    /// `circle` leaves out anyone with one night this year: you're still on it with them.
    func testYouAreAmongTheirPeopleAfterOneNight() {
        let alone = CirclePayload(userId: "sam", members: [], edges: [], privateCount: 0)
        let withYou = alone.including(you: "ME", nightsTogether: 1)
        XCTAssertEqual(PeopleList.friend(circle: withYou, myId: "me").rows.map(\.kind), [.you])
        XCTAssertEqual(withYou.including(you: "me", nightsTogether: 4).members.count, 1, "once")
        XCTAssertTrue(alone.including(you: "me", nightsTogether: 0).members.isEmpty)
        XCTAssertTrue(alone.including(you: nil, nightsTogether: 3).members.isEmpty)
    }

    func testTastesAreOneShortLine() {
        let many = [" Jazz", "jazz ", "", "Cocktail bars", "Late-night eats", "Karaoke"]
        XCTAssertEqual(ProfileTastes.line(many), "Jazz\u{00A0}· Cocktail bars\u{00A0}· Late-night eats")
        XCTAssertEqual(ProfileTastes.spoken(many), "Taste tags: Jazz, Cocktail bars, Late-night eats")
        XCTAssertEqual(ProfileTastes.line(["Jazz"]), "Jazz")
        XCTAssertNil(ProfileTastes.line([]))
        XCTAssertNil(ProfileTastes.line(["  "]))
    }
}
