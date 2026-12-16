import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// 20261210150000: a tagged friend whose own copy of the night is private comes back from
/// compare_night as an anonymous row (null user id, name, avatar, night, bucket and rank,
/// status "private"). One such row must not fail the decode, and it shows as
/// "Someone else who was there".
final class ComparePrivateAnonTests: XCTestCase {

    private let json = """
    [{"user_id":"OWNER","username":"mollie","display_name":"Mollie","avatar_url":null,
      "night_id":"5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01","bucket":"loved","rank_index":0,"is_owner":true,"status":"owner"},
     {"user_id":"me","username":"noah","display_name":"","avatar_url":null,
      "night_id":"22222222-2222-4222-8222-222222222222","bucket":"fine","rank_index":3,"is_owner":false,"status":"ranked"},
     {"user_id":"jo","username":"jo","display_name":"Jo","avatar_url":null,
      "night_id":"33333333-3333-4333-8333-333333333333","bucket":"meh","rank_index":5,"is_owner":false,"status":"ranked"},
     {"user_id":"sam","username":"sam","display_name":null,"avatar_url":null,
      "night_id":null,"bucket":null,"rank_index":null,"is_owner":false,"status":"not_ranked"},
     {"user_id":null,"username":null,"display_name":null,"avatar_url":null,
      "night_id":null,"bucket":null,"rank_index":null,"is_owner":false,"status":"private"},
     {"user_id":null,"username":null,"display_name":null,"avatar_url":null,
      "night_id":null,"bucket":null,"rank_index":null,"is_owner":false,"status":"private"}]
    """

    private func rows(_ text: String? = nil) throws -> [SBCompareRow] {
        try JSONDecoder().decode([SBCompareRow].self, from: Data((text ?? json).utf8))
    }

    // MARK: Decoding

    func testAnonymousRowsDecodeWithTheRest() throws {
        let all = try rows()
        XCTAssertEqual(all.count, 6)
        let anon = all[4]
        XCTAssertNil(anon.userId)
        XCTAssertNil(anon.username)
        XCTAssertNil(anon.nightId)
        XCTAssertEqual(anon.status, "private")
        XCTAssertTrue(anon.isAnonymous)
        XCTAssertFalse(anon.hasRanked)
        XCTAssertEqual(anon.shownName, "")
        XCTAssertFalse(all[0].isAnonymous)
        XCTAssertFalse(all[3].isAnonymous, "a friend who hasn't ranked keeps their name")
    }

    /// Before the migration there is no status column; those rows still decode as before.
    func testRowsWithoutStatusStillDecode() throws {
        let old = try rows("""
        [{"user_id":"sam","username":"sam","display_name":null,"avatar_url":null,
          "night_id":"22222222-2222-4222-8222-222222222222","bucket":"fine","rank_index":1,"is_owner":false}]
        """)
        XCTAssertNil(old[0].status)
        XCTAssertFalse(old[0].isAnonymous)
        XCTAssertTrue(old[0].hasRanked)
    }

    /// A row with no user id is anonymous even if a stray status or details come with it.
    func testNoUserIdMeansAnonymous() throws {
        let odd = try rows("""
        [{"user_id":null,"username":"jo","display_name":"Jo","avatar_url":null,
          "night_id":"33333333-3333-4333-8333-333333333333","bucket":"loved","rank_index":0,"is_owner":false}]
        """)
        XCTAssertTrue(odd[0].isAnonymous)
        XCTAssertFalse(odd[0].hasRanked)
        XCTAssertEqual(compareSides(rows: compareSideRows(odd), myId: "me"), [.anonymous])
    }

    // MARK: The row

