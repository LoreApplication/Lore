import Foundation

// MARK: - Guessing a stop's place
//
// Both photo flows guess where a stop was: "Add past nights" (NightImport.swift, `matchStop`) and
// the morning draft (NightDraft.swift, `pickVenue`). In a dense block the nearest place is often
// the wrong one: a phone indoors is off by 30 to 150 m, and five bars can sit inside that. So a
// guess weighs, for each place nearby:
//
// 1. Distance, against how vague the stop's location is (`PlaceGuess.center`): 40 m is far for a
//    10 m fix and nothing for a 100 m one.
// 2. The kind of place for the hour (`timeFit`): dinner early, bars late, no coffee at 1 AM.
// 3. Your own places: somewhere you've logged before (`PlaceHistory.logged`), and above all a
//    place you picked over Lore's guess near here before (`PlaceHistory.corrections`).
// 4. What the stop's photos say (`StopClues.photoText`, PlaceText.swift): a sign or a menu with
//    the place's name on it.
// 5. The stop's other hints, when there are any: calendar plans, Lore's crowd, friends who were
//    there, how high up the photos were. All of it is weighed in one place, Deepvision.swift.
//
// The score is in one unit: a place one "accuracy" away loses 0.5, a bar at 11 PM gains 1, a
// place you've logged gains 1.5, a place whose name is in the photos gains 2.5, and a place you
// corrected Lore to here gains 4.
//
// Everything stays on the phone. A correction keeps only where the stop was (rounded to about
// 11 m) and the place picked. Someone's place (a friend's home) is never remembered.

/// Where a photo (or a visit) says the phone was.
public struct LocationFix: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    /// Meters (`CLLocation.horizontalAccuracy`). Nil or negative when the phone didn't say.
    public let accuracy: Double?

    public init(latitude: Double, longitude: Double, accuracy: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }
}

/// Where a stop was, and how vague that is.
public struct StopFix: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    /// Meters: the typical error of the fixes used (their median).
    public let accuracy: Double

    public init(latitude: Double, longitude: Double, accuracy: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }
}

/// A place you have been: logged on a night, or picked over Lore's guess.
public struct KnownPlace: Equatable, Codable, Sendable {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let area: String?
    public let latitude: Double
    public let longitude: Double
    /// How many of your stops were here.
    public var count: Int

    public init(name: String, category: Category, subtype: String? = nil, area: String? = nil,
                latitude: Double, longitude: Double, count: Int = 1) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.count = count
    }
}

/// "Lore guessed wrong here, and it was this place." Kept on the phone.
public struct PlaceCorrection: Equatable, Codable, Sendable {
    /// Where the stop was (its photos or visit), rounded to 4 decimals: about 11 m.
    public let latitude: Double
    public let longitude: Double
    public let place: KnownPlace
    public let pickedAt: Date

    public init(latitude: Double, longitude: Double, place: KnownPlace, pickedAt: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.place = place
        self.pickedAt = pickedAt
    }
}

/// What the phone knows about your places, for guessing.
public struct PlaceHistory: Equatable, Sendable {
    /// Places on your logged nights.
    public var logged: [KnownPlace]
    /// Places you picked over a guess, newest last.
    public var corrections: [PlaceCorrection]

    public static let empty = PlaceHistory()

    public init(logged: [KnownPlace] = [], corrections: [PlaceCorrection] = []) {
        self.logged = logged
        self.corrections = corrections
    }

    /// The part that can matter to a guess about these stops: a pick counts within
    /// `PlaceGuess.correctionMeters`, one of your places within `photoStopReach` (200 m at most).
    public func near(_ stops: [SuggestedStop]) -> PlaceHistory {
        let spots = stops.compactMap { stop in
            stop.latitude.flatMap { lat in stop.longitude.map { ImportSpot(latitude: lat, longitude: $0) } }
        }
        func isNear(_ latitude: Double, _ longitude: Double) -> Bool {
            let spot = ImportSpot(latitude: latitude, longitude: longitude)
            return spots.contains { $0.isWithin(Self.reachMeters, of: spot) }
        }
        return PlaceHistory(logged: logged.filter { isNear($0.latitude, $0.longitude) },
                            corrections: corrections.filter { isNear($0.latitude, $0.longitude) })
    }
    /// A little over the furthest either of them reaches.
    static let reachMeters = 250.0

