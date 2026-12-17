import SwiftUI
import LoreCore

// Profile v2's Lists tab (behind `LaunchFlags.profileV2`; profile-spec "Feed bell + bottom bar").
// Noah hasn't picked Lists' final layout yet (ListsA–F mockups), so for now this is the user's
// existing lists in one simple screen: Want to try (the existing WantToTryView, as a sheet) and
// their ranked spots (the existing SpotsView). Kept in this one file so the final layout can
// replace it without touching anything else.

struct ListsHomeView: View {
    @ObservedObject var model: AppModel
    /// "Log last night →" on Spots' empty state.
    var onLogLastNight: () -> Void = {}
    @State private var showWantToTry = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Lists")
                    .font(Theme.display).foregroundColor(Theme.text)
                    .padding(.horizontal, Theme.pageEdge).padding(.top, 16).padding(.bottom, Theme.spaceSM)
                    .accessibilityAddTraits(.isHeader)
                wantToTryRow
                    .padding(.horizontal, Theme.spaceLG)
                Text("Your spots")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .padding(.horizontal, Theme.pageEdge).padding(.top, 22)
                    .accessibilityAddTraits(.isHeader)
                SpotsView(model: model, onLogLastNight: onLogLastNight)
            }
        }
        .background(Theme.background)
        .sheet(isPresented: $showWantToTry) {
            WantToTryView(isPresented: $showWantToTry)
        }
    }

    private var wantToTryRow: some View {
        Button(action: { showWantToTry = true }) {
            HStack(spacing: Theme.spaceMD) {
                Image(systemName: "bookmark")
                    .font(Theme.body).foregroundColor(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accentWash).clipShape(Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Want to try")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    Text("Places you saved for a night out")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceMD)
            .frame(minHeight: 44)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusLG)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Want to try")
        .accessibilityHint("Places you saved for a night out")
    }
}
