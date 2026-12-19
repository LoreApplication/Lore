#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: screenshot screens for the mutuals line and Top % on a friend's profile
// (mockups 6A, 6B, 8A, 8B, 8C), drawn as Profile v2 draws Ben's profile when Noah opens it.
// Made-up people (Ben, Jake, Sam, Maya, Leo), no network calls. A "-dark" name is taken in Dark
// mode (`ScreenshotHarness.setAppearance`).
//
// - `friend-extras`: "12 nights · Top 5% in NYC", the bio, "You and Ben both go out with Jake
//   and Sam", then Following.
// - `friend-extras-many`: four in common: "Jake, Sam and 2 others".
// - `friend-extras-mutuals`: the line tapped: who you both go out with (6B).
// - `friend-extras-top`: Top % tapped: what it means (8C).
// - `friend-extras-none`: Top % off (or too few nights, or below the top half) and nobody in
//   common: the nights line just ends and there's no mutuals line (8B).

enum FriendExtrasShots {
    static let screens = ["friend-extras", "friend-extras-dark", "friend-extras-many", "friend-extras-mutuals",
                          "friend-extras-mutuals-dark", "friend-extras-top", "friend-extras-top-dark",
                          "friend-extras-none"]

    private static func id(_ n: Int) -> String { String(format: "0de00000-0000-4000-8000-0000000006%02d", n) }

    static let noahId = id(1)
    static let benId = id(2)

    static let jake = MutualPerson(userId: id(3), username: "jake", displayName: "Jake Moreno",
                                   nightsWithYou: 5, nightsWithThem: 3)
    static let sam = MutualPerson(userId: id(4), username: "sam", displayName: "Sam Ortiz",
                                  nightsWithYou: 3, nightsWithThem: 4)
    static let maya = MutualPerson(userId: id(5), username: "maya", displayName: "Maya Chen",
                                   nightsWithYou: 2, nightsWithThem: 6)
    static let leo = MutualPerson(userId: id(6), username: "leo", displayName: "Leo Park",
                                  nightsWithYou: 1, nightsWithThem: 2)

    static func fixture(_ name: String) -> FriendExtrasFixture {
        switch base(name) {
        case "friend-extras-many":
            return FriendExtrasFixture(mutuals: [jake, sam, maya, leo], cityRank: .top5)
        case "friend-extras-mutuals":
            return FriendExtrasFixture(mutuals: [jake, sam], cityRank: .top5, opensMutuals: true)
        case "friend-extras-top":
            return FriendExtrasFixture(mutuals: [jake, sam], cityRank: .top5, opensRankInfo: true)
        case "friend-extras-none":
            return FriendExtrasFixture(mutuals: [], cityRank: nil)
        default:
            return FriendExtrasFixture(mutuals: [jake, sam], cityRank: .top5)
        }
    }

    static func base(_ name: String) -> String {
        name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
    }

    /// Ben, followed, with a bio. His nights are Sam's made-up ones from `ProfileShots`.
    static var benProfile: FriendProfileFixture {
        let json: [String: Any] = ["id": benId, "username": "benw", "display_name": "Ben Wilson",
                                   "bio": "Lower East Side. Late dinners, later bars.", "i_follow": true]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        let profile = try! JSONDecoder().decode(SBFriendProfile.self, from: data)
        return FriendProfileFixture(profile: profile, nights: ProfileShots.samFixture.nights)
    }

    /// Ben's circle: you, Maya, Sam and Jake (Sam and Jake are in yours too).
    static var benCircle: CirclePayload {
        func member(_ id: String, _ username: String, _ name: String, nights: Int, mutual: Bool = false) -> CircleMember {
            CircleMember(userId: id, username: username, displayName: name, nightsTogether: nights, weight: nights,
                         lastNightAt: "2026-12-12", isMutual: mutual)
        }
        return CirclePayload(userId: benId,
                             members: [member(noahId, "noah", "Noah Butler", nights: 9),
                                       member(maya.userId, "maya", "Maya Chen", nights: 6),
                                       member(sam.userId, "sam", "Sam Ortiz", nights: 4, mutual: true),
                                       member(jake.userId, "jake", "Jake Moreno", nights: 3, mutual: true)],
                             edges: [], privateCount: 0)
    }

    static var v2Fixture: ProfileV2Fixture {
        ProfileV2Fixture(circle: benCircle, myId: noahId,
                         togetherLine: ProfileV2Copy.youAnd(name: "Ben", weekendStreak: 0, nightsTogether: 9),
                         initialTab: .people)
    }
}

/// One of `FriendExtrasShots.screens`: Ben's profile in a profile sheet, as Noah sees it.
struct FriendExtrasShotScreen: View {
    let name: String

    var body: some View {
        NavigationStack {
            FriendProfileView(ref: FriendRef(id: FriendExtrasShots.benId, username: "benw"),
                              fixture: FriendExtrasShots.benProfile, crumbDepth: 0,
                              v2Fixture: FriendExtrasShots.v2Fixture)
                .environment(\.friendExtrasFixture, FriendExtrasShots.fixture(name))
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") {}.foregroundColor(Theme.accent)
                    }
                }
        }
        .onAppear {
            MyNightsSnapshot.shared.userId = FriendExtrasShots.noahId
            MyNightsSnapshot.shared.initial = "N"
        }
    }
}
#endif
