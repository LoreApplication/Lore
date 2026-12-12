import XCTest
import LoreCore
@testable import LoreApp

/// "From contacts" on "Who was there?": the picked cards' numbers go to `match_contacts`
/// (answered here by the fake server, `MatchContactsStub`), and each card becomes a tag, a
/// follow or an invite. Offline: no network, no real contacts.
@MainActor
final class WhoWasThereContactsTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let uid = "42424242-4242-4242-8242-424242424242"
    private var server = MatchContactsStub.Server()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        server = MatchContactsStub.Server()
        MatchContactsStub.start(server)
    }

    override func tearDown() async throws {
        MatchContactsStub.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private let maya = PickedContact(id: "c-maya", givenName: "Maya", fullName: "Maya Fields",
                                     phones: ["(555) 201-0001"])
    private let jordan = PickedContact(id: "c-jordan", nickname: "Jo", givenName: "Jordan",
                                       fullName: "Jordan Lee", phones: ["555 201 0002", "+1 555 201 0099"])
    private let sam = PickedContact(id: "c-sam", givenName: "Sam", fullName: "Sam King",
                                    phones: ["555-201-0003"])
    private let samFriend = SBFriend(id: "sam-id", username: "sam.k", displayName: "Sam", avatarUrl: nil)

    private func row(_ id: String, username: String, matched: String?) -> [String: Any] {
        var r: [String: Any] = ["id": id, "username": username, "display_name": NSNull(), "avatar_url": NSNull()]
        if let matched { r["matched_phone"] = matched }
        return r
    }

    /// Answers like the server: an account for any number sent that is in `accounts`.
    private func serve(_ accounts: [String: (id: String, username: String)], sayWhichNumber: Bool = true) {
        server.answer = { [self] sent in
            var out: [[String: Any]] = []
            var seen = Set<String>()
            for phone in sent {
                if let a = accounts[phone], seen.insert(a.id).inserted {
                    out.append(row(a.id, username: a.username, matched: sayWhichNumber ? phone : nil))
                }
            }
            return out
        }
    }

    // MARK: What is sent

    func testOnlyThePickedCardsNumbersAreSentNormalizedLikeFindFriends() async throws {
        _ = try await ContactPickResolver.resolve([maya, jordan], followed: [])
        let sent = Set(server.sentBatches.flatMap { $0 })
        let expected = Set(ContactSync.normalizedPhones(of: [maya.deviceContact, jordan.deviceContact]))
        XCTAssertEqual(sent, expected)
        XCTAssertTrue(sent.contains("+15552010001"))
        XCTAssertTrue(sent.contains("+15552010099"), "every number on the card is sent")
        XCTAssertFalse(sent.contains { $0.contains("Maya") || $0.contains(" ") }, "numbers only, no names")
        XCTAssertEqual(server.sentBatches.count, 1)
    }

    func testACardWithNoNumberSendsNothingAndIsInvitedByName() async throws {
        let noNumber = PickedContact(id: "c-x", givenName: "Ana", phones: [])
        let results = try await ContactPickResolver.resolve([noNumber], followed: [])
        XCTAssertTrue(server.sentBatches.isEmpty)
        XCTAssertEqual(results.map(\.outcome), [.invite(name: "Ana")])
    }

    // MARK: Tag, follow or invite

    func testSomeoneYouFollowIsTagged() async throws {
        serve(["+15552010003": ("sam-id", "sam.k")])
        let results = try await ContactPickResolver.resolve([sam], followed: [samFriend])
        guard case .tag(let friend, let following)? = results.first?.outcome else {
            return XCTFail("expected a tag, got \(String(describing: results.first?.outcome))")
        }
        XCTAssertEqual(friend, samFriend, "the followed record, display name and all, not the bare match row")
        XCTAssertTrue(following)
    }

    func testSomeoneOnLoreYouDontFollowIsTaggedWithFollowOffered() async throws {
        serve(["5552010002": ("jo-id", "jo_r")])
        let results = try await ContactPickResolver.resolve([jordan], followed: [samFriend])
        XCTAssertEqual(results.first?.outcome,
                       .tag(SBFriend(id: "jo-id", username: "jo_r", displayName: nil, avatarUrl: nil),
                            following: false))
        XCTAssertEqual(results.first?.account?.id, "jo-id")
    }

    func testSomeoneNotOnLoreIsInvited() async throws {
        serve([:])
        let results = try await ContactPickResolver.resolve([maya], followed: [samFriend])
        XCTAssertEqual(results.map(\.outcome), [.invite(name: "Maya")])
        XCTAssertNil(results.first?.account)
    }

    func testEachAccountGoesToTheCardWhoseNumberFoundIt() async throws {
        // Jordan's second number finds them; Maya isn't on Lore; Sam is followed.
        serve(["+15552010099": ("jo-id", "jo_r"), "+15552010003": ("sam-id", "sam.k")])
        let results = try await ContactPickResolver.resolve([maya, jordan, sam], followed: [samFriend])
        XCTAssertEqual(results.map(\.id), ["c-maya", "c-jordan", "c-sam"])
        XCTAssertEqual(results[0].outcome, .invite(name: "Maya"))
        XCTAssertEqual(results[1].account?.id, "jo-id")
        XCTAssertEqual(results[2].account?.id, "sam-id")
    }

    func testABlockedAccountIsNeverTaggedOnlyNamed() async throws {
        UserDefaults.standard.set(["jo-id"], forKey: "sb.blocked")
        serve(["5552010002": ("jo-id", "jo_r")])
        let results = try await ContactPickResolver.resolve([jordan], followed: [])
        XCTAssertEqual(results.map(\.outcome), [.invite(name: "Jo")])
    }

    // MARK: Your own card

    func testYourOwnCardIsNeverOfferedAnInvite() async throws {
        serve([:])
        let me = PickedContact(id: "c-me", givenName: "Noa", fullName: "Noa Tester",
                               phones: ["(555) 201-0007"])
        let results = try await ContactPickResolver.resolve([maya, me], followed: [],
                                                            myPhone: "+15552010007")
        XCTAssertEqual(results.map(\.id), ["c-maya"], "your own card is left out, like Find Friends")
        XCTAssertFalse(server.sentBatches.flatMap { $0 }.contains("5552010007"),
                       "your own number isn't sent for matching either")
        let applied = applyingContactPicks(results.map(\.outcome), person: "", tagged: [])
        XCTAssertEqual(applied.person, "Maya", "and your name isn't added to the night")
    }

    func testYourCardIsFoundByAnyOfItsNumbersInAnyFormat() {
        let me = PickedContact(id: "c-me", givenName: "Noa", phones: ["555 201 0099", "1 (555) 201-0007"])
        XCTAssertEqual(ContactPickResolver.notMine([me, maya], myPhone: "5552010007").map(\.id), ["c-maya"])
        XCTAssertEqual(ContactPickResolver.notMine([me, maya], myPhone: nil).map(\.id), ["c-me", "c-maya"],
                       "no number on your profile leaves every card")
    }

    func testWhenMatchingFailsYourCardIsStillLeftOut() {
        let me = PickedContact(id: "c-me", givenName: "Noa", phones: ["555-201-0007"])
        let results = ContactPickResolver.unmatched([me, maya], myPhone: "+1 555 201 0007")
        XCTAssertEqual(results.map(\.outcome), [.invite(name: "Maya")])
    }

    // MARK: Servers before BB-16 (no matched_phone)

    func testWithoutMatchedPhoneOneCardStillGetsItsAccount() async throws {
        serve(["+15552010003": ("sam-id", "sam.k")], sayWhichNumber: false)
        let results = try await ContactPickResolver.resolve([sam], followed: [samFriend])
        XCTAssertEqual(results.first?.account?.id, "sam-id")
    }

    func testWithoutMatchedPhoneSeveralCardsAreNotGuessed() async throws {
        serve(["+15552010003": ("sam-id", "sam.k")], sayWhichNumber: false)
        let results = try await ContactPickResolver.resolve([maya, sam], followed: [samFriend])
        XCTAssertEqual(results.map(\.outcome), [.invite(name: "Maya"), .invite(name: "Sam")],
                       "no account is pinned on the wrong card")
    }

    // MARK: Onto the screen

    func testPicksLandOnTheScreenAsTagsAndNames() async throws {
        serve(["5552010002": ("jo-id", "jo_r"), "+15552010003": ("sam-id", "sam.k")])
        let results = try await ContactPickResolver.resolve([sam, jordan, maya], followed: [samFriend])
        let applied = applyingContactPicks(results.map(\.outcome), person: "", tagged: [])
        XCTAssertEqual(applied.tagged.map(\.id), ["sam-id", "jo-id"])
        XCTAssertEqual(applied.person, "Sam, jo_r and Maya")
    }

    func testWhenMatchingFailsEveryoneIsAddedByName() {
        let results = ContactPickResolver.unmatched([maya, jordan])
        XCTAssertEqual(results.map(\.outcome), [.invite(name: "Maya"), .invite(name: "Jo")])
        let applied = applyingContactPicks(results.map(\.outcome), person: "Mom", tagged: [])
        XCTAssertEqual(applied.person, "Mom, Maya and Jo")
    }

    // MARK: The picked card

    func testPickedCardNamesAndTextNumber() {
        XCTAssertEqual(jordan.name, "Jo", "a nickname wins")
        XCTAssertEqual(maya.name, "Maya")
        XCTAssertEqual(jordan.textPhone, "555 201 0002", "the first number when none is marked mobile")
        let numberOnly = PickedContact(id: "n", phones: ["555-201-0004"])
        XCTAssertEqual(numberOnly.name, "")
        XCTAssertEqual(numberOnly.title, "555-201-0004")
        XCTAssertEqual(contactInviteTitle(numberOnly.name), "Invite them to Lore")
    }

    func testInviteForAPickedContactIsAddressedByName() {
        guard case .share(let message) = contactInviteAction(code: "AB12CD", name: maya.name) else {
            return XCTFail("expected a share")
        }
        XCTAssertTrue(message.hasPrefix("Hey Maya! "))
        XCTAssertTrue(message.contains("AB12CD"))
    }
}
