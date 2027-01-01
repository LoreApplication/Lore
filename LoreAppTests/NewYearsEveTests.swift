import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The app's side of the New Year's Eve card, the look and "Our NYE, ranked". The date window, time zones and the
/// card's wording are tested in LoreCore (NewYearsEvePromptTests, OurNYETests).
@MainActor
final class NewYearsEveTests: XCTestCase {

    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "NewYearsEveTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: The prompt

    func testClosingThePromptIsRememberedPerAccount() {
        let store = NewYearsEvePromptStore(defaults: defaults)
        XCTAssertNil(store.dismissedNight(userId: "A1"))
        store.dismiss(night: "2026-12-31", userId: "A1")
        XCTAssertEqual(NewYearsEvePromptStore(defaults: defaults).dismissedNight(userId: "a1"), "2026-12-31")
        XCTAssertNil(store.dismissedNight(userId: "b2"))
        store.dismiss(night: "2026-12-31", userId: nil)
        XCTAssertNil(store.dismissedNight(userId: nil))
    }

    func testOpeningOnTheNightIsRememberedPerAccount() {
        let store = NewYearsEvePromptStore(defaults: defaults)
        store.markOpened(night: "2026-12-31", userId: "A1")
        XCTAssertEqual(store.openedNight(userId: "a1"), "2026-12-31")
        XCTAssertNil(store.openedNight(userId: "b2"))
        XCTAssertNil(store.dismissedNight(userId: "a1"), "opened isn't closed: the card stays")
        store.forgetOpened(userId: "a1")
        XCTAssertNil(store.openedNight(userId: "a1"))
    }

    // MARK: The look

