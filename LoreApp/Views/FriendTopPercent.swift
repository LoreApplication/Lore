import SwiftUI
import UIKit
import LoreCore

// "38 nights · Top 3% in NYC" on someone else's profile (mockups 8A, 8B and 8C): their Top % sits
// quietly at the end of the nights line, in grey with a small gold sparkle, the same as yours. If
// they turned it off, have too few nights, or are below the top half, the server sends nothing
// and the line just ends: no lock, no "hidden", and the three look the same. A tap explains it in
// their terms: a rough band, not a ranking, and anyone can turn theirs off in Settings
// (Anonymous trends).
// Words: `FriendCityRankCopy` in LoreCore.

/// One friend's "Top x% in NYC", or nothing. A failed call is nothing too: the line just ends.
@MainActor
final class FriendCityRankModel: ObservableObject {
    @Published private(set) var bucket: CityRankBucket?

    private let fetch: (String) async -> CityRankFetch
    private var fixture: CityRankBucket??

    init(fetch: @escaping (String) async -> CityRankFetch = { await SupabaseAPI.shared.fetchFriendCityRank(userId: $0) }) {
        self.fetch = fetch
    }

    /// Screenshot screens: this bucket (or none), and nothing loads.
    func useFixture(_ bucket: CityRankBucket?) {
        fixture = .some(bucket)
        self.bucket = bucket
    }

    func load(userId: String) async {
        if fixture != nil { return }
        let result = await fetch(userId)
        guard !Task.isCancelled else { return }
        bucket = friendCityRankShown(result)
    }
}

/// Screenshot screens: the mutuals and Top % a friend's header shows, given up front. Nothing
/// loads when it is set.
struct FriendExtrasFixture {
    var mutuals: [MutualPerson] = []
    var cityRank: CityRankBucket? = nil
    /// Opens the mutuals sheet (6B) or the Top % sheet (8C) on appear.
    var opensMutuals = false
    var opensRankInfo = false
}

private struct FriendExtrasFixtureKey: EnvironmentKey {
    static let defaultValue: FriendExtrasFixture? = nil
}

extension EnvironmentValues {
    var friendExtrasFixture: FriendExtrasFixture? {
        get { self[FriendExtrasFixtureKey.self] }
        set { self[FriendExtrasFixtureKey.self] = newValue }
    }
}

/// The top of a friend's v2 header: avatar, name, @username, "38 nights · Top 3% in NYC", their
/// bio, and "You and Ben both go out with Jake and Sam". Loads their Top % and the people you
/// both go out with, and presents the two explainer sheets (8C, 6B).
/// Named apart from `FriendProfileTop` (FriendProfileSections.swift: the Together card and the #1
/// below the header): both were `FriendProfileTop`, an invalid redeclaration in one target.
struct FriendHeaderTop: View {
    let userId: String
    let firstName: String
    let avatar: AnyView
    let name: String
    let username: String
    let nightsLine: String?
    var isPrivate: Bool = false
    let bio: String?
    /// The signed-in person.
    let me: String?
    /// Load Top % and mutuals: not on your own page, a blocked one, or before the profile loads.
    var loads: Bool = true
    /// Changes when what the server lets you read about them changes (you follow or unfollow):
    /// both reads count only nights you can read, so they load again. Without it, after
    /// Unfollow on a private account its Top % and mutuals stayed on screen, and after Follow
    /// they stayed missing until the profile was reopened.
    var refreshKey: String = ""

    @StateObject private var rank = FriendCityRankModel()
    @StateObject private var mutuals = MutualsModel()
    @State private var showRankInfo = false
    @State private var showMutuals = false
    @Environment(\.friendExtrasFixture) private var fixture

    private var shownBio: String? {
        guard let bio = bio?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty else { return nil }
        return bio
    }

