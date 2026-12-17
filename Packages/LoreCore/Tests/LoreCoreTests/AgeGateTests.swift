import XCTest
@testable import LoreCore

/// The 18+ gate at sign up: what Apple's age range means, what happens after a decline or when the
/// API can't answer, and what's kept on the phone (only "18+").
final class AgeGateTests: XCTestCase {

    // MARK: Band mapping

    func testAdultWhenTheRangeStartsAt18OrOver() {
        // Lore asks for one gate (18): sharing an adult gives 18 and up.
        XCTAssertEqual(AgeBand.from(lowerBound: 18, upperBound: nil), .adult)
        // A region's own gates can give a higher range.
        XCTAssertEqual(AgeBand.from(lowerBound: 21, upperBound: nil), .adult)
    }

    func testUnder18WhenTheRangeEndsBefore18() {
        XCTAssertEqual(AgeBand.from(lowerBound: nil, upperBound: 17), .under18)
        // A region's own gates (13, 16, 18): 16–17 and 13–15.
        XCTAssertEqual(AgeBand.from(lowerBound: 16, upperBound: 17), .under18)
        XCTAssertEqual(AgeBand.from(lowerBound: 13, upperBound: 15), .under18)
        XCTAssertEqual(AgeBand.from(lowerBound: nil, upperBound: 12), .under18)
    }

    func testNoBandWhenTheRangeStraddles18() {
        // A region whose top gate is under 18 ("16 and up") can't say either way.
        XCTAssertNil(AgeBand.from(lowerBound: 16, upperBound: nil))
        XCTAssertNil(AgeBand.from(lowerBound: nil, upperBound: nil))
        XCTAssertNil(AgeBand.from(lowerBound: 13, upperBound: 18))
    }

    func testTheBandIsCoarse() {
        XCTAssertEqual(AgeBand.adult.rawValue, "18+")
        XCTAssertEqual(AgeGate.minimumAge, 18)
    }

    // MARK: Next step

    func testSharedAnswers() {
        XCTAssertEqual(AgeGate.step(after: .shared(lowerBound: 18, upperBound: nil), declinesBefore: 0), .pass)
        XCTAssertEqual(AgeGate.step(after: .shared(lowerBound: nil, upperBound: 17), declinesBefore: 0), .block)
        XCTAssertEqual(AgeGate.step(after: .shared(lowerBound: 16, upperBound: nil), declinesBefore: 0),
                       .show(.confirm))
    }

    func testFirstDeclineAsksOnceMoreThenConfirms() {
        XCTAssertEqual(AgeGate.step(after: .declined, declinesBefore: 0), .show(.askAgain))
        XCTAssertEqual(AgeGate.step(after: .declined, declinesBefore: 1), .show(.confirm))
        XCTAssertEqual(AgeGate.step(after: .declined, declinesBefore: 5), .show(.confirm))
    }

    func testUnavailableConfirms() {
        XCTAssertEqual(AgeGate.step(after: .unavailable, declinesBefore: 0), .show(.confirm))
        XCTAssertEqual(AgeGate.step(after: .unavailable, declinesBefore: 1), .show(.confirm))
    }

    // MARK: The whole flow

    /// A scripted run: the system's answers in order, the dialog choices in order.
    private func run(kept: AgeBand? = nil, answers: [AgeGateAnswer], choices: [AgeGateChoice] = [])
        async -> (outcome: AgeGateOutcome, asks: Int, dialogs: [AgeGateDialog], kept: [AgeBand]) {
        var answers = answers, choices = choices
        var asks = 0
        var dialogs: [AgeGateDialog] = []
        var keptBands: [AgeBand] = []
        let outcome = await AgeGate.run(
            kept: kept,
            ask: {
                asks += 1
                return answers.isEmpty ? .unavailable : answers.removeFirst()
            },
            show: { dialog in
                dialogs.append(dialog)
                return choices.isEmpty ? .cancel : choices.removeFirst()
            },
            keep: { keptBands.append($0) })
        return (outcome, asks, dialogs, keptBands)
    }

    func testAdultPassesInOneTapAndIsKept() async {
        let r = await run(answers: [.shared(lowerBound: 18, upperBound: nil)])
        XCTAssertEqual(r.outcome, .passed)
        XCTAssertEqual(r.asks, 1)
        XCTAssertEqual(r.dialogs, [])
        XCTAssertEqual(r.kept, [.adult])
    }

    func testAKept18PlusDoesNotAskAgain() async {
        let r = await run(kept: .adult, answers: [.declined])
        XCTAssertEqual(r.outcome, .passed)
        XCTAssertEqual(r.asks, 0)
        XCTAssertEqual(r.dialogs, [])
    }

