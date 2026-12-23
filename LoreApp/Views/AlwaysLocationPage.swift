import SwiftUI
import LoreCore

/// The add flow's one extra page, once ever per account: why Always, then iOS's prompt
/// (`PermissionNudgeRule.offersAlways`). It comes after the night's own page is done, so the night
/// is saved and nothing waits on it.
struct AlwaysLocationPage: View {
    let onTurnOn: () -> Void
    let onNotNow: () -> Void

    var body: some View {
        LNScreen {
            VStack(alignment: .leading, spacing: 12) {
                IconInCircle(systemName: "location", base: 56, cap: 84, fill: LN.pinkWash, tint: LN.pink)
                    .accessibilityHidden(true)
                Text(PermissionNudgeCopy.alwaysPageTitle)
                    .lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(PermissionNudgeCopy.alwaysPageDetail)
                    .ln(16).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, LN.edge)
            .padding(.top, 72)
        } actions: {
            VStack(spacing: 4) {
                LNButton(title: PermissionNudgeCopy.alwaysButton, action: onTurnOn)
                    .accessibilityIdentifier("always.turnOn")
                Button(action: onNotNow) {
                    Text(PermissionNudgeCopy.close).ln(16, .semibold).foregroundColor(LN.text2)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LNPressStyle())
                .accessibilityIdentifier("always.notNow")
            }
        }
        .background(LN.bg.ignoresSafeArea())
    }
}
