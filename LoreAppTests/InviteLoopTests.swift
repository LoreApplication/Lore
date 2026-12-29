import XCTest
import LoreCore
@testable import LoreApp

/// The invite loop (post-launch): the night's preview as the phone builds it, its privacy read
/// before a text goes out, and an invite link pasted into sign-up keeping the night's claim token.
/// Offline: the visibility read is a stub, and the claim store is a throwaway suite.
@MainActor
final class InviteLoopTests: XCTestCase {
    private let nightId = "7a7a7a7a-0000-4000-8000-000000000042"
    private let token = "0123456789abcdef0123456789abcdef"
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "InviteLoopTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private var store: PendingClaimStore { PendingClaimStore(defaults: defaults) }

    private var drafts: [StopDraft] {
        [StopDraft(tmpId: "s1", name: "Dante", category: .drinks, latitude: 40.7295, longitude: -74.0006),
         StopDraft(tmpId: "s2", name: "Sam's place", category: .other, subtype: "Someone's place",
                   latitude: 40.73, longitude: -74.0),
         StopDraft(tmpId: "s3", name: "Typed by hand", category: .drinks),
         StopDraft(tmpId: "s4", name: "Employees Only", category: .drinks, latitude: 40.7337, longitude: -74.0060)]
    }

    private func visibility(_ answer: Bool?) -> OwnNightVisibility {
        let v = OwnNightVisibility()
        v.fetch = { ids in answer.map { value in Dictionary(uniqueKeysWithValues: ids.map { ($0.lowercased(), value) }) } }
        return v
    }

    // MARK: The preview from the phone's stops

    func testDraftsKeepTheirMapSpotAndSubtype() {
        let preview = InviteNightPreview(title: "WV Holiday Bar Crawl", date: "2026-12-12", drafts: drafts)
        XCTAssertNil(preview.isPrivate, "unknown until the server says")
        XCTAssertEqual(preview.stops.count, 4)
        XCTAssertEqual(preview.stops[0], InviteNightPreview.Stop(name: "Dante", subtype: nil, latitude: 40.7295, longitude: -74.0006))
        let shown = InviteNightPreview(title: preview.title, date: preview.date, isPrivate: false, stops: preview.stops)
        XCTAssertEqual(shown.shownStops, ["Dante", "Employees Only"], "no house party, no name that never matched a place")
    }

    // MARK: Privacy is read before the text goes out

    func testAPublicNightShowsItsRoute() async {
        let base = InviteNightPreview(title: "WV Holiday Bar Crawl", date: "2026-12-12", drafts: drafts)
        let resolved = await InvitePreviewLoader.resolved(base, nightId: nightId, visibility: visibility(false),
                                                          photoCount: { _ in 12 })
        XCTAssertEqual(resolved?.isPrivate, false)
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah", nightTitle: base.title,
                                                             preview: resolved, claimToken: token) else {
            return XCTFail("expected a share")
        }
        XCTAssertTrue(message.hasPrefix("Noah added you to WV Holiday Bar Crawl. 12 photos, and you were there.\nDante → Employees Only\n"),
                      message)
        XCTAssertTrue(message.contains("#from=Noah&title=WV%20Holiday%20Bar%20Crawl"), message)
    }

    func testAPrivateOrUnreadableNightShowsNothing() async {
        let base = InviteNightPreview(title: "WV Holiday Bar Crawl", date: "2026-12-12", drafts: drafts)
        for answer in [true, nil] as [Bool?] {
            let resolved = await InvitePreviewLoader.resolved(base, nightId: nightId, visibility: visibility(answer),
                                                              photoCount: { _ in XCTFail("not asked about"); return 12 })
            XCTAssertNotEqual(resolved?.isPrivate, false, "\(String(describing: answer))")
            guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah",
                                                                 nightTitle: base.title, preview: resolved,
                                                                 claimToken: token) else { return XCTFail() }
            for secret in ["WV", "Dante", "Employees", "Sam"] {
                XCTAssertFalse(message.contains(secret), "\(secret) with \(String(describing: answer))")
            }
        }
    }

    /// Regression: the preview read the shared visibility cache after a reload, and a failed
    /// reload kept the old answer. A night loaded as public, then made Only me, went out with its
    /// title and stops when the fresh read failed.
    func testAFailedReadIsUnknownEvenWhenTheCacheSaysPublic() async {
        let v = visibility(nil)
        v.setForTesting([nightId: false])
        let base = InviteNightPreview(title: "WV Holiday Bar Crawl", date: "2026-12-12", drafts: drafts)
        let resolved = await InvitePreviewLoader.resolved(base, nightId: nightId, visibility: v)
        XCTAssertNil(resolved?.isPrivate)
        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah", nightTitle: base.title,
                                                             preview: resolved, claimToken: token) else {
            return XCTFail("expected a share")
        }
        XCTAssertFalse(message.contains("Dante"), message)
    }

    func testANightNotOnTheServerIsNeverAskedAbout() async {
        final class Asked { var count = 0 }
        let asked = Asked()
        let v = OwnNightVisibility()
        v.fetch = { _ in asked.count += 1; return [:] }
        let base = InviteNightPreview(title: "Night", date: "2026-12-12", drafts: drafts)
        for id in [nil, "e1"] as [String?] {
            let resolved = await InvitePreviewLoader.resolved(base, nightId: id, visibility: v)
            XCTAssertNil(resolved?.isPrivate)
        }
        XCTAssertEqual(asked.count, 0)
        let none = await InvitePreviewLoader.resolved(nil, nightId: nightId, visibility: v)
        XCTAssertNil(none)
    }

    // MARK: An invite link pasted into sign-up

    func testAPastedLinkFillsTheCodeAndKeepsTheNight() {
        let link = "https://loreapplication.github.io/Lore/invite.html?code=ab12cd&t=\(token)"
        XCTAssertEqual(PastedInviteHandler.take(link, store: store), "AB12CD")
        XCTAssertEqual(store.current(), token, "claimed after sign-up (AuthModel.claimPendingNight)")
    }

    func testATypedCodeIsLeftAlone() {
        for typed in ["", "A", "AB12CD", "ab12cd "] {
            XCTAssertNil(PastedInviteHandler.take(typed, store: store), typed)
        }
        XCTAssertNil(store.current(), "nothing stored")
    }

    func testALinkWithoutACodeEmptiesTheBoxButKeepsTheNight() {
        let link = "https://loreapplication.github.io/Lore/invite.html?t=\(token)"
        XCTAssertEqual(PastedInviteHandler.take(link, store: store), "")
        XCTAssertEqual(store.current(), token)
    }

    // #308 and #319 meet here: both read a pasted invite into sign-up's box.

    func testAUniversalLinkFormPastedInASentenceKeepsTheNight() {
        // #319's form: /Lore/invite (no .html), inside a friend's text, followed by a period.
        let text = "Join me on Lore (https://loreapplication.github.io/Lore/invite?code=ab12cd&t=\(token))."
        XCTAssertEqual(PastedInviteHandler.take(text, store: store), "AB12CD")
        XCTAssertEqual(store.current(), token, "the token survives the sentence's punctuation")
    }

    func testTheAppSchemeLinkStillFillsTheCode() {
        // #308's form, which the Universal Link parser doesn't read.
        let link = "lore://invite/AB12CD?t=\(token)"
        XCTAssertEqual(PastedInviteHandler.take(link, store: store), "AB12CD")
        XCTAssertEqual(store.current(), token)
    }
}
