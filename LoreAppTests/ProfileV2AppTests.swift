import XCTest
import LoreCore
@testable import LoreApp

/// Profile v2 (behind `LaunchFlags.profileV2`) on the app side: reading `circle` as the server
/// sends it (supabase/migrations/20261216190000_circle.sql, PR #299), the People tab never
/// showing an error when the function is missing, and the labels the web and the list read out.
/// Offline: the circle loader is handed its fetch, nothing goes to Supabase.
@MainActor
final class ProfileV2AppTests: XCTestCase {

    /// `circle(p_user)`'s reply, as the migration builds it.
    static let circleFixture = """
    {
      "user_id": "0de00000-0000-4000-8000-0000000000a0",
      "members": [
        {"user_id": "0de00000-0000-4000-8000-0000000000a1", "username": "dante.r",
         "display_name": "Dante Russo", "avatar_url": null, "nights_together": 7, "weight": 11,
         "last_night_at": "2026-12-12", "is_mutual": true},
        {"user_id": "0de00000-0000-4000-8000-0000000000a2", "username": "pisellino_fan",
         "display_name": null, "avatar_url": "https://example.invalid/a.jpg", "nights_together": 2,
         "weight": 2, "last_night_at": "2026-03-01", "is_mutual": false}
      ],
      "edges": [{"a": "0de00000-0000-4000-8000-0000000000a1", "b": "0de00000-0000-4000-8000-0000000000a2",
                 "nights_together": 2}],
      "private_count": 1
    }
    """