    private var hasMutuals: Bool { loads && !mutuals.people.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            ProfileV2Identity(avatar: avatar, name: name, username: username, nightsLine: nightsLine,
                              isPrivate: isPrivate, cityRank: loads ? rank.bucket : nil,
                              onTapRank: { showRankInfo = true })
            if shownBio != nil || hasMutuals {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    if let shownBio {
                        Text(shownBio)
                            .font(Theme.body).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if hasMutuals {
                        ProfileMutualsLine(model: mutuals, friendFirstName: firstName, showList: $showMutuals)
                    }
                }
            }
        }
        .task(id: "\(userId)|\(loads)|\(refreshKey)") {
            if let fixture {
                rank.useFixture(fixture.cityRank)
                mutuals.useFixture(fixture.mutuals, owner: userId)
                try? await Task.sleep(nanoseconds: 400_000_000)
                if fixture.opensRankInfo, rank.bucket != nil { showRankInfo = true }
                if fixture.opensMutuals, !mutuals.people.isEmpty { showMutuals = true }
                return
            }
            guard loads else { return }
            await rank.load(userId: userId)
            await mutuals.load(me: me, owner: userId)
        }
        .sheet(isPresented: $showRankInfo) {
            if let bucket = rank.bucket {
                FriendTopPercentSheet(firstName: firstName, bucket: bucket)
            }
        }
    }
}

/// "38 nights · Top 3% in NYC": the nights, then the Top % as a quiet link. Either part alone
/// when the other isn't there; nothing when neither is. Wraps at large text sizes.
struct ProfileNightsRankLine: View {
    let nights: String?
    let rank: CityRankBucket?
    var onTapRank: (() -> Void)? = nil

    var body: some View {
        if let nights, rank == nil {
            // No Top %: exactly the plain nights line as before.
            Text(nights)
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if nights != nil || rank != nil {
            WrapHStack(spacing: Theme.spaceXS) {
                if let nights {
                    Text(nights)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if rank != nil {
                        Text("·").font(Theme.meta).foregroundColor(Theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
                if let rank { rankLink(rank) }
            }
        }
    }

    @ViewBuilder
    private func rankLink(_ rank: CityRankBucket) -> some View {
        let label = HStack(spacing: 3) {
            Image(systemName: "sparkle")
                .font(Theme.caption).foregroundColor(Theme.profileGold)
                .accessibilityHidden(true)
            Text(cityRankLine(rank))
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let onTapRank {
            Button(action: onTapRank) {
                label
                    // A 44pt tall target without making the line any taller.
                    .padding(.vertical, 12).padding(.horizontal, 4)
                    .contentShape(Rectangle())
                    .padding(.vertical, -12).padding(.horizontal, -4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(FriendCityRankCopy.accessibilityLabel(rank))
            .accessibilityHint(FriendCityRankCopy.accessibilityHint)
        } else {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(FriendCityRankCopy.accessibilityLabel(rank))
        }
    }
}

/// 8C: what "Top 3% in NYC" means, in Ben's terms, not yours.
struct FriendTopPercentSheet: View {
    let firstName: String
    let bucket: CityRankBucket
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "sparkle")
                        .font(Theme.title).foregroundColor(Theme.profileGold)
                        .accessibilityHidden(true)
                    Text(FriendCityRankCopy.title(bucket))
                        .font(Theme.title).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(FriendCityRankCopy.headline(firstName: firstName))
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(FriendCityRankCopy.explainer)
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ProfileV2Pill(title: FriendCityRankCopy.done) { dismiss() }
                    .padding(.top, Theme.spaceSM)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceXL)
        }
        .background(Theme.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Your own "Top x% in NYC": how the band works, and why the tile may hide.
struct OwnTopPercentSheet: View {
    let bucket: CityRankBucket
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "sparkle")
                        .font(Theme.title).foregroundColor(Theme.profileGold)
                        .accessibilityHidden(true)
                    Text(OwnCityRankCopy.title(bucket))
                        .font(Theme.title).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(OwnCityRankCopy.headline)
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(OwnCityRankCopy.explainer)
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ProfileV2Pill(title: OwnCityRankCopy.done) { dismiss() }
                    .padding(.top, Theme.spaceSM)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceXL)
        }
        .background(Theme.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

extension Theme {
    /// The small sparkle beside Top %: muted gold, deeper in light mode (mockup 8A).
    static let profileGold = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xE2 / 255, green: 0xC4 / 255, blue: 0x8A / 255, alpha: 1)
            : UIColor(red: 0x6E / 255, green: 0x52 / 255, blue: 0x20 / 255, alpha: 1)
    })
}
