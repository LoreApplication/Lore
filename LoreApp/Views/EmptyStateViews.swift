import SwiftUI
import LoreCore

// New-user empty states (Dec 17): one warm line and one button, in the app's usual style. The
// button is always something Lore already does: the add flow ("Log a night") or the invite
// share sheet ("Invite friends", the same link Feed's and Profile's Invite share). Copy and
// actions live in LoreCore (`EmptyStates`).

/// One empty state: its line, centred, and its one button.
struct EmptyStateBlock: View {
    let copy: EmptyStateCopy
    /// For `.logNight`. Invites share the link themselves (`InviteFriendsButton`).
    var onLogNight: () -> Void = {}

    var body: some View {
        VStack(spacing: Theme.spaceMD) {
            Text(copy.line)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $share) { item in
            ShareSheet(items: [item.value])
        }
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
