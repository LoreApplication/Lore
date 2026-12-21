import Foundation

// MARK: - What a stop's photos look like (Deepvision's scene hint)
//
// Apple's Vision can say what a picture is of: a plate of food, a cocktail, a crowd under stage
// lights, a bed, a tower, the inside of a car (`VNClassifyImageRequest`, run on the phone by
// `DeepvisionSceneReader` in DeepvisionVision). It gives labels ("plate", "nightclub",
// "dashboard"), each with how sure it is. Here those become seven general kinds of scene
// (`SceneCategory`), pooled over a stop's photos (`StopScene`), and weighed in the one scorer
// (`Deepvision.rank`, `DeepvisionSignal.scene`).
//
// It's a small hint on purpose. A plate says "somewhere with food", never which restaurant, so the
// most it adds is about what being one "accuracy" closer does: enough to settle a tie between the
// bar and the restaurant next door, never enough to outvote a sign, a plan or a good location.
// On real nights the labels were right about plates, glasses, club crowds and streets, and weak on
// a selfie: a face fills the frame and the room behind it barely registers.
//
// The rules are about kinds of scene and kinds of place. No place is named anywhere.
//
// The labels are read on the phone, used for the guess and dropped: never stored, logged or sent.

/// A general kind of scene.
public enum SceneCategory: String, CaseIterable, Codable, Sendable {
    /// Food, plates, a laid table.
    case dining
    /// Cocktails, wine, beer, a bar.
    case bar
    /// A club, a concert, a crowd under lights.
    case club
    /// A bedroom, a bathroom, luggage: a hotel room, or home.
    case hotel
    /// An exterior: a building, a tower, a monument, stained glass, a street.
    case landmark
    /// The inside of a car, a bus or a train.
    case vehicle
    /// A gym, a studio, a class.
    case fitness

    /// "Dining", "Bar", for a report.
    public var label: String {
        switch self {
        case .dining: return "Dining"
        case .bar: return "Bar"
        case .club: return "Club"
        case .hotel: return "Hotel room"
        case .landmark: return "Exterior"
        case .vehicle: return "Vehicle"
        case .fitness: return "Workout"
        }
    }
}

/// One thing Vision said a picture is of.
public struct SceneLabel: Equatable, Sendable {
    /// Vision's own name for it: "plate", "wine_glass", "night_sky".
    public let identifier: String
    /// 0 to 1.
    public let confidence: Double

    public init(_ identifier: String, _ confidence: Double) {
        self.identifier = identifier
        self.confidence = confidence
    }
}

/// What one photo (or one frame of a clip) looks like: each kind of scene, 0 to 1.
public struct PhotoScene: Equatable, Sendable {
    public let photoId: String
    public let scores: [SceneCategory: Double]

    public init(photoId: String, scores: [SceneCategory: Double]) {
        self.photoId = photoId
        self.scores = scores.filter { $0.value > 0 }
    }

    /// From Vision's labels (`DeepvisionScene.scores`).
    public init(photoId: String, labels: [SceneLabel]) {
        self.init(photoId: photoId, scores: DeepvisionScene.scores(labels))
    }

    public subscript(_ category: SceneCategory) -> Double { scores[category] ?? 0 }
}

/// What a stop's photos look like, pooled.
public struct StopScene: Equatable, Sendable {
    /// Each kind of scene, 0 to 1.
    public let scores: [SceneCategory: Double]
    /// How many photos and frames were looked at.
    public let photoCount: Int
    /// The weakest "inside a vehicle" among them: high only when every one looks like a ride.
    public let vehicle: Double

    public init(scores: [SceneCategory: Double], photoCount: Int = 1, vehicle: Double? = nil) {
        self.scores = scores.filter { $0.value > 0 }
        self.photoCount = photoCount
        self.vehicle = vehicle ?? (scores[.vehicle] ?? 0)
    }

    public subscript(_ category: SceneCategory) -> Double { scores[category] ?? 0 }

