import XCTest
@testable import LoreCore

/// New night out keeps a draft once anything is entered, and its X asks before discarding.
final class LogDraftTests: XCTestCase {

    // MARK: Has anything been entered?

    func testAnEmptyFormHasNoContent() {
        XCTAssertFalse(LogDraftRules.hasContent(title: "", stopCount: 0, date: "2026-12-10",
                                                startDate: "2026-12-10"))
    }

    func testANameIsContent() {
        XCTAssertTrue(LogDraftRules.hasContent(title: "WV Holiday Bar Crawl", stopCount: 0,
                                               date: "2026-12-10", startDate: "2026-12-10"))
    }

    func testANameOfOnlySpacesIsNotContent() {
        XCTAssertFalse(LogDraftRules.hasContent(title: "  \n ", stopCount: 0, date: "2026-12-10",
                                                startDate: "2026-12-10"))
    }

    /// Times, the star and photos all live on stops, so one stop is enough.
    func testAStopIsContent() {
        XCTAssertTrue(LogDraftRules.hasContent(title: "", stopCount: 1, date: "2026-12-10",
                                               startDate: "2026-12-10"))
    }

    func testChangingTheDateIsContent() {
        XCTAssertTrue(LogDraftRules.hasContent(title: "", stopCount: 0, date: "2026-12-06",
                                               startDate: "2026-12-10"))
    }

    /// Regression: Only me turned on first, then Lore closed, and the night came back shared.
    func testOnlyMeIsContent() {
        XCTAssertTrue(LogDraftRules.hasContent(title: "", stopCount: 0, date: "d", startDate: "d", onlyMe: true))
        XCTAssertFalse(LogDraftRules.losesSomething(title: "", stopCount: 0), "closing doesn't ask about it")
    }

    /// It's kept as a draft, but closing doesn't ask about it.
    func testOnlyANameOrAStopIsWorthAskingAbout() {
        XCTAssertFalse(LogDraftRules.losesSomething(title: " \n", stopCount: 0))
        XCTAssertTrue(LogDraftRules.losesSomething(title: "Smalls", stopCount: 0))
        XCTAssertTrue(LogDraftRules.losesSomething(title: "", stopCount: 1))
    }

    /// Morning debrief opens the screen on yesterday: that date wasn't entered by the user.
    func testThePrefilledDateIsNotContent() {
        XCTAssertFalse(LogDraftRules.hasContent(title: "", stopCount: 0, date: "2026-12-09",
                                                startDate: "2026-12-09"))
    }

    // MARK: The X

    func testEmptyFormClosesStraightAway() {
        XCTAssertEqual(LogDraftRules.closeAction(hasContent: false), .closeNow)
    }

    func testFilledFormAsksFirst() {
        XCTAssertEqual(LogDraftRules.closeAction(hasContent: true), .confirmDiscard)
        XCTAssertEqual(LogDraftRules.finishLaterMessage, "Lore keeps it on this phone for 7 days. Tap + to pick it up again.")
    }

    // MARK: Restore