    /// The most corrections kept.
    public static let maxCorrections = 300
    /// A correction this close to an older one replaces it: the newer pick wins.
    public static let sameSpotMeters = 25.0

    /// `list` with a pick added: `place` at the stop at `latitude`, `longitude`. Someone's place is
    /// never kept, nor a typed name with no spot on the map (`PlaceChoices.spotForTypedName`): it
    /// couldn't be guessed again. Oldest first, at most `maxCorrections`.
    public static func remembering(_ place: KnownPlace, atLatitude latitude: Double, longitude: Double,
                                   in list: [PlaceCorrection], now: Date) -> [PlaceCorrection] {
        guard !PrivatePlace.isPrivate(subtype: place.subtype),
              ImportSpot(latitude: latitude, longitude: longitude).isReal,
              ImportSpot(latitude: place.latitude, longitude: place.longitude).isReal,
              !place.name.trimmingCharacters(in: .whitespaces).isEmpty else { return list }
        let lat = rounded(latitude), lon = rounded(longitude)
        var out = list.filter { distanceMeters($0.latitude, $0.longitude, lat, lon) > sameSpotMeters }
        out.append(PlaceCorrection(latitude: lat, longitude: lon, place: place, pickedAt: now))
        if out.count > maxCorrections { out.removeFirst(out.count - maxCorrections) }
        return out
    }

    /// `list` without the pick of `place` at the stop at `latitude`, `longitude`: the stop turned out
    /// to be someone's place, so the bar picked (or guessed) for it before was wrong, and must not
    /// come back as the guess the next time. Other places' picks stay.
    public static func forgetting(_ place: KnownPlace, atLatitude latitude: Double, longitude: Double,
                                  in list: [PlaceCorrection]) -> [PlaceCorrection] {
        let lat = rounded(latitude), lon = rounded(longitude)
        return list.filter {
            distanceMeters($0.latitude, $0.longitude, lat, lon) > sameSpotMeters || !PlaceGuess.sameName($0.place.name, place.name)
        }
    }

    static func rounded(_ degrees: Double) -> Double { (degrees * 10_000).rounded() / 10_000 }

    /// Your logged places, one per place, from the stops on your nights that have a map spot.
    /// Someone's place is left out (it has no spot anyway).
    public static func loggedPlaces(_ db: AppDatabase) -> [KnownPlace] {
        var out: [KnownPlace] = []
        // What's in `out`, by where it is: each stop is compared with its neighbours only.
        // Comparing it with every place so far took seconds on a long history.
        var near: [Cell: [Int]] = [:]
        for v in db.items.values.sorted(by: { $0.id < $1.id }) {
            guard let lat = v.latitude, let lon = v.longitude, !PrivatePlace.isPrivate(subtype: v.subtype),
                  ImportSpot(latitude: lat, longitude: lon).isReal,
                  !v.name.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let neighbours = Cell.around(latitude: lat, longitude: lon).flatMap { near[$0] ?? [] }.sorted()
            if let i = neighbours.first(where: {
                // The distance first: comparing names is slow.
                distanceMeters(out[$0].latitude, out[$0].longitude, lat, lon) <= 60
                    && PlaceGuess.sameName(out[$0].name, v.name)
            }) {
                out[i].count += 1
            } else {
                near[Cell(latitude: lat, longitude: lon), default: []].append(out.count)
                out.append(KnownPlace(name: v.name, category: v.category, subtype: v.subtype, area: v.area,
                                      latitude: lat, longitude: lon))
            }
        }
        return out
    }

    /// `loggedPlaces` on a background thread, for the screens that ask while they're drawing.
    public static func loadLoggedPlaces(_ db: AppDatabase) async -> [KnownPlace] {
        await Task.detached(priority: .userInitiated) { loggedPlaces(db) }.value
    }

    /// A patch of ground at least 60 m on each side, so two spots within 60 m are always in the
    /// same patch or in ones that touch.
    private struct Cell: Hashable {
        let row: Int
        let column: Int

