import XCTest
@testable import LoreCore

/// "Only me" (docs/private-nights.md): what the phone may say about it, and that the choice is kept
/// wherever a night waits on the phone.
final class NightPrivacyTests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private let friend = "99999999-9999-4999-8999-999999999999"

    private func library(_ privacy: NightPrivacy?) -> AppDatabase {
        var db = AppDatabase()
        for id in ["mine", "shared"] {
            db.items["stop-" + id] = Venue(id: "stop-" + id, name: "Dante", category: .drinks, eveningId: id, bucket: .loved)
            db.catRanks[.drinks, default: []].append("stop-" + id)
            db.evenings[id] = Evening(id: id, title: id, person: "", date: "2026-12-19", stopIds: ["stop-" + id])
            db.eveningBucket[id] = .loved
            db.eveningRank.append(id)
        }
        db.evenings["mine"]?.privacy = privacy
        return db
    }

    // MARK: Never a lock on a guess

    func testTheServersWordWinsOverTheKeptRecord() {
        // Shared on another phone since: an old record must not bring the lock back.
        XCTAssertNil(NightPrivacy.merged(kept: .onlyMe, server: nil, savedBefore: true))
        XCTAssertNil(NightPrivacy.merged(kept: .onlyMe, server: nil, savedBefore: false))
        XCTAssertEqual(NightPrivacy.merged(kept: nil, server: .onlyMe, savedBefore: true), .onlyMe)
        XCTAssertEqual(NightPrivacy.merged(kept: .onlyMePending, server: .onlyMe, savedBefore: false), .onlyMe)
    }

    func testARequestTheServerHasntHadStaysARequest() {
        XCTAssertEqual(NightPrivacy.merged(kept: .onlyMePending, server: nil, savedBefore: false), .onlyMePending)
        XCTAssertNil(NightPrivacy.merged(kept: .onlyMePending, server: nil, savedBefore: true))
    }

    // MARK: Kept while the night waits

    func testTheOutboxKeepsTheChoice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NightPrivacyTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = NightOutbox(root: root)
        let night = try XCTUnwrap(OutboxNight(nightId: "mine", in: library(.onlyMe), ownerId: me, createdAt: Date()))
        XCTAssertTrue(outbox.save(night))
        outbox.update("mine", ownerId: me) { $0.recordFailure("offline", at: Date(), kind: .passing, random: 0) }

        let back = try XCTUnwrap(NightOutbox(root: root).night("mine", ownerId: me))
        XCTAssertEqual(back.evening.privacy, .onlyMe)
        // It follows a switch, and goes back into the library as it was.
        XCTAssertEqual(back.refreshed(from: library(.onlyMePending)).evening.privacy, .onlyMePending)
        var empty = AppDatabase()
        back.insert(into: &empty)
        XCTAssertEqual(empty.evenings["mine"]?.privacy, .onlyMe)
    }

    func testANightKeptBeforeOnlyMeIsShared() throws {
        let old = #"{"id":"n","title":"Smalls","person":"","date":"2026-12-19","stopIds":[]}"#
        XCTAssertNil(try JSONDecoder().decode(Evening.self, from: Data(old.utf8)).privacy)
    }

    func testADraftKeepsTheChoice() throws {
        let draft = LogDraft(ownerId: me, title: "Smalls", date: "2026-12-19", stops: [], onlyMe: true)
        XCTAssertEqual(try JSONDecoder().decode(LogDraft.self, from: JSONEncoder().encode(draft)).onlyMe, true)
        let old = #"{"version":1,"title":"","date":"2026-12-19","stops":[],"savedAt":0}"#
        XCTAssertNil(try JSONDecoder().decode(LogDraft.self, from: Data(old.utf8)).onlyMe)
    }

    // MARK: Anything made to be shared

    func testNothingOfAnOnlyMeNightIsInWhatIsShared() {
        for privacy in [NightPrivacy.onlyMe, .onlyMePending] {
            let shared = library(privacy).withoutOnlyMe
            XCTAssertEqual(Array(shared.evenings.keys), ["shared"])
            XCTAssertEqual(shared.eveningRank, ["shared"])
            XCTAssertEqual(Array(shared.items.keys), ["stop-shared"])
        }
        XCTAssertEqual(library(nil).withoutOnlyMe.eveningRank, ["mine", "shared"])
    }

    func testACopyMadeBeforeASwitchTakesTheSwitch() {
        var copy = library(nil)
        copy.keepPrivacy(from: library(.onlyMe))
        XCTAssertEqual(copy.evenings["mine"]?.privacy, .onlyMe)
        copy.keepPrivacy(from: library(nil))
        XCTAssertNil(copy.evenings["mine"]?.privacy)
    }

    // MARK: The words

    func testGoingPrivateSaysWhoItTouches() {
        func say(_ facts: OnlyMeFacts) -> String { OnlyMeCopy.message(toOnlyMe: true, facts: facts) }
        // A link is a copy: one already sent keeps what it has (docs/night-link.md).
        let links = " A link you've already sent may still show its name and places."
        XCTAssertEqual(say(OnlyMeFacts(tagged: [])), "Nobody else will see this night." + links)
        XCTAssertEqual(say(OnlyMeFacts(tagged: ["Sam"])),
                       "Nobody else will see this night. Sam is tagged and won't see it either." + links)
        XCTAssertEqual(say(OnlyMeFacts(tagged: ["Sam", "Ava"], friendsAddedTakes: true, friendsAddedPhotos: true)),
                       "Nobody else will see this night. Sam and Ava are tagged and won't see it either. "
                       + "The takes and photos friends added stay on it, and come back if you share it again." + links)
        // Offline, nobody is left out by being unknown.
        XCTAssertEqual(say(OnlyMeFacts()), "Nobody else will see this night. Friends tagged on it won't either." + links)
    }

    func testGoingSharedSaysWhoWillSeeIt() {
        func say(_ tagged: [String]?, _ isPrivateAccount: Bool?) -> String {
            OnlyMeCopy.message(toOnlyMe: false, facts: OnlyMeFacts(tagged: tagged, isPrivateAccount: isPrivateAccount))
        }
        XCTAssertEqual(say([], false), "The people who follow you will see it.")
        XCTAssertEqual(say(nil, false), "The people who follow you will see it, and anyone tagged on it.")
        XCTAssertEqual(say(["Sam", "Ava", "Jo", "Kai"], false),
                       "The people who follow you will see it, and so will Sam, Ava and 2 more, tagged on it.")
        // Private, or not known: being tagged isn't enough.
        for account in [true, nil] as [Bool?] {
            XCTAssertEqual(say([], account), "The people who follow you will see it.")
            for tagged in [["Sam"], nil] as [[String]?] {
                XCTAssertEqual(say(tagged, account),
                               "The people who follow you will see it. Friends tagged on it will too, if they follow you.")
            }
        }
    }
}
