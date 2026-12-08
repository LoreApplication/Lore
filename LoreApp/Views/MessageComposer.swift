import SwiftUI
import MessageUI

/// Bridges MFMessageComposeViewController (the Messages compose sheet) into SwiftUI.
/// Lore never sends a text itself: the person reads the message and sends it from here.
/// With no recipients, they pick who it goes to inside Messages, which needs no
/// Contacts permission.
struct MessageComposer: UIViewControllerRepresentable {
    enum Outcome { case sent, cancelled, failed }

    let recipients: [String]
    let message: String
    let onFinish: (Outcome) -> Void

    /// False where the device can't text (the Simulator, an iPad without iMessage).
    /// Check this before presenting: the compose controller can't be built otherwise.
    static var canSendText: Bool { MFMessageComposeViewController.canSendText() }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        vc.recipients = recipients
        vc.body = message
        return vc
    }

    func updateUIViewController(_ vc: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        private let onFinish: (Outcome) -> Void
        init(onFinish: @escaping (Outcome) -> Void) { self.onFinish = onFinish }

        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            switch result {
            case .sent: onFinish(.sent)
            case .failed: onFinish(.failed)
            default: onFinish(.cancelled)
            }
        }
    }
}