        private init(row: Int, longitude: Double, step: Int) {
            self.row = row
            // Near the poles a degree of longitude is too short to split up: one patch per row.
            column = abs(row) > 70_000 ? 0 : Int((longitude * 500).rounded(.down)) + step
        }

        init(latitude: Double, longitude: Double) {
            self.init(row: Self.row(latitude), longitude: longitude, step: 0)
        }

        private static func row(_ latitude: Double) -> Int { Int((latitude * 1_000).rounded(.down)) }

        static func around(latitude: Double, longitude: Double) -> Set<Cell> {
            var cells = Set<Cell>()
            for r in -1...1 {
                for step in -1...1 {
                    cells.insert(Cell(row: row(latitude) + r, longitude: longitude, step: step))
                }
            }
            return cells
        }
    }
}

/// A place a guess can pick: what Apple Maps found, or one of your own.
public protocol GuessablePlace: Equatable {
    var name: String { get }
    var category: Category { get }
    /// The kind Apple Maps gave it, when the lookup kept it ("Hotel", "Landmark": `PlaceKind`).
    var subtype: String? { get }
    var latitude: Double { get }
    var longitude: Double { get }
    /// Filed as a restaurant, and a bar too: Apple Maps finds it when asked for one.
    var isBarToo: Bool { get }
    init(known: KnownPlace)
}

extension ImportPlace: GuessablePlace {
    public init(known: KnownPlace) {
        self.init(name: known.name, category: known.category, subtype: known.subtype, area: known.area,
                  latitude: known.latitude, longitude: known.longitude)
    }
}

extension DraftPlaceCandidate: GuessablePlace {
    public init(known: KnownPlace) {
        self.init(name: known.name, category: known.category, latitude: known.latitude,
                  longitude: known.longitude, area: known.area, subtype: known.subtype)
    }
}

extension GuessablePlace {
    /// What kind of place the listing is (`PlaceKind.read`).
    public var kind: PlaceKind { PlaceKind.read(name: name, category: category, subtype: subtype) }
}

extension KnownPlace {
    /// A place as picked on a card, to remember.
    public init<P: GuessablePlace>(_ place: P, subtype: String? = nil, area: String? = nil) {
        self.init(name: place.name, category: place.category, subtype: subtype ?? place.subtype, area: area,
                  latitude: place.latitude, longitude: place.longitude)
    }
}

/// A candidate with its score, best first.
public struct ScoredGuess<P: GuessablePlace> {
    public let place: P
    /// Meters from the stop.
    public let distance: Double
    public let score: Double
}

public enum PlaceGuess {
    /// A fix that doesn't say how good it is is taken as about this (meters): a phone indoors.
    public static let unknownAccuracy = 50.0
    /// A place's own pin on Apple Maps is off by about this much (meters), however good the fix.
    public static let placePinMeters = 20.0
    /// Fixes vaguer than this (meters) aren't used.
    public static let maxAccuracy = 200.0
    /// A fix this many times vaguer than the stop's best is left out of its centre (but it still
    /// counts as one of the stop's photos).
    public static let dropFactor = 3.0
    /// A correction applies to stops this close to where it was made (meters).
    public static let correctionMeters = 75.0
    /// Score for a place you corrected Lore to near here.
    public static let correctionBoost = 4.0
    /// Score for a place you've logged, and a little more for each time after the first.
    public static let loggedBoost = 1.5
    public static let loggedRepeatBoost = 0.25
    public static let loggedMaxBoost = 2.25
    /// Score for a place whose name a photo of the stop says, times how sure the match is
    /// (`PlaceText.strength`). More than a place you've logged, less than one you corrected Lore to:
    /// a photo can have the sign across the street in it.
    public static let photoTextBoost = 2.5

    static func meters(_ accuracy: Double?) -> Double {
        guard let accuracy, accuracy > 0, accuracy.isFinite else { return unknownAccuracy }
        return accuracy
    }

    // MARK: Where the stop was

