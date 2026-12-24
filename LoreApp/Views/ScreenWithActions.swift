import SwiftUI

extension View {
    /// For a scroll view that stops short of the screen's bottom edge (its page has padding outside
    /// it): its last `Theme.spaceXL` fades out, so a line or button that runs past the end reads as
    /// "more below" instead of being sliced by a hard edge above a blank band. Give the content at
    /// least that much bottom padding, so nothing is faded once it's scrolled to the end.
    func fadesAtBottom() -> some View {
        mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: Theme.spaceXL)
            }
        }
    }
}

/// One layout for every screen that has bottom buttons (Share, Done, Rank this night, Log last night...).
///
/// Standard text sizes: the buttons sit in a bar below the scroll view. The scroll view ends where the
/// bar starts, so the buttons never draw on top of content, and a hairline on the bar shows that what is
/// above it scrolls.
///
/// Accessibility text sizes (AX1 to AX5): the buttons come after the content, inside the scroll view.
/// At those sizes a pinned bar would take a fifth of the screen and cut off whichever card is behind it,
/// so the content gets the whole screen and the buttons follow it.
///
/// Keep this file byte-identical on every branch that adds it, so the branches merge cleanly.
///
/// `hidesActionsWithKeyboard` (New night out): the pinned bar steps aside while the keyboard is up,
/// so what's being typed and its results get the room, and comes back when the keyboard goes down.
/// It can change while the keyboard is up (Who was there? hides the bar only while a name is typed).
struct ScreenWithActions<Content: View, Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let content: Content
    private let actions: Actions
    private let hidesActionsWithKeyboard: Bool
    /// The keyboard's height on screen; 0 when it's down.
    @State private var keyboardHeight: CGFloat = 0

    init(hidesActionsWithKeyboard: Bool = false,
         @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.hidesActionsWithKeyboard = hidesActionsWithKeyboard
        self.content = content()
        self.actions = actions()
    }

    /// True when the buttons scroll with the content instead of being pinned. Tests read this.
    static func actionsScroll(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    /// Room either side of the content, so a card's or field's outline (drawn half outside it) isn't
    /// cut off by the scroll view's edge. The content keeps its width.
    static var outlineRoom: CGFloat { 1 }

    /// Below this a "keyboard" is only the shortcuts bar a hardware keyboard leaves on screen.
    static var keyboardMinHeight: CGFloat { 120 }

    /// Whether the pinned bar shows. It hides only on a screen that asks for it, and only while a
    /// real on-screen keyboard is up: never with the keyboard down. Tests read this.
    static func showsPinnedActions(keyboardHeight: CGFloat, hidesWithKeyboard: Bool) -> Bool {
        !(hidesWithKeyboard && keyboardHeight >= keyboardMinHeight)
    }

    /// The keyboard's height from a show or frame-change notification's end frame.
    static func keyboardHeight(endFrame: CGRect, screenHeight: CGFloat) -> CGFloat {
        // A keyboard moved off the bottom (undocked or hiding) covers nothing.
        max(0, min(endFrame.height, screenHeight - endFrame.minY))
    }

    var body: some View {
        if ScreenWithActions.actionsScroll(at: typeSize) {
            ScrollView {
                VStack(spacing: Theme.spaceXL) {
                    content
                    actions
                }
                .padding(.bottom, Theme.spaceXL)
                .padding(.horizontal, Self.outlineRoom)
            }
            .fadesAtBottom()
            .padding(.horizontal, -Self.outlineRoom)
        } else {
            VStack(spacing: 0) {
                ScrollView { content.padding(.horizontal, Self.outlineRoom) }
                    .padding(.horizontal, -Self.outlineRoom)
                if Self.showsPinnedActions(keyboardHeight: keyboardHeight,
                                           hidesWithKeyboard: hidesActionsWithKeyboard) {
                    actions
                        .padding(.top, Theme.spaceMD)
                        .frame(maxWidth: .infinity)
                        .background(Theme.background)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Theme.border).frame(height: 1)
                        }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                // Always kept, not only while the bar hides: a screen may ask for it with the keyboard
                // already up (Who was there?, from the first letter typed).
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboardHeight = Self.keyboardHeight(endFrame: frame, screenHeight: UIScreen.main.bounds.height)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardHeight = 0
            }
        }
    }
}
