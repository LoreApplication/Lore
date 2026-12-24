import XCTest
import LoreCore
@testable import LoreApp

/// Activity's own rows (ActivityPromptRows.swift) on made-up reads: a friend's night becomes a
/// question, the answer is remembered, and a read that fails only leaves out its own rows.
@MainActor
final class ActivityPromptsAppTests: XCTestCase {
    private struct Offline: Error {}

    private let me = "0de00000-0000-4000-8000-0000000000e0"
    private let sam = "0de00000-0000-4000-8000-0000000000b1"
    private let theirs = "0de00000-0000-4000-8000-0000000000a1"
    private let mine = "0de00000-0000-4000-8000-0000000000a2"
    private var defaults: UserDefaults!
    private let suite = "ActivityPromptsAppTests"
    private let now = Date(timeIntervalSince1970: 1_797_900_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private var today: String { WeekRhythm.dayString(now, calendar: .current) }

    /// Sam's night at `place`, as the server sends it.
    private func samsNight(kind: String = "venue") throws -> SBNight {
        let created = ISO8601DateFormatter().string(from: now.addingTimeInterval(-3600))
        let json = """
        {"id":"\(theirs)","user_id":"\(sam)","title":"Dante","person":"","date":"\(today)","score":8.1,
         "created_at":"\(created)","visibility":"public",
         "stops":[{"id":"s1","name":"Dante","category":"Drinks","highlight":false,"place_kind":"\(kind)"}],
         "night_tags":[]}
        """
        return try JSONDecoder().decode(SBNight.self, from: Data(json.utf8))
    }

    private func myDatabase() -> AppDatabase {
        AppDatabase(items: ["v1": Venue(id: "v1", name: "Dante", category: .other, eveningId: mine)],
                    evenings: [mine: Evening(id: mine, title: "Drinks", person: "Ava", date: today, stopIds: ["v1"])])
    }

    private func source(night: SBNight, asks: Bool = true, result: NightAskRules.AskResult? = .asked) -> ActivityPromptSource {
        let friend = SBFriend(id: sam, username: "samokafor", displayName: "Sam Okafor", avatarUrl: nil)
        return ActivityPromptSource(
            ownPeople: { throw Offline() }, follows: { [friend] }, nights: { _, _ in [night] }, takes: { _, _ in throw Offline() },
            saved: { throw Offline() }, tags: { _ in [:] },
            askable: { ids in
                guard asks else { throw Offline() }
                return Set(ids)
            },
            ask: { _ in
                guard let result else { throw Offline() }
                return result
            })
    }

    private func model(_ source: ActivityPromptSource) -> ActivityPromptsModel {
        let me = self.me, now = self.now
        return ActivityPromptsModel(source: source, store: ActivityPromptStore(defaults: defaults),
                                    userId: { me }, now: { now }, calendar: .current)
    }

    func testIWasThereAsksSamAndIsRemembered() async throws {
        let reads = source(night: try samsNight())
        let m = model(reads)
        await m.load(db: myDatabase())
        let row = try XCTUnwrap(m.items.first)
        XCTAssertEqual(row.text, "Sam added Dante. Were you there?")
        await m.ask(row)
        XCTAssertEqual(m.settled[row.id], "Asked Sam.")
        XCTAssertEqual(m.items.first?.id, row.id, "it settles where it is")

        let again = model(reads)
        await again.load(db: myDatabase())
        XCTAssertEqual(again.items.map(\.text), ["Sam added Dante"], "never asked twice")
    }

    func testNotMeLeavesAPlainRowAtOnce() async throws {
        let m = model(source(night: try samsNight()))
        await m.load(db: myDatabase())
        m.no(try XCTUnwrap(m.items.first))
        XCTAssertEqual(m.items.map(\.text), ["Sam added Dante"])
    }

    func testAFailedAskSaysSoAndCanBeTriedAgain() async throws {
        let m = model(source(night: try samsNight(), result: nil))
        await m.load(db: myDatabase())
        let row = try XCTUnwrap(m.items.first)
        await m.ask(row)
        XCTAssertNil(m.settled[row.id])
        XCTAssertEqual(m.failures[row.id], ActivityPromptCopy.askFailed)
        XCTAssertFalse(m.busy.contains(row.id))
        XCTAssertEqual(ActivityPromptStore(defaults: defaults).answered(me), [])
    }

    /// Before the migration is applied: no question, and the night still shows.
    func testWithoutTheServerTheNightIsAPlainRow() async throws {
        let m = model(source(night: try samsNight(), asks: false))
        await m.load(db: myDatabase())
        XCTAssertEqual(m.items.map(\.text), ["Sam added Dante"])
    }

    func testSomeonesPlaceIsNeverMatchedOn() async throws {
        let m = model(source(night: try samsNight(kind: "private")))
        await m.load(db: myDatabase())
        XCTAssertEqual(m.items.map(\.kind), [.added])
    }

    /// Noah, Dec 24: one haptic for a tap, never two on top of each other.
    func testEachTapPlaysOneHaptic() async throws {
        var played: [String] = []
        FaceliftHaptics.onPlay = { played.append($0) }
        defer { FaceliftHaptics.onPlay = nil }

        let m = model(source(night: try samsNight()))
        await m.load(db: myDatabase())
        XCTAssertEqual(played, [], "loading is silent")
        let row = try XCTUnwrap(m.items.first)
        m.open(row)
        XCTAssertEqual(played, ["logTap"])

        played = []
        await m.ask(row)
        XCTAssertEqual(played, ["saved"], "it reached Sam")

        played = []
        let other = model(source(night: try samsNight(kind: "venue")))
        await other.load(db: myDatabase())
        other.no(row)
        XCTAssertEqual(played, ["selection"])
    }

    func testLoggingOutClearsThem() async throws {
        let m = model(source(night: try samsNight()))
        await m.load(db: myDatabase())
        m.reset()
        XCTAssertTrue(m.items.isEmpty)
    }

    /// The rows sit in Activity's list, on a phone at the largest text, and the empty state goes.
    func testTheRowsShowInActivity() throws {
        let shared = ActivityPromptsModel.shared
        defer { shared.reset() }
        shared.show(ActivityPromptShots.items("prompts-activity", now: Date()))
        let view = ActivityView(model: AppModel(), activity: ActivityModel(), loads: false, previewRequests: [])
        try ScreenElements.read(view) { elements in
            let labels = elements.compactMap(\.accessibilityLabel)
            XCTAssertTrue(labels.contains { $0.contains("Sam added Dante. Were you there?") }, "\(labels)")
            XCTAssertTrue(labels.contains { $0.contains("I was there") }, "\(labels)")
            XCTAssertFalse(labels.contains { $0.contains(EmptyStates.activity.line) }, "the empty state stayed")
        }
    }
}
