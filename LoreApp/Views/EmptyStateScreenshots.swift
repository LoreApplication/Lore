#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: the new-user empty states for PR screenshots (`-LoreShotScreen <name>`).
// Made-up data, no network calls. The feed's two (`feed-quiet`, `feed-quiet-own`) use the real
// tabs and live in `ScreenshotHarness.feed`.
//
// - `empty-profile-nights`: Dana's new account on Profile → Nights: one line and "Log a night".
// - `empty-profile-gallery`: the same account on Gallery.
// - `empty-profile-gallery-solo`: Riley's nights, none with photos, on Gallery.
// - `empty-activity`: Activity with nothing in it: one line and "Invite friends".
// - `empty-contacts-none`: the people search on its contacts list, none of them on Lore:
//   "Invite friends to Lore" under the line.
// - `empty-contacts-off`: the same with contact access off.

enum EmptyStateShots {
    static let screens = ["empty-profile-nights", "empty-profile-gallery", "empty-profile-gallery-solo",
                          "empty-activity", "empty-contacts-none", "empty-contacts-off"]

    /// The profile fixture: Dana (no nights) or Riley without photos, both with no circle.
    static func profileFixture(_ name: String) -> ProfileFixture {
        let tab: ProfileV2Tab = name == "empty-profile-nights" ? .nights : .gallery
        if name == "empty-profile-gallery-solo" {
            var riley = ProfileShots.rileyFixture
            riley.photosByNight = [:]
            riley.coverPhotoIds = [:]
            riley.followingCount = 0
            riley.v2 = ProfileV2Fixture(circle: .empty, myId: ProfileShots.rileyId, initialTab: tab)
            return riley
        }
        var dana = ProfileShots.danaFixture
        dana.v2 = ProfileV2Fixture(circle: .empty, myId: ProfileV2Shots.danaId, initialTab: tab)
        return dana
    }
}

/// One empty-state screenshot screen (`EmptyStateShots.screens`).
struct EmptyStateShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @StateObject private var activity = ActivityModel(events: [])
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil

    private var hasNights: Bool { name == "empty-profile-gallery-solo" }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch name {
            case "empty-activity":
                VStack(spacing: 0) {
                    // As RootView draws it over Feed: Back to Feed, and Feed still selected.
                    ActivityView(model: model, activity: activity, loads: false, onBack: {}, previewRequests: [])
                    TabBarView(tab: .feed, onTab: { _ in }, onAdd: {})
                }
            case "empty-contacts-none", "empty-contacts-off":
                PeopleSearchSheet(fixture: PeopleSearchFixture(
                    contacts: name == "empty-contacts-off" ? .denied : .granted))
            default:
                VStack(spacing: 0) {
                    HeaderView(tab: .profile, followRequests: 0)
                    ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                                headerSheet: $headerSheet, fixture: EmptyStateShots.profileFixture(name))
                    TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
                }
            }
        }
        .onAppear {
            let db = hasNights ? ProfileShots.rileyDatabase : emptyDatabase()
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = hasNights ? ProfileShots.rileyId : ProfileV2Shots.danaId
            MyNightsSnapshot.shared.initial = hasNights ? "R" : "D"
        }
    }
}
#endif
