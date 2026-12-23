import SwiftUI
import LoreCore

// New-user empty states (Dec 17): one warm line and one button, in the app's usual style. The
// button is always something Lore already does: the add flow ("Log a night") or the invite
// share sheet ("Invite friends", the same link Feed's and Profile's Invite share). Copy and
// actions live in LoreCore (`EmptyStates`).

// MARK: - Loading and empty, the same on every screen
//
// One short line and the screen's own small mark (LoreCore's `StateScreen` and `StateMarkSpec`):
// moving slowly while it loads or waits, still with Reduce Motion, in tests and in screenshots.

/// A screen's mark: a few pastel shapes that stand for it (stops on a route, faces round you, a
/// glow on the map). Decoration only.
struct ScreenStateMark: View {
    let screen: StateScreen
    var size: CGFloat = CGFloat(StateMarkSpec.size)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { reduceMotion || MotionEnv.still }

    var body: some View {
        let kind = screen.mark
        let holds = still
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: holds)) { timeline in
            let time: Double? = holds ? nil : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, box in
                for shape in StateMarkSpec.shapes(kind, time: time) { Self.draw(shape, in: context, side: box.width) }
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The pastels, a step deeper in light mode so they show on the page (as the glowing period).
    private static let tints: [Color] = zip(FaceliftPalette.markLight, FaceliftPalette.markDark).map { light, dark in
        faceliftAdaptive(ColorPair(light: light.hex, dark: dark.hex))
    }

    private static func draw(_ shape: StateMarkShape, in context: GraphicsContext, side: CGFloat) {
        let w = CGFloat(shape.width) * side, h = CGFloat(shape.height) * side
        let rect = CGRect(x: CGFloat(shape.x) * side - w / 2, y: CGFloat(shape.y) * side - h / 2, width: w, height: h)
        let ink = tints[min(max(shape.tint, 0), tints.count - 1)].opacity(shape.opacity)
        switch shape.form {
        case .dot:
            context.fill(Path(ellipseIn: rect), with: .color(ink))
        case .ring:
            context.stroke(Path(ellipseIn: rect.insetBy(dx: 0.75, dy: 0.75)), with: .color(ink), lineWidth: 1.5)
        case .box:
            let radius = min(w, h) * (shape.width == shape.height ? 0.25 : 0.5)
            context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(ink))
        }
    }
}

/// A screen, or a part of one, while its first answer is out.
struct ScreenLoading: View {
    let screen: StateScreen
    /// A row in a list or a card: the mark small, beside its line.
    var compact = false
    /// Room above and below.
    var padding: CGFloat = Theme.spaceXXL
    /// The line, when the screen already has its own words for it.
    var line: String? = nil

    var body: some View {
        let layout = compact ? AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
                             : AnyLayout(VStackLayout(alignment: .center, spacing: Theme.spaceMD))
        layout {
            ScreenStateMark(screen: screen, size: compact ? 28 : CGFloat(StateMarkSpec.size))
            Text(line ?? screen.loadingLine)
                .font(compact ? Theme.caption : Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                // A compact one is a row in a card.
                .tabSkyScrim(!compact)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? Theme.minTarget : nil)
        .padding(.vertical, compact ? 0 : padding)
        .accessibilityElement(children: .combine)
    }
}

/// A screen with nothing in it and no next step of its own: its mark over one short line.
struct ScreenEmpty: View {
    let screen: StateScreen
    /// The line, when this screen's words are its own.
    var line: String? = nil
    var padding: CGFloat = 40

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            ScreenStateMark(screen: screen)
            Text(line ?? screen.emptyLine)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, padding).padding(.horizontal, Theme.spaceXL)
        .accessibilityElement(children: .combine)
    }
}

/// One empty state: its screen's mark, its line, centred, and its one button.
struct EmptyStateBlock: View {
    let copy: EmptyStateCopy
    let screen: StateScreen
    /// For `.logNight`. Invites share the link themselves (`InviteFriendsButton`).
    var onLogNight: () -> Void = {}

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            ScreenStateMark(screen: screen)
            Text(copy.line)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .frame(maxWidth: .infinity)
            EmptyStateButton(copy: copy, onLogNight: onLogNight)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceXL)
    }
}

/// An empty state's button on its own, for screens that lay out their line differently.
struct EmptyStateButton: View {
    let copy: EmptyStateCopy
    var onLogNight: () -> Void = {}

    var body: some View {
        switch copy.action {
        case .logNight: PrimaryButton(title: copy.buttonTitle, action: onLogNight)
        case .inviteFriends: InviteFriendsButton(title: copy.buttonTitle)
        }
    }
}

/// "Invite friends": loads your invite code and opens the share sheet with your invite text,
/// exactly as Feed's Invite does (`inviteShareAction`). With no code it says so under the button
/// and opens nothing.
struct InviteFriendsButton: View {
    var title = EmptyStateAction.inviteFriends.buttonTitle
    @State private var share: IdentifiableStr? = nil
    @State private var error: String? = nil
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            PrimaryButton(title: title, busy: busy) { Task { await prepare() } }
            if let error {
                Text(error)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .tabSkyScrim()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $share) { item in
            ShareSheet(items: [item.value])
        }
        .failureHaptic(error)
    }

    private func prepare() async {
        guard !busy else { return }
        #if DEBUG
        // Screenshots never load anything.
        if ScreenshotHarness.screen != nil { return }
        #endif
        busy = true
        error = nil
        let code = await SupabaseAPI.shared.fetchMyInviteCode()
        busy = false
        switch inviteShareAction(code: code ?? SupabaseAPI.shared.myInviteCode) {
        case .share(let message): share = IdentifiableStr(value: message)
        case .failed(let text): error = text
        }
    }
}
