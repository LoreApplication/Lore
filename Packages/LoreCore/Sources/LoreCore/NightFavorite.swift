import Foundation

// The night's favorite: the stop the people on a night agree on, said in one line on its page.
//
// Nobody is asked anything for it. A person's pick is what they already gave: the one stop they
// starred when they ranked the night (the owner's night, or their own copy of it), else the favorite
// stop on their take. The app only passes picks the person looking can already read, and only on a
// night they're on. A line needs two picks. It never says who picked what, who didn't, or a score.

public enum NightFavorite: Equatable {
    /// Every person on the night picked it.
    case everyone(String)
    /// More people picked it than any other stop, but not everyone has (or somebody's isn't known).
    case most(String)
    /// The picks are divided evenly between two stops.
    case split(String, String)

    /// One person's favorite stop, by name.
    public struct Pick: Equatable {
        public let userId: String
        public let stop: String

        public init(userId: String, stop: String) {
            self.userId = userId.lowercased()
            self.stop = stop
        }
    }

    /// A starred stop on somebody's own night, as the server returns it.
    public struct Star: Equatable {
        public let nightId: String
        public let stop: String

        public init(nightId: String, stop: String) {
            self.nightId = nightId.lowercased()
            self.stop = stop
        }
    }

    /// Each person's pick, once. `copies`: whose night each id is. Someone who starred two stops has
    /// no one favorite, so only their take can speak for them.
    public static func picks(copies: [(userId: String, nightId: String)], stars: [Star], takes: [Pick]) -> [Pick] {
        var out: [Pick] = []
        var seen = Set<String>()
        for copy in copies {
            let names = stars.filter { $0.nightId == copy.nightId.lowercased() }.map(\.stop)
            guard Set(names.map(tasteKey)).count == 1, let name = names.first,
                  seen.insert(copy.userId.lowercased()).inserted else { continue }
            out.append(Pick(userId: copy.userId, stop: name))
        }
        return out + takes.filter { seen.insert($0.userId).inserted }
    }

    /// The line's answer, or nil when there's nothing two people agree on or divide over.
    ///
    /// - `stops`: the night's public stops, in order. A pick of anything else isn't counted, and the
    ///   line uses these names.
    /// - `people`: how many people are on the night, its owner included.
    /// - `allKnown`: false when someone on it can't be read, or isn't on Lore. Then it's never
    ///   "everyone".
    public static func of(stops: [String], picks: [Pick], people: Int, allKnown: Bool) -> NightFavorite? {
        var order: [String] = []
        var names: [String: String] = [:]
        for stop in stops {
            let key = tasteKey(stop)
            guard !key.isEmpty, names[key] == nil else { continue }
            names[key] = stop
            order.append(key)
        }
        var votes: [String: Int] = [:]
        var voters = Set<String>()
        for pick in picks where names[tasteKey(pick.stop)] != nil && voters.insert(pick.userId).inserted {
            votes[tasteKey(pick.stop), default: 0] += 1
        }
        // One stop is no choice, so agreeing on it says nothing.
        guard order.count > 1, voters.count > 1, let top = votes.values.max() else { return nil }
        let leaders = order.filter { votes[$0] == top }.compactMap { names[$0] }
        if leaders.count == 1 {
            guard top > 1 else { return nil }
            return allKnown && top == voters.count && top >= people ? .everyone(leaders[0]) : .most(leaders[0])
        }
        guard leaders.count == 2, votes.count == 2 else { return nil }
        return .split(leaders[0], leaders[1])
    }

    /// Whether a night's "with" line names no one beyond the `others` accounts on it: "Sam and 2 more"
    /// and a friend who isn't on Lore both mean somebody's pick can't be known. Nil text isn't known.
    public static func namesOnlyAccounts(_ withText: String?, others: Int) -> Bool {
        guard let withText, !withText.contains(where: { $0.isNumber || $0 == "+" }) else { return false }
        return namedPeople(fromWithText: withText).count <= others
    }

    /// The line in parts, so the app can set the stops' names apart.
    public var parts: (lead: String, stops: [String]) {
        switch self {
        case .everyone(let stop): return ("Everyone's favorite:", [stop])
        case .most(let stop): return ("The night's favorite:", [stop])
        case .split(let a, let b): return ("Split between", [a, b])
        }
    }

    /// "Everyone's favorite: Smalls", "The night's favorite: Smalls", "Split between Dante and Smalls".
    public var line: String { parts.lead + " " + parts.stops.joined(separator: " and ") }
}
