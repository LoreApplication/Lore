import SwiftUI
import LoreCore

/// The add flow's one extra page, once ever per account: why Always, then iOS's prompt
/// (`PermissionNudgeRule.offersAlways`). It comes after the night's own page is done, so the night
/// is saved and nothing waits on it. One button, which always opens iOS's prompt, where either answer
/// is fine: Apple turns away a page before its prompt that has a way past it, or a button that reads
/// like its Allow (App Review 5.1.1(iv); the Human Interface Guidelines, Privacy).
struct AlwaysLocationPage: View {
    let onContinue: () -> Void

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
            LNButton(title: PermissionNudgeCopy.alwaysPageButton, action: onContinue)
                .accessibilityIdentifier("always.continue")
        }
        .background(LN.bg.ignoresSafeArea())
    }
}