    /// It follows the clock both ways, and holds nothing of its own.
    func testTheLookGoesOffWithTheClock() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        var time = at(2026, 12, 30, 12)
        let calendar = cal
        let model = NewYearsModel(now: { time }, calendar: { calendar })
        XCTAssertNil(model.look)
        time = at(2026, 12, 31, 20)
        model.refresh()
        XCTAssertEqual(model.look?.moment, .eve)
        time = at(2027, 1, 1, 9)
        model.refresh()
        XCTAssertEqual(model.look?.moment, .day)
        time = at(2027, 1, 2, 9)
        model.refresh()
        XCTAssertNil(model.look)
    }

    /// Tests and journeys run on an ordinary day, whatever day CI runs.
    func testTheTestClockIsAnOrdinaryDay() {
        XCTAssertNil(NewYearsLook.at(NewYearsClock.now(), calendar: .current))
        XCTAssertNil(newYearsEveToAskAbout(now: NewYearsClock.now(), calendar: .current))
    }

    /// The nights in the app's database hide the prompt, through the rule the reminder uses.
    func testANightInTheLibraryHidesThePrompt() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ month: Int, _ day: Int, _ hour: Int, year: Int = 2027) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        func prompt(_ date: String, loggedAt: Date?) -> String? {
            let night = Evening(id: "n", title: "Rooftop countdown", person: "", date: date, stopIds: [],
                                loggedAt: loggedAt)
            return newYearsEvePromptNight(
                now: at(1, 1, 10), calendar: cal, libraryLoaded: true,
                loggedNightDates: LastNightReminderScheduler.loggedNightDates([night], calendar: cal),
                dismissedNight: nil)
        }
        XCTAssertNil(prompt("2026-12-31", loggedAt: at(1, 1, 9)))
        XCTAssertNil(prompt("2026-12-31", loggedAt: nil))
        XCTAssertNil(prompt("2027-01-01", loggedAt: at(1, 1, 2)), "logged at 2 AM, still that night")
        XCTAssertEqual(prompt("2026-12-30", loggedAt: nil), "2026-12-31")
    }

    /// Once the prompt has had the morning, that night's reminder isn't set again. New Year's Eve has
    /// its own (`NewYearsReminder`); the ordinary one leaves that night alone, asked about or not.
    func testNoReminderOnceThePromptHasAsked() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ hour: Int) -> Date {
            cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: hour))!
        }
        func decide(asked: Set<String>, pending: Date? = nil) -> NewYearsReminder.Decision {
            NewYearsReminder.decide(now: at(1), calendar: cal, allowed: true, doneNights: asked, pending: pending)
        }
        XCTAssertEqual(decide(asked: []), .set(at(11)))
        XCTAssertEqual(decide(asked: ["2026-12-31"]), .remove)
        XCTAssertEqual(decide(asked: ["2026-12-31"], pending: at(11)), .remove)
        XCTAssertNil(LastNightReminderScheduler.makeRequest(now: at(1), calendar: cal, loggedNightDates: []))
        XCTAssertNil(LastNightReminderScheduler.makeRequest(now: at(1), calendar: cal, loggedNightDates: [],
                                                            debriefShownNight: "2026-12-31"))
    }

    // MARK: The add flow

    func testThePromptsDateOpensTheFormOnDecember31() {
        var flow = FlowState()
        LogDraftSession(store: nil).begin(&flow, prefillDate: "2026-12-31")
        XCTAssertEqual(flow.date, "2026-12-31")
        XCTAssertTrue(LogNightView.asksAboutNewYearsEve(openedFromPrompt: true, date: flow.date))
    }

    func testTheNewYearsEveWordingIsOnlyForThatNightFromThePrompt() {
        XCTAssertFalse(LogNightView.asksAboutNewYearsEve(openedFromPrompt: false, date: "2026-12-31"))
        XCTAssertFalse(LogNightView.asksAboutNewYearsEve(openedFromPrompt: true, date: "2026-12-28"))
    }

    // MARK: "Our NYE, ranked"

    /// From `compare_night`'s answer to the card: a private copy never gets a name or a place.
    func testCompareNightRowsBecomeTheCard() throws {
        let json = """
        [{"user_id":"u1","username":"noah","display_name":null,"avatar_url":null,"night_id":"n1",
          "bucket":"loved","rank_index":1,"is_owner":true,"status":"owner"},
         {"user_id":"u2","username":"sam","display_name":"Sam","avatar_url":null,"night_id":"n2",
          "bucket":"loved","rank_index":0,"is_owner":false,"status":"ranked"},
         {"user_id":null,"username":null,"display_name":null,"avatar_url":null,"night_id":null,
          "bucket":null,"rank_index":null,"is_owner":false,"status":"private"}]
        """
        let rows = try JSONDecoder().decode([SBCompareRow].self, from: Data(json.utf8))
        let sides = compareSides(rows: compareSideRows(rows), myId: "u1")
        XCTAssertTrue(showsOurNYE(nightDate: "2026-12-31", sides: sides))
        XCTAssertEqual(ourNYERows(sides).map(\.name), ["You", "Sam", "Someone else who was there"])
        XCTAssertEqual(ourNYERows(sides).map(\.rank), ["#2", "#1", nil])
        XCTAssertEqual(ourNYERows(sides, forSharing: true).map(\.name), ["You", "Sam"])
    }

    /// Regression: when the ranks couldn't load, the screen said "Try again." with nothing to tap.
    func testTheTryAgainButtonLoadsTheComparisonAgain() throws {
        let json = """
        [{"user_id":"u1","username":"sam","display_name":"Sam","avatar_url":null,"night_id":"n1",
          "bucket":"loved","rank_index":1,"is_owner":true,"status":"owner"},
         {"user_id":"u2","username":"jordan","display_name":"Jordan","avatar_url":null,"night_id":"n2",
          "bucket":"loved","rank_index":0,"is_owner":false,"status":"ranked"}]
        """
        let rows = try JSONDecoder().decode([SBCompareRow].self, from: Data(json.utf8))
        var calls: [String] = []
        let view = CompareView(sourceNightId: "night-1", title: "Jazz and a late slice", dateLabel: "Dec 31",
                               nightDate: "2026-12-31", isPresented: .constant(true), fetch: { id in
            calls.append(id)
            if calls.count == 1 { throw URLError(.notConnectedToInternet) }
            return rows
        })
        try ScreenElements.read(view, once: { ScreenElements.button("Try again", in: $0) != nil }) { elements in
            XCTAssertEqual(calls, ["night-1"])
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains("Couldn't load the comparison. No connection."), "\(labels)")
            let button = try XCTUnwrap(ScreenElements.button("Try again", in: elements))
            XCTAssertTrue(button.accessibilityActivate())
            Until.spin { calls.count > 1 }
            // And no third.
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            XCTAssertEqual(calls, ["night-1", "night-1"])
        }
    }

    func testTheMessageOverTheButtonDoesNotRepeatIt() {
        XCTAssertEqual(compareLoadFailedText("Couldn't load the comparison. Try again."),
                       "Couldn't load the comparison.")
        XCTAssertEqual(compareLoadFailedText("Couldn't load the comparison. Sign in to compare."),
                       "Couldn't load the comparison. Sign in to compare.")
    }

    private let sides = [CompareSide(name: "noah", position: 12, bucket: .fine, isMe: true),
                         CompareSide(name: "Maximiliana_Featherstonehaugh", position: 2, bucket: .loved, isMe: false),
                         CompareSide(name: "Sam", position: 9, bucket: .meh, isMe: false), .anonymous]

    /// Both cards keep to the width they are given at every text size, and grow taller instead.
    func testCardsFitTheScreenAtEveryTextSize() {
        let width = XLLayoutProbe.phone.width - 2 * XLLayoutProbe.pagePadding
        let prompt = NewYearsEvePromptCard(onLog: {}, onRegularNight: {}, onDismiss: {})
        let card = OurNYECard(sides: sides, nightDate: "2026-12-31")
        let badge = NYEBadgeTile()
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5] {
            XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(prompt, width: width, size: size).width, width + 0.5, "\(size)")
            XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(card, width: width, size: size).width, width + 0.5, "\(size)")
            XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(badge, width: width, size: size).width, width + 0.5, "\(size)")
        }
        XCTAssertGreaterThan(XLLayoutProbe.fittingSize(card, width: width, size: .accessibility3).height,
                             XLLayoutProbe.fittingSize(card, width: width, size: .large).height)
    }
}