    /// The kinds of scene seen at `floor` or more, strongest first.
    private func seen(from floor: Double, wholeStop: Bool) -> [(category: SceneCategory, score: Double)] {
        var out: [(category: SceneCategory, score: Double)] = []
        for category in SceneCategory.allCases {
            let score: Double = wholeStop && category == .vehicle ? vehicle : self[category]
            if score >= floor { out.append((category, score)) }
        }
        out.sort { a, b in a.score != b.score ? a.score > b.score : a.category.rawValue < b.category.rawValue }
        return out
    }

    /// The kind of scene the photos mostly are, when one is clear (`DeepvisionScene.clearFrom`).
    /// A vehicle counts only when every photo is one.
    public var dominant: SceneCategory? {
        seen(from: DeepvisionScene.clearFrom, wholeStop: true).first?.category
    }

    /// "Dining 82%, Bar 40%": the kinds seen, strongest first, for a report. Nil when nothing was.
    public var summary: String? {
        let kinds = seen(from: DeepvisionScene.reportFrom, wholeStop: false)
        guard !kinds.isEmpty else { return nil }
        return kinds.map { "\($0.category.label) \(Int(($0.score * 100).rounded()))%" }.joined(separator: ", ")
    }

    /// The photos of one stop as one scene. Something seen clearly in any photo counts (one photo
    /// of the plates says dinner, whatever the four selfies show), and more when most photos agree.
    /// Nil with no photos.
    public static func pooling(_ photos: [PhotoScene]) -> StopScene? {
        guard !photos.isEmpty else { return nil }
        var scores: [SceneCategory: Double] = [:]
        for category in SceneCategory.allCases {
            let all = photos.map { $0[category] }
            let best = all.max() ?? 0
            let mean = all.reduce(0, +) / Double(all.count)
            scores[category] = DeepvisionScene.bestShare * best + (1 - DeepvisionScene.bestShare) * mean
        }
        return StopScene(scores: scores, photoCount: photos.count, vehicle: photos.map { $0[.vehicle] }.min() ?? 0)
    }
}

public enum DeepvisionScene {
    // MARK: The numbers

    /// Labels Vision is less sure of than this are noise.
    public static let minConfidence = 0.04
    /// A kind of scene counts as clearly seen from here.
    public static let clearFrom = 0.5
    /// A kind of scene counts as seen at all from here: below it, a label is Vision clearing its
    /// throat. A report lists a kind from here too.
    public static let seenFrom = 0.15
    static let reportFrom = seenFrom
    /// Pooling a stop's photos: this much from the clearest photo, the rest from their average.
    static let bestShare = 0.7
    /// The most the scene adds to a place's score: about one "accuracy" of distance (0.5). A sign
    /// in the photo adds 2.5, a plan 3.
    public static let boost = 0.6
    /// What a clear scene takes from a kind of place it plainly isn't: a club's crowd and lights
    /// at a coffee shop.
    public static let mismatch = -0.3
    /// The same for a gym in a photo that shows one. Twice `boost`: plates and glasses are in half
    /// the places on a block, and a row of treadmills is in one kind.
    public static let fitnessBoost = 1.2

    // MARK: Vision's labels

