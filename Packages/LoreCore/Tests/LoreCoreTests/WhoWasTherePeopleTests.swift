import XCTest
@testable import LoreCore

/// "Who was there?" as icons: the people model (tags and typed names), phone numbers, the
/// invite text that carries a night's claim token, and the invite step.
final class WhoWasTherePeopleTests: XCTestCase {

    private let sam = SBFriend(id: "sam-id", username: "sam.k", displayName: "Sam", avatarUrl: nil)
    private let jo = SBFriend(id: "jo-id", username: "jo_r", displayName: nil, avatarUrl: nil)

    // MARK: People and icons

    func testTaggedNamesInTheTypedPersonAreTheTagsNotExtraPeople() {
        let p = WhoPeople(person: "Sam, jo_r and Maya", tagged: [sam, jo])
        XCTAssertEqual(p.pending, ["Maya"])
        XCTAssertEqual(p.icons().map(\.name), ["Sam", "jo_r", "Maya"])
        XCTAssertEqual(p.person, "Sam, jo_r and Maya", "saved exactly as From contacts wrote it")
    }

    func testOnlyTagsSaveAnEmptyTypedPersonSoTheNightUsesTheTags() {
        let p = WhoPeople(person: "", tagged: [sam, jo])
        XCTAssertEqual(p.person, "")
        XCTAssertEqual(resolvedPerson(typed: p.person, taggedNames: ["Sam", "jo_r"]), "Sam and jo_r")
    }

    func testTwoPeopleNotOnLoreAddedInARow() {
        var p = WhoPeople(person: "", tagged: [sam])
        XCTAssertTrue(p.addPending("Priya"))
        XCTAssertTrue(p.addPending("Dev"))
        XCTAssertEqual(p.pending, ["Priya", "Dev"])
        XCTAssertEqual(p.person, "Sam, Priya and Dev")
        XCTAssertEqual(p.icons().map(\.id), ["lore:sam-id", "name:priya", "name:dev"])
        // Read back as the night would be: the same people.
        XCTAssertEqual(WhoPeople(person: p.person, tagged: p.tagged), p)
    }

    func testTheSameNameIsNotAddedTwice() {
        var p = WhoPeople(person: "Maya", tagged: [sam])
        XCTAssertFalse(p.addPending(" maya "))
        XCTAssertFalse(p.addPending("SAM"), "a tagged account's name counts too")
        XCTAssertFalse(p.addPending("   "))
        XCTAssertEqual(p.pending, ["Maya"])
    }

    func testRemovingAnIcon() {
        var p = WhoPeople(person: "Sam, Priya and Dev", tagged: [sam])
        p.remove(WhoIcon(pending: "Priya"))
        XCTAssertEqual(p.person, "Sam and Dev")
        p.remove(WhoIcon(lore: sam))
        XCTAssertEqual(p.tagged, [])
        XCTAssertEqual(p.person, "Dev", "the untagged account's name goes too")
        p.remove(WhoIcon(pending: "dev"))
        XCTAssertEqual(p.person, "")
        XCTAssertTrue(p.icons().isEmpty)
    }

    func testRetaggingFromTheFriendSearchKeepsThePeopleNotOnLore() {
        let before = "Sam and Maya"
        XCTAssertEqual(WhoPeople.person(before, retaggedFrom: [sam], to: [sam, jo]), "Sam, jo_r and Maya")
        XCTAssertEqual(WhoPeople.person(before, retaggedFrom: [sam], to: []), "Maya")
        XCTAssertEqual(WhoPeople.person(before, retaggedFrom: [sam], to: [sam]), before, "no change, same text")
        XCTAssertEqual(WhoPeople.person("", retaggedFrom: [], to: [sam]), "", "tags alone stay tags")
    }

    func testIconNamesInitialsAndMarkers() {
        let lore = WhoIcon(lore: sam)
        XCTAssertEqual(lore.initials, "S")
        XCTAssertTrue(lore.isOnLore)
        XCTAssertEqual(lore.accessibilityLabel, "Sam, on Lore, remove")

        let priya = WhoIcon(pending: "Priya  Shah", invited: true)
        XCTAssertEqual(priya.name, "Priya Shah")
        XCTAssertEqual(priya.shortName, "Priya", "the first name goes under the circle")
        XCTAssertEqual(priya.initials, "PS")
        XCTAssertEqual(priya.kind, .pending(invited: true))
        XCTAssertEqual(priya.accessibilityLabel, "Priya Shah, invited, not on Lore yet, remove")

        let jordan = WhoIcon(pending: "Jordan")
        XCTAssertEqual(jordan.accessibilityLabel, "Jordan, not on Lore yet, remove")
        XCTAssertEqual(WhoIcon(lore: jo).initials, "J", "a username is a name too")
        XCTAssertEqual(whoInitials("the crew"), "TC")
        XCTAssertEqual(whoInitials("Mary Ann van der Berg"), "MB")
        XCTAssertEqual(whoInitials("42"), "#")
    }

