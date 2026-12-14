import SwiftUI
import UIKit

/// Bridges UIActivityViewController (the native iOS share sheet) into SwiftUI.
/// `onFinish(true)` when the items were sent somewhere, `false` when it was closed.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onFinish: ((Bool) -> Void)? = nil
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let onFinish {
            vc.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        }
        return vc
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
