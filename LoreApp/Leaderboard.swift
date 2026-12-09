import Foundation
import Combine

// MARK: - Friend leaderboard
//
// A board among the signed-in user and the people they follow. Never a global board.
// It is built from rows the app can already read (`follows`, `public_profiles`, `nights`),
// so it needs no SQL. Who is on it, and how it sorts, is written up in docs/leaderboards.md.

/// Someone on the board: the signed-in user, or an account they follow.
struct LeaderboardPerson: Identifiable, Equatable {
    /// Lowercased user id.
    let id: String
    let username: String
    var displayName: String? = nil
    var avatarUrl: String? = nil
    var isMe: Bool = false

    /// The display name when there is one, otherwise the username.
    var name: String {
        let shown = (displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.isEmpty ? username : shown
    }
}

/// What one person's nights add up to.
struct LeaderboardTally: Equatable {
    /// Every night they have logged.
    var nights = 0
    /// The nights that carry a score, and the sum of those scores.
    var scoredNights = 0
    var scoreSum = 0.0
}

/// The two boards.
enum LeaderboardMetric: String, CaseIterable, Identifiable {
    case nights, average
    var id: String { rawValue }
    var label: String {
        switch self {
        case .nights: return "Nights logged"
        case .average: return "Avg night"
        }
    }
}

/// One row of a board.
struct LeaderboardEntry: Identifiable, Equatable {
    let person: LeaderboardPerson
    /// 1 is first. People level on the number share a place, and the next place is skipped
    /// (1, 2, 2, 4). Nil when this person has no place on this board yet.
    let rank: Int?
    let nights: Int
    /// Mean night score, rounded the way scores are shown. Nil until this person has enough
    /// scored nights for it to mean something (`Leaderboard.scoredNightsToPlace`).
    let average: Double?
    var id: String { person.id }
}

enum Leaderboard {
    /// How many scored nights it takes to place on the "Avg night" board. It is the same number
    /// that unlocks a person's own scores: below it a score is mostly the bucket it sits in (one
    /// Loved night is a 10.0), so an average of them would put a single good night on top.
    static func scoredNightsToPlace(config: RankingConfig = .standard) -> Int {
        max(1, config.minRankedBeforeScores)
    }

    /// Adds up nights per owner. Keys are lowercased user ids.
    static func tallies(_ nights: [SBLeaderboardNight]) -> [String: LeaderboardTally] {
        var out: [String: LeaderboardTally] = [:]
        for night in nights {
            var tally = out[night.userId.lowercased()] ?? LeaderboardTally()
            tally.nights += 1
            if let score = night.score, score.isFinite {
                tally.scoredNights += 1
                tally.scoreSum += score
            }
            out[night.userId.lowercased()] = tally
        }
        return out
    }

    /// The board for one metric, top first.
    ///
    /// Placed people come first, highest number first. Anyone level on the number shares the
    /// place and is listed by name. People with no place follow, by name: on "Nights logged"
    /// that is anyone with no nights, on "Avg night" anyone short of `scoredNightsToPlace`.
    /// Nobody is dropped, so the signed-in user is always on the board.
    static func standings(people: [LeaderboardPerson], tallies: [String: LeaderboardTally],
                          metric: LeaderboardMetric,
                          config: RankingConfig = .standard) -> [LeaderboardEntry] {
        struct Row { let person: LeaderboardPerson; let tally: LeaderboardTally; let average: Double?; let value: Double? }

        let needed = scoredNightsToPlace(config: config)
        var seen = Set<String>()
        let rows: [Row] = people.filter { seen.insert($0.id).inserted }.map { person in
            let tally = tallies[person.id] ?? LeaderboardTally()
            let average: Double? = tally.scoredNights >= needed
                ? RankingEngine.roundScore(tally.scoreSum / Double(tally.scoredNights), config: config)
                : nil
            let value: Double?
            switch metric {
            case .nights: value = tally.nights > 0 ? Double(tally.nights) : nil
            case .average: value = average
            }
            return Row(person: person, tally: tally, average: average, value: value)
        }

        func byName(_ a: Row, _ b: Row) -> Bool {
            let order = a.person.name.localizedCaseInsensitiveCompare(b.person.name)
            return order != .orderedSame ? order == .orderedAscending : a.person.id < b.person.id
        }

        let placed = rows.filter { $0.value != nil }.sorted { a, b in
            let va = a.value ?? 0, vb = b.value ?? 0
            return va != vb ? va > vb : byName(a, b)
        }
        let unplaced = rows.filter { $0.value == nil }.sorted(by: byName)

        var out: [LeaderboardEntry] = []
        var rank = 0
        var previous: Double? = nil
        for (i, row) in placed.enumerated() {
            if row.value != previous { rank = i + 1; previous = row.value }
            out.append(LeaderboardEntry(person: row.person, rank: rank,
                                        nights: row.tally.nights, average: row.average))
        }
        for row in unplaced {
            out.append(LeaderboardEntry(person: row.person, rank: nil,
                                        nights: row.tally.nights, average: row.average))
        }
        return out
    }
}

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
                loadedTallies = Leaderboard.tallies(nights).filter { wanted.contains($0.key) }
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
