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

    func testNoContactsMeansNothingIsSent() async throws {
        var asked = false
        let found = try await ContactsOnLore.matches(for: []) { _ in
            asked = true
            return []
        }
        XCTAssertTrue(found.accounts.isEmpty)
        XCTAssertFalse(asked, "with Contacts off there's nothing to match, and nothing leaves the phone")
    }

    func testContactsAreMatchedAsFindFriendsMatchesThem() async throws {
        let cards = [WhoContact(id: "c1", name: "Ben Wilson", phone: "(555) 201-0101"),
                     WhoContact(id: "c2", name: "Jake", phone: "(555) 201-0102", allPhones: ["(555) 201-0102", "555 201 0109"]),
                     WhoContact(id: "c3", name: "Dev", phone: "(555) 201-0103")]
        var sent: [String] = []
        let found = try await ContactsOnLore.matches(for: cards) { phones in
            sent = phones
            return [fasterTaggingProfile("u-ben", "benw", "Ben", matched: "+15552010101"),
                    fasterTaggingProfile("u-jake", "jake", nil, matched: "5552010109")]
        }
        let expected = ContactSync.normalizedPhones(of: cards.map {
            DeviceContact(id: $0.id, name: $0.name, phone: $0.phone, allPhones: $0.allPhones)
        })
        XCTAssertEqual(Set(sent), Set(expected), "every number on every card, normalized the Find Friends way, and no names")
        XCTAssertEqual(found.accounts.map(\.id), ["u-ben", "u-jake"])
        XCTAssertEqual(found.byCard.mapValues(\.id), ["c1": "u-ben", "c2": "u-jake"], "Jake by his second number; Dev isn't on Lore")
    }

    /// One read and one match however many screens open; again once contacts change or someone else
    /// signs in. A failed match keeps the contacts searchable and is tried again.
    func testTheAddressBookIsReadOnce() async {
        var reads = 0, matches = 0, fails = true
        var me: String? = "me"
        let source = ContactSource(status: { .granted }, request: { XCTFail("never asks"); return false }, fetch: {
            reads += 1
            return [DeviceContact(id: "c1", name: "Ben Wilson", phone: "(555) 201-0101", allPhones: ["(555) 201-0101"])]
        })
        let book = WhoContactBook(source: source, match: { _ in
            matches += 1
            if fails { throw URLError(.notConnectedToInternet) }
            return [fasterTaggingProfile("u-ben", "benw", "Ben", matched: "+15552010101")]
        }, owner: { me })
        await book.load()
        XCTAssertEqual(book.index.count, 1, "offline: still searchable")
        XCTAssertTrue(book.accounts.isEmpty)
        fails = false
        await book.load()
        await book.load()
        XCTAssertEqual(book.accounts.map(\.id), ["u-ben"])
        XCTAssertEqual([reads, matches], [1, 2])
        me = "someone-else"
        XCTAssertTrue(book.accounts.isEmpty, "another account never sees them")
        await book.reload()
        XCTAssertEqual([reads, matches], [2, 3])
    }

    func testTheRowAsksAndThenTheContactsAreThere() async {
        var access = ContactPermission.notDetermined
        let source = ContactSource(status: { access }, request: { access = .granted; return true }, fetch: {
            [DeviceContact(id: "c1", name: "Dev", phone: "(555) 201-0103", allPhones: ["(555) 201-0103"])]
        })
        let book = WhoContactBook(source: source, match: { _ in [] }, owner: { "me" })
        await book.load()
        XCTAssertEqual(book.rowAccess, .notAsked)
        XCTAssertEqual(book.index.count, 0)
        await book.ask()
        XCTAssertEqual(book.rowAccess, .on)
        XCTAssertEqual(book.index.count, 1)
    }

    /// The phone only keeps tags added since launch: the server's make Ben an account, not a name.
    func testUsualPeopleComeBackAsAccounts() async {
        let ids = ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"]
        let nights = [Evening(id: ids[0], title: "Smalls", person: "Ben Wilson", date: "2026-12-05", stopIds: []),
                      Evening(id: ids[1], title: "Dante", person: "Ben Wilson", date: "2026-12-12", stopIds: [])]
        let tags = [ids[0]: [NightTag(friend: ben, stopId: nil)], ids[1]: [NightTag(friend: ben, stopId: nil)]]
        let history = WhoHistory()
        await history.load(evenings: nights, nightTags: [:], excludingNight: nil, nightDate: "2026-12-19",
                           fetch: { _ in .idle })
        XCTAssertEqual(history.usual.map(\.id), ["name:ben wilson"], "offline: the name")
        await history.load(evenings: nights, nightTags: [:], excludingNight: nil, nightDate: "2026-12-19",
                           fetch: { _ in .loaded(tags) })
        XCTAssertEqual(history.usual.map(\.id), ["lore:u-ben"])
    }

    /// Reopening a night finds the invite that is already out, and Cancel never takes it back.
    func testAnInviteAlreadyOutIsReusedAndKept() async {
        let row = "0123456789abcdef0123456789abcdef"
        let maker = PendingTokenMaker(nightId: nightId) { _, _, _ in "fedcba9876543210fedcba9876543210" }
        maker.usesRowsOnTheNight = true
        maker.find = { _, _ in row }
        let token = await maker.token(for: PendingPerson(name: "Dev"))
        XCTAssertEqual(token, row, "not a second one")
        var deleted: [String] = []
        await maker.forget("Dev") { deleted.append($0) }
        await maker.forgetAll { deleted.append($0) }
        XCTAssertTrue(deleted.isEmpty)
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
