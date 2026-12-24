import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// lore://night/<id>: holding the link, loading the night, and what the screen shows and shares.
/// Offline: every request is answered from memory by `StubNetwork`.
@MainActor
final class NightViewTests: XCTestCase {

    private var session: TestSession!
    private let nightId = "0de00000-0000-4000-8000-000000000001"
    private let owner = "0de00000-0000-4000-8000-0000000000a1"
    private let sam = "0de00000-0000-4000-8000-0000000000b1"
    private let leo = "0de00000-0000-4000-8000-0000000000b2"

    override func setUp() async throws {
        // Clears sb.blocked too.
        session = .signedIn(owner, access: "access", refresh: "refresh", username: nil)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    // MARK: Fixtures

    private func nightsJSON(visibility: String = "public") -> String {
        """
        [{"id":"\(nightId)","user_id":"\(owner)","title":"Dumplings, then dancing","person":"",
          "date":"2026-12-11","score":9.1,"created_at":"2026-12-12T03:00:00Z","visibility":"\(visibility)",
          "stops":[
            {"id":"s2","name":"Corner Bar","category":"Drinks","subtype":null,"area":"East Village","highlight":true,
             "sort_order":1,"time_minutes":1290,"latitude":40.72912,"longitude":-73.98765,"place_kind":"venue"},
            {"id":"s1","name":"Sam's apartment","category":"Other","subtype":null,"area":"Bed-Stuy","highlight":false,
             "sort_order":0,"time_minutes":1140,"latitude":null,"longitude":null,"place_kind":"private"}],
          "night_tags":[{"tagged_user_id":"\(sam)"},{"tagged_user_id":"\(sam)"},{"tagged_user_id":"\(leo)"}]}]
        """
    }

    private var profilesJSON: String {
        """
        [{"id":"\(owner)","username":"maya_b","display_name":"Maya Fields","avatar_url":null},
         {"id":"\(sam)","username":"sam.k","display_name":"Sam Kowalski","avatar_url":null},
         {"id":"\(leo)","username":"leo_99","display_name":null,"avatar_url":null}]
        """
    }

    private let stranger = "0de00000-0000-4000-8000-0000000000c9"
    private let nia = "0de00000-0000-4000-8000-0000000000b3"

    /// `public_night` for someone not tagged and not following. Sam's account is private, Leo has
    /// no display name, and Nia's row doesn't say whether she is private.
    private let publicJSON = """
        {"id":"0de00000-0000-4000-8000-000000000001","user_id":"0de00000-0000-4000-8000-0000000000a1",
         "title":"maya_b's Friday night","date":"2026-12-11",
         "stops":[
           {"name":"Corner Bar","category":"Drinks","sort_order":1,"time_minutes":1290,"place_kind":"venue"},
           {"name":"Sam's apartment","category":"Other","sort_order":0,"time_minutes":1140,"place_kind":"private"}],
         "people":[
           {"id":"0de00000-0000-4000-8000-0000000000a1","username":"maya_b","display_name":"Maya Fields","is_private":false},
           {"id":"0de00000-0000-4000-8000-0000000000b1","username":"sam.k","display_name":"Sam Kowalski","is_private":true},
           {"id":"0de00000-0000-4000-8000-0000000000b2","username":"leo_99","display_name":null,"is_private":false},
           {"id":"0de00000-0000-4000-8000-0000000000b3","username":"nia.b","display_name":"Nia"}]}
        """

    private static let noSuchFunction = #"{"code":"PGRST202","message":"Could not find the function"}"#

    /// `nights` answers with `nights`; `public_night` with `publicNight`, or as a server without
    /// the function when it's nil; `friend_profile` says whether each account is private (Sam's
    /// is), or isn't there at all when `privacyKnown` is false.
    private func serve(_ nights: String, publicNight: String? = nil, privacyKnown: Bool = true) {
        let profiles = profilesJSON
        let privateIds: Set<String> = [sam]
        let missing = Self.noSuchFunction
        StubNetwork.start { request in
            switch request.url?.path {
            case "/rest/v1/nights": return (200, nights)
            case "/rest/v1/public_profiles": return (200, profiles)
            case "/rest/v1/rpc/public_night": return publicNight.map { (200, $0) } ?? (404, missing)
            case "/rest/v1/rpc/friend_profile":
                guard privacyKnown, let id = Self.body(of: request)?["p_user_id"] as? String else {
                    return (404, missing)
                }
                return (200, #"[{"id":"\#(id)","username":"x","is_private":\#(privateIds.contains(id))}]"#)
            default: return (404, "")
            }
        }
    }

    nonisolated private static func body(of rq: URLRequest) -> [String: Any]? {
        var data = rq.httpBody
        if data == nil, let stream = rq.httpBodyStream {
            stream.open()
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&chunk, maxLength: chunk.count)
                if n <= 0 { break }
                buffer.append(chunk, count: n)
            }
            stream.close()
            data = buffer
        }
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// Signed in as someone who isn't tagged and doesn't follow the owner: `nights` returns no
    /// rows, so the app asks `public_night`.
    private func publicNight(_ json: String? = nil) async throws -> LinkedNight {
        session.signIn(stranger, access: "access", refresh: "refresh", username: nil)
        serve("[]", publicNight: json ?? publicJSON)
        let night = try await SupabaseAPI.shared.fetchLinkedNight(id: nightId)
        return try XCTUnwrap(night)
    }

    private func loadedNight(visibility: String = "public") async throws -> LinkedNight {
        serve(nightsJSON(visibility: visibility))
        let night = try await SupabaseAPI.shared.fetchLinkedNight(id: nightId)
        return try XCTUnwrap(night)
    }

    // MARK: Holding the link

    func testANightLinkIsHeldUntilItCanOpen() {
        let auth = AuthModel()
        auth.holdLink(URL(string: "lore://night/\(nightId)")!)
        XCTAssertEqual(auth.pendingNightId, nightId)
        XCTAssertEqual(auth.pendingInviteCode, "", "A night link is not an invite code")
    }

    func testANightLinkWithACodeHoldsBoth() {
        let auth = AuthModel()
        // A code is held for whoever signs up, so this is a signed-out phone (setUp signs in).
        auth.isLoggedIn = false
        auth.holdLink(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=\(nightId)&code=abc123")!)
        XCTAssertEqual(auth.pendingNightId, nightId)
        XCTAssertEqual(auth.pendingInviteCode, "ABC123")
    }

    func testOtherLinksLeaveAHeldNightAlone() {
        let auth = AuthModel()
        // Same as above: invite codes are only held while signed out.
        auth.isLoggedIn = false
        auth.holdLink(URL(string: "lore://night/\(nightId)")!)
        auth.holdLink(URL(string: "lore://invite/ABC123")!)
        auth.holdLink(URL(string: "lore://night/nope")!)
        XCTAssertEqual(auth.pendingNightId, nightId)
        XCTAssertEqual(auth.pendingInviteCode, "ABC123")
    }

    func testLoginSaysANightIsWaiting() {
        XCTAssertEqual(LoginView.subtitle(.signIn, nightHeld: true), "Log in to see that night.")
        XCTAssertEqual(LoginView.subtitle(.signUp, nightHeld: true), "Sign up to see that night.")
        XCTAssertEqual(LoginView.subtitle(.signIn, nightHeld: false), "Welcome back.")
        XCTAssertEqual(LoginView.subtitle(.signUp, nightHeld: false), "Create your account.")
        XCTAssertEqual(LoginView.subtitle(.signIn, nightHeld: false, planHeld: true), "Log in to open that plan.")
        XCTAssertEqual(LoginView.subtitle(.signUp, nightHeld: false, planHeld: true), "Sign up to open that plan.")
    }

    // MARK: Loading

    func testLoadsTheNightWithStopsInOrder() async throws {
        let night = try await loadedNight()
        XCTAssertEqual(night.title, "Dumplings, then dancing")
        XCTAssertEqual(night.stops.map(\.name), ["Sam's apartment", "Corner Bar"])
        XCTAssertEqual(night.stops.map(\.timeMinutes), [1140, 1290])
        XCTAssertFalse(night.isPrivate)
    }

    /// The whole night lists everyone, its owner as one of them: first names, and the username
    /// for someone with no display name (Leo), never left out.
    func testEveryoneIsListedByFirstNameOrUsername() async throws {
        let night = try await loadedNight()
        func list(_ viewer: String?) -> String? { NightLink.list(night.names(viewerId: viewer)) }
        XCTAssertEqual(list(nil), "Maya, Sam and leo_99")
        XCTAssertEqual(list(owner.uppercased()), "You, Sam and leo_99")
        XCTAssertEqual(list(leo), "Maya, Sam and You")
    }

    /// The server answers a private, blocked, unfollowed or missing night the same way: no rows.
    func testANightTheServerWontShowIsNotAvailable() async {
        serve("[]")
        let model = NightViewModel(nightId: nightId)
        await model.load()
        XCTAssertEqual(model.state, .notAvailable)
    }

    func testABlockedOwnersNightIsNotAvailable() async {
        UserDefaults.standard.set([owner], forKey: "sb.blocked")
        serve(nightsJSON())
        let model = NightViewModel(nightId: nightId)
        await model.load()
        XCTAssertEqual(model.state, .notAvailable, "The same state as a night that doesn't exist")
    }

    func testABlockedPersonIsNotListedOrShared() async throws {
        UserDefaults.standard.set([sam], forKey: "sb.blocked")
        let night = try await loadedNight()
        XCTAssertEqual(night.names(viewerId: nil), NightLink.People(names: ["Maya", "leo_99"], others: 0))
        let link = try XCTUnwrap(night.shareURL(viewerId: owner, blockedIds: [])).absoluteString
        XCTAssertTrue(link.contains("with=Maya&with=leo_99&stop="), link)
        XCTAssertFalse(link.contains("others="), "A blocked person isn't counted either")
    }

    func testNoAnswerCanBeRetried() async {
        StubNetwork.start { _ in (503, "") }
        let model = NightViewModel(nightId: nightId)
        await model.load()
        XCTAssertEqual(model.state, .failed)
        serve(nightsJSON())
        await model.load()
        guard case .loaded = model.state else { return XCTFail("\(model.state)") }
    }

    func testTheMessageNeverSaysWhy() {
        let text = NightView.notAvailableMessage.lowercased()
        for word in ["private", "block", "delete", "exist", "follow", "permission"] {
            XCTAssertFalse(text.contains(word), word)
        }
    }

    // MARK: Sharing

    func testTheOwnersLink() async throws {
        let url = try await loadedNight().shareURL(viewerId: owner, blockedIds: [])
        XCTAssertEqual(url?.absoluteString,
                       "https://loreapplication.github.io/Lore/invite.html?night=\(nightId)"
                       + "#title=Dumplings%2C%20then%20dancing&when=2026-12-11&with=Maya&with=leo_99&others=1"
                       + "&stop=A%20private%20place~19:00&stop=Corner%20Bar~21:30~40.7291,-73.9877")
    }

    /// Sam's account is private: the link counts him and never carries his name.
    func testTheLinkNeverNamesAPrivateAccount() async throws {
        let night = try await loadedNight()
        let link = try XCTUnwrap(night.shareURL(viewerId: owner, blockedIds: [])).absoluteString
        for word in ["Sam", "sam.k", "Kowalski"] {
            XCTAssertFalse(link.contains(word), word)
        }
    }

    /// If the server can't say who is private, nobody is named in the link.
    func testWhenPrivacyCantBeCheckedNobodyIsNamedInTheLink() async throws {
        serve(nightsJSON(), privacyKnown: false)
        let found = try await SupabaseAPI.shared.fetchLinkedNight(id: nightId)
        let night = try XCTUnwrap(found)
        let link = try XCTUnwrap(night.shareURL(viewerId: owner, blockedIds: [])).absoluteString
        XCTAssertFalse(link.contains("with="), link)
        XCTAssertTrue(link.contains("others=3"), link)
    }

    /// Only the owner shares, so only the owner's phone asks who is private.
    func testOnlyTheOwnerLooksUpWhoIsPrivate() async throws {
        session.signIn(sam, access: "access", refresh: "refresh", username: nil)
        _ = try await loadedNight()
        XCTAssertFalse(StubNetwork.requests.contains { $0.path == "/rest/v1/rpc/friend_profile" })
    }

    func testOnlyTheOwnerCanShare() async throws {
        let night = try await loadedNight()
        XCTAssertNil(night.shareURL(viewerId: sam, blockedIds: []))
        XCTAssertNil(night.shareURL(viewerId: nil, blockedIds: []))
    }

    func testAPrivateNightOpensForItsOwnerButHasNoLink() async throws {
        let night = try await loadedNight(visibility: "private")
        XCTAssertTrue(night.isPrivate)
        XCTAssertNil(night.shareURL(viewerId: owner, blockedIds: []))
    }

    func testANightWithUnknownVisibilityHasNoLink() {
        let row = SBNight(id: nightId, userId: owner, title: "Dumplings", person: "", date: "2026-12-11", score: nil,
                          createdAt: "", stops: nil, users: nil, nightPhotos: nil, nightTags: nil)
        XCTAssertNil(LinkedNight(night: row, taggedIds: [], profiles: [:]).shareURL(viewerId: owner, blockedIds: []))
    }

    /// The link is made from the night as it is now, not as it was when the screen opened.
    func testANightMadePrivateSinceItOpenedIsNotShared() async throws {
        let before = try await loadedNight()
        let after = try await loadedNight(visibility: "private")
        let model = NightViewModel(nightId: nightId, state: .loaded(before), fetch: { _ in after })
        let url = await model.makeShareURL(viewerId: owner, blockedIds: [])
        XCTAssertNil(url)
        XCTAssertNotNil(model.shareError)
        XCTAssertEqual(model.state, .loaded(after))
    }

    func testALinkIsNotMadeFromAnOldCopyWhenTheServerDoesNotAnswer() async throws {
        let night = try await loadedNight()
        let model = NightViewModel(nightId: nightId, state: .loaded(night), fetch: { _ in throw URLError(.notConnectedToInternet) })
        let url = await model.makeShareURL(viewerId: owner, blockedIds: [])
        XCTAssertNil(url)
        XCTAssertEqual(model.shareError, "Couldn't make the link. Try again.")
        XCTAssertFalse(model.sharing)
    }

    /// Deleted on another phone while it was open here: the night goes, not "Try again", and its
    /// owner is told they deleted it rather than to ask a friend about it.
    func testYourNightDeletedSinceItOpenedSaysYouDeletedIt() async throws {
        let night = try await loadedNight()
        let model = NightViewModel(nightId: nightId, state: .loaded(night), fetch: { _ in nil })
        let url = await model.makeShareURL(viewerId: owner, blockedIds: [])
        XCTAssertNil(url)
        XCTAssertNil(model.shareError)
        XCTAssertEqual(model.state, .deleted)
        XCTAssertFalse(model.sharing)
    }

    /// Anyone but the owner gets the one message that never says why.
    func testSomeoneElsesNightGoneSinceItOpenedIsNotAvailable() async throws {
        let night = try await loadedNight()
        let model = NightViewModel(nightId: nightId, state: .loaded(night), fetch: { _ in nil })
        _ = await model.makeShareURL(viewerId: sam, blockedIds: [])
        XCTAssertEqual(model.state, .notAvailable)
        let signedOut = NightViewModel(nightId: nightId, state: .loaded(night), fetch: { _ in nil })
        _ = await signedOut.makeShareURL(viewerId: nil, blockedIds: [])
        XCTAssertEqual(signedOut.state, .notAvailable)
    }

    /// Loading by id never says deleted, even for its owner: the load can't tell a deleted night
    /// from one that was never there.
    func testLoadingAMissingNightIsNeverDeleted() async {
        serve("[]")
        let model = NightViewModel(nightId: nightId)
        await model.load()
        XCTAssertNotEqual(model.state, .deleted)
    }

    // MARK: The public version (option B, Ben, Dec 15)

    /// Signed in, not tagged, not following: the same as the public page. Title (without the
    /// owner's username), date, stops in order with times, a private place by that name only.
    func testSomeoneNotTaggedOrFollowingGetsThePublicVersion() async throws {
        let night = try await publicNight()
        XCTAssertEqual(night.access, .publicOnly)
        XCTAssertEqual(night.title, "Friday night")
        XCTAssertEqual(night.date, "2026-12-11")
        XCTAssertEqual(night.stops.map(\.name), ["A private place", "Corner Bar"])
        XCTAssertEqual(night.stops.map(\.timeMinutes), [1140, 1290])
        XCTAssertEqual(night.stops.map(\.category), [.other, .drinks])
    }

    /// No ratings, takes or photos: nothing on a stop but its name, time and icon.
    func testThePublicVersionHasNoHighlightAreaOrPlace() async throws {
        for stop in try await publicNight().stops {
            XCTAssertFalse(stop.highlight)
            XCTAssertNil(stop.area)
            XCTAssertNil(stop.latitude)
            XCTAssertNil(stop.longitude)
        }
    }

    /// Public accounts by first name (or username), private ones counted. Nia's row doesn't say,
    /// so she counts as private. Maya is one of the people, not marked as the owner.
    func testThePublicVersionCountsPrivatePeople() async throws {
        let night = try await publicNight()
        let people = night.publicPeople(blockedIds: [])
        XCTAssertEqual(people, NightLink.People(names: ["Maya", "leo_99"], others: 2))
        XCTAssertEqual(NightLink.withLine(people), "With Maya, leo_99 and 2 others")
    }

    func testThePublicVersionLeavesOutPeopleYouBlocked() async throws {
        UserDefaults.standard.set([leo], forKey: "sb.blocked")
        let night = try await publicNight()
        XCTAssertEqual(night.publicPeople(blockedIds: []), NightLink.People(names: ["Maya"], others: 2))
    }

    func testThePublicVersionHasNoShareLinkEvenForItsOwner() async throws {
        let night = try await publicNight()
        XCTAssertNil(night.shareURL(viewerId: owner, blockedIds: []))
        XCTAssertNil(night.shareURL(viewerId: stranger, blockedIds: []))
    }

    /// Private, blocked, deleted: `public_night` returns null, and that is "not available".
    /// So is a server that doesn't have `public_night` yet.
    func testPrivateBlockedOrDeletedNightsAreStillNotAvailable() async {
        session.signIn(stranger, access: "access", refresh: "refresh", username: nil)
        let answers: [String?] = ["null", "", "[]", nil]
        for answer in answers {
            serve("[]", publicNight: answer)
            let model = NightViewModel(nightId: nightId)
            await model.load()
            XCTAssertEqual(model.state, .notAvailable, answer ?? "no public_night")
        }
    }

    func testAPublicNightBySomeoneYouBlockedIsNotAvailable() async {
        session.signIn(stranger, access: "access", refresh: "refresh", username: nil)
        UserDefaults.standard.set([owner], forKey: "sb.blocked")
        serve("[]", publicNight: publicJSON)
        let model = NightViewModel(nightId: nightId)
        await model.load()
        XCTAssertEqual(model.state, .notAvailable)
    }

    func testANightWithAnotherIdIsNotShown() async {
        session.signIn(stranger, access: "access", refresh: "refresh", username: nil)
        serve("[]", publicNight: publicJSON.replacingOccurrences(of: "000000000001\",\"user_id",
                                                                 with: "000000000009\",\"user_id"))
        let model = NightViewModel(nightId: nightId)
        await model.load()
        XCTAssertEqual(model.state, .notAvailable)
    }

    /// Following from the public version opens the whole night.
    func testFollowingFromThePublicVersionOpensTheWholeNight() async throws {
        let before = try await publicNight()
        session.signIn(owner, access: "access", refresh: "refresh", username: nil)
        let after = try await loadedNight()
        var followed: [String] = []
        let model = NightViewModel(nightId: nightId, state: .loaded(before), fetch: { _ in after },
                                   follow: { followed.append($0); return .following })
        await model.followOwner()
        XCTAssertEqual(followed, [owner])
        XCTAssertEqual(model.followState, .following)
        XCTAssertEqual(model.state, .loaded(after))
    }

    /// A private account takes a request: the public version stays, saying Requested.
    func testAFollowRequestKeepsThePublicVersion() async throws {
        let night = try await publicNight()
        let model = NightViewModel(nightId: nightId, state: .loaded(night), fetch: { _ in XCTFail(); return nil },
                                   follow: { _ in .requested })
        await model.followOwner()
        XCTAssertEqual(model.followState, .requested)
        XCTAssertEqual(model.state, .loaded(night))
        XCTAssertEqual(NightView.followTitle(night.owner, state: model.followState), "Requested")
    }

    func testAFollowThatFailsSaysSoAndCanBeTriedAgain() async throws {
        let night = try await publicNight()
        let model = NightViewModel(nightId: nightId, state: .loaded(night),
                                   follow: { _ in throw URLError(.notConnectedToInternet) })
        await model.followOwner()
        XCTAssertEqual(model.followError, "No connection. Try again.")
        XCTAssertEqual(model.followState, .none)
        XCTAssertFalse(model.followBusy)
    }

    /// The whole night has no Follow button: only the public version follows.
    func testOnlyThePublicVersionFollows() async throws {
        let night = try await loadedNight()
        var called = false
        let model = NightViewModel(nightId: nightId, state: .loaded(night), follow: { _ in called = true; return .following })
        await model.followOwner()
        XCTAssertFalse(called)
    }

    /// The button names a public account, and never a private one.
    func testTheFollowButton() {
        let maya = NightLink.Person(id: owner, displayName: "Maya Fields", username: "maya_b", isPrivate: false)
        let hidden = NightLink.Person(id: owner, displayName: "Maya Fields", username: "maya_b", isPrivate: true)
        let noName = NightLink.Person(id: owner, displayName: nil, username: "maya_b", isPrivate: false)
        XCTAssertEqual(NightView.followTitle(maya, state: .none), "Follow Maya")
        XCTAssertEqual(NightView.followTitle(hidden, state: .none), "Follow")
        XCTAssertEqual(NightView.followTitle(noName, state: .none), "Follow maya_b")
        XCTAssertEqual(NightView.followTitle(maya, state: .following), "Following")
    }

    func testTheShareNoteSaysPrivateAccountsAreCounted() {
        XCTAssertTrue(NightView.shareNote.contains("private accounts are counted, not named"))
    }

    // MARK: What the page's sky says

    /// Whose night it was, then who with: "You" and "you" for the person looking.
    func testTheWholeNightSaysWhoseItWasAndWhoWith() async throws {
        let night = try await loadedNight()
        let mine = night.whoLine(viewerId: owner, blockedIds: [])
        XCTAssertEqual(mine.who, "You")
        XCTAssertEqual(mine.with, "with Sam and leo_99")
        let sams = night.whoLine(viewerId: sam.uppercased(), blockedIds: [])
        XCTAssertEqual(sams.who, "Maya")
        XCTAssertEqual(sams.with, "with you and leo_99")
    }

    /// The public version counts private people and never says whose night it was.
    func testThePublicVersionsWhoLineIsTheOneItAlwaysHad() async throws {
        let night = try await publicNight()
        let line = night.whoLine(viewerId: stranger, blockedIds: [])
        XCTAssertEqual(line.who, "")
        XCTAssertEqual(line.with, "With Maya, leo_99 and 2 others")
        XCTAssertNil(night.ownerPhotoURL)
    }

    /// The whole night's sky is over its last real place; the public version's says nothing about where.
    func testOnlyTheWholeNightHasItsRealSky() async throws {
        let whole = try await loadedNight()
        XCTAssertEqual(whole.skyMoment?.stopName, "Corner Bar")
        XCTAssertTrue(whole.dateLine.hasSuffix("East Village"), whole.dateLine)
        let shared = try await publicNight()
        XCTAssertNil(shared.skyMoment)
        XCTAssertFalse(shared.dateLine.isEmpty)
        XCTAssertFalse(shared.dateLine.contains("·"), shared.dateLine)
    }

    /// The timeline has a night's stops in order. Someone's place has nothing to open.
    func testTheTimelinesStops() async throws {
        let whole = try await loadedNight().stopRows
        XCTAssertEqual(whole.map(\.name), ["Sam's apartment", "Corner Bar"])
        XCTAssertEqual(whole.map(\.isPrivate), [true, false])
        XCTAssertEqual(whole.map(\.isHighlight), [false, true])
        let shared = try await publicNight().stopRows
        XCTAssertEqual(shared.map(\.name), ["A private place", "Corner Bar"])
        XCTAssertEqual(shared.map(\.time), ["7 PM", "9:30 PM"])
        XCTAssertEqual(shared.map(\.isHighlight), [false, false])
        XCTAssertEqual(shared.compactMap(\.area), [])
    }

    // MARK: Layout

    /// At the largest text a starred one-word name broke mid-word ("West-" / "light") because the
    /// star took width from the name. Given just the room for the name, the name stays on one line
    /// and only the small star wraps: shorter than two lines of the name.
    func testTheStarNeverBreaksAStarredNameAtTheLargestText() {
        let size = DynamicTypeSize.accessibility5
        func fit(_ name: String, _ highlight: Bool, width: CGFloat) -> CGSize {
            XLLayoutProbe.fittingSize(NightStopName(name: name, highlight: highlight), width: width, size: size)
        }
        _ = fit("Westlight", false, width: 2000) // warm up the fonts
        let plain = fit("Westlight", false, width: 2000)
        let twoLines = fit("Westlight Westlight", false, width: plain.width + 1).height
        XCTAssertGreaterThan(twoLines, plain.height * 1.5, "the two-word name should wrap at this width")
        XCTAssertLessThan(fit("Westlight", true, width: plain.width + 1).height, twoLines,
                          "the starred name broke across two lines")
    }

    /// At the largest text the screen scrolls down and never sideways.
    func testLargestTextFitsThePhonesWidth() async throws {
        let night = try await loadedNight()
        let shared = try await publicNight()
        for state in [NightViewModel.State.loaded(night), .loaded(shared), .notAvailable, .deleted, .failed] {
            let model = NightViewModel(nightId: nightId, state: state)
            let view = NightView(model: model, viewerId: owner)
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(view, size: .accessibility5).first)
            XCTAssertEqual(main.frame.width, XLLayoutProbe.phone.width, accuracy: 1)
            XCTAssertGreaterThan(main.contentHeight, 100)
        }
    }
}
