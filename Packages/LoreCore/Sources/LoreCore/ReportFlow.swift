import Foundation

/// The Report sheet's steps, and the Block offer it makes once the report is sent.
///
/// From Ben's phone test (Dec 16): tapping "Block @name" on the sheet blocked straight away, and
/// it wasn't clear the report had gone through. So:
/// - Sending shows "Sending…" and locks the form; a failure says the report wasn't sent and
///   offers "Try again"; success switches to a page that says "Report sent".
/// - Block only asks (`askToBlock`). Nothing is blocked until the question is answered Block
///   (`confirmBlock`, which returns true once: the caller then makes the one block call).
///   Cancel (`cancelBlock`) goes back with nothing blocked.
///
/// Plain values only, so the app's `ReportSheetModel` runs the network calls and this decides
/// what may happen next.
public struct ReportFlow: Equatable {

    public enum Submit: Equatable {
        /// The form: pick a reason, add a note, Send report.
        case editing
        /// The report is on its way. The form and Cancel are locked.
        case sending
        /// The server has it.
        case sent
        /// It didn't go through. The form stays filled in, with the reason why and Try again.
        case failed(String)
    }

    public enum Block: Equatable {
        /// "Block @name" is offered (after the report is sent).
        case idle
        /// "Block @name?" is showing. Nothing is blocked yet.
        case confirming
        /// The block is on its way.
        case blocking
        /// Saved.
        case blocked
        /// It didn't go through; "Block @name" is offered again with the reason.
        case failed(String)
    }

    public private(set) var submit: Submit
    public private(set) var block: Block

    public init(submit: Submit = .editing, block: Block = .idle) {
        self.submit = submit
        self.block = block
    }

    // MARK: Sending the report

    public var isSending: Bool { submit == .sending }
    public var isSent: Bool { submit == .sent }

    /// Why the last send failed, for the line above the button.
    public var sendFailure: String? {
        if case .failed(let message) = submit { return message }
        return nil
    }

    /// The reason chips and the note can change: not while sending, and not once it's sent.
    public var canEdit: Bool {
        switch submit {
        case .editing, .failed: return true
        case .sending, .sent: return false
        }
    }

    /// Whether the send button works: a reason is picked and nothing is on its way.
    public func canSend(reasonPicked: Bool) -> Bool { reasonPicked && canEdit }

    /// The send button's words.
    public var sendTitle: String {
        switch submit {
        case .sending: return "Sending…"
        case .failed: return "Try again"
        case .editing, .sent: return "Send report"
        }
    }

    /// Starts a send. False (and nothing changes) when one is already on its way or done, so a
    /// second tap never sends twice.
    @discardableResult
    public mutating func startSending(reasonPicked: Bool) -> Bool {
        guard canSend(reasonPicked: reasonPicked) else { return false }
        submit = .sending
        return true
    }

    public mutating func sendSucceeded() {
        guard submit == .sending else { return }
        submit = .sent
        block = .idle
    }

    public mutating func sendFailed(_ message: String) {
        guard submit == .sending else { return }
        submit = .failed(message)
    }

    // MARK: Blocking afterwards

    /// "Block @name" is on the page: after the report is sent, until the block is saved.
    public var offersBlock: Bool {
        guard isSent else { return false }
        switch block {
        case .idle, .confirming, .failed: return true
        case .blocking, .blocked: return false
        }
    }

    public var isBlocking: Bool { block == .blocking }

    /// Why the last block failed, for the line under the button.
    public var blockFailure: String? {
        if case .failed(let message) = block { return message }
        return nil
    }

    /// The sheet can close (Done, or a swipe down): not while the report or a block is on its way.
    public var canClose: Bool { !isSending && !isBlocking }

    /// The person tapped "Block @name". Only asks: returns true when the question should show.
    @discardableResult
    public mutating func askToBlock() -> Bool {
        guard offersBlock else { return false }
        block = .confirming
        return true
    }

    /// Cancel on the question (or it was swiped away): back to the offer, nothing blocked.
    public mutating func cancelBlock() {
        guard block == .confirming else { return }
        block = .idle
    }

    /// Block on the question. True means "make the block call now", and only from the question:
    /// a stray call, or a second one, returns false.
    @discardableResult
    public mutating func confirmBlock() -> Bool {
        guard block == .confirming else { return false }
        block = .blocking
        return true
    }

    public mutating func blockSucceeded() {
        guard block == .blocking else { return }
        block = .blocked
    }

    public mutating func blockFailed(_ message: String) {
        guard block == .blocking else { return }
        block = .failed(message)
    }
}

/// The words for blocking someone, the same in the "…" menu and on the Report sheet.
public enum BlockCopy {
    /// What a block does, in one sentence. Shown before blocking and above the blocked list.
    public static let consequence =
        "You won't see each other's nights, comments, likes or tags, and neither of you can follow or tag the other."

    /// "Block @maya?"
    public static func question(handle: String) -> String { "Block \(handle)?" }

    /// The question's message.
    public static let questionMessage = "\(consequence) They aren't told."

    /// The question's destructive button.
    public static let confirmAction = "Block"

    /// The question's title and message. At accessibility text sizes a long handle in the big
    /// title breaks mid-word ("@alexandra.-" / "montgomery?"), so there the title is just
    /// "Block?" and the message, in smaller type, carries the name (as `unfollowDialogText` does).
    /// A word follows the handle there, not "?": a long handle fills the line, and the "?" would
    /// wrap onto a line of its own.
    public static func questionText(handle: String, accessibility: Bool) -> (title: String, message: String) {
        guard accessibility else { return (question(handle: handle), questionMessage) }
        let rest = questionMessage.prefix(1).lowercased() + questionMessage.dropFirst()
        return ("Block?", "Blocking \(handle) means \(rest)")
    }

    /// The Report sheet's block button. At accessibility sizes the handle would break mid-word
    /// in the button, so it's just "Block": the page above it names the account.
    public static func button(handle: String, accessibility: Bool) -> String {
        accessibility ? "Block" : "Block \(handle)"
    }

    /// The line above the Report sheet's block button. No handle, so it never breaks mid-word.
    public static let offer = "Want to stop seeing them?"
}
