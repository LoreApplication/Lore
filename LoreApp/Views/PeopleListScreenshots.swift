#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: the People list's screens for PR screenshots (`-LoreShotScreen <name>`),
// drawn as if `LaunchFlags.profileV2` were on. Made-up people, no network calls.
//
// - `people-list`: your profile on People: Ben, Sam, Jake and Noah (private, a lock) on Lore, then
//   "Not on Lore yet" with Maya and Leo (invited) and Invite.
// - `people-list-empty`: a brand-new account: "Your people show up here" and "Log a night".
// - `people-list-friend`: Sam's profile on People: You, Ben, Jake and Maya, and "+3 private".

enum PeopleListShots {
    static let screens = ["people-list", "people-list-empty", "people-list-friend"]

    private static func id(_ n: Int) -> String { String(format: "0de00000-0000-4000-8000-0000000000d%d", n) }

    /// Riley's people.
    static var own: OwnPeople {
        OwnPeople(userId: ProfileShots.rileyId, lore: [
            OwnLorePerson(userId: id(1), username: "benw", displayName: "Ben Wilson", nightsTogether: 12,
                          lastNightAt: "2026-12-12"),
            OwnLorePerson(userId: ProfileShots.samId, username: "samokafor", displayName: "Sam Okafor",
                          nightsTogether: 9, lastNightAt: "2026-12-06"),
            OwnLorePerson(userId: id(2), username: "jake", displayName: "Jake", nightsTogether: 7,
                          lastNightAt: "2026-11-21"),
            OwnLorePerson(userId: id(3), username: "noah", displayName: "Noah", nightsTogether: 2,
                          lastNightAt: "2026-10-03", isPrivate: true),
        ], notOnLore: [
            OwnNamedPerson(name: "Maya", nightsTogether: 3, lastNightAt: "2026-12-12"),
            OwnNamedPerson(name: "Leo", nightsTogether: 1, lastNightAt: "2026-12-12", canResend: true,
                           inviteToken: "shot-token", inviteNightId: nil),
        ])
    }

    /// Sam's people, with you (Riley) in them and three private accounts.
    static var samCircle: CirclePayload {
        CirclePayload(userId: ProfileShots.samId, members: [
            CircleMember(userId: ProfileShots.rileyId, username: "rileypark", displayName: "Riley Park",
                         nightsTogether: 9, weight: 14, lastNightAt: "2026-12-06"),
            CircleMember(userId: id(1), username: "benw", displayName: "Ben Wilson", nightsTogether: 6, weight: 9,
                         lastNightAt: "2026-12-05", isMutual: true),
            CircleMember(userId: id(2), username: "jake", displayName: "Jake", nightsTogether: 4, weight: 5,
                         lastNightAt: "2026-11-14", isMutual: true),
            CircleMember(userId: id(4), username: "maya", displayName: "Maya", nightsTogether: 2, weight: 2,
                         lastNightAt: "2026-09-25"),
        ], edges: [], privateCount: 3)
    }
}

/// One People list screenshot screen. `ScreenshotHarness` opens it for `PeopleListShots.screens`.
struct PeopleListShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil
    @State private var showFriend = false

    private var isEmpty: Bool { name == "people-list-empty" }

    private var fixture: ProfileFixture {
        if isEmpty {
            var dana = ProfileShots.danaFixture
            dana.v2 = ProfileV2Fixture(circle: .empty, people: .empty, myId: ProfileV2Shots.danaId, initialTab: .people)
            return dana
        }
        var riley = ProfileShots.rileyFixture
        riley.v2 = ProfileV2Fixture(circle: .empty, people: PeopleListShots.own, myId: ProfileShots.rileyId,
                                    initialTab: .people)
        return riley
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: 0)
                ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                            headerSheet: $headerSheet, fixture: fixture)
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
        }
        .sheet(isPresented: $showFriend) {
            NavigationStack {
                FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                                  fixture: ProfileShots.samFixture,
                                  v2Fixture: ProfileV2Fixture(circle: PeopleListShots.samCircle,
                                                              myId: ProfileShots.rileyId, initialTab: .people))
                    .environment(\.nightScoresVisible, model.nightScoresVisible)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFriend = false }.foregroundColor(Theme.accent)
                        }
                    }
            }
        }
        .onAppear {
            let db = isEmpty ? emptyDatabase() : ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            if name == "people-list-friend" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showFriend = true }
            }
        }
    }
}
#endif
