import SwiftUI
import UIKit
import LoreCore

/// The add flow's one extra page, once ever per account: why Always and motion, then iOS's two prompts
/// back to back (`PermissionNudgeRule.offersAlways`). Sign-up asks only for While Using (Noah, Dec 27
/// 2026: three asks in a row was a lot). It comes after the night's own last page is done, so the night
/// is saved, it's clear what this is for, and nothing waits on it. One button, which always goes on to
/// iOS's prompts, where no is fine and the page says so: Apple turns away a page before its prompt that
/// has a way past it, or a button that reads like its Allow (App Review 5.1.1(iv)).
struct AlwaysLocationPage: View {
    /// iOS hasn't asked about motion yet, and this phone keeps it.
    var asksMotion = MotionActivityReader.permission() == .notAsked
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
                Link(destination: SettingsInfo.privacyPolicyURL) {
                    Text("Privacy Policy").ln(13).foregroundColor(LN.pink)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, LN.edge)
            .padding(.top, 72)
        } actions: {
            VStack(spacing: 8) {
                Text(PermissionNudgeCopy.alwaysPageNext(asksMotion: asksMotion))
                    .ln(13).foregroundColor(LN.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                LNButton(title: PermissionNudgeCopy.alwaysPageButton, action: onContinue)
                    .accessibilityIdentifier("always.continue")
            }
        }
        .background(LN.bg.ignoresSafeArea())
    }
}

/// iOS's Always prompt, then its motion prompt once that one is answered. "Keep Only While Using"
/// changes nothing Core Location reports, so what's watched is Lore coming back to the front.
@MainActor
enum AlwaysThenMotion {
    /// The phone's own.
    static func ask() async {
        await ask(always: { LocationManager.shared.askFromNudge() },
                  isActive: { UIApplication.shared.applicationState == .active },
                  motion: { _ = await MotionActivityReader.ask() })
    }

    static func ask(always: @MainActor () -> Void, isActive: @MainActor () -> Bool,
                    motion: @MainActor () async -> Void, step: UInt64 = 200_000_000) async {
        always()
        // Time for the prompt to come up, then for as long as it takes to answer.
        for _ in 0..<4 { try? await Task.sleep(nanoseconds: step) }
        while !isActive() {
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: step)
        }
        await motion()
    }
}
