import XCTest
@testable import LoreCore

/// Universal Links to the invite page, invites pasted after an App Store install, and the
/// once-only pasteboard check (`InviteLink`, `DeferredInvite`, `RepeatedLinkFilter`).
final class UniversalInviteLinkTests: XCTestCase {

    private let page = "https://loreapplication.github.io/Lore/invite.html"
    private let token = "0123456789abcdef0123456789abcdef"
    private let night = "0de00000-0000-4000-8000-000000000001"

    private func parse(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> InviteLink? {
        guard let url = URL(string: s) else {
            XCTFail("not a URL: \(s)", file: file, line: line)
            return nil
        }
        return InviteLink.parse(url)
    }

    // MARK: Valid links

    func testCodeLink() {
        let link = parse(page + "?code=ab12cd")
        XCTAssertEqual(link, InviteLink(code: "AB12CD", claimToken: nil, nightId: nil))
        XCTAssertEqual(link?.code, "AB12CD")
    }

    func testCodeAndClaimToken() {
        let link = parse(page + "?code=AB12CD&t=" + token.uppercased())
        XCTAssertEqual(link?.code, "AB12CD")
        XCTAssertEqual(link?.claimToken, token, "the token is lowercased")
        XCTAssertNil(link?.nightId)
    }

    func testNightLinkWithACode() {
        let link = parse(page + "?night=" + night.uppercased() + "&code=abc#title=Dumplings&stop=Corner%20Bar")
        XCTAssertEqual(link?.nightId, night)
        XCTAssertEqual(link?.code, "ABC")
    }

    func testThePageWithoutTheHtmlEndingAndWithATrailingSlash() {
        XCTAssertEqual(parse("https://loreapplication.github.io/Lore/invite?code=abc")?.code, "ABC")
        XCTAssertEqual(parse("https://loreapplication.github.io/Lore/invite/?code=abc")?.code, "ABC")
    }

    func testSchemeAndHostAreCaseInsensitive() {
        XCTAssertEqual(parse("HTTPS://LoreApplication.GitHub.io/Lore/invite.html?code=abc")?.code, "ABC")
    }

    func testQueryNamesAreCaseInsensitive() {
        let link = parse(page + "?CODE=abc&T=" + token)
        XCTAssertEqual(link?.code, "ABC")
        XCTAssertEqual(link?.claimToken, token)
    }

    func testCodeWithADash() {
        XCTAssertEqual(parse(page + "?code=lore-2026")?.code, "LORE-2026")
    }

    // MARK: Wrong host, wrong path, wrong scheme

    func testOtherHostsAreNotInvites() {
        for s in ["https://loreapplication.github.io.evil.example/Lore/invite.html?code=abc",
                  "https://evil.example/Lore/invite.html?code=abc",
                  "https://evil.loreapplication.github.io/Lore/invite.html?code=abc",
                  "https://github.io/Lore/invite.html?code=abc",
                  "https://evil.example/?u=https://loreapplication.github.io/Lore/invite.html?code=abc"] {
            XCTAssertNil(parse(s), s)
        }
    }

    func testOtherPathsAreNotInvites() {
        for s in ["https://loreapplication.github.io/Lore/reset-password.html?code=abc",
                  "https://loreapplication.github.io/Lore/privacy.html?code=abc",
                  "https://loreapplication.github.io/invite.html?code=abc",
                  "https://loreapplication.github.io/lore/invite.html?code=abc",
                  "https://loreapplication.github.io/Lore/invite.html/extra?code=abc",
                  "https://loreapplication.github.io/Lore/invitex?code=abc",
                  "https://loreapplication.github.io/Lore/?code=abc",
                  "https://loreapplication.github.io/?code=abc"] {
            XCTAssertNil(parse(s), s)
        }
    }

    func testHttpPortsAndUserNamesAreNotInvites() {
        for s in ["http://loreapplication.github.io/Lore/invite.html?code=abc",
                  "https://loreapplication.github.io:8443/Lore/invite.html?code=abc",
                  "https://someone@loreapplication.github.io/Lore/invite.html?code=abc",
                  "https://a:b@loreapplication.github.io/Lore/invite.html?code=abc",
                  "lore://invite/ABC",
                  "ftp://loreapplication.github.io/Lore/invite.html?code=abc"] {
            XCTAssertNil(parse(s), s)
        }
    }

    // MARK: Missing, bad and extra params

    func testThePageWithNothingIsAnEmptyInvite() {
        for s in [page, page + "?", page + "?code=", page + "?code", page + "?t=", page + "#code=abc"] {
            let link = parse(s)
            XCTAssertNotNil(link, s)
            XCTAssertEqual(link?.isEmpty, true, s)
        }
    }

    func testBadValuesAreDropped() {
        let tooLong = String(repeating: "A", count: 41)
        for s in [page + "?code=" + tooLong, page + "?code=ab%20cd", page + "?code=ab_cd",
                  page + "?code=%3Cscript%3E", page + "?code=%C3%A9t%C3%A9"] {
            XCTAssertNil(parse(s)?.code, s)
        }
        XCTAssertEqual(parse(page + "?code=" + String(repeating: "A", count: 40))?.code?.count, 40)
        for t in ["abc", token + "0", String(token.dropLast()) + "g", "1 or 1"] {
            let s = page + "?code=abc&t=" + (t.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? t)
            XCTAssertEqual(parse(s)?.code, "ABC", s)
            XCTAssertNil(parse(s)?.claimToken, s)
        }
        XCTAssertNil(parse(page + "?night=n1&code=abc")?.nightId)
        XCTAssertEqual(parse(page + "?night=n1&code=abc")?.code, "ABC", "a bad night id leaves a good code")
    }

    func testExtraParamsAreIgnored() {
        let link = parse(page + "?utm_source=messages&code=abc&title=Hi&t=" + token + "&x")
        XCTAssertEqual(link, InviteLink(code: "ABC", claimToken: token, nightId: nil))
    }

    func testTheFirstOfARepeatedParamCounts() {
        XCTAssertEqual(parse(page + "?code=first&code=second")?.code, "FIRST")
        XCTAssertEqual(parse(page + "?code=&code=second")?.code, nil, "an empty first code isn't skipped over")
    }

    // MARK: Percent encoding

    func testPercentEncodedValuesAreDecoded() {
        XCTAssertEqual(parse(page + "?code=ab%2D12")?.code, "AB-12")
        XCTAssertEqual(parse(page + "?code=%61%62%63")?.code, "ABC")
        XCTAssertEqual(parse(page + "?code=abc&t=" + token.prefix(30) + "%61%62")?.claimToken,
                       String(token.prefix(30)) + "ab")
        XCTAssertEqual(parse(page + "?%63ode=abc")?.code, "ABC", "an encoded name is still the name")
    }

    func testAnEncodedAmpersandDoesNotSplitTheCode() {
        XCTAssertNil(parse(page + "?code=abc%26t%3D" + token)?.code)
        XCTAssertNil(parse(page + "?code=abc%26t%3D" + token)?.claimToken)
    }

    // MARK: Building the address back

    func testWebURLRoundTripsThroughTheAppsOwnReaders() throws {
        let link = InviteLink(code: "ab12cd", claimToken: token, nightId: night)
        let url = link.webURL
        XCTAssertEqual(url.absoluteString, page + "?night=" + night + "&code=AB12CD&t=" + token)
        XCTAssertEqual(InviteLink.parse(url), link)
        XCTAssertEqual(Invite.code(from: url), "AB12CD")
        XCTAssertEqual(Invite.claimToken(from: url), token)
        XCTAssertEqual(NightLink.nightId(from: url), night)
    }

    /// A night's share link pasted after installing: without its token, "Ask Noah to add you" was gone.
    func testAPastedShareLinkKeepsItsShareToken() throws {
        let pasted = page + "?night=" + night + "&code=AB12CD&s=" + token
        let link = try XCTUnwrap(InviteLink.parse(pasted: pasted))
        XCTAssertEqual(link.shareToken, token)
        XCTAssertNil(link.claimToken)
        XCTAssertEqual(NightShareLink.shareToken(from: link.webURL), token)
    }

    func testWebURLOfTheAppsOwnInviteLinkIsTheSameLink() throws {
        let sent = try XCTUnwrap(URL(string: Invite.link(code: "AB12CD", claimToken: token)))
        let link = try XCTUnwrap(InviteLink.parse(sent))
        XCTAssertEqual(link.webURL, sent)
        XCTAssertEqual(InviteLink(code: nil, claimToken: nil, nightId: nil).webURL.absoluteString, page)
    }

    // MARK: Pasted text

    func testPastedInviteAddress() {
        XCTAssertEqual(InviteLink.parse(pasted: page + "?code=abc&t=" + token),
                       InviteLink(code: "ABC", claimToken: token, nightId: nil))
        XCTAssertEqual(InviteLink.parse(pasted: "  \n" + page + "?code=abc\n")?.code, "ABC")
    }

    func testPastedInviteMessage() {
        let message = Invite.message(code: "K7QM4P")
        XCTAssertEqual(InviteLink.parse(pasted: message)?.code, "K7QM4P")
        let night = nightInviteMessage(senderName: "Nia", nightTitle: "Friday",
                                       link: Invite.link(code: "K7QM4P", claimToken: token), holdsSpot: true)
        XCTAssertEqual(InviteLink.parse(pasted: night), InviteLink(code: "K7QM4P", claimToken: token, nightId: nil))
    }

    func testPastedAddressInPunctuation() {
        for s in ["(" + page + "?code=abc)", "<" + page + "?code=abc>", "Join: " + page + "?code=abc.",
                  "\u{201C}" + page + "?code=abc\u{201D}", "\"" + page + "?code=abc\","] {
            XCTAssertEqual(InviteLink.parse(pasted: s)?.code, "ABC", s)
        }
    }

    func testPastedTextThatIsNotAnInvite() {
        for s in ["", "   ", "K7QM4P", "hello there", "https://example.com/?code=abc",
                  "https://loreapplication.github.io/Lore/privacy.html",
                  page, page + "?night=" + night, page + "?t=" + token,
                  "http://loreapplication.github.io/Lore/invite.html?code=abc",
                  "loreapplication.github.io/Lore/invite.html?code=abc",
                  "lore://invite/ABC",
                  "https://evil.example/Lore/invite.html?code=abc"] {
            XCTAssertNil(InviteLink.parse(pasted: s), s)
        }
    }

    func testTheFirstInviteInPastedTextCounts() {
        let s = "https://example.com/x " + page + "?code=one " + page + "?code=two"
        XCTAssertEqual(InviteLink.parse(pasted: s)?.code, "ONE")
    }

    func testLongPastedTextIsNotSearched() {
        let long = String(repeating: "a ", count: 1_200) + page + "?code=abc"
        XCTAssertNil(InviteLink.parse(pasted: long))
    }

    // MARK: DeferredInvite: the pasteboard is looked at once

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "UniversalInviteLinkTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testThePasteboardCheckIsDueOnceSignedOut() {
        let store = DeferredInvite(defaults: defaults)
        XCTAssertTrue(store.pasteboardCheckDue(signedIn: false))
        XCTAssertFalse(store.pasteboardCheckDue(signedIn: false))
        XCTAssertFalse(DeferredInvite(defaults: defaults).pasteboardCheckDue(signedIn: false), "kept across launches")
    }