    func testUnder18IsBlockedWithNoWayToSelfConfirm() async {
        let r = await run(answers: [.shared(lowerBound: nil, upperBound: 17)], choices: [.confirmAdult])
        XCTAssertEqual(r.outcome, .under18)
        XCTAssertEqual(r.dialogs, [], "never offer \"I'm 18 or older\" after the system says under 18")
        XCTAssertEqual(r.kept, [], "an under-18 answer isn't stored")
        XCTAssertEqual(r.outcome.message, AgeGate.under18Message)
        XCTAssertFalse(r.outcome.passed)
    }

    func testDeclineThenShare() async {
        let r = await run(answers: [.declined, .shared(lowerBound: 18, upperBound: nil)], choices: [.shareAgeRange])
        XCTAssertEqual(r.outcome, .passed)
        XCTAssertEqual(r.asks, 2)
        XCTAssertEqual(r.dialogs, [.askAgain])
        XCTAssertEqual(r.kept, [.adult])
    }

    func testDeclineThenConfirmRightAway() async {
        let r = await run(answers: [.declined], choices: [.confirmAdult])
        XCTAssertEqual(r.outcome, .passed)
        XCTAssertEqual(r.asks, 1, "\"I'm 18 or older\" on the first dialog needs no second sheet")
        XCTAssertEqual(r.dialogs, [.askAgain])
        XCTAssertEqual(r.kept, [.adult])
    }

    func testDeclineTwiceThenConfirm() async {
        let r = await run(answers: [.declined, .declined], choices: [.shareAgeRange, .confirmAdult])
        XCTAssertEqual(r.outcome, .passed)
        XCTAssertEqual(r.asks, 2, "the sheet shows at most twice")
        XCTAssertEqual(r.dialogs, [.askAgain, .confirm])
        XCTAssertEqual(r.kept, [.adult])
    }

    func testDeclineTwiceThenCancel() async {
        let r = await run(answers: [.declined, .declined], choices: [.shareAgeRange, .cancel])
        XCTAssertEqual(r.outcome, .cancelled)
        XCTAssertNil(r.outcome.message, "a cancel says nothing on the form")
        XCTAssertEqual(r.kept, [])
    }

    func testDeclineThenUnder18OnTheSecondSheet() async {
        let r = await run(answers: [.declined, .shared(lowerBound: 13, upperBound: 15)], choices: [.shareAgeRange])
        XCTAssertEqual(r.outcome, .under18)
        XCTAssertEqual(r.dialogs, [.askAgain])
    }

    func testUnavailableFallsBackToAConfirmation() async {
        let confirmed = await run(answers: [.unavailable], choices: [.confirmAdult])
        XCTAssertEqual(confirmed.outcome, .passed)
        XCTAssertEqual(confirmed.asks, 1)
        XCTAssertEqual(confirmed.dialogs, [.confirm])
        XCTAssertEqual(confirmed.kept, [.adult])

        let cancelled = await run(answers: [.unavailable], choices: [.cancel])
        XCTAssertEqual(cancelled.outcome, .cancelled)
        XCTAssertEqual(cancelled.kept, [])
    }

    func testAStraddlingRangeFallsBackToAConfirmation() async {
        let r = await run(answers: [.shared(lowerBound: 16, upperBound: nil)], choices: [.confirmAdult])
        XCTAssertEqual(r.outcome, .passed)
        XCTAssertEqual(r.dialogs, [.confirm])
    }

    func testShareFromTheConfirmDialogCannotLoop() async {
        // `confirm` has no Share button; if one ever got through, it ends like a cancel.
        let r = await run(answers: [.unavailable, .unavailable], choices: [.shareAgeRange])
        XCTAssertEqual(r.outcome, .cancelled)
        XCTAssertEqual(r.asks, 1)
    }

    // MARK: Store

    private func freshDefaults() -> UserDefaults {
        let name = "AgeGateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testStoreKeepsOnly18Plus() {
        let defaults = freshDefaults()
        let store = AgeBandStore(defaults: defaults)
        XCTAssertNil(store.band)
        store.keep(.under18)
        XCTAssertNil(store.band, "an under-18 band is never written")
        XCTAssertNil(defaults.object(forKey: AgeBandStore.key))
        store.keep(.adult)
        XCTAssertEqual(store.band, .adult)
        XCTAssertEqual(defaults.string(forKey: AgeBandStore.key), "18+")
    }

    func testStoreIgnoresJunk() {
        let defaults = freshDefaults()
        defaults.set("21", forKey: AgeBandStore.key)
        XCTAssertNil(AgeBandStore(defaults: defaults).band)
    }

    // MARK: Copy

    func testCopyIsShortAndNamesNoBirthdayField() {
        for line in [AgeGate.askAgainTitle, AgeGate.askAgainMessage, AgeGate.confirmTitle, AgeGate.confirmMessage,
                     AgeGate.under18Message, AgeGate.shareAction, AgeGate.confirmAction] {
            XCTAssertLessThanOrEqual(line.count, 90, line)
            XCTAssertFalse(line.lowercased().contains("enter your"), line)
        }
    }
}
