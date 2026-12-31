import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Nights people can join, in the app: hidden until the server has them, one link per plan, and your log
/// the morning after. Offline: `WeekPlans` reads made-up plans, and `StubNetwork` answers the rest.
@MainActor
final class PlanInviteAppTests: XCTestCase {
    private let me = "0de00000-0000-4000-8000-0000000000c1"
    private let token = "0123456789abcdef0123456789abcdef"
    private struct Offline: Error {}

    private var draft: PlanDraft {
        var d = PlanDraft(startsAt: Date(timeIntervalSince1970: 1_798_675_200))
        d.name = "One before New Year's"
        d.add(InviteStop(name: "Dante", area: "Greenwich Village", latitude: 40.7, longitude: -74, category: .drinks))
        return d
    }

    private func source(live: Bool = true) -> WeekPlansSource {
        WeekPlansSource(sent: { [] }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in }, isLive: { live })
    }

    func testItStaysHiddenUntilTheServerHasIt() async {
        let before = WeekPlans(source: source(live: false))
        await before.refresh()
        XCTAssertFalse(before.canMake)
        let after = WeekPlans(source: source())
        XCTAssertFalse(after.canMake)
        await after.refresh()
        XCTAssertTrue(after.canMake)
    }

    func testTheServerIsAskedOnceAndAMissingFunctionMeansNo() async throws {
        let session = TestSession.signedIn(me)
        defer { StubNetwork.stop(); session.end() }
        StubNetwork.start { _ in (404, #"{"code":"PGRST202","message":"no function"}"#) }
        let missing = await SupabaseAPI.shared.plansOpenToALink()
        XCTAssertFalse(missing)
        StubNetwork.start { _ in (200, "null") }
        let live = await SupabaseAPI.shared.plansOpenToALink()
        XCTAssertTrue(live)
        let nothing = try await SupabaseAPI.shared.fetchPlanInvite(token: token)
        XCTAssertNil(nothing)
    }

    /// The answer was lost, but the plan was saved: the same link, not a second plan.
    func testAPlanWhoseAnswerWasLostIsFoundAgain() async throws {
        let draft = self.draft
        var saved = false
        var from = source()
        from.save = { _, _ in saved = true; throw Offline() }
        from.sent = { [token, me] in
            saved ? [SentPlan(id: "p", ownerId: me, title: "One before New Year's", startsAt: draft.startsAt, expiresAt: .distantFuture,
                              stops: ["Dante"], joiners: [], shareToken: token, places: draft.stops.map(\.place))] : []
        }
        let made = try await WeekPlans(source: from).save(draft)
        XCTAssertEqual(made.link, PlanLink(token: token))
        from.sent = { [] }
        do {
            _ = try await WeekPlans(source: from).save(draft)
            XCTFail("nothing was saved")
        } catch {
            XCTAssertEqual((error as? PlanProblem)?.line, PlanInviteCopy.sendFailed)
        }
    }

    func testSayingYesSaysWhatWentWrong() async {
        var from = source()
        for (answer, line) in [("joined", nil), ("full", PlanInviteCopy.full), ("unavailable", PlanInviteCopy.gone)] {
            from.join = { _ in answer }
            let said = await WeekPlans(source: from).join(token: token)
            XCTAssertEqual(said, line)
        }
        from.join = { _ in throw Offline() }
        let offline = await WeekPlans(source: from).join(token: token)
        XCTAssertEqual(offline, PlanInviteCopy.joinFailed)
    }

    /// Opened from its link before Your plans had loaded: the server was never asked, and nothing said so.
    func testTakingSomeoneOffAsksTheServerWhenYourPlansHaventLoaded() async {
        let sam = PlanJoiner(userId: "0de00000-0000-4000-8000-0000000000c2", friend: nil)
        var asked: [String] = []
        var from = source()
        from.remove = { asked += [$0, $1] }
        let done = await WeekPlans(source: from).remove(sam, from: "p")
        XCTAssertNil(done)
        XCTAssertEqual(asked, ["p", sam.userId])
        from.remove = { _, _ in throw Offline() }
        let failed = await WeekPlans(source: from).remove(sam, from: "p")
        XCTAssertNotNil(failed)
    }

    /// The page's own line is behind the sheet the names are on.
    func testTheSheetSaysWhenSomeoneCouldntBeTakenOff() {
        var invite = PlanInvite(id: "p", title: "Dante", startsAt: nil, stops: [], isMine: true)
        invite.people = [SBFriend(id: "s", username: "sam", displayName: "Sam", avatarUrl: nil)]
        func height(_ problem: String?) -> CGFloat {
            XLLayoutProbe.fittingSize(PlanPeopleSheet(invite: invite, problem: problem, onRemove: { _ in }), width: 393, size: .large).height
        }
        XCTAssertGreaterThan(height(PlanCopy.removeFailed), height(nil))
    }

    // MARK: The morning after

    func testYourLogOpensFilledInFromThePlan() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let start = utc.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 20))!
        let plan = SentPlan(id: "p", ownerId: me, title: "One before New Year's", startsAt: start, expiresAt: .distantFuture, stops: [],
                            joiners: [], places: [
                                InviteStop(name: "Dante", at: start, latitude: 40.7, longitude: -74, category: .drinks),
                                InviteStop(name: "Sam's place", at: start.addingTimeInterval(5 * 3600), isPrivate: true),
                            ])
        var flow = FlowState()
        flow.date = "2026-12-30"
        flow.fill(from: plan, calendar: utc)
        XCTAssertEqual(flow.title, "One before New Year's")
        XCTAssertEqual(flow.stops.map(\.name), ["Dante", "Sam's place"])
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [20 * 60, 60])
        XCTAssertEqual(flow.stops.map(\.category), [.drinks, .other])
        XCTAssertEqual(flow.stops.map(\.subtype), [nil, PrivatePlace.subtype], "someone's place stays private")
        XCTAssertEqual(flow.person, "", "nobody is on it until you save")
        XCTAssertFalse(LogDateChange.stays(flow.stops[0].fill, on: "2026-12-31"), "it goes with its night")
        flow.stops[0].name = "Smalls"
        XCTAssertTrue(LogDateChange.stays(flow.stops[0].fill, on: "2026-12-31"), "what you changed is yours")
    }

    func testAPlanFrom101FillsInToo() {
        let plan = SentPlan(id: "p", ownerId: me, title: "Saturday at Dante", startsAt: nil, expiresAt: .distantFuture,
                            stops: ["Dante", "Smalls"], joiners: [])
        var flow = FlowState()
        flow.fill(from: plan)
        XCTAssertEqual(flow.stops.map(\.timeMinutes), [20 * 60, 20 * 60 + 75])
    }

    // MARK: The views

    func testTheCodeIsDrawnOnThePhone() throws {
        let link = try XCTUnwrap(PlanLink(token: token))
        XCTAssertNotNil(PlanCodeSheet.code(link.urlString))
    }

    func testTheScreensDrawAtStandardAndXLText() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let row = XLLayoutProbe.fittingSize(WeekPlansSection(sent: [], joined: [], canMake: true, onOpen: { _ in }), width: 393, size: size)
            XCTAssertGreaterThanOrEqual(row.height, 44)
            XCTAssertLessThanOrEqual(row.width, 393.5)
        }
        XCTAssertEqual(Set(PlanShot.screens).count, 26)
    }
}
