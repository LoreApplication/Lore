import Foundation

// MARK: - Friend leaderboard
//
// A board among the signed-in user and the people they follow. Never a global board.
// It is built from rows the app can already read (`follows`, `public_profiles`, `nights`),
// so it needs no SQL. Who is on it, and how it sorts, is written up in docs/leaderboards.md.
// Loading the rows (`LeaderboardModel`) stays in the app, in LoreApp/Leaderboard.swift.

/// The parts of a `nights` row the leaderboard counts: whose night it is, its score, and its date.
public struct SBLeaderboardNight: Decodable {
    public let id: String
    public let userId: String
    public let score: Double?
    /// Stored as `yyyy-MM-dd`. Nil when a caller built the row without one.
    public let date: String?
    enum CodingKeys: String, CodingKey {
        case id, score, date
        case userId = "user_id"
    }

    public init(id: String, userId: String, score: Double?, date: String? = nil) {
        self.id = id
        self.userId = userId
        self.score = score
        self.date = date
    }
}

/// Someone on the board: the signed-in user, or an account they follow.
public struct LeaderboardPerson: Identifiable, Equatable {
    /// Lowercased user id.
    public let id: String
    public let username: String
    public var displayName: String? = nil
    public var avatarUrl: String? = nil
    public var isMe: Bool = false

    public init(id: String, username: String, displayName: String? = nil,
                avatarUrl: String? = nil, isMe: Bool = false) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.isMe = isMe
    }

    /// The display name when there is one, otherwise the username.
    public var name: String {
        let shown = (displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.isEmpty ? username : shown
    }
}

/// What one person's nights add up to.
public struct LeaderboardTally: Equatable {
    /// Every night they have logged.
    public var nights = 0
    /// The nights that carry a score, and the sum of those scores.
    public var scoredNights = 0
    public var scoreSum = 0.0

    public init(nights: Int = 0, scoredNights: Int = 0, scoreSum: Double = 0.0) {
        self.nights = nights
        self.scoredNights = scoredNights
        self.scoreSum = scoreSum
    }
}

/// The two boards.
public enum LeaderboardMetric: String, CaseIterable, Identifiable {
    case nights, average
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .nights: return "Nights logged"
        case .average: return "Avg night"
        }
    }
}

/// One row of a board.
public struct LeaderboardEntry: Identifiable, Equatable {
    public let person: LeaderboardPerson
    /// 1 is first. People level on the number share a place, and the next place is skipped
    /// (1, 2, 2, 4). Nil when this person has no place on this board yet.
    public let rank: Int?
    public let nights: Int
    /// Mean night score, rounded the way scores are shown. Nil until this person has enough
    /// scored nights for it to mean something (`Leaderboard.scoredNightsToPlace`).
    public let average: Double?
    public var id: String { person.id }

    public init(person: LeaderboardPerson, rank: Int?, nights: Int, average: Double?) {
        self.person = person
        self.rank = rank
        self.nights = nights
        self.average = average
    }
}

public enum Leaderboard {
    /// How many scored nights it takes to place on the "Avg night" board. It is the same number
    /// that unlocks a person's own scores: below it a score is mostly the bucket it sits in (one
    /// Loved night is a 10.0), so an average of them would put a single good night on top.
    public static func scoredNightsToPlace(config: RankingConfig = .standard) -> Int {
        max(1, config.minRankedBeforeScores)
    }

    /// `yyyy-MM` for the month `now` falls in, on a Gregorian calendar in `calendar`'s time zone.
    public static func monthKey(for now: Date, calendar: Calendar = gregorianCalendar()) -> String {
        let parts = calendar.dateComponents([.year, .month], from: now)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// The month's name as people read it: "December".
    public static func monthName(for now: Date, calendar: Calendar = gregorianCalendar()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? Locale.current
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMMM"
        return formatter.string(from: now)
    }

    /// Nights whose stored date falls in the same month as `now`. A night with no date is left
    /// out: the board is this month only.
    public static func nights(_ nights: [SBLeaderboardNight], inMonthOf now: Date,
                              calendar: Calendar = gregorianCalendar()) -> [SBLeaderboardNight] {
        let key = monthKey(for: now, calendar: calendar)
        return nights.filter { night in
            guard let date = night.date, date.count >= 7 else { return false }
            return String(date.prefix(7)) == key
        }
    }

    /// Adds up nights per owner. Keys are lowercased user ids.
    public static func tallies(_ nights: [SBLeaderboardNight]) -> [String: LeaderboardTally] {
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
    public static func standings(people: [LeaderboardPerson], tallies: [String: LeaderboardTally],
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