    func testDecodesTheServersCircle() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(Self.circleFixture.utf8)))
        XCTAssertEqual(payload.members.count, 2)
        let dante = payload.members[0]
        XCTAssertEqual(dante.shownName, "Dante Russo")
        XCTAssertEqual(dante.nightsTogether, 7)
        XCTAssertEqual(dante.weight, 11)
        XCTAssertEqual(dante.lastNightAt, "2026-12-12")
        XCTAssertTrue(dante.isMutual)
        XCTAssertNil(dante.avatarUrl)
        XCTAssertEqual(payload.members[1].shownName, "pisellino_fan")
        XCTAssertEqual(payload.members[1].avatarUrl, "https://example.invalid/a.jpg")
        XCTAssertEqual(payload.edges.count, 1)
        XCTAssertEqual(payload.privateCount, 1)
    }

    /// The whole result is SQL null when there's nothing the caller may see: nothing to show.
    func testNullResultIsNothingToShow() {
        XCTAssertNil(circlePayload(fromRPCBody: Data("null".utf8)))
    }

    /// Empty arrays and no private people: an empty circle, not a failure.
    func testEmptyArrays() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(
            #"{"user_id": "0de00000-0000-4000-8000-0000000000a0", "members": [], "edges": [], "private_count": 0}"#.utf8)))
        XCTAssertTrue(payload.isEmpty)
        XCTAssertEqual(payload.members, [])
        XCTAssertEqual(payload.edges, [])
    }

    /// Optional fields left out (and unknown ones added) still read.
    func testMissingOptionalFields() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(#"""
        {"members": [{"user_id": "0de00000-0000-4000-8000-0000000000a1", "username": "dante.r",
                      "nights_together": 3, "weight": 4, "brand_new_field": 1}]}
        """#.utf8)))
        let member = try XCTUnwrap(payload.members.first)
        XCTAssertNil(member.displayName)
        XCTAssertNil(member.avatarUrl)
        XCTAssertNil(member.lastNightAt)
        XCTAssertFalse(member.isMutual)
        XCTAssertEqual(member.nightsTogether, 3)
        XCTAssertEqual(payload.edges, [])
        XCTAssertEqual(payload.privateCount, 0)
        XCTAssertNil(payload.userId)
    }

    // MARK: Loading

    private struct NotThere: Error {}

    /// The function isn't on the server yet (or there's no connection): the People tab is just
    /// empty, loaded, and nothing says it failed.
    func testCircleLoadFailureIsAnEmptyCircle() async {
        let model = CircleModel(userId: "0de00000-0000-4000-8000-0000000000a0", fetch: { _ in throw NotThere() })
        XCTAssertFalse(model.loaded)
        await model.load()
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.circle, .empty)
    }

    func testCircleNullIsAnEmptyCircle() async {
        let model = CircleModel(userId: "0de00000-0000-4000-8000-0000000000a0", fetch: { _ in nil })
        await model.load()
        XCTAssertTrue(model.loaded)
        XCTAssertTrue(model.circle.isEmpty)
    }

    func testCircleLoadKeepsWhatTheWebDraws() async throws {
        let owner = "0de00000-0000-4000-8000-0000000000a0"
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(Self.circleFixture.utf8)))
        var asked: [String] = []
        let model = CircleModel(userId: owner, fetch: { id in
            asked.append(id)
            return CirclePayload(userId: owner,
                                 members: payload.members + [CircleMember(userId: owner, username: "me",
                                                                          nightsTogether: 99, weight: 99)],
                                 edges: payload.edges, privateCount: payload.privateCount)
        })
        await model.load()
        XCTAssertEqual(asked, [owner])
        // The profile's own person is never one of their circle.
        XCTAssertEqual(model.circle.members.map(\.username), ["dante.r", "pisellino_fan"])
        XCTAssertEqual(model.circle.privateCount, 1)
    }

    func testFixtureCircleNeverLoads() async {
        var calls = 0
        let model = CircleModel(userId: "x", fixture: .empty, fetch: { _ in calls += 1; return nil })
        XCTAssertTrue(model.loaded)
        await model.load()
        XCTAssertEqual(calls, 0)
    }

    // MARK: Labels

    // MARK: You, in someone else's circle

    private static let me = "0de00000-0000-4000-8000-0000000000b9"

    /// The server can send the signed-in person as a member of someone else's circle. They stay
    /// in it (the profile's own person never does).
    func testCallerStaysInSomeoneElsesCircle() async throws {
        let owner = "0de00000-0000-4000-8000-0000000000a0"
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(Self.circleFixture.utf8)))
        let you = CircleMember(userId: Self.me, username: "me", nightsTogether: 4, weight: 6, isMutual: true)
        let model = CircleModel(userId: owner, fetch: { _ in
            CirclePayload(userId: owner, members: payload.members + [you], edges: payload.edges,
                          privateCount: payload.privateCount)
        })
        await model.load()
        XCTAssertEqual(model.circle.members.map(\.username), ["dante.r", "me", "pisellino_fan"])
    }

    /// "You", with your own photo and initial.
    func testCallerShowsAsYouWithTheirOwnPhoto() {
        let you = CircleMember(userId: Self.me.uppercased(), username: "riley", displayName: "Riley Park",
                               avatarUrl: "https://example.invalid/server.jpg", nightsTogether: 4, weight: 6)
        let shown = CircleMemberDisplay(member: you, myId: Self.me, isOwnCircle: false,
                                        myAvatarURL: "https://example.invalid/mine.jpg", myInitial: "r")
        XCTAssertTrue(shown.isMe)
        XCTAssertEqual(shown.name, "You")
        XCTAssertEqual(shown.label, "You")
        XCTAssertEqual(shown.avatarURL, "https://example.invalid/mine.jpg")
        XCTAssertEqual(shown.initial, "R")
        XCTAssertEqual(shown.accessibilityLabel, "You, 4 nights together")
        // Your photo not loaded yet: the server's photo of you.
        XCTAssertEqual(CircleMemberDisplay(member: you, myId: Self.me, isOwnCircle: false).avatarURL,
                       "https://example.invalid/server.jpg")
    }

    /// A tap on "You" goes to your own Profile tab; a tap on anyone else pushes their profile.
    func testTappingYouShowsYourOwnProfile() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(Self.circleFixture.utf8)))
        let you = CircleMember(userId: Self.me, username: "me", nightsTogether: 4, weight: 6)
        XCTAssertEqual(CircleMemberDisplay(member: you, myId: Self.me, isOwnCircle: false).tap, .showOwnProfile)
        XCTAssertEqual(CircleMemberDisplay(member: payload.members[0], myId: Self.me, isOwnCircle: false).tap,
                       .pushProfile)
        // Signed out (no id): nobody is you.
        XCTAssertEqual(CircleMemberDisplay(member: you, myId: nil, isOwnCircle: false).tap, .pushProfile)
    }

    /// The switch RootView and your Profile listen for.
    func testOwnProfileRouterCarriesAFreshRequest() {
        let router = OwnProfileRouter()
        XCTAssertNil(router.request)
        let first = OwnProfileRouter.Request(), second = OwnProfileRouter.Request()
        XCTAssertNotEqual(first, second)
        router.request = first
        XCTAssertEqual(router.request, first)
    }

    /// You are never marked mutual, even if the server says so; nor is anyone on your own circle.
    func testMutualRules() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(Self.circleFixture.utf8)))
        let dante = payload.members[0]   // is_mutual: true
        let onTheirs = CircleMemberDisplay(member: dante, myId: Self.me, isOwnCircle: false)
        XCTAssertTrue(onTheirs.showsMutual)
        XCTAssertEqual(onTheirs.accessibilityLabel, "Dante Russo, 7 nights together, mutual")
        let onMine = CircleMemberDisplay(member: dante, myId: Self.me, isOwnCircle: true)
        XCTAssertFalse(onMine.showsMutual)
        XCTAssertEqual(onMine.accessibilityLabel, "Dante Russo, 7 nights together")
        let you = CircleMember(userId: Self.me, username: "me", nightsTogether: 4, weight: 6, isMutual: true)
        XCTAssertFalse(CircleMemberDisplay(member: you, myId: Self.me, isOwnCircle: false).showsMutual)
    }

    func testCrumbNames() {
        XCTAssertEqual(profileCrumbName(FriendRef(id: "1", username: "dante.r", displayName: "Dante Russo")), "Dante")
        XCTAssertEqual(profileCrumbName(FriendRef(id: "1", username: "dante.r", displayName: "")), "dante.r")
        XCTAssertEqual(profileCrumbName(FriendRef(id: "1")), "Profile")
    }

    func testMemberOpensAsAFriendRef() throws {
        let payload = try XCTUnwrap(circlePayload(fromRPCBody: Data(Self.circleFixture.utf8)))
        let ref = FriendRef(payload.members[1])
        XCTAssertEqual(ref.id, "0de00000-0000-4000-8000-0000000000a2")
        XCTAssertEqual(ref.username, "pisellino_fan")
        XCTAssertNil(ref.displayName)
        XCTAssertEqual(ref.avatarURL, "https://example.invalid/a.jpg")
    }

    func testNightBriefsDecodeTolerantly() throws {
        let rows = try JSONDecoder().decode([SBNightBrief].self, from: Data(#"""
        [{"id": "n1", "user_id": "u1", "title": "WV Holiday Bar Crawl", "date": "2026-12-12"},
         {"id": "n2", "title": null, "date": null}]
        """#.utf8))
        XCTAssertEqual(rows[0], SBNightBrief(id: "n1", userId: "u1", title: "WV Holiday Bar Crawl", date: "2026-12-12"))
        XCTAssertEqual(rows[1], SBNightBrief(id: "n2", userId: nil, title: "", date: ""))
    }

    /// On for the launch build (Noah, Dec 16): Profile and friends' profiles draw v2 because of
    /// the flag, not because of a screenshot fixture (a plain fixture still carries no v2 data).
    func testProfileV2IsOn() {
        XCTAssertTrue(LaunchFlags.profileV2)
        XCTAssertNil(ProfileFixture(displayName: "A", username: "a").v2)
    }

    /// The friend leaderboard lived only on the old Stats tab, so Profile v2 couldn't open it.
    /// The v2 header now puts it directly under Year in review, and the city tile opens its
    /// explainer. City rank reloads when `dbRevision` moves (a night saved, edited, or switched).
    func testProfileV2ShowsTheLeaderboardAndTappableCityRank() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LoreApp/Views/ProfileView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("if unlocks.leaderboard {\n                leaderboardCard"),
                      "Profile v2 lost the friend leaderboard entry")
        let year = try XCTUnwrap(source.range(of: "yearCard(nights)"))
        let board = try XCTUnwrap(source.range(of: "leaderboardCard"))
        XCTAssertLessThan(year.lowerBound, board.lowerBound, "the leaderboard sits under Year in review")
        XCTAssertTrue(source.contains("onTapRank: cityRank == nil ? nil : { showCityRankInfo = true }"))
        XCTAssertTrue(source.contains("OwnTopPercentSheet"))
        XCTAssertTrue(source.contains("cityRankReloadKey"))
        XCTAssertTrue(source.contains("model.dbRevision"))
        XCTAssertFalse(source.contains("statsTab("), "the old Stats tab path is gone")
        XCTAssertFalse(source.contains("showsWeekRecap"))
    }

    /// With the flag on, your profile photo reaches the snapshot that draws "You" in someone
    /// else's circle, so a new photo shows there without a reload.
    func testYourPhotoReachesYouInOtherCircles() {
        let saved = MyNightsSnapshot.shared.avatarURL
        defer { MyNightsSnapshot.shared.avatarURL = saved }
        let profile = ProfileModel()
        profile.avatarUrl = "https://example.invalid/mine-new.jpg"
        XCTAssertEqual(MyNightsSnapshot.shared.avatarURL, "https://example.invalid/mine-new.jpg")
        profile.avatarUrl = nil
        XCTAssertNil(MyNightsSnapshot.shared.avatarURL, "a removed photo falls back to the initial")
    }

    // MARK: Screenshots with the flag on

    /// The older profile screenshot names draw v2 with the same people, and nothing loads.
    func testOlderProfileScreensMapToV2() {
        XCTAssertEqual(ProfileV2Shots.legacyOwnTab("profile-own-scrolled"), .nights)
        XCTAssertEqual(ProfileV2Shots.legacyOwnTab("profile-own-top"), .people)
        XCTAssertFalse(ProfileV2Shots.legacyOwnFixture("profile-own-top").circle.members.isEmpty)
        XCTAssertTrue(ProfileV2Shots.legacyOwnFixture("profile-empty-own").circle.members.isEmpty,
                      "a new account shows the empty circle line")
        XCTAssertNotNil(ProfileV2Shots.legacyFriendFixture("profile-friend").togetherLine)
        XCTAssertNotNil(ProfileV2Shots.legacyFriendFixture("profile-friend-scrolled").togetherLine)
        for name in ["profile-friend-private", "profile-empty-friend"] {
            let fixture = ProfileV2Shots.legacyFriendFixture(name)
            XCTAssertTrue(fixture.circle.members.isEmpty, name)
            XCTAssertNil(fixture.togetherLine, name)
        }
    }

    /// Activity's screenshot rows fill Today, This week and Earlier.
    func testNavScreenshotActivityRowsFillEverySection() {
        let now = Date()
        let sections = ActivityInbox.grouped(ActivityInbox.rows(NavV2Shots.activityEvents(now: now)), now: now)
            .map { $0.section }
        XCTAssertTrue(sections.contains(.earlier))
        XCTAssertTrue(sections.contains(.thisWeek))
        XCTAssertEqual(NavV2Shots.screens, ["nav-feed", "nav-activity", "nav-lists"])
    }
}
