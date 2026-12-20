import XCTest
@testable import LoreCore

final class WhoFasterTaggingTests: XCTestCase {
    private let ben = SBFriend(id: "u-ben", username: "benw", displayName: "Ben Wilson", avatarUrl: nil)
    private let jake = SBFriend(id: "u-jake", username: "jake", displayName: nil, avatarUrl: nil)
    private let maya = SBFriend(id: "u-maya", username: "mayaf", displayName: "Maya Fields", avatarUrl: nil)
    private let leo = SBFriend(id: "u-leo", username: "leo", displayName: "Leo", avatarUrl: nil)

    // MARK: On Lore · from your contacts

    func testPeopleYouGoOutWithComeFirstThenPeopleYouFollowThenByName() {
        let past = [WhoPastPerson(name: "Maya Fields", friend: maya, nights: 4, lastDate: "2026-12-12")]
        let rows = whoContactsOnLore([leo, jake, ben, maya], followedIds: [jake.id], past: past)
        XCTAssertEqual(rows.map(\.id), [maya.id, jake.id, ben.id, leo.id])
    }

    func testOneRowPerAccount() {
        // Two cards with one person's numbers both match the same account.
        let rows = whoContactsOnLore([ben, ben, jake], followedIds: [], past: [])
        XCTAssertEqual(rows.map(\.id), [ben.id, jake.id])
    }

    func testCappedSoTheSheetStaysShort() {
        let many = (0..<12).map { SBFriend(id: "u\($0)", username: "p\($0)", displayName: "P \($0)", avatarUrl: nil) }
        XCTAssertEqual(whoContactsOnLore(many, followedIds: [], past: []).count, 5)
        XCTAssertEqual(whoContactsOnLore(many, followedIds: [], past: [], limit: 2).count, 2)
        XCTAssertTrue(whoContactsOnLore(many, followedIds: [], past: [], limit: -1).isEmpty)
    }

    func testYouAreNeverShown() {
        let rows = whoContactsOnLore([ben, jake], followedIds: [], past: [], excluding: [ben.id])
        XCTAssertEqual(rows.map(\.id), [jake.id])
    }

    func testNameOrderIgnoresCaseAndAccents() {
        let zoe = SBFriend(id: "u-zoe", username: "zoe", displayName: "Zoë", avatarUrl: nil)
        let adam = SBFriend(id: "u-adam", username: "adam", displayName: "adam", avatarUrl: nil)
        XCTAssertEqual(whoContactsOnLore([zoe, adam], followedIds: [], past: []).map(\.id), [adam.id, zoe.id])
    }

    func testTheOrderIsTheSameWhateverIsTagged() {
        // Nothing about tags goes in, so a row never jumps when tapped.
        let a = whoContactsOnLore([leo, ben, jake], followedIds: [], past: [])
        let b = whoContactsOnLore([leo, ben, jake], followedIds: [], past: [])
        XCTAssertEqual(a, b)
    }

    func testEmptyWithNoMatches() {
        XCTAssertTrue(whoContactsOnLore([], followedIds: [ben.id], past: []).isEmpty)
    }

    // MARK: Copy

    func testCopy() {
        XCTAssertEqual(whoContactsOnLoreTitle, "On Lore · from your contacts")
        XCTAssertEqual(whoNotOnLoreTitle, "Not on Lore yet")
        XCTAssertEqual(whoByNumberLine, "Anyone you tag by number gets the night when they join.")
        XCTAssertEqual(whoTagButtonTitle(tagged: false), "Tag")
        XCTAssertEqual(whoTagButtonTitle(tagged: true), "Tagged")
        XCTAssertEqual(whoTagButtonLabel(name: "Ben  Wilson", tagged: false), "Tag Ben Wilson")
        XCTAssertEqual(whoTagButtonLabel(name: "Ben Wilson", tagged: true), "Untag Ben Wilson")
        XCTAssertEqual(whoTagButtonLabel(name: " ", tagged: false), "Tag them")
        XCTAssertEqual(whoTextButtonLabel(name: "Sam"), "Text Sam an invite")
    }

    /// #335 audit, 76: beside "Invite sent", the button still said "Text".
    func testTextButtonSaysAgainOnceTheInviteWentOut() {
        XCTAssertEqual(whoTextButtonTitle(invited: false), "Text")
        XCTAssertEqual(whoTextButtonTitle(invited: true), "Text again")
        XCTAssertEqual(whoTextButtonLabel(name: "Leo", invited: false), "Text Leo an invite")
        XCTAssertEqual(whoTextButtonLabel(name: "Leo", invited: true), "Text Leo an invite again")
    }

    func testByNumberLineIsHiddenUntilPhonesAreVerified() {
        // No account has a verified number yet, so nothing is claimed by number: the line stays off.
        XCTAssertFalse(whoShowsByNumberLine)
        XCTAssertNil(whoNotOnLoreNote())
        XCTAssertEqual(whoNotOnLoreNote(showsByNumberLine: true), whoByNumberLine)
    }

    // MARK: Claimed by number

    func testClaimedByNumberNotice() {
        XCTAssertNil(nightsClaimedByPhoneNotice([]))
        XCTAssertEqual(nightsClaimedByPhoneNotice(["WV Holiday Bar Crawl"]), "You were added to WV Holiday Bar Crawl")
        XCTAssertEqual(nightsClaimedByPhoneNotice([nil]), "You were added to a night",
                       "a night that isn't public comes without its title")
        XCTAssertEqual(nightsClaimedByPhoneNotice(["WV Holiday Bar Crawl", nil]), "You were added to 2 nights")
    }
}