    /// Vision's labels for each kind of scene, with how much each says (1: that's what it is;
    /// less: it goes with it). These are things in a picture, never places.
    static let weights: [SceneCategory: [String: Double]] = [
        .dining: [
            "restaurant": 1, "dining_room": 1, "food": 1, "plate": 1, "fork": 0.9, "knife": 0.8, "spoon": 0.8,
            "chopsticks": 1, "bowl": 0.8, "pasta": 1, "pizza": 1, "sushi": 1, "steak": 1, "salad": 1, "soup": 1,
            "seafood": 1, "meat": 0.9, "hamburger": 1, "sandwich": 0.9, "dessert": 0.8, "bread": 0.7,
            "tapas": 1, "antipasti": 1, "cheese": 0.6, "fries": 0.8, "ramen": 1, "curry": 1, "taco": 1,
            "dumpling": 1, "spaghetti": 1, "tableware": 0.4, "utensil": 0.4, "cup": 0.4, "coffee": 0.5,
            "candle": 0.2,
        ],
        .bar: [
            "bar": 1, "cocktail": 1, "martini": 1, "margarita": 1, "mojito": 1, "sangria": 1, "tequila": 1,
            "liquor": 1, "beer": 1, "keg": 0.8, "wine": 1, "red_wine": 1, "white_wine": 1, "sparkling_wine": 1,
            "wine_bottle": 0.9, "decanter": 0.8, "drinking_glass": 0.8, "bottle": 0.4, "drink": 0.3,
            "stool": 0.4, "hookah": 0.8, "billiards": 0.7, "dartboard": 0.7, "cellar": 0.5,
        ],
        .club: [
            "nightclub": 1, "concert": 1, "deejay": 1, "disco_ball": 1, "dancing": 0.9, "crowd": 0.7,
            "performance": 0.6, "singer": 0.7, "entertainer": 0.5, "spotlight": 0.7, "speakers_music": 0.7,
            "turntable": 0.8, "karaoke": 0.8, "microphone": 0.5, "pyrotechnics": 0.6, "arena": 0.7,
            "auditorium": 0.7, "stadium": 0.6, "theater": 0.6, "orchestra": 0.6, "music": 0.4,
        ],
        .hotel: [
            "bedroom": 1, "bed": 1, "bedding": 0.9, "pillow": 0.8, "bathroom": 0.8, "bathroom_room": 0.8,
            "bath": 0.7, "shower": 0.7, "jacuzzi": 0.7, "bathrobe": 0.8, "luggage": 0.8, "suitcase": 0.8,
            "elevator": 0.4, "chandelier": 0.3, "living_room": 0.3, "sofa": 0.2,
        ],
        .landmark: [
            "building": 0.8, "skyscraper": 1, "tower": 1, "clock_tower": 1, "belltower": 1, "monument": 1,
            "statue": 0.8, "obelisk": 1, "arch": 0.9, "dome": 1, "castle": 1, "ruins": 1, "megalith": 1,
            "pyramid": 1, "bridge": 0.8, "cityscape": 0.9, "stained_glass": 1, "gargoyle": 1, "fountain": 0.7,
            "lighthouse": 1, "street": 0.5, "storefront": 0.4, "sidewalk": 0.4, "outdoor": 0.3, "sky": 0.3,
            "night_sky": 0.3, "blue_sky": 0.3,
        ],
        .vehicle: [
            "car": 1, "automobile": 1, "vehicle": 1, "suv": 1, "van": 1, "limousine": 1, "convertible": 1,
            "jeep": 1, "sportscar": 1, "dashboard": 1, "tachometer": 1, "car_seat": 1, "bus": 1, "train": 1,
            "train_real": 1, "streetcar": 1, "tramway": 1, "monorail": 1, "rickshaw": 1, "police_car": 1,
            "engine_vehicle": 0.8, "train_station": 0.6, "tunnel": 0.4, "seat": 0.3,
        ],
        .fitness: [
            "health_club": 1, "workout": 1, "treadmill": 1, "dumbbell": 1, "barbell": 1, "yoga": 1, "gymnastics": 0.9,
            "kickboxing": 0.9, "boxing": 0.7, "sports_equipment": 0.5,
        ],
    ]

    /// Labels that say the picture was taken from inside a vehicle, whatever else is in it.
    static let vehicleInterior: Set<String> = ["dashboard", "tachometer", "car_seat", "seat"]
    /// Labels that say the picture was taken outdoors: a car in it is one parked on the street.
    static let outdoors: Set<String> = [
        "outdoor", "street", "road", "sidewalk", "crosswalk", "parking_lot", "sky", "night_sky", "blue_sky",
        "cityscape",
    ]
    /// A picture is outdoors from this much confidence in one of `outdoors`, and a vehicle seen
    /// from outside counts for only this share of one seen from inside.
    static let outdoorsFrom = 0.3
    static let vehicleOutside = 0.3

    /// How much `identifier` says about a kind of scene. 0: nothing.
    public static func weight(of identifier: String, for category: SceneCategory) -> Double {
        weights[category]?[identifier.lowercased()] ?? 0
    }

