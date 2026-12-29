import Foundation
import Combine
import LoreCore

// MARK: - Friend leaderboard
//
// The board's types and sorting (`Leaderboard`, `LeaderboardPerson`, `LeaderboardEntry`...)
// live in the LoreCore package (Packages/LoreCore/Sources/LoreCore/Leaderboard.swift).
// Who is on it, and how it sorts, is written up in docs/leaderboards.md.

// MARK: - Loading

/// Loads who is on the board and what their nights add up to.
@MainActor
final class LeaderboardModel: ObservableObject {
    /// The signed-in user first, then the people they follow.
    @Published private(set) var people: [LeaderboardPerson] = []
    @Published private(set) var tallies: [String: LeaderboardTally] = [:]
    /// True once a load has finished and `people` is the server's answer.
    @Published private(set) var hasLoaded = false
    /// True when the newest load failed. Whatever loaded before it stays on screen.
    @Published private(set) var failed = false

    /// Counts calls to `load()`, so only the newest one reports back.
    private var loadCount = 0

    /// True when the signed-in user follows nobody the board can show.
    var hasNoFriends: Bool { !people.contains { !$0.isMe } }

    #if DEBUG
    /// Screenshots only: a board filled in by hand, as if it had loaded.
    func fillForPreview(people: [LeaderboardPerson], tallies: [String: LeaderboardTally]) {
        self.people = people
        self.tallies = tallies
        hasLoaded = true
        failed = false
    }
    #endif

    func standings(_ metric: LeaderboardMetric) -> [LeaderboardEntry] {
        Leaderboard.standings(people: people, tallies: tallies, metric: metric)
    }

    func load() async {
        loadCount += 1
        let call = loadCount
        let api = SupabaseAPI.shared
        do {
            guard let me = api.userId?.lowercased() else { throw SupabaseAPI.Err.api("Not signed in.") }
            // The same list the feed is built from: accounts this user follows, minus anyone
            // they have blocked. Nobody else is ever asked for.
            var seen: Set<String> = [me]
            let friendIds = try await api.fetchFollowedIds()
                .map { $0.lowercased() }
                .filter { seen.insert($0).inserted }

            var loadedPeople: [LeaderboardPerson] = []
            var loadedTallies: [String: LeaderboardTally] = [:]
            // Following nobody is the empty state. There is nothing to rank, so nothing is fetched.
            if !friendIds.isEmpty {
                let ids = [me] + friendIds
                async let profileRows = api.fetchLeaderboardProfiles(ids: ids)
                async let nightRows = api.fetchLeaderboardNights(userIds: ids)
                let (profiles, nights) = try await (profileRows, nightRows)

                var byId: [String: SBFriend] = [:]
                for profile in profiles { byId[profile.id.lowercased()] = profile }
                let mine = byId[me]
                loadedPeople.append(LeaderboardPerson(
                    id: me, username: mine?.username ?? api.storedUsername ?? "",
                    displayName: mine?.displayName, avatarUrl: mine?.avatarUrl, isMe: true))
                // A follow whose account can't be read (it was deleted) has no row to show.
                for id in friendIds {
                    guard let profile = byId[id] else { continue }
                    loadedPeople.append(LeaderboardPerson(
                        id: id, username: profile.username, displayName: profile.displayName,
                        avatarUrl: profile.avatarUrl))
                }
                // Only the people asked for are counted, whatever the server sent back.
                let wanted = Set(loadedPeople.map { $0.id })
                // This month only: a night dated outside it does not count.
                let monthNights = Leaderboard.nights(nights, inMonthOf: Date())
                loadedTallies = Leaderboard.tallies(monthNights).filter { wanted.contains($0.key) }
            }

            guard call == loadCount else { return }
            people = loadedPeople
            tallies = loadedTallies
            hasLoaded = true
            failed = false
        } catch {
            guard call == loadCount else { return }
            // Leaving the screen cancels the request. That isn't a failure worth reporting.
            if !Task.isCancelled { failed = true }
        }
    }
}
