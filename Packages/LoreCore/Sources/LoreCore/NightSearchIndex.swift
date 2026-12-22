import Foundation

/// Your nights and places with their words already lowercased, for the night search. Made once per
/// change to your library: typing used to lowercase every title, stop and area again on each letter,
/// several times over.
public struct NightSearchIndex {
    /// A night that matched, with its place in your ranking (1 is your best).
    public struct NightHit: Identifiable {
        public let night: Evening
        public let rank: Int
        public var id: String { night.id }
    }

    public struct Results {
        /// Best first, as you ranked them.
        public let nights: [NightHit]
        /// Each place once (by name), in category-rank order.
        public let spots: [Venue]
        public var isEmpty: Bool { nights.isEmpty && spots.isEmpty }

        static let none = Results(nights: [], spots: [])
    }

    private struct SpotEntry {
        let spot: Venue
        let name: String
        let words: [String]
    }

    private let nights: [(hit: NightHit, words: [String])]
    private let spots: [SpotEntry]

    public init(_ db: AppDatabase) {
        nights = db.eveningRank.enumerated().compactMap { i, id in
            guard let ev = db.evenings[id] else { return nil }
            let stops = ev.stopIds.compactMap { db.items[$0] }
            let words = [ev.title, ev.person] + stops.map(\.name) + stops.compactMap(\.area)
            return (NightHit(night: ev, rank: i + 1), words.map { $0.lowercased() })
        }
        spots = Category.allCases.flatMap { category in
            (db.catRanks[category] ?? []).compactMap { db.items[$0] }.map { v in
                let name = v.name.lowercased()
                let rest = [v.area, v.subtype, v.category.label].compactMap { $0?.lowercased() }
                return SpotEntry(spot: v, name: name, words: [name] + rest)
            }
        }
    }

    /// What was typed, as it's matched: without spaces around it, in lowercase.
    public static func query(_ typed: String) -> String {
        typed.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Nights by title, person or a stop's name or area; places by name, area, subtype or category.
    /// Nothing for an empty query.
    public func results(for typed: String) -> Results {
        let q = Self.query(typed)
        guard !q.isEmpty else { return .none }
        var seen = Set<String>()
        return Results(
            nights: nights.filter { $0.words.contains { $0.contains(q) } }.map(\.hit),
            spots: spots.filter { entry in
                entry.words.contains { $0.contains(q) } && seen.insert(entry.name).inserted
            }.map(\.spot))
    }
}