    func testAnonymousRowsBecomeAnonymousSidesAfterEveryoneElse() throws {
        let sides = compareSides(rows: compareSideRows(try rows()), myId: "ME")
        XCTAssertEqual(sides, [
            CompareSide(name: "noah", position: 4, bucket: .fine, isMe: true),
            CompareSide(name: "Mollie", position: 1, bucket: .loved, isMe: false),
            CompareSide(name: "Jo", position: 6, bucket: .meh, isMe: false),
            CompareSide(name: "sam", position: nil, bucket: nil, isMe: false),
            .anonymous, .anonymous,
        ])
        XCTAssertEqual(sides[4].name, "Someone else who was there")
        XCTAssertEqual(compareFriendNames(sides), ["Mollie", "Jo", "sam", "2 others"])
        XCTAssertEqual(compareVerdicts(sides).count, 3, "no verdict line for someone whose copy is private")
    }

    func testAnonymousRowIsNeverMyCopy() throws {
        let anonOnly = try rows().filter(\.isAnonymous)
        XCTAssertNil(myRankedCopyId(in: anonOnly, me: "me"))
        XCTAssertEqual(myRankedCopyId(in: try rows(), me: "ME"), "22222222-2222-4222-8222-222222222222")
    }

    /// The anonymous card lays out inside the phone's width at standard and XL sizes, and adds
    /// a card (not a verdict line) to the screen.
    @MainActor
    func testAnonymousCardFitsTheScreen() throws {
        let me = CompareSide(name: "noah", position: 1, bucket: .loved, isMe: true)
        let sam = CompareSide(name: "Sam", position: 4, bucket: .fine, isMe: false)
        let width = XLLayoutProbe.phone.width - 2 * XLLayoutProbe.pagePadding
        for size in [DynamicTypeSize.large, .accessibility3] {
            let withAnon = XLLayoutProbe.fittingSize(CompareCards(sides: [me, sam, .anonymous]), width: width, size: size)
            let without = XLLayoutProbe.fittingSize(CompareCards(sides: [me, sam]), width: width, size: size)
            XCTAssertLessThanOrEqual(withAnon.width, width + 1, "\(size)")
            XCTAssertGreaterThan(withAnon.height, without.height, "\(size): the anonymous card isn't drawn")
        }
    }

    // MARK: Who else shared (for the nudge)

    func testShareNudgeCountsOtherTaggedFriendsOnly() throws {
        let counts = shareNudgeCounts(in: try rows(), me: "ME")
        XCTAssertEqual(counts.othersShared, 1, "Jo; not me, not the owner, not Sam who hasn't ranked")
        XCTAssertEqual(counts.othersPrivate, 2)
        let ownerOnly = shareNudgeCounts(in: try rows().filter { $0.isOwner || $0.userId == "me" }, me: "me")
        XCTAssertEqual(ownerOnly.othersShared, 0)
        XCTAssertEqual(ownerOnly.othersPrivate, 0)
    }
}

/// "Everyone else shared this night. Make yours public?" on your own private copy.
@MainActor
final class ShareNudgeModelTests: XCTestCase {
    /// XCTest makes a new instance per test, so each test starts with nothing dismissed.
    private let defaults = UserDefaults(suiteName: "ShareNudgeModelTests-\(UUID().uuidString)")!

    private let copy = "22222222-2222-4222-8222-222222222222"
    private let source = "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01"

    private func row(_ user: String?, night: String?, owner: Bool = false, status: String? = nil) -> SBCompareRow {
        func orNull(_ v: Any?) -> Any { v ?? NSNull() }
        let obj: [String: Any] = ["user_id": orNull(user), "username": orNull(user),
                                  "display_name": NSNull(), "avatar_url": NSNull(),
                                  "night_id": orNull(night), "bucket": orNull(night == nil ? nil : "fine"),
                                  "rank_index": orNull(night == nil ? nil : 1), "is_owner": owner,
                                  "status": orNull(status)]
        let data = try! JSONSerialization.data(withJSONObject: obj)
        return try! JSONDecoder().decode(SBCompareRow.self, from: data)
    }

    /// Owner, me (private copy), and Jo who shared.
    private var everyoneShared: [SBCompareRow] {
        [row("owner", night: source, owner: true, status: "owner"),
         row("me", night: copy, status: "ranked"),
         row("jo", night: "33333333-3333-4333-8333-333333333333", status: "ranked")]
    }