    func testInvitedMarkersComeFromTheInvitedKeys() {
        let p = WhoPeople(person: "Sam, Priya and Dev", tagged: [sam])
        let icons = p.icons(invited: ["priya"])
        XCTAssertEqual(icons.map(\.kind), [.lore(sam), .pending(invited: true), .pending(invited: false)])
    }

    // MARK: Phone numbers

    func testE164() {
        XCTAssertEqual(PhoneNumber.e164("(555) 201-0001"), "+15552010001")
        XCTAssertEqual(PhoneNumber.e164("1 555 201 0001"), "+15552010001")
        XCTAssertEqual(PhoneNumber.e164("+1 (555) 201-0001"), "+15552010001")
        XCTAssertEqual(PhoneNumber.e164("555.201.0001"), "+15552010001")
        XCTAssertEqual(PhoneNumber.e164("+44 20 7946 0958"), "+442079460958")
    }

    func testNotNumbers() {
        for bad in ["", "911", "555-0101", "(155) 201-0001", "(555) 101-0001", "555 201 00011",
                    "call me", "555-201-000a", "+12", "+1234567890123456"] {
            XCTAssertNil(PhoneNumber.e164(bad), bad)
            XCTAssertNotNil(PhoneNumber.problem(bad), bad)
        }
        XCTAssertNil(PhoneNumber.problem("(555) 201-0001"))
        XCTAssertEqual(PhoneNumber.problem(""), "Add their phone number.")
    }

    func testFormattedAsYouType() {
        let typed = "5552010001"
        var shown: [String] = []
        for i in 1...typed.count { shown.append(PhoneNumber.formatted(String(typed.prefix(i)))) }
        XCTAssertEqual(shown, ["5", "55", "555", "(555) 2", "(555) 20", "(555) 201", "(555) 201-0",
                               "(555) 201-00", "(555) 201-000", "(555) 201-0001"])
        XCTAssertEqual(PhoneNumber.formatted("15552010001"), "1 (555) 201-0001")
        XCTAssertEqual(PhoneNumber.formatted("+15552010001"), "+1 (555) 201-0001")
        XCTAssertEqual(PhoneNumber.formatted("+442079460958"), "+442079460958")
        // Deleting the ")" deletes a digit's worth: never stuck on punctuation.
        XCTAssertEqual(PhoneNumber.formatted("(555) "), "555")
        XCTAssertEqual(PhoneNumber.formatted("(555) 201-"), "(555) 201")
        XCTAssertEqual(PhoneNumber.formatted(PhoneNumber.formatted("5552010001")), "(555) 201-0001")
    }

    func testSameNumber() {
        XCTAssertTrue(PhoneNumber.same("+15552010001", "(555) 201-0001"))
        XCTAssertTrue(PhoneNumber.same("5552010001", "1-555-201-0001"))
        XCTAssertFalse(PhoneNumber.same("+15552010001", "+15552010002"))
        XCTAssertFalse(PhoneNumber.same("", "+15552010001"))
    }

    // MARK: The link and the text

    private let token = "0123456789abcdef0123456789abcdef"

    func testTheLinkCarriesTheToken() {
        XCTAssertEqual(Invite.link(code: "AB12CD", claimToken: token),
                       "https://loreapplication.github.io/Lore/invite.html?code=AB12CD&t=\(token)")
        XCTAssertEqual(Invite.link(code: "AB12CD", claimToken: nil),
                       "https://loreapplication.github.io/Lore/invite.html?code=AB12CD")
        XCTAssertEqual(Invite.link(code: "AB12CD", claimToken: "not-a-token"),
                       "https://loreapplication.github.io/Lore/invite.html?code=AB12CD", "junk is never put in a link")
    }

