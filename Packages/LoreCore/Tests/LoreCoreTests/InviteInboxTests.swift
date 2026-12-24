import XCTest
@testable import LoreCore

/// The invite inbox on Activity: who is in it (tagged, not on Lore, no invite out), which night
/// each invite is about, what the section shows, and its words.
final class InviteInboxTests: XCTestCase {

    private let nights: [InviteInbox.NightRef] = [
        (id: "n1", date: "2026-12-01", title: "Smalls", person: "Maya, Leo"),
        (id: "n2", date: "2026-12-12", title: "WV Holiday Bar Crawl", person: "Leo"),
        (id: "n3", date: "2026-12-14", title: "Karaoke", person: "Nia and Maya"),
    ]

    private func sections(_ named: [OwnNamedPerson], lore: [OwnLorePerson] = [], hidden: Set<String> = []) -> OwnPeopleSections {
        PeopleList.sections(own: OwnPeople(userId: "me", lore: lore, notOnLore: named), hidden: hidden)
    }

    private func person(_ name: String, _ nights: Int, token: String? = nil, night: String? = nil) -> OwnNamedPerson {
        OwnNamedPerson(name: name, nightsTogether: nights, canResend: token != nil, inviteToken: token, inviteNightId: night)
    }

    // MARK: Who is in it

    func testEveryoneTaggedAndNotInvitedIsInItMostNightsFirst() {
        let entries = InviteInbox.entries(sections: sections([person("Leo", 1), person("Maya", 3), person("Nia", 2)]),
                                          nights: nights)
        XCTAssertEqual(entries.map(\.name), ["Maya", "Nia", "Leo"])
        XCTAssertEqual(entries.map(\.id), ["name:maya", "name:nia", "name:leo"])
        XCTAssertEqual(entries.map(\.nightsTogether), [3, 2, 1])
    }

    func testSomeoneWithALiveInviteIsNotInIt() {
        let entries = InviteInbox.entries(sections: sections([person("Leo", 1, token: "tok-leo"), person("Maya", 3)]),
                                          nights: nights)
        XCTAssertEqual(entries.map(\.name), ["Maya"])
    }

    func testPeopleOnLoreNeverShow() {
        let jake = OwnLorePerson(userId: "u-jake", username: "jake", displayName: "Jake", nightsTogether: 6)
        let entries = InviteInbox.entries(sections: sections([person("Maya", 3)], lore: [jake]), nights: nights)
        XCTAssertEqual(entries.map(\.name), ["Maya"])
    }

    func testSomeoneYouHidFromYourPeopleStaysOut() {
        let entries = InviteInbox.entries(sections: sections([person("Maya", 3), person("Leo", 1)], hidden: ["n:maya"]),
                                          nights: nights)
        XCTAssertEqual(entries.map(\.name), ["Leo"])
    }

    func testEachPersonOnce() {
        let entries = InviteInbox.entries(sections: sections([person("Maya", 3), person("maya ", 2)]), nights: nights)
        XCTAssertEqual(entries.count, 1)
    }

    func testNobodyToInviteHidesTheSection() {
        let none = InviteInbox.entries(sections: sections([]), nights: nights)
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(InviteInbox.isHidden(none))
        let allInvited = InviteInbox.entries(sections: sections([person("Leo", 1, token: "t1"), person("Maya", 2, token: "t2")]),
                                             nights: nights)
        XCTAssertTrue(InviteInbox.isHidden(allInvited), "everyone invited: nothing left to offer")
        XCTAssertFalse(InviteInbox.isHidden(InviteInbox.entries(sections: sections([person("Maya", 2)]), nights: nights)))
    }

    // MARK: Which night

    func testTheInviteIsAboutTheNightTheServerNamed() {
        let entries = InviteInbox.entries(sections: sections([person("Maya", 3, night: "N1")]), nights: nights)
        XCTAssertEqual(entries.first?.nightId, "n1", "matched without regard to case")
        XCTAssertEqual(entries.first?.nightTitle, "Smalls")
    }

    /// Their link puts them on the night it was made for, so it never goes with another's name.
    func testALinkOnlyGoesWithItsOwnNight() throws {
        let row = try XCTUnwrap(sections([person("Maya", 3, token: "tok", night: "N1")]).notOnLore.first)
        XCTAssertEqual(InviteInbox.token(for: row, nightId: "n1"), "tok")
        XCTAssertNil(InviteInbox.token(for: row, nightId: "n3"))
        XCTAssertNil(InviteInbox.token(for: row, nightId: nil))
    }

    func testAnOnlyMeNightIsNeverNamed() {
        let row = person("Maya", 3, night: "n1")
        let other = InviteInbox.entries(sections: sections([row]), nights: nights, onlyMe: ["N1"])
        XCTAssertEqual(other.first?.nightId, "n3", "another night that names them")
        let none = InviteInbox.entries(sections: sections([row]), nights: [], onlyMe: ["n1"])
        XCTAssertNil(none.first?.nightId)
        XCTAssertNil(none.first?.token)
    }

