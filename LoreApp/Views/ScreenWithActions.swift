import SwiftUI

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
struct ScreenWithActions<Content: View, Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let content: Content
    private let actions: Actions

    init(@ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.content = content()
        self.actions = actions()
    }

    /// True when the buttons scroll with the content instead of being pinned. Tests read this.
    static func actionsScroll(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        if ScreenWithActions.actionsScroll(at: typeSize) {
            ScrollView {
                VStack(spacing: Theme.spaceXL) {
                    content
                    actions
                }
                .padding(.bottom, Theme.spaceXL)
            }
        } else {
            VStack(spacing: 0) {
                ScrollView { content }
                actions
                    .padding(.top, Theme.spaceMD)
                    .frame(maxWidth: .infinity)
                    .background(Theme.background)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Theme.border).frame(height: 1)
                    }
            }
        }
    }
}
