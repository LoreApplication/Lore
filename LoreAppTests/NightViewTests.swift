import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// lore://night/<id>: holding the link, loading the night, and what the screen shows and shares.
/// Offline: every request is answered from memory by `StubNetwork`.
@MainActor
final class NightViewTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private let nightId = "0de00000-0000-4000-8000-000000000001"
    private let owner = "0de00000-0000-4000-8000-0000000000a1"
    private let sam = "0de00000-0000-4000-8000-0000000000b1"
    private let leo = "0de00000-0000-4000-8000-0000000000b2"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(owner, forKey: "sb.uid")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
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

    private func serve(_ nights: String) {
        let profiles = profilesJSON
        StubNetwork.start { request in
            switch request.url?.path {
            case "/rest/v1/nights": return (200, nights)
            case "/rest/v1/public_profiles": return (200, profiles)
            default: return (404, "")
            }
        }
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
        auth.holdLink(URL(string: "https://loreapplication.github.io/Lore/invite.html?night=\(nightId)&code=abc123")!)
        XCTAssertEqual(auth.pendingNightId, nightId)
        XCTAssertEqual(auth.pendingInviteCode, "ABC123")
    }

    func testOtherLinksLeaveAHeldNightAlone() {
        let auth = AuthModel()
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
    }

    // MARK: Loading

    func testLoadsTheNightWithStopsInOrder() async throws {
        let night = try await loadedNight()
        XCTAssertEqual(night.title, "Dumplings, then dancing")
        XCTAssertEqual(night.stops.map(\.name), ["Sam's apartment", "Corner Bar"])
        XCTAssertEqual(night.stops.map(\.timeMinutes), [1140, 1290])
        XCTAssertFalse(night.isPrivate)
    }

    func testPeopleAreFirstNamesOnly() async throws {
        let night = try await loadedNight()
        // Leo has no display name, so he isn't listed: never "leo_99".
        XCTAssertEqual(night.names(viewerId: nil), ["Maya", "Sam"])
        XCTAssertEqual(night.names(viewerId: owner.uppercased()), ["You", "Sam"])
        XCTAssertEqual(night.names(viewerId: leo), ["Maya", "Sam", "You"])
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
        XCTAssertEqual(night.names(viewerId: nil), ["Maya"])
        XCTAssertFalse(night.shareURL(viewerId: owner, blockedIds: [])!.absoluteString.contains("with="))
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
                       + "#title=Dumplings%2C%20then%20dancing&when=2026-12-11&with=Sam"
                       + "&stop=A%20private%20place~19:00&stop=Corner%20Bar~21:30~40.7291,-73.9877")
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
        for state in [NightViewModel.State.loaded(night), .notAvailable, .deleted, .failed] {
            let model = NightViewModel(nightId: nightId, state: state)
            let view = NightView(model: model, viewerId: owner)
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(view, size: .accessibility5).first)
            XCTAssertEqual(main.frame.width, XLLayoutProbe.phone.width, accuracy: 1)
            XCTAssertGreaterThan(main.contentHeight, 100)
        }
    }
}