    func testWithNoNightNamedItIsYourNewestNightThatNamesThem() {
        let entries = InviteInbox.entries(sections: sections([person("Maya", 2), person("Leo", 2)]), nights: nights)
        XCTAssertEqual(entries.first { $0.name == "Maya" }?.nightId, "n3")
        XCTAssertEqual(entries.first { $0.name == "Maya" }?.nightTitle, "Karaoke")
        XCTAssertEqual(entries.first { $0.name == "Leo" }?.nightId, "n2")
    }

    func testEveryoneGetsTheirOwnNightAndLink() {
        let entries = InviteInbox.entries(sections: sections([person("Maya", 3), person("Leo", 2), person("Nia", 1)]),
                                          nights: nights)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.nightId ?? "") }),
                       ["Maya": "n3", "Leo": "n2", "Nia": "n3"])
    }

    func testANightNotOnThisPhoneFallsBackToTheServersIdWithNoTitle() {
        let entries = InviteInbox.entries(sections: sections([person("Zed", 1, night: "server-night")]), nights: nights)
        XCTAssertEqual(entries.first?.nightId, "server-night")
        XCTAssertEqual(entries.first?.nightTitle, "")
        let nobody = InviteInbox.entries(sections: sections([person("Zed", 1)]), nights: [])
        XCTAssertNil(nobody.first?.nightId)
    }

    // MARK: Invite one

    func testAnInvitedPersonLeavesAtOnceAndTheRestStay() {
        let all = InviteInbox.entries(sections: sections([person("Maya", 3), person("Leo", 1), person("Nia", 2)]), nights: nights)
        XCTAssertEqual(InviteInbox.removing(all, names: ["Maya"]).map(\.name), ["Nia", "Leo"])
        XCTAssertEqual(InviteInbox.removing(all, names: [" leo", "NIA"]).map(\.name), ["Maya"])
        XCTAssertTrue(InviteInbox.removing(all, names: all.map(\.name)).isEmpty, "all sent empties the section")
        XCTAssertEqual(InviteInbox.removing(all, names: []).count, 3)
    }

    func testALongListFoldsBehindMorePeople() {
        let many = (0..<9).map { person("Pal\($0)", 9 - $0) }
        let all = InviteInbox.entries(sections: sections(many), nights: [])
        XCTAssertEqual(InviteInbox.shown(all, expanded: false).count, InviteInbox.collapsedLimit)
        XCTAssertTrue(InviteInbox.hasMore(all, expanded: false))
        XCTAssertEqual(InviteInbox.shown(all, expanded: true).count, 9)
        XCTAssertFalse(InviteInbox.hasMore(all, expanded: true))
        let few = Array(all.prefix(InviteInbox.collapsedLimit))
        XCTAssertFalse(InviteInbox.hasMore(few, expanded: false), "nothing folded away")
    }

    // MARK: Words

    func testTheWordsAreWarmAndNeverCountOrNagAnyone() {
        let all = InviteInbox.entries(sections: sections([person("Maya Lin", 3), person("Leo", 1)]), nights: nights)
        XCTAssertEqual(InviteInbox.detail(all[0]), "3 nights together")
        XCTAssertEqual(InviteInbox.detail(all[1]), "1 night together")
        XCTAssertEqual(InviteInbox.inviteLabel(all[0]), "Invite Maya to Lore")
        XCTAssertEqual(InviteInbox.sheetTitle("Maya"), "Send the night to Maya")
        let words = [InviteInbox.heading, InviteInbox.note, InviteInbox.inviteTitle,
                     InviteInbox.moreTitle, InviteInbox.lessTitle, InviteInbox.sheetTitle("Maya")]
        for line in words {
            XCTAssertNil(line.range(of: #"\d"#, options: .regularExpression), "no count in \"\(line)\"")
            for banned in ["waiting", "haven't", "missing", "still"] {
                XCTAssertFalse(line.lowercased().contains(banned), "\"\(line)\" says \(banned)")
            }
        }
        XCTAssertEqual(InviteInbox.heading, "Invite your people")
    }

    // MARK: The invite is the one that already exists

    func testTheTextEachPersonGetsIsTheNightInviteWithTheirOwnToken() {
        let a = pendingInviteAction(code: "ABC123", senderName: "Noah", nightTitle: "Karaoke", preview: nil, claimToken: "token-maya-0001")
        let b = pendingInviteAction(code: "ABC123", senderName: "Noah", nightTitle: "WV Holiday Bar Crawl", preview: nil, claimToken: "token-leo-00002")
        guard case .share(let ma) = a, case .share(let mb) = b else { return XCTFail("expected an invite text each") }
        XCTAssertTrue(ma.contains("Karaoke"))
        XCTAssertTrue(mb.contains("WV Holiday Bar Crawl"))
        XCTAssertNotEqual(ma, mb)
    }
}
