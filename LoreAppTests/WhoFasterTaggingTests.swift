import XCTest
import LoreCore
@testable import LoreApp

private func fasterTaggingProfile(_ id: String, _ username: String, _ name: String?, matched: String?) -> SBProfile {
    SBProfile(id: id, username: username, phone: nil, displayName: name, bio: nil,
              avatarUrl: nil, tasteTags: nil, inviteCode: nil, matchedPhone: matched)
}

/// Faster tagging on "Who was there?" (growth F1): contacts on Lore, one-tap Text, and nights
/// claimed by a verified number when someone joins. Offline: matching and claiming are handed
/// fakes, and the one request test answers from `PendingTagsStub`.
@MainActor
final class WhoFasterTaggingTests: XCTestCase {

    private var session: TestSession!
    private let uid = "45454545-4545-4545-8545-454545454545"
    private let nightId = "46464646-4646-4646-8646-464646464646"
    private var server = PendingTagsStub.Server()
    private var defaults: UserDefaults!
    private let suite = "WhoFasterTaggingTests"

    override func setUp() async throws {
        session = .signedIn(uid)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server = PendingTagsStub.Server()
        PendingTagsStub.start(server)
    }

    override func tearDown() async throws {
        PendingTagsStub.stop()
        defaults.removePersistentDomain(forName: suite)
        session.end()
    }

    private let ben = SBFriend(id: "u-ben", username: "benw", displayName: "Ben Wilson", avatarUrl: "https://example.com/b.jpg")

    // MARK: On Lore · from your contacts

    func testNoContactsMeansNothingIsSent() async {
        var asked = false
        let accounts = await ContactsOnLore.accounts(for: [], followed: [ben]) { _ in
            asked = true
            return []
        }
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertFalse(asked, "with Contacts off there's nothing to match, and nothing leaves the phone")
    }

    func testContactsAreMatchedAsFindFriendsMatchesThem() async {
        let cards = [WhoContact(id: "c1", name: "Ben Wilson", phone: "(555) 201-0101"),
                     WhoContact(id: "c2", name: "Jake", phone: "(555) 201-0102", allPhones: ["(555) 201-0102", "555 201 0109"])]
        var sent: [String] = []
        let accounts = await ContactsOnLore.accounts(for: cards, followed: [ben]) { phones in
            sent = phones
            return [fasterTaggingProfile("u-ben", "benw", "Ben", matched: "+15552010101"),
                    fasterTaggingProfile("u-jake", "jake", nil, matched: "+15552010102")]
        }
        let expected = ContactSync.normalizedPhones(of: cards.map {
            DeviceContact(id: $0.id, name: $0.name, phone: $0.phone, allPhones: $0.allPhones)
        })
        XCTAssertEqual(Set(sent), Set(expected), "every number on every card, normalized the Find Friends way")
        XCTAssertTrue(sent.contains("+15552010109"), "a card's other numbers too")
        XCTAssertEqual(accounts.map(\.id), ["u-ben", "u-jake"])
        XCTAssertEqual(accounts.first?.avatarUrl, ben.avatarUrl, "someone you follow keeps the record their chip shows")
        XCTAssertEqual(accounts.last, SBFriend(id: "u-jake", username: "jake", displayName: nil, avatarUrl: nil))
    }

    func testMatchingFailsQuietly() async {
        let accounts = await ContactsOnLore.accounts(for: [WhoContact(id: "c1", name: "Ben", phone: "(555) 201-0101")],
                                                     followed: []) { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertTrue(accounts.isEmpty, "no section, no error: search and From Contacts still work")
    }

    // MARK: Not on Lore yet: one tap to text

    func testTextGoesToMessagesWithTheirNumber() {
        XCTAssertEqual(WhoNotOnLoreSection.route(phone: "(555) 201-0102", canText: true), .messages(["(555) 201-0102"]))
    }

    func testANameOnItsOwnOpensMessagesForYouToPick() {
        XCTAssertEqual(WhoNotOnLoreSection.route(phone: nil, canText: true), .messages([]))
    }

    func testAPhoneThatCantTextGetsTheShareSheet() {
        XCTAssertEqual(WhoNotOnLoreSection.route(phone: "(555) 201-0102", canText: false), .shareSheet)
        XCTAssertEqual(WhoNotOnLoreSection.route(phone: nil, canText: false), .shareSheet)
    }

    func testTheTextIsTheInviteWithTheirOwnLink() {
        let token = "0123456789abcdef0123456789abcdef"
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah",
                                                             nightTitle: "WV Holiday Bar Crawl",
                                                             preview: nil, claimToken: token)
        else { return XCTFail("an invite") }
        XCTAssertTrue(message.contains("t=\(token)"), "their own claim token, so the night is waiting for them")
        XCTAssertTrue(message.contains("code=AB12CD"))
    }