    func testTheTokenIsReadBackFromTheLink() {
        XCTAssertEqual(Invite.claimToken(from: URL(string: "lore://invite/AB12CD?t=\(token.uppercased())")!), token)
        XCTAssertEqual(Invite.claimToken(from: URL(string: Invite.link(code: "AB12CD", claimToken: token))!), token)
        XCTAssertEqual(Invite.code(from: URL(string: "lore://invite/ab12cd?t=\(token)")!), "AB12CD",
                       "the code still reads with a token after it")
        XCTAssertNil(Invite.claimToken(from: URL(string: "lore://invite/AB12CD")!))
        XCTAssertNil(Invite.claimToken(from: URL(string: "lore://invite/AB12CD?t=abc")!))
        XCTAssertNil(Invite.claimToken(from: URL(string: "lore://invite/AB12CD?t=\(String(repeating: "g", count: 32))")!))
    }

    func testTheNightTextCarriesTheToken() {
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah Butler",
                                                             nightTitle: "Friday at Trick Dog",
                                                             claimToken: token) else {
            return XCTFail("expected a share")
        }
        XCTAssertEqual(message, "Noah just logged “Friday at Trick Dog” and you were there 👀 Add your photos and your take: "
                       + "https://loreapplication.github.io/Lore/invite.html?code=AB12CD&t=\(token)")
    }

    func testWithoutATokenTheNightTextHasThePlainLink() {
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah", nightTitle: "",
                                                             claimToken: nil) else { return XCTFail() }
        XCTAssertEqual(message, "Noah just logged a night you were at 👀 Add your photos and your take: "
                       + "https://loreapplication.github.io/Lore/invite.html?code=AB12CD")
        XCTAssertFalse(message.contains("&t="))
    }

    func testNoCodeNoInvite() {
        XCTAssertEqual(pendingInviteAction(code: nil, senderName: "Noah", nightTitle: "Friday", claimToken: token),
                       .failed(inviteCodeMissingMessage))
        XCTAssertEqual(pendingInviteAction(code: " ", senderName: "Noah", nightTitle: "Friday", claimToken: token),
                       .failed(inviteCodeMissingMessage))
    }

    func testPendingInviteTitle() {
        XCTAssertEqual(pendingInviteTitle("Priya"), "Text Priya an invite")
        XCTAssertEqual(pendingInviteTitle(" "), "Text them an invite")
    }

    func testDisplayPhone() {
        XCTAssertEqual(displayPhone("5551234567"), "(555) 123-4567")
        XCTAssertEqual(displayPhone("+44 20 7946 0958"), "+442079460958")
        XCTAssertEqual(displayPhone("ext 12"), "ext 12")
    }

    // MARK: The invite step

    func testBatchTitle() {
        XCTAssertEqual(batchInviteTitle(["Jess"]), "Send the night to Jess")
        XCTAssertEqual(batchInviteTitle(["Jess Tran", "Theo"]), "Send the night to Jess and Theo", "first names")
        XCTAssertEqual(batchInviteTitle(["A", "B", "C"]), "Send the night to A, B and C", "never shortened")
        XCTAssertEqual(batchInviteTitle([]), "Send the night")
    }

    func testOneTextPerPersonInTurn() {
        var q = BatchInviteQueue(names: ["Priya", "Dev"])
        XCTAssertEqual(q.next, 0)
        q.finish(.sent)
        XCTAssertEqual(q.next, 1)
        XCTAssertEqual(q.progressLine, "Sent 1 of 2")
        q.finish(.skipped)
        XCTAssertNil(q.next)
        XCTAssertTrue(q.isDone)
        q.finish(.sent)
        XCTAssertEqual(q.results, [.sent, .skipped], "nothing past the end")
        XCTAssertEqual(q.sentCount, 1)
    }

    func testSkipTheRest() {
        var q = BatchInviteQueue(names: ["Priya", "Dev", "Sam"])
        q.finish(.sent)
        q.skipRest()
        XCTAssertEqual(q.results, [.sent, .skipped, .skipped])
        XCTAssertTrue(q.isDone)
    }

    // MARK: After joining

    func testClaimNotice() {
        XCTAssertEqual(nightClaimNotice(nightClaimStatus(status: "claimed", nightTitle: "Friday at Trick Dog")),
                       "You were added to Friday at Trick Dog")
        XCTAssertEqual(nightClaimNotice(nightClaimStatus(status: "claimed", nightTitle: nil)),
                       "You were added to a night", "a private night's title isn't sent")
        for s in ["invalid", "expired", "own", "something new"] {
            XCTAssertEqual(nightClaimStatus(status: s, nightTitle: "x"), .refused, s)
            XCTAssertNil(nightClaimNotice(nightClaimStatus(status: s, nightTitle: "x")))
        }
    }
}
