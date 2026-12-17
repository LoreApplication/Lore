import XCTest
import LoreCore
@testable import LoreApp

/// The Report sheet's model on fake calls (no network): Block asks before it blocks, and the
/// report shows sending, sent and failed (Ben's phone test, Dec 16).
@MainActor
final class ReportSheetModelTests: XCTestCase {

    /// Holds a fake call open until the test lets it finish.
    @MainActor
    private final class Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var isWaiting = false

        func wait() async {
            await withCheckedContinuation { c in
                continuation = c
                isWaiting = true
            }
        }

        func open() {
            isWaiting = false
            continuation?.resume()
            continuation = nil
        }
    }

    // XCTest makes a new instance for each test, so these start empty every time.
    private var reports: [(ReportReason, String)] = []
    private var blockCalls = 0

    private func model(flow: ReportFlow = ReportFlow(), reason: ReportReason? = .spam,
                       gate: Gate? = nil, sendError: Error? = nil,
                       blockError: Error? = nil) -> ReportSheetModel {
        ReportSheetModel(flow: flow, reason: reason, note: "same link everywhere",
                         submit: { [unowned self] reason, note in
                             self.reports.append((reason, note))
                             if let gate { await gate.wait() }
                             if let sendError { throw sendError }
                         },
                         block: { [unowned self] in
                             self.blockCalls += 1
                             if let blockError { throw blockError }
                         })
    }

    private func sentModel(blockError: Error? = nil) -> ReportSheetModel {
        model(flow: ReportFlow(submit: .sent), blockError: blockError)
    }

    private func waitUntil(_ gate: Gate, file: StaticString = #filePath, line: UInt = #line) async {
        var tries = 0
        while !gate.isWaiting && tries < 1000 {
            await Task.yield()
            tries += 1
        }
        XCTAssertTrue(gate.isWaiting, "the fake call never started", file: file, line: line)
    }

    // MARK: Block asks first

    func testPressingBlockDoesNotBlock() {
        let m = sentModel()
        m.askToBlock()
        XCTAssertTrue(m.asksToBlock, "the question shows")
        XCTAssertEqual(m.flow.block, .confirming)
        XCTAssertEqual(blockCalls, 0, "nothing is blocked until the question is answered")
    }

    func testCancelDoesNotBlock() async {
        let m = sentModel()
        m.askToBlock()
        m.cancelBlock()
        XCTAssertFalse(m.asksToBlock)
        XCTAssertEqual(m.flow.block, .idle)
        XCTAssertTrue(m.flow.offersBlock, "Block @name is still offered")
        let blocked = await m.confirmBlock()
        XCTAssertFalse(blocked, "a confirm after Cancel does nothing")
        XCTAssertEqual(blockCalls, 0)
    }

    func testConfirmBlocks() async {
        let m = sentModel()
        m.askToBlock()
        let blocked = await m.confirmBlock()
        XCTAssertTrue(blocked)
        XCTAssertEqual(blockCalls, 1)
        XCTAssertFalse(m.asksToBlock)
        XCTAssertEqual(m.flow.block, .blocked)
        let again = await m.confirmBlock()
        XCTAssertFalse(again, "a second confirm doesn't block twice")
        XCTAssertEqual(blockCalls, 1)
    }

    func testConfirmWithoutAskingNeverBlocks() async {
        let m = sentModel()
        let blocked = await m.confirmBlock()
        XCTAssertFalse(blocked)
        XCTAssertEqual(blockCalls, 0)
    }

    func testBlockIsNotOfferedBeforeTheReportIsSent() {
        let m = model()
        m.askToBlock()
        XCTAssertFalse(m.asksToBlock)
        XCTAssertEqual(m.flow.block, .idle)
    }

    func testAFailedBlockSaysWhyAndAsksAgain() async {
        let m = sentModel(blockError: URLError(.notConnectedToInternet))
        m.askToBlock()
        let blocked = await m.confirmBlock()
        XCTAssertFalse(blocked)
        XCTAssertEqual(m.flow.blockFailure, "No connection. Try again.")
        XCTAssertTrue(m.flow.offersBlock)
        m.askToBlock()
        XCTAssertTrue(m.asksToBlock, "trying again asks again")
        XCTAssertEqual(blockCalls, 1)
    }

    // MARK: Sending the report

    func testSendingThenSent() async {
        let gate = Gate()
        let m = model(gate: gate)
        let sending = Task { await m.send() }
        await waitUntil(gate)
        XCTAssertTrue(m.flow.isSending)
        XCTAssertEqual(m.flow.sendTitle, "Sending…")
        XCTAssertFalse(m.flow.canSend(reasonPicked: true), "the button is disabled while it sends")
        XCTAssertFalse(m.flow.canClose)
        XCTAssertFalse(m.flow.isSent, "not shown as sent before the server answers")

        await m.send()
        XCTAssertEqual(reports.count, 1, "a second tap while sending sends nothing")

        gate.open()
        await sending.value
        XCTAssertTrue(m.flow.isSent)
        XCTAssertTrue(m.flow.offersBlock)
        XCTAssertEqual(reports.first?.0, .spam)
        XCTAssertEqual(reports.first?.1, "same link everywhere")
    }

    func testAFailedSendSaysSoAndCanBeTriedAgain() async {
        let m = model(sendError: URLError(.notConnectedToInternet))
        await m.send()
        XCTAssertFalse(m.flow.isSent, "a failed report never shows as sent")
        XCTAssertEqual(m.flow.sendFailure, "No connection. Try again.")
        XCTAssertEqual(m.flow.sendTitle, "Try again")
        XCTAssertTrue(m.flow.canEdit)
        XCTAssertTrue(m.flow.canSend(reasonPicked: true))
        await m.send()
        XCTAssertEqual(reports.count, 2, "Try again sends again")
    }

    func testAServerSentenceIsShownAsIs() async {
        let m = model(sendError: SupabaseAPI.Err.api("Reporting isn't switched on yet."))
        await m.send()
        XCTAssertEqual(m.flow.sendFailure, "Reporting isn't switched on yet.")
    }

    func testNoReasonNoSend() async {
        let m = model(reason: nil)
        await m.send()
        XCTAssertTrue(reports.isEmpty)
        XCTAssertEqual(m.flow.submit, .editing)
    }
}
