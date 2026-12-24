import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// A1: the add flow ends on the night's share card, naming who was there after "Who was there?".
/// E1: every night of yours gets the quiet row: "Who was there?", then "Anyone else?" once anyone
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

    private var models: [AppModel] = []

    override func tearDown() async throws {
        // Their saves run on after the test: left alone, they went out in the next one.
        for model in models { await model.peopleWritesDoneForTesting() }
        models = []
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
        models.append(m)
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

    /// VoiceOver says what's on the card, who was there and the score of a night you loved included
    /// (Noah, Dec 23: the card shows the best of the night's page).
    func testTheCardReadsAsOneImageToVoiceOver() throws {
        let content = AddFlowView.shareEndData(result(), savedPerson: "Ben, Jake & Sam").storyContent
        let people = try XCTUnwrap(StoryCardView.fittedPeople(content)?.words)
        XCTAssertEqual(people, "with Ben, Jake and 1 more")
        let day = formatDateLabelWeekday("2026-12-12")
        XCTAssertEqual(content.spoken(people: people, prints: 0),
                       "Share card: WV Holiday Bar Crawl. \(day). Scored 8.6, with Ben, Jake and 1 more. "
                           + "Dante, 9:40 PM. Employees Only, 1:05 AM")
    }

    /// Closing the flow still lands on Profile → Nights on the night (#304's fix).
    func testClosingLandsOnTheNight() {
        let next = TabNavigation.afterLoggingNight(night, from: TabNavigation(tab: .feed))
        XCTAssertEqual(next.scrollTarget, .night(night))
    }

    // MARK: E1: the untagged rule in the app

    func testRowOnEveryNightOfYours() {
        let ev = Evening(id: night, title: "WV Holiday Bar Crawl", person: "Maya", date: "2026-12-12", stopIds: [])
        XCTAssertTrue(UntaggedNight.showsAddPeopleRow(ev, tagsKnown: true))
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagsKnown: false), "tags still loading")
    }

    /// Your copy of a friend's night: someone tagged you, so it never asks.
    func testNoRowOnYourCopyOfAFriendsNight() {
        RankedCopies.record(source: "source-night", copy: night)
        let ev = Evening(id: night, title: "WV Holiday Bar Crawl", person: "", date: "2026-12-12", stopIds: [])
        XCTAssertFalse(UntaggedNight.showsAddPeopleRow(ev, tagsKnown: true))
    }

    // MARK: Opened again with everyone filled in

    private var samName: String { whoName(of: sam) }

    func testAddingToANightKeepsWhoWasThere() {
        let m = model(person: "Maya")
        m.editPeople(nightId: night, person: "Maya", friends: [sam], opened: WhoPeople(person: "Maya", tagged: [])) { _, _ in }
        XCTAssertEqual(WhoPeople(person: m.db.evenings[night]?.person ?? "", tagged: [sam]).pending, ["Maya"])
        XCTAssertEqual(m.friendsOn(night, fetch: .idle).map(\.id), [sam.id])
    }

    /// The tag came from the server: the copy of it read before goes with him.
    func testTakingSomeoneOffHidesTheServersTagToo() {
        let m = model(person: "\(samName) and Maya")
        let server = NightTagFetch.loaded([night: [NightTag(friend: sam, stopId: nil)]])
        let opened = WhoPeople(person: "\(samName) and Maya", tagged: [sam])
        XCTAssertEqual(opened.pending, ["Maya"])
        m.editPeople(nightId: night, person: "Maya", friends: [], opened: opened) { _, _ in }
        XCTAssertEqual(m.db.evenings[night]?.person, "Maya")
        XCTAssertTrue(m.friendsOn(night, fetch: server).isEmpty)
    }

    /// Theo becomes an account: the name goes, and so does the invite waiting under it.
    func testMatchingANameDropsItsInvite() async {
        let m = model(person: "Theo and Dev")
        let dropped = expectation(description: "Theo's row")
        m.editPeople(nightId: night, person: "Dev", friends: [sam],
                     opened: WhoPeople(person: "Theo and Dev", tagged: [])) { names, _ in
            XCTAssertEqual(names, ["Theo"])
            dropped.fulfill()
        }
        await fulfillment(of: [dropped], timeout: 5)
    }

    func testSavingWithNoChangeKeepsTheTextAsTyped() {
        let m = model(person: "Ben, Jake & Sam")
        let opened = WhoPeople(person: "Ben, Jake & Sam", tagged: [])
        m.editPeople(nightId: night, person: opened.person, friends: [], opened: opened) { _, _ in XCTFail("nobody went") }
        XCTAssertEqual(m.db.evenings[night]?.person, "Ben, Jake & Sam")
    }
}
