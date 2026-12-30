import Foundation

// The New Year's Eve group pack: once the people on a December 31 night have ranked it, Lore has a
// sealed pack for it, with everyone's rank inside (NewYearsPackViews.swift draws it). These rules say
// when there is one, and what it says. Until then there's nothing at all: no card, no count, and
// never a word about who hasn't.

public struct NewYearsPack: Equatable, Sendable {
    /// The night, "yyyy-12-31".
    public let nightDate: String
    /// Everyone on the night ranked it, and nobody's side is private.
    public let everyone: Bool
    /// The first names of the friends who ranked it, in the order `compare_night` sent them.
    public let friends: [String]
    /// How many people ranked it, you included.
    public let count: Int

    // MARK: When

    /// All of January.
    public static let lastDay = 31
    /// From here it opens with whoever has ranked, so one person can't hold it up for good.
    public static let opensAnywayOnDay = 8

    /// The New Year's Eve ("yyyy-12-31") a pack could be for at `now`: the one just gone, all January.
    /// Nil the rest of the year, so nothing is asked of the server then.
    public static func eve(now: Date, calendar: Calendar) -> String? {
        january(now, calendar).map { String(format: "%04d-12-31", $0.year - 1) }
    }

    private static func january(_ now: Date, _ calendar: Calendar) -> (year: Int, day: Int)? {
        let parts = storedDayCalendar(timeZone: calendar.timeZone).dateComponents([.year, .month, .day], from: now)
        guard let year = parts.year, parts.month == 1, let day = parts.day, day <= lastDay else { return nil }
        return (year, day)
    }

    /// The pack for a night, or nil for nothing. It's ready once you and a friend have ranked it, and
    /// either everyone on it has or it's January 8.
    /// - Parameter sidesAreComplete: `sides` is everyone tagged on the night. False when someone tagged
    ///   isn't among them (`compare_night` leaves some people out): then it can't say "everyone".
    /// - Parameter done: it was opened, or its card was closed: no card for it again.
    public static func ready(now: Date, calendar: Calendar, nightDate: String?, sides: [CompareSide],
                             sidesAreComplete: Bool = true, done: Bool = false) -> NewYearsPack? {
        guard !done, let nightDate, let january = january(now, calendar),
              nightDate == eve(now: now, calendar: calendar),
              sides.contains(where: { $0.isMe && $0.hasRanked }) else { return nil }
        let friends = sides.filter { !$0.isMe && $0.hasRanked }
        guard !friends.isEmpty else { return nil }
        let everyone = sidesAreComplete && sides.allSatisfy { $0.hasRanked && !$0.isAnonymous }
        guard everyone || january.day >= opensAnywayOnDay else { return nil }
        return NewYearsPack(nightDate: nightDate, everyone: everyone,
                            friends: firstNames(friends.map(\.name)), count: friends.count + 1)
    }

    // MARK: Words

    public static let cardTitle = "Your New Year's Eve pack is ready"
    public static let openAction = "Open it"
    /// The front of the pack.
    public static let front = "New Year's Eve"
    /// The card inside.
    public static let title = "Our New Year's Eve"
    public static let send = "Send to the group"
    public static let done = "Done"
    /// The opening once more.
    public static let replay = "Replay"
    /// Its card in the feed, once it was opened.
    public static let openedTitle = "Your New Year's Eve pack"
    /// On that card and on the comparison, for the pack once more.
    public static let openAgain = "Open the pack"

    /// "2026 → 2027".
    public var years: String { ourNYEYears(nightDate) ?? "" }

    public var headline: String { everyone ? "Everyone's in" : "Your New Year's Eve" }

    /// How many friends are named before "and 3 others".
    static let namesShown = 3

    /// Who added it, by name: "Sam, Ava, Jo and you all added New Year's." Only people who did.
    public var line: String {
        let named = friends.filter { !$0.isEmpty }
        if friends.count == 1 {
            return named.isEmpty ? "You and a friend both added New Year's." : "\(named[0]) and you both added New Year's."
        }
        let all = everyone ? " all" : ""
        // One more name takes the room "1 other" would.
        if named.count == friends.count, named.count <= Self.namesShown + 1 {
            return "\(named.joined(separator: ", ")) and you\(all) added New Year's."
        }
        let shown = Array(named.prefix(Self.namesShown))
        let rest = friends.count - shown.count
        return "\((["You"] + shown).joined(separator: ", ")) and \(rest) other\(rest == 1 ? "" : "s")\(all) added New Year's."
    }

    /// Under the faces on the pack: "four of you, one night".
    public var countLine: String {
        everyone ? "\(Self.word(count)) of you, one night" : "one night, ranked by \(Self.word(count)) of you"
    }

    private static func word(_ n: Int) -> String {
        let words = ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return words.indices.contains(n - 2) ? words[n - 2] : "\(n)"
    }

    /// Each name's first word, or the whole name for two people who share one.
    public static func firstNames(_ names: [String]) -> [String] {
        let whole = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let first = whole.map { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "" }
        return whole.indices.map { i in
            first.filter { $0.lowercased() == first[i].lowercased() }.count > 1 ? whole[i] : first[i]
        }
    }

    // MARK: The night on the card

    /// "dante · employees only · smalls": the night's places in order, each once. Someone's place is
    /// never named, and with nothing else to name there's no line.
    public static func placesLine(_ stops: [(name: String, isPrivate: Bool)], most: Int = 6) -> String? {
        var seen = Set<String>()
        let names = stops.filter { !$0.isPrivate }
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !names.isEmpty else { return nil }
        guard names.count > most else { return names.joined(separator: " · ") }
        return names.prefix(most - 1).joined(separator: " · ") + " · \(names.count - most + 1) more"
    }

    /// Up to `most` photos, one from each person's side of the night in turn, so it isn't all one
    /// phone's. No photo twice.
    public static func photos(_ sides: [[String]], most: Int = 3) -> [String] {
        var out: [String] = []
        for i in 0..<(sides.map(\.count).max() ?? 0) {
            for side in sides where side.indices.contains(i) && !out.contains(side[i]) {
                out.append(side[i])
                if out.count == most { return out }
            }
        }
        return out
    }

    /// The most faces on the card; the rest are "and 3 more".
    public static let facesShown = 12

    /// Faces to a row on the card: four, or three so that five and six don't leave one alone.
    public static func facesPerRow(_ count: Int) -> Int {
        count == 5 || count == 6 || count == 9 ? 3 : min(4, max(1, count))
    }

    /// One star per stop, left to right, each from 0 to 1. The same night always draws the same shape.
    /// A night with no stops is a single star.
    public static func route(stops: Int) -> [(x: Double, y: Double)] {
        let heights = [0.9, 0.2, 0.62, 0.02, 0.5, 0.12, 0.74, 0.3]
        guard stops > 1 else { return [(0.5, 0.5)] }
        return (0..<stops).map { i in (Double(i) / Double(stops - 1), heights[i % heights.count]) }
    }
}
