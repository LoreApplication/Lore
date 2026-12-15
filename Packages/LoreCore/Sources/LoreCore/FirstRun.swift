import Foundation

// MARK: - First five minutes: when each empty state shows
//
// Mockups: design/v3 First5Nights, First5Feed, First5Spots, First5Reveal (Ben, Dec 9).

/// Nights shows its first-run state (empty state, one example night, "Log last night →")
/// while there are no nights. The "0 NIGHTS" label and the unlock hint stay hidden until then.
public func nightsShowsFirstRun(nightCount: Int) -> Bool {
    nightCount <= 0
}

/// Spots shows its first-run state while no category has a ranked spot.
public func spotsShowsFirstRun(catRanks: [Category: [String]]) -> Bool {
    catRanks.values.allSatisfy { $0.isEmpty }
}

/// The feed shows "Your feed fills up with friends" once it has loaded, without an error,
/// and the user follows nobody. Never while loading or after a failed load: nothing on
/// screen then says the user follows nobody.
public func feedShowsFirstRun(isLoading: Bool, loadFailed: Bool, followingCount: Int) -> Bool {
    !isLoading && !loadFailed && followingCount == 0
}

// MARK: - The reveal's score-unlock card

/// Whether the reveal shows the "Scores unlock at N nights" card: on the first night ever,
/// and on every reveal until night scores unlock. Never once they're visible, and never when
/// the config needs one night or fewer (there's nothing to wait for).
public func revealShowsScoreUnlock(total: Int, scoresVisible: Bool,
                                   config: RankingConfig = .standard) -> Bool {
    guard config.minRankedBeforeScores > 1 else { return false }
    return total == 1 || !scoresVisible
}

/// Progress toward numeric night scores, for the reveal's lock card.
/// The threshold is `RankingConfig.minRankedBeforeScores`, the same one `scoresAreVisible` uses.
public struct ScoreUnlockProgress: Equatable {
    /// Ranked nights so far, clamped to `0...threshold`.
    public let done: Int
    /// Ranked nights needed before scores show.
    public let threshold: Int

    public init(rankedCount: Int, config: RankingConfig = .standard) {
        threshold = max(0, config.minRankedBeforeScores)
        done = min(max(0, rankedCount), threshold)
    }

    /// 0...1, for a bar. 1 when there's no threshold.
    public var fraction: Double {
        threshold == 0 ? 1 : Double(done) / Double(threshold)
    }

    /// "1 of 10"
    public var countLabel: String { "\(done) of \(threshold)" }

    /// "Scores unlock at 10 nights"
    public var title: String { "Scores unlock at \(nightsPhrase)" }

    /// The one sentence under the bar.
    public var explanation: String {
        "Each night you log is compared with the ones before. At \(nightsPhrase), Lore turns your rankings into scores."
    }

    private var nightsPhrase: String { threshold == 1 ? "1 night" : "\(threshold) nights" }
}

// MARK: - Example content
//
// Static, clearly labeled "Example" wherever it shows. Real New York places and neighborhoods
// (Ben's review): never a made-up person's real night, and never from the server.

/// One place in the example content.
public struct ExampleStop: Equatable {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let area: String
    public let price: Int?
    public let highlight: Bool
    public let bucket: Bucket

    public init(name: String, category: Category, subtype: String? = nil, area: String,
                price: Int? = nil, highlight: Bool = false, bucket: Bucket) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.price = price
        self.highlight = highlight
        self.bucket = bucket
    }

    /// The stop as a `Venue`, so the app's own rows (`NightCard`, `SpotRow`) can draw it.
    public func venue(id: String, eveningId: String) -> Venue {
        Venue(id: id, name: name, category: category, eveningId: eveningId,
              bucket: bucket, subtype: subtype, area: area, price: price)
    }
}

/// The example post under "What your feed will look like".
public struct ExampleFeedPost: Equatable {
    public let who: String
    public let person: String
    public let dateLine: String
    public let title: String
    public let bucket: Bucket
    public let rankContext: String
    /// Minutes after midnight the night started.
    public let startMinutes: Int
    public let stops: [ExampleStop]
}

public enum FirstRunExamples {
    /// The tag every example carries.
    public static let label = "Example"

    /// Neighborhoods the examples use. All New York.
    public static let neighborhoods: Set<String> = ["Chelsea", "Williamsburg", "West Village", "East Village"]

    // Places
    public static let losTacos = ExampleStop(name: "Los Tacos No. 1", category: .dinner, subtype: "Tacos",
                                             area: "Chelsea", price: 1, bucket: .loved)
    public static let highLine = ExampleStop(name: "High Line walk", category: .activity, subtype: "Outdoors",
                                             area: "Chelsea", bucket: .loved)
    public static let westlight = ExampleStop(name: "Westlight", category: .drinks, subtype: "Rooftop",
                                              area: "Williamsburg", price: 3, highlight: true, bucket: .loved)
    public static let dante = ExampleStop(name: "Dante", category: .drinks, subtype: "Cocktails",
                                          area: "West Village", price: 3, bucket: .loved)
    /// Dante as the night's highlight (the Spots example lists it without one).
    public static let danteHighlight = ExampleStop(name: "Dante", category: .drinks, subtype: "Cocktails",
                                                   area: "West Village", price: 3, highlight: true, bucket: .loved)
    public static let barPisellino = ExampleStop(name: "Bar Pisellino", category: .drinks, subtype: "Wine bar",
                                                 area: "West Village", price: 2, bucket: .fine)

    /// Nights: where the user's #1 will sit.
    public static let nightTitle = "WV Holiday Bar Crawl"
    public static let nightPerson = "Maya"
    /// Shown as the night's date. Not a stored date: `formatDateLabel` passes it through.
    public static let nightDateLabel = "Saturday"
    public static let nightStops: [ExampleStop] = [barPisellino, danteHighlight]

    /// The example night as a one-night database, so `NightCard` can draw it.
    public static var nightDatabase: AppDatabase {
        let nightId = "example-night"
        var items: [String: Venue] = [:]
        var stopIds: [String] = []
        var highlights = Set<String>()
        for (i, s) in nightStops.enumerated() {
            let id = "example-stop-\(i)"
            items[id] = s.venue(id: id, eveningId: nightId)
            stopIds.append(id)
            if s.highlight { highlights.insert(id) }
        }
        let night = Evening(id: nightId, title: nightTitle, person: nightPerson,
                            date: nightDateLabel, stopIds: stopIds)
        return AppDatabase(items: items, evenings: [nightId: night], highlights: highlights,
                           eveningRank: [nightId], eveningBucket: [nightId: .loved])
    }

    /// Spots: one category section, two rows, best first.
    public static let spotsCategory: Category = .drinks
    public static let spots: [ExampleStop] = [dante, barPisellino]

    /// Feed: what a friend's night looks like.
    public static let feedPost = ExampleFeedPost(
        who: "Maya", person: "Sam", dateLine: "Saturday · 2 stops",
        title: nightTitle, bucket: .loved, rankContext: "#1 of 14 nights",
        startMinutes: 20 * 60, stops: nightStops)
}
