import XCTest
import SwiftUI
@testable import LoreApp
import LoreCore

/// "Text the link" on a saved night: the share card and "Who was there?" show it only when they're
/// given the night, and it sends the Messages link alone. Offline: the link maker's closures are fakes.
@MainActor
final class TextNightLinkTests: XCTestCase {
    private let night = "6b1f0000-0000-4000-8000-000000000001"
    private let token = "0123456789abcdef0123456789abcdef"

    private final class Asked { var vias: [NightShareLink.Via] = [] }

    private func maker(link: Bool = true, asked: Asked = Asked()) -> NightShareLinkMaker {
        let token = token
        return NightShareLinkMaker(
            token: { _, via in asked.vias.append(via); return token },
            nightLink: { id in link ? URL(string: "https://loreapplication.github.io/Lore/invite.html?night=\(id)") : nil },
            inviteCode: { "NOAH9" })
    }

    // MARK: What it sends

    func testItSendsTheMessagesLinkToNobodyInParticular() async throws {
        let asked = Asked()
        let sharer = NightSharer(nightId: night, maker: maker(asked: asked), storyOffered: false)
        await TextNightLinkButton.send(sharer)
        XCTAssertEqual(asked.vias, [.messages])
        let url: URL
        if let draft = sharer.compose {
            XCTAssertEqual(draft.recipients, [], "anyone, on Lore or not")
            url = try XCTUnwrap(URL(string: draft.message))
        } else {
            // A phone that can't text (the Simulator): the share sheet, with the same link.
            let items = try XCTUnwrap(sharer.shareItems?.items)
            XCTAssertEqual(items.count, 1)
            url = try XCTUnwrap(items.first as? URL)
        }
        XCTAssertEqual(NightLink.nightId(from: url), night)
        XCTAssertEqual(NightShareLink.shareToken(from: url), token)
        XCTAssertFalse(sharer.busy)
        XCTAssertNil(sharer.note)
    }

    func testWithNoLinkItSaysSoAndSendsNothing() async {
        let asked = Asked()
        let sharer = NightSharer(nightId: night, maker: maker(link: false, asked: asked), storyOffered: false)
        await TextNightLinkButton.send(sharer)
        XCTAssertEqual(sharer.note, NightSharer.noLink)
        XCTAssertNil(sharer.compose)
        XCTAssertNil(sharer.shareItems)
        XCTAssertEqual(asked.vias, [], "no share token for a night with no link")
    }

    // MARK: Where it shows

    private func editor(_ id: String?) -> some View {
        ShareCardEditor(data: ShareCardData(title: "WV Holiday Bar Crawl", person: "Sam", score: 8.4,
                                            dateLabel: "Dec 12, 2026", venues: [("Dante", .drinks, 21 * 60)], photoURLs: []),
                        isPresented: .constant(true), textLinkNightId: id)
    }

    private func who(_ id: String?, query: String = "", matching: String? = nil) -> some View {
        WhoWasThereView(person: .constant("Sam"), tagged: .constant([]), onSave: { _, _, _ in }, onSkip: {},
                        matching: matching, skipTitle: "Cancel", book: WhoContactBook(fixed: []),
                        friends: [SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                                           displayName: "Sam Okafor", avatarUrl: nil)],
                        query: query, textLinkNightId: id)
    }

    private func shows<V: View>(_ view: V) throws -> Bool {
        var found = false
        try ScreenElements.read(view, height: 2_400) { found = ScreenElements.button(TextNightLink.title, in: $0) != nil }
        return found
    }

    func testTheShareCardShowsItOnlyWhenGivenTheNight() throws {
        XCTAssertTrue(try shows(editor(night)))
        XCTAssertFalse(try shows(editor(nil)))
    }

    func testWhoWasThereShowsItOnlyOnASavedNightAndNotWhileSearching() throws {
        StubNetwork.start { _ in (200, "[]") }
        defer { StubNetwork.stop() }
        XCTAssertTrue(try shows(who(night)))
        XCTAssertFalse(try shows(who(nil)), "logging a new night")
        XCTAssertFalse(try shows(who(night, query: "Theo")))
        XCTAssertFalse(try shows(who(night, matching: "Sam")))
    }

    func testItIsATapTargetThatWrapsAtEveryTextSize() {
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let fit = XLLayoutProbe.fittingSize(TextNightLinkButton(nightId: night, maker: maker()), width: 353, size: size)
            XCTAssertGreaterThanOrEqual(fit.height, 44, "\(size)")
            XCTAssertLessThanOrEqual(fit.width, 353.5, "\(size)")
        }
    }
}