    func testOnlyTheSameAccountGetsTheDraftBack() {
        let draft = LogDraft(ownerId: "user-a", title: "Night", date: "2026-12-06", stops: [])
        XCTAssertTrue(LogDraftRules.canRestore(draft, ownerId: "user-a"))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: "user-b"))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: nil))
    }

    func testADraftFromAnotherVersionIsNotRestored() {
        let draft = LogDraft(version: LogDraft.currentVersion + 1, ownerId: "user-a", title: "Night",
                             date: "2026-12-06", stops: [])
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: "user-a"))
    }

    // MARK: Expiry (7 days)

    private let day: TimeInterval = 24 * 60 * 60
    private let saved = Date(timeIntervalSince1970: 1_800_000_000)

    func testASixDayOldDraftIsRestored() {
        let draft = LogDraft(ownerId: "user-a", title: "Night", date: "2026-12-04", stops: [], savedAt: saved)
        XCTAssertFalse(LogDraftRules.isExpired(draft, now: saved.addingTimeInterval(6 * day)))
        XCTAssertTrue(LogDraftRules.canRestore(draft, ownerId: "user-a", now: saved.addingTimeInterval(6 * day)))
    }

    func testAnEightDayOldDraftIsNotRestored() {
        let draft = LogDraft(ownerId: "user-a", title: "Night", date: "2026-12-02", stops: [], savedAt: saved)
        XCTAssertTrue(LogDraftRules.isExpired(draft, now: saved.addingTimeInterval(8 * day)))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: "user-a", now: saved.addingTimeInterval(8 * day)))
    }

    /// Exactly 7 days still restores; a second later it has expired.
    func testTheLimitIsSevenDays() {
        let draft = LogDraft(ownerId: "user-a", title: "Night", date: "2026-12-03", stops: [], savedAt: saved)
        XCTAssertFalse(LogDraftRules.isExpired(draft, now: saved.addingTimeInterval(7 * day)))
        XCTAssertTrue(LogDraftRules.isExpired(draft, now: saved.addingTimeInterval(7 * day + 1)))
    }

    /// Every field the screen sets survives the trip to disk and back.
    func testDraftRoundTripsThroughJSON() throws {
        let draft = LogDraft(
            ownerId: "user-a", title: "WV Holiday Bar Crawl", date: "2026-12-06",
            stops: [
                LogDraftStop(tmpId: "t1", name: "Los Tacos No. 1", category: .dinner, highlight: true,
                             subtype: "Tacos", area: "Chelsea", price: 1, timeMinutes: 19 * 60 + 30,
                             latitude: 40.74, longitude: -74.0, photoFiles: ["a.jpg", "b.jpg"]),
                LogDraftStop(tmpId: "t2", name: "Typed bar", category: .drinks, timeMinutes: 60),
            ],
            savedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try JSONEncoder().encode(draft)
        XCTAssertEqual(try JSONDecoder().decode(LogDraft.self, from: data), draft)
    }

    /// A best guess stays one on disk, and a draft written before guesses were kept still opens.
    func testABestGuessIsKeptAndOlderDraftsStillOpen() throws {
        let guess = LogDraftStop(tmpId: "t1", name: "Smalls", category: .drinks, timeMinutes: 80,
                                 bestGuess: true, photosInLibrary: 2)
        XCTAssertEqual(try JSONDecoder().decode(LogDraftStop.self, from: JSONEncoder().encode(guess)), guess)
        let old = #"{"tmpId":"t1","name":"Smalls","category":"Drinks","highlight":false,"timeMinutes":80,"photoFiles":[]}"#
        let stop = try JSONDecoder().decode(LogDraftStop.self, from: Data(old.utf8))
        XCTAssertNil(stop.bestGuess)
        XCTAssertNil(stop.photosInLibrary)
    }

    /// Who was there is on the same page (Dec 29 2026): it's kept with the rest, and older drafts still open.
    func testADraftKeepsWhoWasThere() throws {
        let sam = SBFriend(id: "sam", username: "sam", displayName: "Sam", avatarUrl: nil)
        let draft = LogDraft(ownerId: "me", title: "", date: "2026-12-19", stops: [], person: "Sam and Leo", tagged: [sam])
        let back = try JSONDecoder().decode(LogDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(back.person, "Sam and Leo")
        XCTAssertEqual(back.tagged, [sam])
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        old["person"] = nil
        old["tagged"] = nil
        let older = try JSONDecoder().decode(LogDraft.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(older.person)
        XCTAssertNil(older.tagged)
    }

    func testPeopleAloneAreSomethingToLose() {
        XCTAssertTrue(LogDraftRules.hasContent(title: "", stopCount: 0, date: "d", startDate: "d", peopleChanged: true))
        XCTAssertTrue(LogDraftRules.losesSomething(title: "", stopCount: 0, peopleChanged: true))
        XCTAssertFalse(LogDraftRules.losesSomething(title: "", stopCount: 0))
    }
}