    /// Each kind of scene, 0 to 1, from one picture's labels: the surest label that says it.
    /// Vision names a thing and what it's a kind of ("martini", "cocktail", "drink"), so the
    /// labels of one kind aren't added up: they're one sighting.
    ///
    /// A car isn't always a ride: a photo of the street has cars in it. So outdoors, only what's
    /// seen from inside one (a dashboard, a seat) counts in full, and the car itself for little.
    ///
    /// Inside a vehicle is the exception, because it's seen in pieces: a seat here, a dashboard
    /// there, each one faint behind a face. Those are different things, so they do add up (the
    /// chance that at least one is really there), with the car itself as one more.
    public static func scores(_ labels: [SceneLabel]) -> [SceneCategory: Double] {
        var out: [SceneCategory: Double] = [:]
        let outside = labels.contains { outdoors.contains($0.identifier.lowercased()) && $0.confidence >= outdoorsFrom }
        var inside: [String: Double] = [:]
        var car = 0.0
        for label in labels where label.confidence >= minConfidence && label.confidence.isFinite {
            let identifier = label.identifier.lowercased()
            let confidence = min(1, label.confidence)
            for category in SceneCategory.allCases {
                let w = weight(of: identifier, for: category)
                guard w > 0 else { continue }
                guard category == .vehicle else {
                    out[category] = max(out[category] ?? 0, confidence * w)
                    continue
                }
                if vehicleInterior.contains(identifier) {
                    inside[identifier] = max(inside[identifier] ?? 0, confidence * w)
                } else {
                    car = max(car, confidence * w * (outside ? vehicleOutside : 1))
                }
            }
        }
        let missed = inside.values.reduce(1 - car) { $0 * (1 - $1) }
        if missed < 1 { out[.vehicle] = 1 - missed }
        return out
    }

    /// A selfie is mostly faces, so the room behind it barely registers. From this much "people"
    /// in a picture, its halves are looked at too (`lookingPastPeople`).
    public static let peopleFrom = 0.5

    /// The picture is mostly people: worth a second look at its edges.
    public static func isMostlyPeople(_ labels: [SceneLabel]) -> Bool {
        labels.contains { ["people", "adult", "crowd"].contains($0.identifier.lowercased()) && $0.confidence >= peopleFrom }
    }

    /// One picture's scene from the whole frame and from parts of it (its halves, past the faces).
    /// The parts only ever add to "inside a vehicle": that's the one question a face in the way
    /// hides (the seat and the dashboard behind a cab selfie). Everything else is the whole
    /// frame's, so a corner of a picture can't make it a hotel room.
    public static func lookingPastPeople(whole: [SceneLabel], parts: [[SceneLabel]]) -> [SceneCategory: Double] {
        var out = scores(whole)
        let vehicle = parts.map { scores($0)[.vehicle] ?? 0 }.max() ?? 0
        if vehicle > (out[.vehicle] ?? 0) { out[.vehicle] = vehicle }
        return out
    }

    // MARK: Weighing it

    /// How well a kind of scene goes with a kind of place, 0 to 1. A bar's glasses fit a bar, a
    /// restaurant a little (they pour too) and a hotel a little (its bar). A vehicle fits nowhere:
    /// it's weighed as "on the way" instead (`DeepvisionTransit`).
    static func affinity(_ scene: SceneCategory, category: Category, kind: PlaceKind) -> Double {
        if kind == .hotel {
            switch scene {
            case .hotel: return 1
            case .bar: return 0.3
            case .dining: return 0.2
            case .club, .landmark, .vehicle, .fitness: return 0
            }
        }
        if kind == .fitness { return scene == .fitness ? 1 : 0 }
        if kind == .musicVenue || kind == .eventSpace {
            switch scene {
            case .club: return 0.8
            case .bar: return 0.4
            case .dining: return kind == .eventSpace ? 0.3 : 0.1
            case .hotel, .landmark, .vehicle, .fitness: return 0
            }
        }
        if kind == .landmark || kind == .worship {
            return scene == .landmark ? 1 : 0
        }
        switch (scene, category) {
        case (.dining, .dinner): return 1
        case (.dining, .coffee): return 0.6
        case (.dining, .drinks): return 0.3
        case (.bar, .drinks): return 1
        case (.bar, .club): return 0.5
        case (.bar, .dinner): return 0.4
        case (.club, .club): return 1
        case (.club, .activity): return 0.5
        // Apple has no kind for a club: they're all filed as nightlife, so a dance floor backs a
        // listing under Drinks nearly as well as it does a music venue.
        case (.club, .drinks): return 0.7
        case (.landmark, .activity): return 0.5
        default: return 0
        }
    }