    func testSignedInTheCheckIsUsedUpWithoutLooking() {
        let store = DeferredInvite(defaults: defaults)
        XCTAssertFalse(store.pasteboardCheckDue(signedIn: true))
        XCTAssertFalse(store.pasteboardCheckDue(signedIn: false), "logging out later never asks to paste")
    }

    func testThePasteboardIsReadOnlyWhenItLooksLikeAWebAddress() {
        var reads = 0
        let read: () -> String? = { reads += 1; return self.page + "?code=abc" }
        XCTAssertNil(DeferredInvite.invite(looksLikeWebURL: false, read: read))
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(DeferredInvite.invite(looksLikeWebURL: true, read: read)?.code, "ABC")
        XCTAssertEqual(reads, 1)
    }

    func testAWebAddressThatIsNotAnInviteGivesNothing() {
        XCTAssertNil(DeferredInvite.invite(looksLikeWebURL: true, read: { "https://example.com" }))
        XCTAssertNil(DeferredInvite.invite(looksLikeWebURL: true, read: { nil }))
    }

    func testAFoundInviteIsKeptUntilConsumed() {
        let store = DeferredInvite(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(InviteLink(code: "abc", claimToken: token, nightId: night), now: now)
        let kept = InviteLink(code: "ABC", claimToken: token, nightId: nil)
        XCTAssertEqual(store.current(now: now), kept, "the night isn't kept, only what sign-up needs")
        XCTAssertEqual(store.current(now: now.addingTimeInterval(60)), kept, "reading doesn't use it up")
        XCTAssertEqual(store.consume(now: now.addingTimeInterval(60)), kept)
        XCTAssertNil(store.consume(now: now.addingTimeInterval(61)), "consumed once")
        XCTAssertNil(store.current(now: now.addingTimeInterval(61)))
    }

    func testAnInviteWithoutACodeIsNotKept() {
        let store = DeferredInvite(defaults: defaults)
        store.save(InviteLink(code: nil, claimToken: token, nightId: nil))
        XCTAssertNil(store.current())
    }

    func testSavingAgainReplacesTheTokenToo() {
        let store = DeferredInvite(defaults: defaults)
        store.save(InviteLink(code: "one", claimToken: token, nightId: nil))
        store.save(InviteLink(code: "two", claimToken: nil, nightId: nil))
        XCTAssertEqual(store.current(), InviteLink(code: "TWO", claimToken: nil, nightId: nil))
    }

    func testAKeptInviteExpiresAfterAWeek() {
        let store = DeferredInvite(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(InviteLink(code: "abc", claimToken: nil, nightId: nil), now: now)
        XCTAssertNotNil(store.current(now: now.addingTimeInterval(DeferredInvite.keepFor)))
        XCTAssertNil(store.current(now: now.addingTimeInterval(DeferredInvite.keepFor + 1)))
        XCTAssertNil(defaults.string(forKey: DeferredInvite.codeKey), "an expired invite is cleared")
    }

    func testAClockThatWentBackDropsTheInvite() {
        let store = DeferredInvite(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(InviteLink(code: "abc", claimToken: nil, nightId: nil), now: now)
        XCTAssertNil(store.current(now: now.addingTimeInterval(-60)))
    }

    func testABadStoredValueIsDropped() {
        defaults.set("not a code!", forKey: DeferredInvite.codeKey)
        defaults.set(Date().timeIntervalSince1970, forKey: DeferredInvite.savedKey)
        XCTAssertNil(DeferredInvite(defaults: defaults).current())
        XCTAssertNil(defaults.string(forKey: DeferredInvite.codeKey))
        defaults.set("ABC", forKey: DeferredInvite.codeKey)
        XCTAssertNil(DeferredInvite(defaults: defaults).current(), "no saved time")
    }

    func testClearLeavesThePasteboardCheckDone() {
        let store = DeferredInvite(defaults: defaults)
        XCTAssertTrue(store.pasteboardCheckDue(signedIn: false))
        store.save(InviteLink(code: "abc", claimToken: nil, nightId: nil))
        store.clear()
        XCTAssertNil(store.current())
        XCTAssertFalse(store.pasteboardCheckDue(signedIn: false))
    }

    // MARK: RepeatedLinkFilter

    func testTheSameLinkTwiceAtOnceIsDropped() throws {
        var filter = RepeatedLinkFilter(window: 2)
        let url = try XCTUnwrap(URL(string: page + "?code=abc"))
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(filter.isNew(url, now: t0))
        XCTAssertFalse(filter.isNew(url, now: t0.addingTimeInterval(0.5)))
        XCTAssertTrue(filter.isNew(url, now: t0.addingTimeInterval(3)), "tapped again later, it counts")
    }

    func testADifferentLinkIsNeverDropped() throws {
        var filter = RepeatedLinkFilter()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(filter.isNew(try XCTUnwrap(URL(string: page + "?code=abc")), now: t0))
        XCTAssertTrue(filter.isNew(try XCTUnwrap(URL(string: page + "?code=xyz")), now: t0))
        XCTAssertTrue(filter.isNew(try XCTUnwrap(URL(string: page + "?code=abc")), now: t0))
    }

    func testAClockThatWentBackDoesNotDropALink() throws {
        var filter = RepeatedLinkFilter()
        let url = try XCTUnwrap(URL(string: page))
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(filter.isNew(url, now: t0))
        XCTAssertTrue(filter.isNew(url, now: t0.addingTimeInterval(-10)))
    }
}