    private func model() -> ShareNudgeModel {
        ShareNudgeModel(nightId: copy, store: ShareNudgeStore(defaults: defaults))
    }

    private func load(_ m: ShareNudgeModel, source: String? = nil, user: String? = "me",
                      isPrivate: Bool? = true, rows: [SBCompareRow]? = nil, failCompare: Bool = false) async {
        let given = rows ?? everyoneShared
        await m.load(sourceId: source ?? self.source, userId: user,
                     isPrivate: { _ in isPrivate },
                     compareRows: { _ in
                         if failCompare { throw URLError(.notConnectedToInternet) }
                         return given
                     })
    }

    func testShownOnAPrivateCopyWhenAnotherTaggedFriendShared() async {
        let m = model()
        await load(m)
        XCTAssertEqual(m.message, "Everyone else shared this night. Make yours public?")
    }

    func testSaysOthersWhenSomeoneElseIsPrivateToo() async {
        let m = model()
        await load(m, rows: everyoneShared + [row(nil, night: nil, status: "private")])
        XCTAssertEqual(m.message, "Others who were there shared this night. Make yours public?")
    }

    func testHiddenWhenOnlyTheOwnerShared() async {
        let m = model()
        await load(m, rows: Array(everyoneShared.prefix(2)) + [row(nil, night: nil, status: "private")])
        XCTAssertNil(m.message, "needs another tagged friend's copy, not just the owner's night")
    }

    func testHiddenWhenMyCopyIsPublicOrUnknown() async {
        let m = model()
        await load(m, isPrivate: false)
        XCTAssertNil(m.message)
        await load(m, isPrivate: nil)
        XCTAssertNil(m.message, "before #132 there is no visibility to read")
    }

    func testHiddenOnANightThatIsntACopy() async {
        let m = model()
        await load(m, source: copy)
        XCTAssertNil(m.message, "your own original night")
        let none = ShareNudgeModel(nightId: copy, store: ShareNudgeStore(defaults: defaults))
        await none.load(sourceId: nil, userId: "me", isPrivate: { _ in true }, compareRows: { _ in [] })
        XCTAssertNil(none.message)
    }

    func testHiddenWhenSignedOutOrCompareFails() async {
        let m = model()
        await load(m, user: nil)
        XCTAssertNil(m.message)
        await load(m, failCompare: true)
        XCTAssertNil(m.message)
    }

    /// "Not now" hides it now and on the next visit to this night, for this account only.
    func testDismissIsRememberedPerNightAndUser() async {
        let m = model()
        await load(m)
        XCTAssertNotNil(m.message)
        m.dismiss()
        XCTAssertNil(m.message)

        let again = model()
        await load(again)
        XCTAssertNil(again.message, "dismissed on this night")

        let otherUser = model()
        await load(otherUser, user: "someone-else")
        XCTAssertNotNil(otherUser.message, "another account on this phone still sees it")

        let otherNight = ShareNudgeModel(nightId: "44444444-4444-4444-8444-444444444444",
                                         store: ShareNudgeStore(defaults: defaults))
        await load(otherNight)
        XCTAssertNotNil(otherNight.message, "another night still shows it")
    }

    func testMakePublicHidesThePromptAndSendsThisNight() async {
        let m = model()
        await load(m)
        var sent: [String] = []
        await m.makePublic { sent.append($0) }
        XCTAssertEqual(sent, [copy])
        XCTAssertNil(m.message)
        XCTAssertNil(m.error)
        XCTAssertFalse(m.saving)
    }

    func testMakePublicFailureKeepsThePromptWithAReason() async {
        let m = model()
        await load(m)
        await m.makePublic { _ in throw URLError(.timedOut) }
        XCTAssertNotNil(m.message)
        XCTAssertEqual(m.error, "Couldn't make it public. Try again.")
        XCTAssertFalse(m.saving)
        XCTAssertFalse(ShareNudgeStore(defaults: defaults).isDismissed(userId: "me", nightId: copy),
                       "a failed save isn't a dismissal")
    }
}