    /// What a stop's scene adds to a place's score (`Deepvision.rank`): up to `boost` for the kind
    /// of place the photos look like, and `mismatch` for one they clearly don't (a clear scene that
    /// fits the place not at all). 0 when the photos show nothing in particular.
    public static func prior(_ scene: StopScene, category: Category, kind: PlaceKind) -> Double {
        // An office is no kind of place a scene can point to.
        guard !kind.isNotAPlaceToGo else { return 0 }
        var fit = 0.0
        for seen in SceneCategory.allCases where seen != .vehicle && scene[seen] >= seenFrom {
            fit += scene[seen] * affinity(seen, category: category, kind: kind)
        }
        if fit > 0 { return (kind == .fitness ? fitnessBoost : boost) * min(1, fit) }
        // Nothing the photos show fits. That only counts against the place when they clearly show
        // something else.
        guard let clear = scene.dominant, clear != .vehicle else { return 0 }
        return mismatch * scene[clear]
    }
}

// MARK: - On the way, or somewhere? (the cab selfie)
//
// One photo is enough for a stop, so one photo from the back of a cab can become one. The motion
// rules catch most (`PhotoMotion`, `VisitMotionFilter`): a photo taken between two places with no
// time to have stopped, one whose own fix says the phone was riding, anything during a ride in the
// motion log. What's left is the selfie in traffic: the fix says speed 0, and the photos either
// side are an hour away. For that, what the picture shows is weighed with everything else that's
// known about the moment.
//
// Nothing here names a place, and a stop is only ever dropped on strong evidence. On weaker
// evidence it's kept and marked doubtful, so it's asked about and never shown as sure.

/// What's known about a stop that might be a moment in transit.
public struct TransitEvidence: Equatable, Sendable {
    /// The stop's own photos and clips.
    public var photoCount: Int
    /// First photo to last, in seconds.
    public var span: TimeInterval
    /// How much the photos look like the inside of a vehicle (`StopScene.vehicle`): every one of
    /// them. Nil when they weren't looked at.
    public var vehicle: Double?
    /// The fastest the photos' own fixes say the phone was going (meters per second). Nil: they
    /// didn't say.
    public var speed: Double?
    /// The phone's visit there says it stopped.
    public var stayed: Bool
    /// A calendar plan names a place at this time and spot.
    public var planned: Bool
    /// There's a stop somewhere else before this one, and another after: it's between two places.
    public var betweenPlaces: Bool
    /// How much the photos look like somewhere to be: the strongest of food, drinks, a club or a
    /// room (`StopScene`). 0 when nothing of the kind shows.
    public var venueScene: Double

    public init(photoCount: Int, span: TimeInterval = 0, vehicle: Double? = nil, speed: Double? = nil,
                stayed: Bool = false, planned: Bool = false, betweenPlaces: Bool = false, venueScene: Double = 0) {
        self.photoCount = photoCount
        self.span = span
        self.vehicle = vehicle
        self.speed = speed
        self.stayed = stayed
        self.planned = planned
        self.betweenPlaces = betweenPlaces
        self.venueScene = venueScene
    }
}

public enum DeepvisionTransit {
    public enum Reading: String, Equatable, Codable, Sendable {
        /// Somewhere the person was.
        case venue
        /// Could be a ride: kept, asked about, never shown as sure.
        case doubtful
        /// A moment on the way: not a stop.
        case transit
    }

