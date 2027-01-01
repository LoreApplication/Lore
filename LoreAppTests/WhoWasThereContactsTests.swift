import XCTest
import LoreCore
@testable import LoreApp

/// "From contacts" on "Who was there?": the picked cards' numbers go to `match_contacts`
/// (answered here by the fake server, `MatchContactsStub`), and each card becomes a tag, a
/// follow or an invite. Offline: no network, no real contacts.
@MainActor
final class WhoWasThereContactsTests: XCTestCase {

    private var session: TestSession!
    private let uid = "42424242-4242-4242-8242-424242424242"
    private var server = MatchContactsStub.Server()

    override func setUp() async throws {
        session = .signedIn(uid)
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        server = MatchContactsStub.Server()
        MatchContactsStub.start(server)
    }

    override func tearDown() async throws {
        MatchContactsStub.stop()
        session.end()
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

    private let joFriend = SBFriend(id: "jo-id", username: "jo_r", displayName: nil, avatarUrl: nil)

    /// Anyone can put anyone's number on an account, so a match alone never tags.
    func testAnAccountYouDontFollowIsAskedAboutThenTaggedByYourYes() async throws {
        serve(["5552010002": ("jo-id", "jo_r")])
        let results = try await ContactPickResolver.resolve([jordan], followed: [samFriend])
        XCTAssertEqual(results.first?.outcome, .confirm(joFriend, name: "Jo"))
        XCTAssertEqual(results.first?.account?.id, "jo-id")

        var s = WhoNightState(people: WhoPeople(person: "", tagged: [samFriend]))
        s.apply(results)
        XCTAssertEqual(s.people.tagged, [samFriend])
        XCTAssertEqual(s.people.pending, [])
        XCTAssertEqual(s.waiting.map(\.name), [], "no text is offered to them meanwhile")
        XCTAssertEqual(s.unconfirmed.map(\.id), ["c-jordan"])
        s.confirm(try XCTUnwrap(s.unconfirmed.first))
        XCTAssertEqual(s.people.tagged.map(\.id), ["sam-id", "jo-id"])
        XCTAssertTrue(s.unconfirmed.isEmpty)
        XCTAssertEqual(s.results.map(\.outcome), [.tag(joFriend, following: false)], "and Follow is offered")
    }

    /// Who you follow didn't load, so Jo came back as someone you don't. Nobody is offered Follow
    /// until it's known.
    func testFollowIsOnlyOfferedOnceItsKnownWhoYouFollow() {
        let results = [ContactPickResult(contact: jordan, outcome: .tag(joFriend, following: false))]
        func offered(_ followed: Set<String>?) -> [String] {
            ContactPickResult.toFollow(results, onNight: ["jo-id"], followedIds: followed).map(\.id)
        }
        XCTAssertEqual(offered(nil), [])
        XCTAssertEqual(offered(["jo-id"]), [], "it loaded since: you follow Jo")
        XCTAssertEqual(offered(["sam-id"]), ["c-jordan"])
        XCTAssertEqual(offered([]), ["c-jordan"], "you really follow nobody")
        XCTAssertEqual(ContactPickResult.toFollow(results, onNight: [], followedIds: []).count, 0, "not on the night")
    }

    func testSomeoneElseGoesOnByNameWithTheirNumber() async throws {
        serve(["5552010002": ("jo-id", "jo_r")])
        var s = WhoNightState(people: WhoPeople(person: "", tagged: []))
        s.apply(try await ContactPickResolver.resolve([jordan], followed: []))
        XCTAssertNil(s.decline(try XCTUnwrap(s.unconfirmed.first)))
        XCTAssertTrue(s.people.tagged.isEmpty)
        XCTAssertTrue(s.unconfirmed.isEmpty)
        XCTAssertEqual(s.waiting.map(\.name), ["Jo"])
        XCTAssertEqual(s.waiting.map(\.phone), ["555 201 0002"])
    }

    func testNothingIsAskedAboutSomeoneOnTheNightAlready() async throws {
        serve(["5552010002": ("jo-id", "jo_r")])
        var s = WhoNightState(people: WhoPeople(person: "", tagged: [joFriend]))
        s.apply(try await ContactPickResolver.resolve([jordan], followed: []))
        XCTAssertTrue(s.unconfirmed.isEmpty)
        XCTAssertEqual(s.people.tagged, [joFriend])
    }

    func testOfTwoAccountsWithOneNumberTheOneYouFollowIsTagged() async throws {
        server.answer = { [self] sent in
            guard sent.contains("+15552010003") else { return [] }
            return [row("other-id", username: "sam_k", matched: "+15552010003"),
                    row("sam-id", username: "sam.k", matched: "+15552010003")]
        }
        let results = try await ContactPickResolver.resolve([sam], followed: [samFriend])
        XCTAssertEqual(results.first?.outcome, .tag(samFriend, following: true))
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
        XCTAssertEqual(applied.tagged.map(\.id), ["sam-id"], "Jordan's account is asked about first")
        XCTAssertEqual(applied.person, "Sam and Maya")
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
