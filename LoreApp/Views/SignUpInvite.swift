import SwiftUI
import LoreCore

// Sign-up first (growth canvas C2): a phone that has never had a Lore account opens on Sign up,
// with "Already on Lore? Log in" under the button. Opened from an invite link that holds a spot
// on a night, sign-up shows the night at the top ("Noah added you to WV Holiday Bar Crawl"), the
// link's code is sent with the sign-up (it credits the friend; sign-up is open, so there is no
// code box), and the button says "Sign up and get the night".

/// Whether an account has been signed in on this phone. Set at sign-in, sign-up, a new password
/// and at launch while signed in. Log out keeps it, so a phone that logged out opens on Log in;
/// deleting the account clears every preference, this one too.
struct AccountOnThisPhone {
    static let key = "lore.accountOnThisPhone"
    var defaults: UserDefaults = .standard

    var hasHadAccount: Bool { defaults.bool(forKey: Self.key) }
    func remember() { defaults.set(true, forKey: Self.key) }
}

extension LoginView {
    /// The form a signed-out launch opens on: Sign up on a new install, Log in on a phone that
    /// has had an account. An invite link switches to Sign up on its own (`applyPendingInvite`).
    static func firstMode(hasHadAccount: Bool) -> Mode {
        hasHadAccount ? .signIn : .signUp
    }
}

/// "Noah added you to / WV Holiday Bar Crawl / Dante → Bar Pisellino → Employees Only / Your spot
/// is saved. Sign up and the night is yours." Only what the link carries (`InvitedNight`).
struct InvitedNightCard: View {
    let night: InvitedNight

    static let spotLine = "Your spot is saved. Sign up and the night is yours."

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(night.lead)
                .font(Theme.caption).foregroundColor(Theme.text)
            if let title = night.title {
                Text(title)
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let route = night.routeLine {
                Text(route)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            Text(Self.spotLine)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.spaceXS)
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(night.spoken + " " + Self.spotLine)
    }
}