    /// The stop's centre from its photos: the accuracy-weighted median of their fixes, north-south
    /// and east-west each on its own. Every fix weighs 1 / accuracy², so the sharp ones decide,
    /// and it's a median, so one photo whose fix landed across the street can't drag the middle
    /// toward it however sure it claims to be: a mean moves with every outlier, a median only
    /// when most of the weight does. Fixes over `maxAccuracy`, and fixes `dropFactor` times
    /// vaguer than the best, are left out first. Its accuracy is the median of the fixes used.
    /// Nil with no usable fix.
    ///
    /// Two things from `PhotoMetadataSignals`: a fix that doesn't say how good it is sits out when
    /// a sharp one is there (`trusted`), and with `arrivalFirst` (the fixes are in the order they
    /// were taken) a sharp fix among the first few counts for more: the photo from the door, taken
    /// outside under open sky, before the phone went indoors.
    public static func center(_ fixes: [LocationFix], arrivalFirst: Bool = false) -> StopFix? {
        let trusted = PhotoMetadataSignals.trusted(fixes)
        let arrival = arrivalFirst ? PhotoMetadataSignals.arrivalFixes(trusted) : []
        let usable = trusted.filter {
            ImportSpot(latitude: $0.latitude, longitude: $0.longitude).isReal && meters($0.accuracy) <= maxAccuracy
        }
        guard let best = usable.map({ meters($0.accuracy) }).min() else { return nil }
        let cutoff = max(best * dropFactor, unknownAccuracy)
        let kept = usable.filter { meters($0.accuracy) <= cutoff }
        let weights = kept.map { f -> Double in
            let a = max(meters(f.accuracy), 5)
            return (arrival.contains(f) ? PhotoMetadataSignals.arrivalWeight : 1) / (a * a)
        }
        let sorted = kept.map { meters($0.accuracy) }.sorted()
        return StopFix(latitude: weightedMedian(kept.map(\.latitude), weights: weights),
                       longitude: weightedMedian(kept.map(\.longitude), weights: weights),
                       accuracy: sorted[(sorted.count - 1) / 2])
    }

    /// The value with half of the weight on each side of it. When the halfway point falls exactly
    /// between two values (two equally good fixes), it's the middle of the two. `values` and
    /// `weights` line up, there is at least one value, and every weight is above zero.
    static func weightedMedian(_ values: [Double], weights: [Double]) -> Double {
        let order = values.indices.sorted { values[$0] < values[$1] }
        let half = weights.reduce(0, +) / 2
        var running = 0.0
        for (rank, i) in order.enumerated() {
            running += weights[i]
            // Half the weight is at or below this value. Exactly half: the median is between it
            // and the next one up.
            if abs(running - half) <= half * 1e-9, rank + 1 < order.count {
                return (values[i] + values[order[rank + 1]]) / 2
            }
            if running > half { return values[i] }
        }
        return values[order[order.count - 1]]
    }

    /// How far from a stop an ordinary place can be and still be a candidate (meters):
    /// `lookupFactor` times how vague the stop's location is, never less than `floor` and never
    /// more than `cap`. A sharp fix on a dense block weighs the block, not the neighbourhood; a
    /// noisy indoor fix reaches as far out as it could be off. A stop that doesn't say how vague
    /// it is counts as a phone indoors (`unknownAccuracy`).
    public static func reach(accuracy: Double?, floor: Double = lookupFloor, cap: Double) -> Double {
        min(max(floor, lookupFactor * meters(accuracy)), max(floor, cap))
    }

    /// How far around a stop to ask Apple Maps for places (meters): `reach`, and a little further
    /// (`PlaceKind.widestExtraReachMeters`) so a landmark or a cathedral, whose pin sits in the
    /// middle of a block-sized building, is still found. Never more than `cap`, unless the floor
    /// itself is. The scorer only admits an ordinary place within `reach` (`Deepvision.rank`).
    public static func radius(accuracy: Double?, floor: Double = lookupFloor, cap: Double) -> Double {
        let wide = floor + PlaceKind.widestExtraReachMeters
        return min(max(reach(accuracy: accuracy, floor: floor, cap: cap) + PlaceKind.widestExtraReachMeters, wide),
                   max(wide, cap))
    }

    /// The location backs a place up to this many accuracies away (`Deepvision.gpsFiresFrom`), so
    /// that is how far out it's worth asking.
    public static let lookupFactor = 1.5
    /// The least a lookup reaches (meters): a place's pin and the fix can each be off by a
    /// storefront or two however sharp the fix says it is.
    public static let lookupFloor = 50.0

