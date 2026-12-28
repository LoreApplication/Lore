import XCTest
import LoreCore
@testable import LoreApp

/// A friend's invite link opened by someone who has an account did nothing. It opens the friend's
/// profile (`InviterHost`), or says one line. Offline: fakes only.
@MainActor
final class InviterLinkTests: XCTestCase {
    private var session: TestSession!
    private let uid = "51515151-5151-4151-8151-515151515151"
    private let noah = SBProfile(id: "n1", username: "noah", phone: nil, displayName: "Noah", bio: nil, avatarUrl: nil,
                                 tasteTags: nil, inviteCode: nil)

    override func setUp() async throws { session = TestSession.begin() }
    override func tearDown() async throws { session.end() }

    private func url(_ rest: String) throws -> URL { try XCTUnwrap(URL(string: Invite.baseURL + rest)) }

    func testSignedInThePlainInviteWaitsToOpen() throws {
        session.signIn(uid)
        let auth = AuthModel()
        auth.holdLink(try url("?code=AB12CD#user=noah"))
        XCTAssertEqual(auth.pendingInvite, PlainInvite(code: "AB12CD", username: "noah"))
        XCTAssertEqual(auth.pendingInviteCode, "", "never on the login screen after a log out")
    }

    func testSignedOutItIsHeldForLogInAndSignUpKeepsItsCode() throws {
        let auth = AuthModel()
        auth.holdLink(try url("?code=AB12CD#user=noah"))
        XCTAssertEqual(auth.pendingInvite?.username, "noah")
        XCTAssertEqual(auth.pendingInviteCode, "AB12CD")
        // A night link after it is what they want now.
        auth.holdLink(try url("?night=6b1f0000-0000-4000-8000-000000000001&code=AB12CD"))
        XCTAssertNil(auth.pendingInvite)
    }

    func testLogOutForgetsIt() async {
        session.signIn(uid)
        let auth = AuthModel()
        auth.pendingInvite = PlainInvite(code: "AB12CD", username: "noah")
        auth.inviteNotice = InviteNotice.refused
        await auth.logOut()
        XCTAssertNil(auth.pendingInvite)
        XCTAssertNil(auth.inviteNotice)
    }

    func testARefusedNightInviteSaysOneLine() async {
        session.signIn(uid)
        let store = PendingClaimStore()
        defer { store.clear() }
        store.save("0123456789abcdef0123456789abcdef")
        let auth = AuthModel()
        await auth.claimPendingNight(store: store, claim: { _ in .refused }, claimByPhone: { [] })
        XCTAssertEqual(auth.inviteNotice, InviteNotice.refused)
        XCTAssertNil(auth.claimedNightNotice)
    }

    func testWhatOpeningItDoes() async {
        let link = PlainInvite(code: "AB12CD", username: "noah")
        let person = noah
        func answer(_ invite: PlainInvite, me: String = "sam",
                    find: @escaping (String) async throws -> SBProfile?) async -> InviterHost.Answer {
            await InviterHost.answer(invite, myCode: "ZZ99", myUsername: me, find: find)
        }
        let opened = await answer(link) { $0 == "noah" ? person : nil }
        XCTAssertEqual(opened, .open(FriendRef(person)))
        let nobody = await answer(link) { _ in nil }
        XCTAssertEqual(nobody, .say("Couldn't find @noah on Lore."))
        let offline = await answer(link) { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offline, .failed("Couldn't open @noah's profile. Try again."))
        let own = await answer(link, me: "noah") { _ in person }
        XCTAssertEqual(own, .say(InviteNotice.ownLink))
        let unnamed = await answer(PlainInvite(code: "AB12CD", username: nil)) { _ in person }
        XCTAssertEqual(unnamed, .say(InviteNotice.alreadyOnLore))
    }

    // MARK: People

    func testAPrivatePersonOnYourListOpensTheirProfile() {
        func row(_ kind: PeopleRowKind) -> PeopleRow {
            PeopleRow(id: "u1", userId: "u1", username: "theo", name: "Theo", kind: kind, nightsTogether: 2)
        }
        XCTAssertEqual(OwnPeopleSection.profile(of: row(.privateAccount))?.id, "u1")
        XCTAssertEqual(OwnPeopleSection.profile(of: row(.lore))?.username, "theo")
        XCTAssertNil(OwnPeopleSection.profile(of: row(.notOnLore)))
    }

    func testUnfollowingLeavesTheFollowingListAtOnce() {
        let sam = SBFriend(id: "S1", username: "sam", displayName: nil, avatarUrl: nil)
        let ava = SBFriend(id: "a1", username: "ava", displayName: nil, avatarUrl: nil)
        XCTAssertEqual(FollowingListSheet.after(("s1", .none), people: [sam, ava])?.map(\.id), ["a1"])
        XCTAssertEqual(FollowingListSheet.after(("s1", .following), people: [sam, ava])?.count, 2)
        XCTAssertNil(FollowingListSheet.after(("b1", .following), people: [sam]), "someone new: read again")
    }
}
