import SwiftUI
import UIKit

/// Keeps a scroll view's last rows clear of the keyboard on a main tab.
///
/// The tabs' container ignores the keyboard (RootView), so the nav bar stays where it is, behind it.
/// That also takes away the room iOS would have made, so a list under a field in the page itself adds
/// back only what the keyboard really covers. In a sheet iOS still makes the room, and this adds none.
struct KeyboardRoom: ViewModifier {
    /// The keyboard's top edge on the screen; nil while it's down.
    @State private var keyboardTop: CGFloat?
    /// The scroll view's own bottom edge.
    @State private var bottom: CGFloat = 0

    /// How much of a view ending at `bottom` the keyboard covers.
    static func covered(bottom: CGFloat, keyboardTop: CGFloat?) -> CGFloat {
        guard let keyboardTop else { return 0 }
        return max(0, bottom - keyboardTop)
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: Self.covered(bottom: bottom, keyboardTop: keyboardTop))
                    .accessibilityHidden(true)
            }
            .background {
                GeometryReader { geo in
                    let edge = geo.frame(in: .global).maxY
                    Color.clear
                        .onAppear { bottom = edge }
                        .onChange(of: edge) { _, new in bottom = new }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboardTop = frame.height > 0 ? frame.minY : nil
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardTop = nil
            }
    }
}

extension View {
    /// On the scroll view under a text field that sits in a main tab's page.
    func keyboardRoom() -> some View { modifier(KeyboardRoom()) }
}
