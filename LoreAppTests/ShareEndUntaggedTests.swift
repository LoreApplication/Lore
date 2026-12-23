import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// A1: the add flow ends on the night's share card, naming who was there after "Who was there?".
/// E1: an untagged night of yours gets the quiet "Who was there? · Add people" row, until anyone
/// is added. Offline: the few server calls go to `StubNetwork`.
@MainActor
final class ShareEndUntaggedTests: XCTestCase {
    private var session: TestSession!
    private let night = "3a3a3a3a-3333-4333-8333-333333333333"
    private let sam = SBFriend(id: "55555555-5555-4555-8555-555555555555", username: "sam.k",
                               displayName: "Sam", avatarUrl: nil)

    override func setUp() async throws {
        session = .signedIn("77777777-7777-4777-8777-777777777777", access: "access", refresh: "refresh")
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        _ = NightTagQueue.shared.take(nightId: night)
        RankedCopies.forget(source: "source-night", copy: night)
        session.end()
    }

    private func result(person: String = "", photos: Int = 0) -> RevealResult {
        let stops = [
            RevealStopInfo(name: "Dante", category: .drinks, subtype: nil, score: 9.2, highlight: false,
                           bucket: .loved, timeMinutes: 21 * 60 + 40),
            RevealStopInfo(name: "Employees Only", category: .drinks, subtype: nil, score: 9.0, highlight: true,
                           bucket: .loved, timeMinutes: 65),
        ]
        var r = RevealResult(nightScore: 8.6, position: 2, total: 12, aggregate: 8.6, stops: stops,
                             person: person, title: "WV Holiday Bar Crawl", bucket: .loved,
                             showNightScore: true, showStopScores: true, date: "2026-12-12")
        r.nightId = night
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        r.photos = (0..<photos).map { RevealPhoto(image: image, stop: $0 % 2) }
        return r
    }

    private func model(person: String) -> AppModel {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings[night] = Evening(id: night, title: "WV Holiday Bar Crawl", person: person,
                                     date: "2026-12-12", stopIds: [])
        db.eveningRank = [night]
        m.db = db
        return m
    }

    // MARK: A1: the card

    /// "Who was there?" saved Ben, Jake & Sam on the night: the card says so.
    func testTheCardNamesWhoWasThereAfterWhoWasThere() {
        let data = AddFlowView.shareEndData(result(), savedPerson: "Ben, Jake & Sam")
        XCTAssertEqual(data.person, "Ben, Jake & Sam")
        XCTAssertEqual(data.title, "WV Holiday Bar Crawl")
    }

    /// Skipped, or nothing saved on the night: the card keeps what the reveal had.
    func testSkippedKeepsTheRevealsPerson() {
        XCTAssertEqual(AddFlowView.shareEndData(result(person: "Maya"), savedPerson: nil).person, "Maya")
        XCTAssertEqual(AddFlowView.shareEndData(result(person: "Maya"), savedPerson: "  ").person, "Maya")
        XCTAssertEqual(AddFlowView.shareEndData(result(), savedPerson: "").person, "", "nobody: no with line")
    }

    func testRevealShareDataTakesThePersonGiven() {
        XCTAssertEqual(RevealStepView.shareData(for: result(person: "Leo")).person, "Leo")
        XCTAssertEqual(RevealStepView.shareData(for: result(person: "Leo"), person: "Noah").person, "Noah")
    }

    /// The card opens with the night's photos from the phone, as the share editor would pick them.
    func testTheCardStartsWithThePhotosOnThePhone() {
        let data = AddFlowView.shareEndData(result(photos: 3), savedPerson: nil)
        let picks = ShareEndView.startingPicks(data)
        XCTAssertEqual(picks.count, 3)
        XCTAssertEqual(Set(picks), Set(data.localImages.keys), "every pick is a photo on the phone")
        XCTAssertEqual(picks.first, data.coverURL, "the cover is the main photo")
        XCTAssertTrue(ShareEndView.startingPicks(AddFlowView.shareEndData(result(), savedPerson: nil)).isEmpty)
    }

    /// VoiceOver says what's on the card: the name and the stops, and nobody's names.
    func testTheCardReadsAsOneImageToVoiceOver() {
        let data = AddFlowView.shareEndData(result(), savedPerson: "Ben, Jake & Sam")
        XCTAssertEqual(data.storyContent.spoken, "Share card: WV Holiday Bar Crawl. Dante, Employees Only")
    }

    /// Closing the flow still lands on Profile → Nights on the night (#304's fix).
    func testClosingLandsOnTheNight() {
        let next = TabNavigation.afterLoggingNight(night, from: TabNavigation(tab: .feed))
        XCTAssertEqual(next.scrollTarget, .night(night))
    }

    // MARK: E1: the untagged rule in the app

    func testRowOnYourUntaggedNight() {
        let ev = Evening(id: night, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-12", stopIds: [])
        XCTAssertTrue(UntaggedNight.showsAddPeopleRow(ev, tagged: [], tagsKnown: true))
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagged: [], tagsKnown: false), "tags still loading")
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagged: [sam], tagsKnown: true))
    }

    /// Your copy of a friend's night: someone tagged you, so it never asks.
    func testNoRowOnYourCopyOfAFriendsNight() {
        RankedCopies.record(source: "source-night", copy: night)
        let ev = Evening(id: night, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-12", stopIds: [])
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagged: [], tagsKnown: true))
    }

    /// Adding a name on "Who was there?" takes the row away.
    func testAddingANameRemovesTheRow() throws {
        let m = model(person: "")
        m.addPeople(nightId: night, person: "Maya", friends: [])
        let ev = try XCTUnwrap(m.db.evenings[night])
        XCTAssertEqual(ev.person, "Maya")
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagged: [], tagsKnown: true))
    }

    /// Tagging someone on Lore takes it away too.
    func testTaggingSomeoneRemovesTheRow() throws {
        let m = model(person: "")
        m.addPeople(nightId: night, person: "", friends: [sam])
        let ev = try XCTUnwrap(m.db.evenings[night])
        let tagged = NightTagFetch.idle.friends(on: night, local: m.db.nightTags[night] ?? [])
        XCTAssertEqual(tagged.map(\.id), [sam.id])
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagged: tagged, tagsKnown: true))
    }
}