    func testTextedPeopleAreNotOfferedAgainAfterSave() {
        var state = WhoNightState(people: WhoPeople(person: "", tagged: []))
        _ = state.addNameOnly("Sam")
        _ = state.addNameOnly("Leo")
        XCTAssertEqual(state.invitees.map(\.name), ["Sam", "Leo"])
        // What the row's Text does once Messages says sent (WhoWasThereView.markInvited).
        var sam = state.pending[whoKey("Sam")] ?? PendingPerson(name: "Sam")
        sam.invited = true
        sam.token = "0123456789abcdef0123456789abcdef"
        state.pending[sam.key] = sam
        XCTAssertEqual(state.invitees.map(\.name), ["Leo"], "only Leo is left for \"Send the night to …\"")
        XCTAssertEqual(state.invitedKeys, [whoKey("Sam")], "Sam shows the paper plane")
    }

    func testSkipKeepsTheRowsOfPeopleAlreadyTexted() async {
        let maker = PendingTokenMaker(nightId: nightId) { _, name, _ in
            name == "Sam" ? "0123456789abcdef0123456789abcdef" : "fedcba9876543210fedcba9876543210"
        }
        _ = await maker.token(for: PendingPerson(name: "Sam", phone: "(555) 201-0102"))
        _ = await maker.token(for: PendingPerson(name: "Leo"))
        var deleted: [String] = []
        await maker.forgetAll(keeping: [whoKey("Sam")]) { deleted.append($0) }
        XCTAssertEqual(deleted, ["fedcba9876543210fedcba9876543210"], "Sam's link is out, so it keeps working")
        XCTAssertEqual(maker.tokens[whoKey("Sam")], "0123456789abcdef0123456789abcdef")
    }

    func testSkipWithNobodyTextedTakesEveryRowBack() async {
        let maker = PendingTokenMaker(nightId: nightId) { _, _, _ in "0123456789abcdef0123456789abcdef" }
        _ = await maker.token(for: PendingPerson(name: "Leo"))
        var deleted: [String] = []
        await maker.forgetAll { deleted.append($0) }
        XCTAssertEqual(deleted, ["0123456789abcdef0123456789abcdef"])
    }

    // MARK: Claimed by number when they join

    func testNightsClaimedByNumberShowOneLine() async {
        let one = await NightClaimRunner.runByPhone { ["WV Holiday Bar Crawl"] }
        XCTAssertEqual(one, .claimed(notice: "You were added to WV Holiday Bar Crawl"))
        let two = await NightClaimRunner.runByPhone { ["WV Holiday Bar Crawl", nil] }
        XCTAssertEqual(two, .claimed(notice: "You were added to 2 nights"))
    }

    func testNothingClaimedByNumberShowsNothing() async {
        let none = await NightClaimRunner.runByPhone { [] }
        XCTAssertEqual(none, .nothing)
        let failed = await NightClaimRunner.runByPhone { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(failed, .nothing, "offline or not deployed yet: quiet, and asked again next launch")
    }

    func testSignedInClaimsByNumberWithNoLink() async {
        let store = PendingClaimStore(defaults: defaults)
        let auth = AuthModel()
        await auth.claimPendingNight(store: store, claimByPhone: { ["WV Holiday Bar Crawl"] })
        XCTAssertEqual(auth.claimedNightNotice, "You were added to WV Holiday Bar Crawl")
    }

    func testTheLinksLineWinsWhenBothClaim() async {
        let store = PendingClaimStore(defaults: defaults)
        store.save("0123456789abcdef0123456789abcdef")
        let auth = AuthModel()
        var askedByPhone = false
        await auth.claimPendingNight(store: store, claim: { _ in .claimed(nightTitle: "Bar Pisellino") },
                                     claimByPhone: { askedByPhone = true; return ["WV Holiday Bar Crawl"] })
        XCTAssertTrue(askedByPhone, "both are claimed")
        XCTAssertEqual(auth.claimedNightNotice, "You were added to Bar Pisellino", "one alert at a time")
    }

    func testSignedOutNothingIsClaimedByNumber() async {
        session.end()
        session = TestSession.begin()
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)
        var asked = false
        await auth.claimPendingNight(store: PendingClaimStore(defaults: defaults), claimByPhone: { asked = true; return [] })
        XCTAssertFalse(asked)
    }

    func testTheRequestSendsNoNumber() async throws {
        server.respond = { method, path in
            path == "/rest/v1/rpc/claim_pending_night_tags_by_phone" && method == "POST"
                ? (200, #"[{"night_id":"46464646-4646-4646-8646-464646464646","night_title":"WV Holiday Bar Crawl"},{"night_id":"47474747-4747-4747-8747-474747474747","night_title":null}]"#)
                : nil
        }
        let titles = try await SupabaseAPI.shared.claimPendingNightTagsByPhone()
        XCTAssertEqual(titles, ["WV Holiday Bar Crawl", nil])
        let call = try XCTUnwrap(server.seen.first { $0.path == "/rest/v1/rpc/claim_pending_night_tags_by_phone" })
        XCTAssertTrue(call.body.isEmpty, "the server reads the verified number itself; the phone sends nothing")
    }
}
