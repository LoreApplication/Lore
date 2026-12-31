import XCTest
@testable import LoreCore

/// The invite loop (post-launch): the night in a "you were there" text and on the invite page,
/// and an invite link pasted into sign-up. Privacy rules: docs/night-link.md, "Invite links".
final class InviteNightPreviewTests: XCTestCase {
    private let token = "0123456789abcdef0123456789abcdef"
    private let base = "https://loreapplication.github.io/Lore/invite.html"

    private let dante = InviteNightPreview.Stop(name: "Dante", latitude: 40.7295, longitude: -74.0006)
    private let pisellino = InviteNightPreview.Stop(name: "Bar Pisellino", latitude: 40.7331, longitude: -74.0035)
    private let employees = InviteNightPreview.Stop(name: "Employees Only", latitude: 40.7337, longitude: -74.0060)

    private func night(title: String = "WV Holiday Bar Crawl", isPrivate: Bool? = false,
                       stops: [InviteNightPreview.Stop]? = nil, photos: Int? = nil) -> InviteNightPreview {
        InviteNightPreview(title: title, date: "2026-12-12", isPrivate: isPrivate,
                           stops: stops ?? [dante, pisellino, employees], photoCount: photos)
    }

    // MARK: The text

    func testTheTextNamesTheNightAndItsRoute() {
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah Butler",
                                                             preview: night(photos: 12), claimToken: token) else {
            return XCTFail("expected a share")
        }
        let link = "\(base)?code=AB12CD&t=\(token)#from=Noah&title=WV%20Holiday%20Bar%20Crawl&when=2026-12-12"
            + "&stop=Dante&stop=Bar%20Pisellino&stop=Employees%20Only"
        XCTAssertEqual(message, """
            I put WV Holiday Bar Crawl on Lore. You were there, so it's yours too.
            \(link)
            """)
    }

    func testALongRouteIsShortenedInTheTextButNotTheLink() {
        let stops = (1...8).map { InviteNightPreview.Stop(name: "Stop \($0)", latitude: 40.7, longitude: -74) }
        let preview = night(stops: stops)
        XCTAssertEqual(preview.routeLine, "Stop 1 → Stop 2 → Stop 3 + 5 more")
        let link = Invite.link(code: "AB12CD", claimToken: token, preview: preview, senderName: "Noah")
        XCTAssertEqual(link.components(separatedBy: "&stop=").count - 1, InviteNightPreview.maxStopsInLink)
        XCTAssertFalse(link.contains("Stop%207"))
    }

    func testOneStopIsJustItsName() {
        XCTAssertEqual(night(stops: [dante]).routeLine, "Dante")
        XCTAssertNil(night(stops: []).routeLine)
    }

    func testAMadeUpTitleIsNotQuoted() {
        let preview = night(title: "noahb's Friday night")
        XCTAssertNil(preview.shownTitle)
        let text = nightInviteMessage(senderName: "Noah", preview: preview, link: "L", holdsSpot: true, oneButton: false)
        XCTAssertTrue(text.hasPrefix("Noah added you to a night you were at.\nDante"), text)
        XCTAssertFalse(text.contains("Friday night"))
        XCTAssertEqual(nightInviteMessage(senderName: "Noah", preview: preview, link: "L", holdsSpot: true, oneButton: true),
                       "I put Friday night on Lore. You were there, so it's yours too.\nL", "its day, without the username")
    }

    func testWithoutAClaimTokenTheSpotIsNotPromisedAndTheLinkCarriesNoNight() {
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah",
                                                             preview: night(photos: 12), claimToken: nil) else {
            return XCTFail("expected a share")
        }
        XCTAssertFalse(message.contains("spot"), message)
        XCTAssertFalse(message.contains("photo"), "nothing says they'll see them")
        XCTAssertEqual(message, "I put WV Holiday Bar Crawl on Lore. You were there.\n\(base)?code=AB12CD")
        let before = nightInviteMessage(senderName: "Noah", preview: night(photos: 12), link: "L", holdsSpot: false, oneButton: false)
        XCTAssertTrue(before.hasSuffix("It's on Lore: L"), before)
        XCTAssertTrue(before.contains("\nDante"), "the route still shows for a public night")
        // A token that isn't one counts as none.
        guard case .share(let bad) = pendingInviteAction(code: "AB12CD", senderName: "Noah",
                                                         preview: night(), claimToken: "abc") else { return XCTFail() }
        XCTAssertEqual(bad, message)
    }

    func testNoCodeNoInvite() {
        XCTAssertEqual(pendingInviteAction(code: " ", senderName: "Noah", preview: night(), claimToken: token),
                       .failed(inviteCodeMissingMessage))
    }

    func testWithoutAPreviewTheTextIsAsBefore() {
        XCTAssertEqual(pendingInviteAction(code: "AB12CD", senderName: "Noah", nightTitle: "Friday",
                                           preview: nil, claimToken: token),
                       pendingInviteAction(code: "AB12CD", senderName: "Noah", nightTitle: "Friday", claimToken: token))
    }

    // MARK: Privacy

    func testAPrivateNightShowsNothingButTheSender() {
        for isPrivate in [true, nil] as [Bool?] {
            let preview = night(isPrivate: isPrivate, photos: 12)
            XCTAssertNil(preview.shownTitle)
            XCTAssertNil(preview.shownDate)
            XCTAssertEqual(preview.shownStops, [])
            XCTAssertNil(preview.routeLine)
            guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah",
                                                                 preview: preview, claimToken: token) else {
                return XCTFail()
            }
            XCTAssertEqual(message, "I put a night on Lore. You were there, so it's yours too.\n"
                           + "\(base)?code=AB12CD&t=\(token)#from=Noah", "\(String(describing: isPrivate))")
            for secret in ["WV", "Holiday", "Dante", "Pisellino", "Employees", "2026", "12 photos"] {
                XCTAssertFalse(message.contains(secret), secret)
            }
        }
    }

    func testOnlyPlacesOnTheMapAreNamed() {
        let typed = InviteNightPreview.Stop(name: "Jake's apartment")
        let party = InviteNightPreview.Stop(name: "Sam's place", subtype: InviteNightPreview.someonesPlaceSubtype,
                                            latitude: 40.7, longitude: -74)
        let nowhere = InviteNightPreview.Stop(name: "Null Island Bar", latitude: 0, longitude: 0)
        let broken = InviteNightPreview.Stop(name: "Bad Spot", latitude: 120, longitude: -74)
        let blank = InviteNightPreview.Stop(name: "   ", latitude: 40.7, longitude: -74)
        let preview = night(stops: [typed, dante, party, nowhere, broken, blank, employees])
        XCTAssertEqual(preview.shownStops, ["Dante", "Employees Only"])
        let link = Invite.link(code: "AB12CD", claimToken: token, preview: preview, senderName: "Noah")
        for secret in ["Jake", "Sam", "Null", "Bad", "40.", "-74"] {
            XCTAssertFalse(link.contains(secret), secret)
        }
        XCTAssertEqual(InviteNightPreview.someonesPlaceSubtype, "Someone's place", "the same as PrivatePlace.subtype (#290)")
    }

    func testTheOnlyPersonNamedIsTheSendersFirstName() {
        let link = Invite.link(code: "AB12CD", claimToken: token, preview: night(), senderName: "Noah Butler")
        XCTAssertTrue(link.contains("#from=Noah&"))
        XCTAssertFalse(link.contains("Butler"))
        XCTAssertFalse(link.contains("with="), "nobody else on the night is named")
        // A display name that looks like a handle or contact detail isn't carried at all.
        for bad in [nil, "", "  ", "noah_b", "@noah", "noah@example.com", "+1 555 0100"] as [String?] {
            let l = Invite.link(code: "AB12CD", claimToken: token, preview: night(), senderName: bad)
            XCTAssertFalse(l.contains("from="), "\(String(describing: bad))")
            XCTAssertTrue(l.contains("#title=WV%20Holiday%20Bar%20Crawl"), "\(String(describing: bad))")
        }
        // A private night with no safe name carries no fragment at all.
        XCTAssertEqual(Invite.link(code: "AB12CD", claimToken: token, preview: night(isPrivate: true), senderName: nil),
                       "\(base)?code=AB12CD&t=\(token)")
    }

    func testTheLinkIsTidiedAndEncoded() {
        let preview = InviteNightPreview(
            title: "  Late\n slice & ~ \(String(repeating: "é", count: 70))", date: "2026-02-30", isPrivate: false,
            stops: [InviteNightPreview.Stop(name: "Bar ~ Grill #1", latitude: 40.7, longitude: -74)])
        XCTAssertNil(preview.shownDate, "not a real day")
        XCTAssertEqual(preview.shownTitle?.unicodeScalars.count, InviteNightPreview.maxText)
        let fragment = preview.fragment(senderName: "Noah")
        XCTAssertTrue(fragment.hasPrefix("from=Noah&title=Late%20slice%20%26%20%7E%20"), fragment)
        XCTAssertTrue(fragment.hasSuffix("&stop=Bar%20%7E%20Grill%20%231"), fragment)
        XCTAssertFalse(fragment.contains("when="))
        // The link still reads back: the code and token come from before the #.
        let url = URL(string: Invite.link(code: "AB12CD", claimToken: token, preview: preview, senderName: "Noah"))!
        XCTAssertEqual(Invite.code(from: url), "AB12CD")
        XCTAssertEqual(Invite.claimToken(from: url), token)
    }

    // MARK: A pasted invite link

    func testAPastedInviteLinkGivesItsCodeAndToken() {
        let expected = PastedInvite(code: "AB12CD", claimToken: token)
        XCTAssertEqual(Invite.pasted("\(base)?code=ab12cd&t=\(token)"), expected)
        XCTAssertEqual(Invite.pasted("\(base)?code=AB12CD&t=\(token)#from=Noah&stop=Dante"), expected)
        XCTAssertEqual(Invite.pasted("lore://invite/AB12CD?t=\(token)"), expected)
        XCTAssertEqual(Invite.pasted("Your spot is saved: \(base)?code=AB12CD&t=\(token) "), expected,
                       "the whole text pasted")
        XCTAssertEqual(Invite.pasted("\(base)?code=AB12CD"), PastedInvite(code: "AB12CD", claimToken: nil))
        XCTAssertEqual(Invite.pasted("\(base)?t=\(token)"), PastedInvite(code: nil, claimToken: token))
    }

    func testAnythingElseIsLeftAsTyped() {
        for text in ["", "AB12CD", "ab12cd", "lore", "https://example.com/?code=AB12CD&t=\(token)",
                     "\(base)", "\(base)?code=%3Cb%3E", "\(base)?night=0de00000-0000-4000-8000-000000000001",
                     "lore://night/0de00000-0000-4000-8000-000000000001", "mailto:noah@example.com"] {
            XCTAssertNil(Invite.pasted(text), text)
        }
    }
}
