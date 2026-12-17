import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Sign up's 18+ check in the app: the dialog shows, a tap answers it, and only "18+" is kept.
/// Apple's sheet is replaced with a scripted answer, so nothing is presented by the system.
@MainActor
final class AgeGateModelTests: XCTestCase {
    private func model(answers: [AgeGateAnswer]) -> (AgeGateModel, UserDefaults) {
        let name = "AgeGateModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let m = AgeGateModel()
        m.store = AgeBandStore(defaults: defaults)
        var queue = answers
        m.ask = { queue.isEmpty ? .unavailable : queue.removeFirst() }
        return (m, defaults)
    }

    /// Waits (briefly) for the model to show a dialog.
    private func waitForDialog(_ m: AgeGateModel, file: StaticString = #filePath, line: UInt = #line) async
        -> AgeGateDialog? {
        for _ in 0..<200 {
            if let d = m.dialog { return d }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("no dialog", file: file, line: line)
        return nil
    }

    func testAdultPassesWithNoDialogAndIsKept() async {
        let (m, defaults) = model(answers: [.shared(lowerBound: 18, upperBound: nil)])
        let outcome = await m.run()
        XCTAssertEqual(outcome, .passed)
        XCTAssertNil(m.dialog)
        XCTAssertEqual(defaults.string(forKey: AgeBandStore.key), "18+")
    }

    func testDeclineShowsAskAgainAndConfirmPasses() async {
        let (m, defaults) = model(answers: [.declined])
        let run = Task { await m.run() }
        let first = await waitForDialog(m)
        XCTAssertEqual(first, .askAgain)
        m.choose(.confirmAdult)
        let outcome = await run.value
        XCTAssertEqual(outcome, .passed)
        XCTAssertNil(m.dialog, "the dialog closes after a tap")
        XCTAssertEqual(defaults.string(forKey: AgeBandStore.key), "18+")
    }

    func testUnavailableShowsConfirmAndCancelKeepsNothing() async {
        let (m, defaults) = model(answers: [.unavailable])
        let run = Task { await m.run() }
        let first = await waitForDialog(m)
        XCTAssertEqual(first, .confirm)
        m.choose(.cancel)
        let outcome = await run.value
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertNil(defaults.object(forKey: AgeBandStore.key))
    }

    func testUnder18IsBlockedAndNotKept() async {
        let (m, defaults) = model(answers: [.shared(lowerBound: nil, upperBound: 17)])
        let outcome = await m.run()
        XCTAssertEqual(outcome, .under18)
        XCTAssertEqual(outcome.message, AgeGate.under18Message)
        XCTAssertNil(m.dialog)
        XCTAssertNil(defaults.object(forKey: AgeBandStore.key))
    }

    func testDialogDrawsBothKindsAtXL() {
        for dialog in [AgeGateDialog.askAgain, .confirm] {
            let host = UIHostingController(rootView: AgeGateDialogView(dialog: dialog, onChoose: { _ in })
                .environment(\.dynamicTypeSize, .accessibility3))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.sizeThatFits(in: CGSize(width: 393, height: 852)).height, 0)
        }
    }
}
