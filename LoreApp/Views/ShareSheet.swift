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

/// A rendered image on its way to the share sheet. Each Share tap makes a new one, and the sheet
/// is presented with `.sheet(item:)` (`shareSheet(_:)`), so the sheet is built from the image it
/// was opened for.
///
/// BB-41: the share card used `.sheet(isPresented:)` plus a separate `rendered` image, set in the
/// same tap. The sheet's content could still see the old nil image, built an empty sheet, and iOS
/// showed nothing.
struct SharedImage: Identifiable {
    let id = UUID()
    let image: UIImage

    /// Nil when there's no image (the render failed), so there's nothing to present.
    init?(_ image: UIImage?) {
        guard let image else { return nil }
        self.image = image
    }

    /// What the share sheet is given.
    var items: [Any] { [image] }
}

extension View {
    /// The share sheet for `item`, at half height first and pullable to full.
    func shareSheet(_ item: Binding<SharedImage?>) -> some View {
        sheet(item: item) { shared in
            ShareSheet(items: shared.items)
                .presentationDetents([.medium, .large])
        }
    }
}
