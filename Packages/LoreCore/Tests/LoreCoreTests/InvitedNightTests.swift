import XCTest
@testable import LoreCore

/// Sign-up's "Noah added you to WV Holiday Bar Crawl" (growth canvas C2): the night an invite
/// link carries after its `#`, and nothing more.
final class InvitedNightTests: XCTestCase {
    private let token = "0123456789abcdef0123456789abcdef"
    private let fragment = "from=Noah&title=WV%20Holiday%20Bar%20Crawl&when=2026-12-12"
        + "&stop=Dante&stop=Bar%20Pisellino&stop=Employees%20Only"

    func testTheAppLinkCarriesTheNight() throws {
        let url = try XCTUnwrap(URL(string: "lore://invite/AB12CD?t=\(token)#\(fragment)"))
        let night = try XCTUnwrap(InvitedNight.from(url: url))
        XCTAssertEqual(night, InvitedNight(from: "Noah", title: "WV Holiday Bar Crawl",
                                           stops: ["Dante", "Bar Pisellino", "Employees Only"]))
        XCTAssertEqual(night.lead, "Noah added you to")
        XCTAssertEqual(night.routeLine, "Dante → Bar Pisellino → Employees Only")
        XCTAssertEqual(night.spoken, "Noah added you to WV Holiday Bar Crawl. Dante, Bar Pisellino, Employees Only.")
        // The same link still gives the code and the token.
        XCTAssertEqual(Invite.code(from: url), "AB12CD")
        XCTAssertEqual(Invite.claimToken(from: url), token)
    }

    func testWhatTheInviteTextSendsReadsBack() throws {
        let preview = InviteNightPreview(title: "WV Holiday Bar Crawl", date: "2026-12-12", isPrivate: false, stops: [
            .init(name: "Dante", latitude: 40.7, longitude: -74.0),
            .init(name: "Bar Pisellino", latitude: 40.73, longitude: -74.0),
            .init(name: "Employees Only", latitude: 40.73, longitude: -74.01),
        ])
        let link = Invite.link(code: "AB12CD", claimToken: token, preview: preview, senderName: "Noah Butler")
        let night = try XCTUnwrap(InvitedNight.from(url: try XCTUnwrap(URL(string: link))))
        XCTAssertEqual(night.from, "Noah")
        XCTAssertEqual(night.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(night.stops, ["Dante", "Bar Pisellino", "Employees Only"])
    }

    func testAPastedInviteCarriesTheNight() {
        let text = "Noah just logged it 👀 https://loreapplication.github.io/Lore/invite.html?code=AB12CD&t=\(token)#\(fragment)"
        XCTAssertEqual(InvitedNight.pasted(text)?.title, "WV Holiday Bar Crawl")
        XCTAssertNil(InvitedNight.pasted("AB12CD"), "a typed code")
        XCTAssertNil(InvitedNight.pasted("https://example.com/#title=Hi"), "not an invite link")
    }

    /// The Invite code box takes these forms (`InviteLink.parse(pasted:)`), so the card must too:
    /// before, the spot was held but no "Noah added you to …" showed.
    func testAWrappedOrShortFormPastedInviteCarriesTheNight() {
        let page = "https://loreapplication.github.io/Lore/invite.html?code=AB12CD&t=\(token)#\(fragment)"
        XCTAssertEqual(InvitedNight.pasted("(\(page))")?.title, "WV Holiday Bar Crawl", "in brackets")
        XCTAssertEqual(InvitedNight.pasted("join me: \u{201C}\(page)\u{201D}")?.title, "WV Holiday Bar Crawl",
                       "in curly quotes")
        let short = "https://loreapplication.github.io/Lore/invite?code=AB12CD&t=\(token)#\(fragment)"
        XCTAssertEqual(InvitedNight.pasted(short)?.stops, ["Dante", "Bar Pisellino", "Employees Only"],
                       "the /Lore/invite address")
        XCTAssertNil(InvitedNight.pasted("(https://example.com/invite?code=AB12CD&t=\(token)#\(fragment))"),
                     "another site's page is still not an invite")
    }

    func testNoTitleNoPreview() throws {
        // A private night's link carries `from` alone, and a plain invite nothing.
        XCTAssertNil(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/AB12CD?t=\(token)#from=Noah"))))
        XCTAssertNil(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/AB12CD?t=\(token)"))))
        XCTAssertNil(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/AB12CD?t=\(token)#title="))))
    }

    func testNoSpotNoPreview() throws {
        // Without a claim token the night isn't theirs to get, and a night link's own `#` is
        // never taken for an invite.
        XCTAssertNil(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/AB12CD#\(fragment)"))))
        XCTAssertNil(InvitedNight.pasted("https://loreapplication.github.io/Lore/invite.html?code=AB12CD#\(fragment)"))
    }

    func testTheUniversalLinkCarriesTheNightToo() throws {
        let url = try XCTUnwrap(URL(string: "https://loreapplication.github.io/Lore/invite.html?code=AB12CD&t=\(token)#\(fragment)"))
        XCTAssertEqual(InvitedNight.from(url: url)?.title, "WV Holiday Bar Crawl")
    }

    func testWithoutANameItStillReads() throws {
        let night = try XCTUnwrap(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/X?t=\(token)#title=Friday"))))
        XCTAssertNil(night.from)
        XCTAssertEqual(night.lead, "You were added to")
        XCTAssertNil(night.routeLine)
    }

    func testStopsAreCappedAndTheRouteShortened() throws {
        let stops = (1...9).map { "stop=Bar\($0)" }.joined(separator: "&")
        let night = try XCTUnwrap(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/X?t=\(token)#title=Long&\(stops)"))))
        XCTAssertEqual(night.stops.count, InviteNightPreview.maxStopsInLink)
        XCTAssertEqual(night.routeLine, "Bar1 → Bar2 → Bar3 + 3 more")
    }

    func testLongValuesAreCapped() throws {
        let long = String(repeating: "a", count: 500)
        let night = try XCTUnwrap(InvitedNight.from(url: try XCTUnwrap(URL(string: "lore://invite/X?t=\(token)#title=\(long)"))))
        XCTAssertEqual(night.title?.count, InviteNightPreview.maxText)
    }

    func testTheClaimCarriesTheNightsId() {
        XCTAssertEqual(nightClaimStatus(status: "claimed", nightTitle: "x", nightId: "n1"),
                       .claimed(nightTitle: "x", nightId: "n1"))
        XCTAssertEqual(nightClaimNotice(.claimed(nightTitle: "WV Holiday Bar Crawl", nightId: "n1")),
                       "You were added to WV Holiday Bar Crawl")
        XCTAssertEqual(nightClaimStatus(status: "invalid", nightTitle: nil, nightId: "n1"), .refused)
    }
}