    /// How far off the stop's location and a place's pin may be, together (meters).
    static func spread(_ accuracy: Double?, pin: Double = placePinMeters) -> Double {
        let a = meters(accuracy)
        return (a * a + pin * pin).squareRoot()
    }

    // MARK: The hour

    /// How well a kind of place fits the hour the stop started (0 to 23, local), in score units.
    /// Nil hour: a night out in general (bars, then dinner).
    public static func timeFit(_ category: Category, hour: Int?) -> Double {
        guard let hour else {
            switch category {
            case .drinks: return 1.0
            case .dinner, .club: return 0.8
            case .activity: return 0.5
            case .coffee: return -0.5
            case .other: return -1.5
            }
        }
        switch hour {
        case 17...20:   // the evening: dinner, a show, a first drink
            switch category {
            case .dinner: return 1.0
            case .activity: return 0.7
            case .drinks: return 0.6
            case .coffee: return -0.3
            case .club: return -0.5
            case .other: return -1.5
            }
        case 21...23:   // later: bars
            switch category {
            case .drinks: return 1.0
            case .club: return 0.6
            case .dinner, .activity: return 0.3
            case .coffee: return -1.0
            case .other: return -1.5
            }
        case 0..<7:     // after midnight: bars and clubs
            switch category {
            case .drinks, .club: return 1.0
            case .dinner: return -0.2
            case .activity: return -0.3
            case .coffee: return -1.5
            case .other: return -1.5
            }
        default:        // daytime
            switch category {
            case .dinner, .activity, .coffee: return 0.6
            case .drinks: return 0.2
            case .club: return -1.0
            case .other: return -1.5
            }
        }
    }

    /// What a restaurant that's a bar too is short of a bar, late: its kitchen's hours still count a
    /// little.
    static let barTooShort = 0.3

    /// `timeFit` for a place, its own kind's hours first. Late at night a restaurant with a bar
    /// people go to is weighed nearly as the bar it is by then, not as a kitchen that's closing.
    static func timeFit<P: GuessablePlace>(of place: P, kind: PlaceKind, hour: Int?) -> Double {
        let fit = kind.timeFit(hour: hour) ?? timeFit(place.category, hour: hour)
        guard place.isBarToo, kind == .usual, let hour, DeepvisionWordSearch.isLate(hour) else { return fit }
        return max(fit, timeFit(.drinks, hour: hour) - barTooShort)
    }

    // MARK: The guess

    /// `candidates` and your own places near `fix`, best first. A place is considered when it's
    /// within `radius`, or when you corrected Lore to it from a stop near here. `.other` (shops,
    /// banks, hotels) only when `allowsOther`, or when it's one of your own places. `clues` favor
    /// places that are already in the running; they never add one.
    ///
    /// The scoring is Deepvision's (`Deepvision.rank`, Deepvision.swift), which also weighs the
    /// stop's other hints in `clues`: calendar plans, the crowd, friends, height. This is the same
    /// ranking without the reasons.
    public static func rank<P: GuessablePlace>(_ candidates: [P], at fix: StopFix, hour: Int?,
                                               history: PlaceHistory = .empty, clues: StopClues = .none,
                                               radius: Double, allowsOther: Bool) -> [ScoredGuess<P>] {
        Deepvision.rank(candidates, at: fix, hour: hour, history: history, signals: clues, radius: radius,
                        allowsOther: allowsOther)
            .offered.map { ScoredGuess(place: $0.place, distance: $0.distance, score: $0.score) }
    }

    /// The same place: the same name (`sameName`), within 60 m.
    static func same<P: GuessablePlace>(_ place: P, _ known: KnownPlace) -> Bool {
        sameName(place.name, known.name)
            && distanceMeters(place.latitude, place.longitude, known.latitude, known.longitude) <= 60
    }

    /// "Bar Pisellino" and "bar pisellino", "Dante" and "Dante NYC" (`placeNamesMatch`).
    static func sameName(_ a: String, _ b: String) -> Bool {
        let x = NightDraftRules.placeKey(a), y = NightDraftRules.placeKey(b)
        return (!x.isEmpty && x == y) || placeNamesMatch(a, b)
    }
}