    /// A stop with more photos than this, or longer than `maxSpan`, is somewhere the person stayed.
    public static let maxPhotos = 2
    public static let maxSpan: TimeInterval = 3 * 60
    /// The photos plainly show the inside of a vehicle.
    public static let clearVehicle = 0.5
    /// They may: a seat and a dashboard behind a face.
    public static let faintVehicle = 0.1
    /// A fix this fast (meters per second) is a slow ride or a brisk walk, short of
    /// `PhotoMotion.rideFixSpeed`.
    public static let driftSpeed = 1.0

    /// Whether a stop is a place or a moment on the way.
    /// - Never transit: a visit the phone stayed still for, a calendar plan there, or more than a
    ///   moment's photos.
    /// - Transit: the photos clearly show the inside of a vehicle. Or they faintly do, and two of
    ///   three other things agree: it's between two other places, the fix says the phone was
    ///   drifting, and nothing in the picture looks like somewhere to be (no food, no drinks, no
    ///   crowd, no room).
    /// - Doubtful: they faintly do, and one of the three agrees.
    public static func read(_ e: TransitEvidence) -> Reading {
        guard !e.stayed, !e.planned, e.photoCount >= 1, e.photoCount <= maxPhotos, e.span <= maxSpan,
              let vehicle = e.vehicle else { return .venue }
        if vehicle >= clearVehicle { return .transit }
        guard vehicle >= faintVehicle else { return .venue }
        let agreeing = [e.betweenPlaces, (e.speed ?? 0) >= driftSpeed, e.venueScene < DeepvisionScene.seenFrom]
            .filter { $0 }.count
        return agreeing >= 2 ? .transit : (agreeing == 1 ? .doubtful : .venue)
    }
}

extension DeepvisionTransit {
    /// Each of a night's stops as a place or a moment on the way, by stop id.
    /// - `scenes`: what each photo looks like, by photo id. A stop with a photo nobody looked at
    ///   has no scene to go on, and is a place.
    /// - `speeds`: how fast each photo's own fix says the phone was going, by photo id.
    /// - `stayed`: the stops the phone's own visit says it stopped at.
    public static func readings(_ stops: [SuggestedStop], scenes: [String: PhotoScene], speeds: [String: Double] = [:],
                                stayed: Set<String> = [], config: NightImportConfig = .standard) -> [String: Reading] {
        var out: [String: Reading] = [:]
        for stop in stops {
            out[stop.id] = read(evidence(for: stop, among: stops, scenes: scenes, speeds: speeds,
                                         stayed: stayed.contains(stop.id), config: config))
        }
        return out
    }

    /// What's known about `stop` for `read`.
    public static func evidence(for stop: SuggestedStop, among stops: [SuggestedStop], scenes: [String: PhotoScene],
                                speeds: [String: Double] = [:], stayed: Bool = false,
                                config: NightImportConfig = .standard) -> TransitEvidence {
        let seen = stop.photoIds.compactMap { scenes[$0] }
        // Every photo has to look like a ride: one from the cab among five from the bar is the bar.
        let pooled = !seen.isEmpty && seen.count == stop.photoIds.count ? StopScene.pooling(seen) : nil
        let vehicle = pooled?.vehicle
        let venueScene = pooled.map { scene in [SceneCategory.dining, .bar, .club, .hotel, .fitness].map { scene[$0] }.max() ?? 0 } ?? 0
        func elsewhere(_ other: SuggestedStop) -> Bool {
            guard let lat = stop.latitude, let lon = stop.longitude,
                  let oLat = other.latitude, let oLon = other.longitude else { return false }
            return distanceMeters(lat, lon, oLat, oLon) > config.sameStopMeters
        }
        let between = stops.contains { $0.arrivedAt < stop.arrivedAt && elsewhere($0) }
            && stops.contains { $0.arrivedAt > stop.arrivedAt && elsewhere($0) }
        return TransitEvidence(photoCount: stop.photoCount,
                               span: max(0, (stop.departedAt ?? stop.arrivedAt).timeIntervalSince(stop.arrivedAt)),
                               vehicle: vehicle, speed: stop.photoIds.compactMap { speeds[$0] }.max(), stayed: stayed,
                               planned: stop.placeHint != nil, betweenPlaces: between, venueScene: venueScene)
    }
}
