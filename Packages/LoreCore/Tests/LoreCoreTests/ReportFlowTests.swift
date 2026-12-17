import XCTest
@testable import LoreCore

/// `ReportFlow`: the Report sheet's send states, and Block asking before it blocks (Ben's phone
/// test, Dec 16).
final class ReportFlowTests: XCTestCase {

    private func sentFlow() -> ReportFlow {
        var flow = ReportFlow()
        XCTAssertTrue(flow.startSending(reasonPicked: true))
        flow.sendSucceeded()
        return flow
    }

    // MARK: Sending

    func testTheFormNeedsAReason() {
        var flow = ReportFlow()
        XCTAssertFalse(flow.canSend(reasonPicked: false))
        XCTAssertFalse(flow.startSending(reasonPicked: false))
        XCTAssertEqual(flow.submit, .editing)
        XCTAssertTrue(flow.canSend(reasonPicked: true))
        XCTAssertEqual(flow.sendTitle, "Send report")
        XCTAssertTrue(flow.canEdit)
        XCTAssertTrue(flow.canClose)
    }

    func testSendingLocksTheFormAndTheSheet() {
        var flow = ReportFlow()
        XCTAssertTrue(flow.startSending(reasonPicked: true))
        XCTAssertTrue(flow.isSending)
        XCTAssertEqual(flow.sendTitle, "Sending…")
        XCTAssertFalse(flow.canEdit, "reason and note are locked while sending")
        XCTAssertFalse(flow.canSend(reasonPicked: true), "the button is disabled")
        XCTAssertFalse(flow.canClose, "Cancel and swipe-down wait for the answer")
        XCTAssertFalse(flow.startSending(reasonPicked: true), "a second tap never sends twice")
        XCTAssertFalse(flow.offersBlock)
    }

    func testSuccessShowsTheSentPage() {
        let flow = sentFlow()
        XCTAssertTrue(flow.isSent)
        XCTAssertNil(flow.sendFailure)
        XCTAssertFalse(flow.canEdit)
        XCTAssertTrue(flow.canClose)
        XCTAssertTrue(flow.offersBlock)
        var again = flow
        XCTAssertFalse(again.startSending(reasonPicked: true), "a sent report isn't sent again")
        XCTAssertEqual(again, flow)
    }

    func testFailureSaysWhyAndOffersTryAgain() {
        var flow = ReportFlow()
        flow.startSending(reasonPicked: true)
        flow.sendFailed("You're offline.")
        XCTAssertEqual(flow.submit, .failed("You're offline."))
        XCTAssertEqual(flow.sendFailure, "You're offline.")
        XCTAssertFalse(flow.isSent, "a failed report never shows as sent")
        XCTAssertFalse(flow.offersBlock)
        XCTAssertEqual(flow.sendTitle, "Try again")
        XCTAssertTrue(flow.canEdit)
        XCTAssertTrue(flow.canClose)

        XCTAssertTrue(flow.startSending(reasonPicked: true), "Try again sends")
        XCTAssertNil(flow.sendFailure, "the old reason goes while it retries")
        flow.sendSucceeded()
        XCTAssertTrue(flow.isSent)
    }

    func testLateAnswersAreIgnored() {
        var flow = ReportFlow()
        flow.sendSucceeded()
        flow.sendFailed("x")
        XCTAssertEqual(flow.submit, .editing, "nothing was on its way")
        flow = sentFlow()
        flow.sendFailed("x")
        XCTAssertTrue(flow.isSent)
    }

    // MARK: Block asks first

    func testPressingBlockOnlyAsks() {
        var flow = sentFlow()
        XCTAssertTrue(flow.askToBlock())
        XCTAssertEqual(flow.block, .confirming)
        XCTAssertFalse(flow.isBlocking, "nothing is blocked until the question is answered")
        XCTAssertTrue(flow.offersBlock)
    }

    func testCancelDoesNotBlock() {
        var flow = sentFlow()
        flow.askToBlock()
        flow.cancelBlock()
        XCTAssertEqual(flow.block, .idle)
        XCTAssertTrue(flow.offersBlock, "Block is still offered")
        XCTAssertFalse(flow.confirmBlock(), "confirming after Cancel does nothing")
        XCTAssertEqual(flow.block, .idle)
    }

    func testConfirmBlocksOnce() {
        var flow = sentFlow()
        flow.askToBlock()
        XCTAssertTrue(flow.confirmBlock(), "Block on the question makes the call")
        XCTAssertTrue(flow.isBlocking)
        XCTAssertFalse(flow.canClose)
        XCTAssertFalse(flow.offersBlock)
        XCTAssertFalse(flow.confirmBlock(), "a second tap doesn't block twice")
        flow.blockSucceeded()
        XCTAssertEqual(flow.block, .blocked)
        XCTAssertFalse(flow.offersBlock)
        XCTAssertTrue(flow.canClose)
    }

    func testConfirmWithoutAskingDoesNothing() {
        var flow = sentFlow()
        XCTAssertFalse(flow.confirmBlock())
        XCTAssertEqual(flow.block, .idle)
    }

    func testBlockIsOnlyOfferedOnceTheReportIsSent() {
        var flow = ReportFlow()
        XCTAssertFalse(flow.askToBlock())
        flow.startSending(reasonPicked: true)
        XCTAssertFalse(flow.askToBlock())
        XCTAssertEqual(flow.block, .idle)
    }

    func testAFailedBlockCanBeAskedAgain() {
        var flow = sentFlow()
        flow.askToBlock()
        flow.confirmBlock()
        flow.blockFailed("Couldn't block that account. Try again.")
        XCTAssertEqual(flow.blockFailure, "Couldn't block that account. Try again.")
        XCTAssertTrue(flow.offersBlock)
        XCTAssertTrue(flow.canClose)
        XCTAssertTrue(flow.askToBlock(), "it asks again; it never blocks straight from the button")
        XCTAssertEqual(flow.block, .confirming)
        XCTAssertNil(flow.blockFailure)
    }

    // MARK: Words

    func testBlockQuestionWords() {
        XCTAssertEqual(BlockCopy.question(handle: "@maya"), "Block @maya?")
        XCTAssertEqual(BlockCopy.confirmAction, "Block")
        XCTAssertTrue(BlockCopy.questionMessage.hasPrefix(BlockCopy.consequence))
        XCTAssertTrue(BlockCopy.questionMessage.hasSuffix("They aren't told."))
    }

    /// At XL the handle moves out of the big title and the button (where it broke mid-word,
    /// "@alexandra.-montgomery?") into smaller type.
    func testAccessibilitySizesKeepTheHandleOutOfBigType() {
        let standard = BlockCopy.questionText(handle: "@alexandra.montgomery", accessibility: false)
        XCTAssertEqual(standard.title, "Block @alexandra.montgomery?")
        XCTAssertEqual(standard.message, BlockCopy.questionMessage)

        let xl = BlockCopy.questionText(handle: "@alexandra.montgomery", accessibility: true)
        XCTAssertEqual(xl.title, "Block?")
        XCTAssertEqual(xl.message, "Blocking @alexandra.montgomery means you won't see each other's nights, "
                       + "comments, likes or tags, and neither of you can follow or tag the other. They aren't told.")
        XCTAssertFalse(xl.message.contains("montgomery?"), "no lone \"?\" wrapped after a long handle")

        XCTAssertEqual(BlockCopy.button(handle: "@maya", accessibility: false), "Block @maya")
        XCTAssertEqual(BlockCopy.button(handle: "@maya", accessibility: true), "Block")
        XCTAssertFalse(BlockCopy.offer.contains("@"))
    }
}
