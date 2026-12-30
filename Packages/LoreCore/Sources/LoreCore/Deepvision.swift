import Foundation

// MARK: - Deepvision
//
// Deepvision is Lore's one place for deciding where a stop was. Every hint about a stop goes
// through the same scorer (`Deepvision.rank`), so the hints can back each other up or disagree:
//
//   Photos     where they were taken and how good that fix was (PlaceGuess.swift,
//              PhotoMetadataSignals.swift), the words on a sign or a menu (PlaceText.swift), how high
//              up they were, and the faces in them (FaceGroupSuggest.swift).
//   Calendar   the evening's plans around the stop's time and place (CalendarVenueMatch.swift).
//   The phone  how long it stayed and how it was moving (VisitMotionFilter.swift), and your own
//              places and corrections (`PlaceHistory`).
//   Lore       what the crowd and your friends logged on that block, and friends who were there at
//              the same time (DeepvisionCrowd.swift, one batched RPC).
//   The scene  what the photos and the clips' sharpest frames look like: plates, glasses, a club's
//              crowd, a hotel room, a landmark, the inside of a cab (DeepvisionScene.swift).
//   The stay   how long it was, where it came in the night, and whether a place of that kind is
//              even open then (DeepvisionStay.swift).
//
// How the score works. Each place nearby gets a score in one unit, a log likelihood: being one
// "accuracy" away costs 0.5, and each hint adds its weight. Adding scores is multiplying odds, so
// hints that agree multiply. The scores become a share of belief for each place (`probability`),
// against each other and against "none of these". Then the cross-signal rules (`verdict`):
//
//   * Agreement. Each further hint that names the same place halves the doubt that's left.
//   * The lock. A calendar plan for a place, and photos or a visit there at that time: locked.
//   * The crowd fills in. A place Lore's crowd logged on the block joins the candidates, so a sign
//     can name a place Apple Maps didn't return.
//   * Friends share. The venue friends at the stop logged counts for more when one of them clearly
//     chose it (their best vote), so one clean match helps the whole group.
//   * Disagreement. A sign, a plan or friends naming a different place than the one picked caps the
//     confidence, and the morning draft asks "Were you here?".
//   * The kind of place (PlaceKind.swift). A hotel, a landmark or a place of worship is a candidate
//     like any bar. An office filed as a restaurant is heavily demoted and never picked or offered
//     on its location alone, and listings that share one pin (a building's directory) share one
//     place's worth of belief.
//   * What it serves (PlaceTextKind.swift). "PIZZA" on the wall names no place, but it backs the
//     pizzeria over the bar next door.
//   * The best of a bad lot. A lone place a long way from the photos, with nothing but the hour
//     behind it, is asked about however little else there is (`farCap`).
//   * Not sure. When the pick isn't locked or confident, the top few options go with it
//     (`DeepvisionRanking.options`), so the person picks with one tap instead of searching.
//   * Maybe on the way. A lone photo that may have been taken on a ride (`DeepvisionTransit`) is
//     never shown as sure: its confidence is capped and it's asked about.
//
// Both photo flows call this through `matchStop` (NightImport.swift) and
// `NightDraftRules.pickVenue` (NightDraft.swift), and so does the Deepvision test harness
// (DeepvisionNight.swift). With no hints beyond the location, a guess is what it always was.
//
// Everything here runs on the phone. The only thing that can leave it is the crowd question
// (`DeepvisionCrowdQuery`), and only when the app asks it.

/// A kind of hint Deepvision weighs.
public enum DeepvisionSignal: String, CaseIterable, Codable, Sendable {
    /// Where the phone was, against how vague that is.
    case gps
    /// The kind of place for the hour.
    case hour
    /// Your own places: logged before, or picked over a guess near here.
    case yourPlaces
    /// The words in the stop's photos.
    case ocr
    /// A calendar plan at the stop's time and place.
    case calendar
    /// What Lore's crowd and your friends logged on this block.
    case crowd
    /// Friends at the same place at the same time, and the venue they logged.
    case colocation
    /// A visit the phone stayed still for.
    case motion
    /// How high up the photos were.
    case altitude
    /// The kind of place the listing is: an office, a counter, one of many at one pin
    /// (`PlaceKind`). Only ever takes away.
    case kind
    /// What the stop's photos look like (`StopScene`): plates, glasses, a crowd, a hotel room.
    case scene
    /// How long the stay was and where it came in the night (`DeepvisionSequence`).
    case sequence
    /// Whether a place is open then, and how busy (`PlaceEnrichment`).
    case hours
    /// The words in the stop's photos that say what kind of place it is (`PlaceTextKind`): "pizza"
    /// on a pizzeria's wall. Never names a place, so it neither agrees nor disagrees with a sign.
    case textKind

    /// "Calendar match", for a report.
    public var label: String {
        switch self {
        case .gps: return "GPS"
        case .hour: return "Hour"
        case .yourPlaces: return "Your places"
        case .ocr: return "OCR text"
        case .calendar: return "Calendar match"
        case .crowd: return "Crowd/Friends"
        case .colocation: return "Co-location"
        case .motion: return "Motion/Visit"
        case .altitude: return "Altitude"
        case .kind: return "Kind of place"
        case .scene: return "Scene"
        case .sequence: return "Sequence/Dwell"
        case .hours: return "Open hours"
        case .textKind: return "Words about the kind"
        }
    }

    /// The hints that name one place, so two of them can agree or disagree.
    static let naming: [DeepvisionSignal] = [.ocr, .calendar, .colocation]
}

/// Everything known about one stop besides where it was. `none` changes nothing.
public struct DeepvisionSignals: Equatable, Sendable {
    /// The text read in the stop's photos: for each photo, its lines from the top down. Used for
    /// the guess and dropped: never stored, logged or sent anywhere.
    public var photoText: [[String]]
    /// The calendar's plans around the stop's time and place (`CalendarVenueMatch.plans`).
    public var plans: [PlannedVenue]
    /// The phone was there: the stop has photos or a visit. A plan alone isn't proof.
    /// `matchStop` and `pickVenue` set this themselves.
    public var witnessed: Bool
    /// What Lore knows about the block and who was there (`DeepvisionCrowd`).
    public var crowd: DeepvisionCrowd?
    /// How high up the stop's photos were (`PhotoMetadataSignals.level`).
    public var level: StopLevel?
    /// What the stop's visit turned out to be (`VisitMotionFilter.read`).
    public var visit: VisitReading?
    /// How many people show up in at least two of the stop's photos (`FaceGroupSuggest.companions`).
    public var companions: Int
    /// What the stop's photos and clips look like, pooled (`StopScene.pooling`). Nil: not looked at.
    public var scene: StopScene?
    /// When the stop was, how long, and where it came in the night. Nil: only the hour is known,
    /// and neither the stay nor opening hours are weighed.
    public var stay: StopStay?
    /// What a provider said about the places nearby (`PlaceEnrichmentProvider`). A place that isn't
    /// here is taken to keep its kind's usual hours.
    public var enrichments: [PlaceEnrichment]
    /// Whether the stop may be a moment on a ride (`DeepvisionTransit.read`). A stop that plainly
    /// is one never gets this far.
    public var transit: DeepvisionTransit.Reading

    public static let none = DeepvisionSignals()

    public init(photoText: [[String]] = [], plans: [PlannedVenue] = [], witnessed: Bool = false,
                crowd: DeepvisionCrowd? = nil, level: StopLevel? = nil, visit: VisitReading? = nil,
                companions: Int = 0, scene: StopScene? = nil, stay: StopStay? = nil,
                enrichments: [PlaceEnrichment] = [], transit: DeepvisionTransit.Reading = .venue) {
        self.photoText = photoText
        self.plans = plans
        self.witnessed = witnessed
        self.crowd = crowd
        self.level = level
        self.visit = visit
        self.companions = companions
        self.scene = scene
        self.stay = stay
        self.enrichments = enrichments
        self.transit = transit
    }
}

/// The name the two photo flows already pass a stop's hints by.
public typealias StopClues = DeepvisionSignals

/// A candidate with its score and what each hint added, best first.
public struct DeepvisionGuess<P: GuessablePlace> {
    public let place: P
    /// Meters from the stop.
    public let distance: Double
    public let score: Double
    /// What each hint added to the score. A hint that said nothing about the place isn't here.
    public let parts: [DeepvisionSignal: Double]
    /// 0 to 1: this place's share of belief, among the candidates and "none of these".
    public let probability: Double
    /// Only you know this place: it's one of your own (logged, or picked here before), and neither
    /// Apple Maps nor Lore's crowd has it nearby. It may be a name you typed, "Sam's apartment",
    /// so it's never told to anyone (`DeepvisionOption.isOnlyYours`).
    var isOnlyYours = false

    /// A hint beyond where it is backs this place: your own places, a sign, a plan, the crowd or
    /// friends.
    var isBacked: Bool {
        [DeepvisionSignal.yourPlaces, .ocr, .calendar, .crowd, .colocation].contains { (parts[$0] ?? 0) > 0 }
    }

    /// Worth showing as a guess: anything but an office with nothing but its location behind it.
    var isOffered: Bool { !place.kind.isNotAPlaceToGo || isBacked }

    /// The hints that name this place (`DeepvisionSignal.naming`, and a crowd or a correction
    /// behind it): what "agreement" counts.
    var agreeing: [DeepvisionSignal] {
        var out = DeepvisionSignal.naming.filter { (parts[$0] ?? 0) > 0 }
        if (parts[.crowd] ?? 0) >= Deepvision.crowdAgreesFrom { out.append(.crowd) }
        if (parts[.yourPlaces] ?? 0) >= PlaceGuess.correctionBoost { out.append(.yourPlaces) }
        return out
    }
}

/// How sure Deepvision is of the place picked for a stop, and why.
public struct DeepvisionVerdict: Equatable, Sendable {
    public enum Decision: String, Codable, Sendable {
        /// A plan and the phone agree: as sure as it gets without asking.
        case locked
        case confident
        case likely
        /// Not sure enough, or the hints disagree: worth a "Were you here?".
        case ask
    }

    /// 0 to 1.
    public let confidence: Double
    public let decision: Decision
    /// The hints behind the pick, in `DeepvisionSignal.allCases` order.
    public let fired: [DeepvisionSignal]
    /// The hints that name a different place.
    public let conflicts: [DeepvisionSignal]
    /// How many of `fired` name the place itself (a sign, a plan, friends, the crowd, a correction).
    public let agreeing: Int
    /// The stop may be a moment on a ride (`DeepvisionTransit.Reading.doubtful`): asked about,
    /// whatever else agrees.
    public let transitDoubt: Bool

    public init(confidence: Double, decision: Decision, fired: [DeepvisionSignal],
                conflicts: [DeepvisionSignal] = [], agreeing: Int = 0, transitDoubt: Bool = false) {
        self.confidence = min(1, max(0, confidence))
        self.decision = decision
        self.fired = DeepvisionSignal.allCases.filter(fired.contains)
        self.conflicts = DeepvisionSignal.allCases.filter(conflicts.contains)
        self.agreeing = agreeing
        self.transitDoubt = transitDoubt
    }

    /// Not locked or confident: the pick comes with the top options to choose from
    /// (`DeepvisionRanking.options`).
    public var isUnsure: Bool { decision == .ask || decision == .likely }

    /// Sure enough to show without asking, on more than the location: locked, or confident with
    /// two hints naming the place.
    public var upgrades: Bool {
        conflicts.isEmpty && !transitDoubt && (decision == .locked || (decision == .confident && agreeing >= 2))
    }

    /// Something says the pick may be wrong: a hint names another place, or the stop may have been
    /// a ride. Never shown as sure.
    public var isDisputed: Bool { !conflicts.isEmpty || transitDoubt }

    /// A place only the calendar names, with nothing nearby to weigh it against. With photos or
    /// a visit at that time it's locked; a plan alone is likely, and asked about.
    public static func planned(witnessed: Bool) -> DeepvisionVerdict {
        witnessed
            ? DeepvisionVerdict(confidence: Deepvision.lockedConfidence, decision: .locked, fired: [.gps, .calendar], agreeing: 1)
            : DeepvisionVerdict(confidence: Deepvision.planOnlyConfidence, decision: .likely, fired: [.calendar], agreeing: 1)
    }
}

/// One of the top places a stop could be, for a one-tap choice and for a report.
public struct DeepvisionOption<P: GuessablePlace>: Equatable {
    public let place: P
    /// Meters from the stop. Nil when the stop has no spot (an event with only a name).
    public let distance: Double?
    /// The scorer's score. Nil for a place only the calendar names.
    public let score: Double?
    /// 0 to 1: its share of belief. Nil for a place only the calendar names.
    public let confidence: Double?
    /// One of your own places that neither Apple Maps nor Lore's crowd has nearby. It may be a home
    /// with a name you typed: offered on the phone, never sent anywhere.
    public let isOnlyYours: Bool

    public init(place: P, distance: Double? = nil, score: Double? = nil, confidence: Double? = nil,
                isOnlyYours: Bool = false) {
        self.isOnlyYours = isOnlyYours
        self.place = place
        self.distance = distance
        self.score = score
        self.confidence = confidence
    }
}

extension DeepvisionOption: Sendable where P: Sendable {}

extension DeepvisionOption {
    /// "Hotel", "Landmark", "Someone's place", or the place's category ("Dinner", "Drinks").
    public var kindLabel: String {
        PrivatePlace.isPrivate(subtype: place.subtype) ? PrivatePlace.subtype : place.kind.label ?? place.category.label
    }

    /// "Drinks · 150 ft": what kind of place it is and how far from where the photos were, for
    /// the line under its name on a one-tap choice. Just the kind when there's no distance.
    public func detail(locale: Locale = .current) -> String {
        guard let distance else { return kindLabel }
        return "\(kindLabel) · \(StopSearchMapModel.distanceText(meters: distance, locale: locale))"
    }

    /// What VoiceOver says for the choice: "Trattoria Nove, Dinner, 150 ft away".
    public func spokenLabel(locale: Locale = .current) -> String {
        guard let distance else { return "\(place.name), \(kindLabel)" }
        return "\(place.name), \(kindLabel), \(StopSearchMapModel.distanceText(meters: distance, locale: locale)) away"
    }
}

/// The candidates for one stop, best first, and the verdict on the best.
public struct DeepvisionRanking<P: GuessablePlace> {
    public let guesses: [DeepvisionGuess<P>]
    let signals: DeepvisionSignals

    /// The guesses worth showing, best first: every one but an office that only its location backs
    /// (`PlaceKind.isNotAPlaceToGo`). What a stop's place and its alternatives are taken from.
    public var offered: [DeepvisionGuess<P>] { guesses.filter(\.isOffered) }

    /// The candidates only you know (`DeepvisionGuess.isOnlyYours`), by name.
    var onlyYours: [String] { guesses.filter(\.isOnlyYours).map(\.place.name) }

    /// Nil when nothing nearby fits.
    public var verdict: DeepvisionVerdict? {
        guard let i = guesses.firstIndex(where: \.isOffered) else { return nil }
        return verdict(at: i, namedByCalendar: false, of: guesses[i])
    }

    /// The top `count` places the stop could be, best first, each name once: what to offer as
    /// one-tap choices when the pick is unsure (`DeepvisionVerdict.isUnsure`), and what a report
    /// lists for every stop. `leading` (the pick, when the calendar named it) goes first.
    public func options(_ count: Int = Deepvision.optionCount, leading: P? = nil) -> [DeepvisionOption<P>] {
        var order = offered
        if let leading, let i = order.firstIndex(where: { $0.place == leading }) {
            order.insert(order.remove(at: i), at: 0)
        }
        var seen = Set<String>()
        var out: [DeepvisionOption<P>] = []
        for guess in order where out.count < max(0, count) {
            guard seen.insert(PlaceChoices.key(guess.place.name)).inserted else { continue }
            out.append(DeepvisionOption(place: guess.place, distance: guess.distance, score: guess.score,
                                        confidence: guess.probability, isOnlyYours: guess.isOnlyYours))
        }
        return out
    }

    /// The verdict if `place` is the pick, whatever its rank: the two flows put a place the
    /// calendar's location names first (`namedByCalendar`). Nil when `place` isn't a candidate.
    public func verdict(picking place: P, namedByCalendar: Bool = false) -> DeepvisionVerdict? {
        guard let i = guesses.firstIndex(where: { $0.place == place }) else { return nil }
        return verdict(at: i, namedByCalendar: namedByCalendar, of: guesses[i])
    }

    private func verdict(at index: Int, namedByCalendar: Bool, of pick: DeepvisionGuess<P>) -> DeepvisionVerdict {
        var agreeing = pick.agreeing
        if namedByCalendar, !agreeing.contains(.calendar) { agreeing.append(.calendar) }

        // A hint that names some other place, and not this one.
        var conflicts: [DeepvisionSignal] = []
        for signal in DeepvisionSignal.naming where !agreeing.contains(signal) {
            let floor = signal == .ocr ? PlaceGuess.photoTextBoost * PlaceText.wholeName : 0.000_001
            if guesses.indices.contains(where: { $0 != index && (guesses[$0].parts[signal] ?? 0) >= floor }) {
                conflicts.append(signal)
            }
        }

        var fired = DeepvisionSignal.allCases.filter { (pick.parts[$0] ?? 0) > 0 }
        // The location backs a place that's about as close as the fix is vague.
        if (pick.parts[.gps] ?? -.infinity) >= Deepvision.gpsFiresFrom { fired.append(.gps) }
        if namedByCalendar { fired.append(.calendar) }
        if let visit = signals.visit, visit.verdict == .stopped, visit.confidence != .low { fired.append(.motion) }

        // Each further hint that names the place halves the doubt that's left.
        var confidence = namedByCalendar ? max(pick.probability, Deepvision.planOnlyConfidence) : pick.probability
        if agreeing.count >= 2 {
            confidence = 1 - (1 - confidence) * pow(Deepvision.doubtLeft, Double(agreeing.count - 1))
        }
        // The best of a bad lot. With nothing else around, a place a long way off takes most of the
        // belief for being the only one, not for being likely. Unless something besides the hour
        // backs it, it's asked about.
        if !namedByCalendar, !pick.isBacked, (pick.parts[.scene] ?? 0) <= 0, (pick.parts[.textKind] ?? 0) <= 0,
           (pick.parts[.gps] ?? 0) <= Deepvision.farFrom {
            confidence = min(confidence, Deepvision.farCap)
        }
        let decision: DeepvisionVerdict.Decision
        if !conflicts.isEmpty {
            confidence = min(confidence, Deepvision.conflictCap)
            decision = .ask
        } else if agreeing.contains(.calendar), signals.witnessed {
            confidence = max(confidence, Deepvision.lockedConfidence)
            decision = .locked
        } else if confidence >= Deepvision.confidentFrom {
            decision = .confident
        } else {
            decision = confidence >= Deepvision.likelyFrom ? .likely : .ask
        }
        // A lone photo that may be from a ride: whatever it's nearest, it's asked about. A plan the
        // phone kept still locks: someone booked the place.
        let transitDoubt = signals.transit == .doubtful && decision != .locked
        if transitDoubt {
            confidence = min(confidence, Deepvision.transitCap)
            return DeepvisionVerdict(confidence: confidence, decision: .ask, fired: fired, conflicts: conflicts,
                                     agreeing: agreeing.count, transitDoubt: true)
        }
        return DeepvisionVerdict(confidence: confidence, decision: decision, fired: fired, conflicts: conflicts,
                                 agreeing: agreeing.count)
    }
}

public enum Deepvision {
    // MARK: The numbers

    /// "None of these" scores this: about a place one and a half accuracies away at a so-so hour.
    static let noneOfThese = -1.0
    /// Belief is shared among this many of the best places (each name once) and "none of these".
    public static let shortlistCount = 5
    /// How sharply a better score takes belief from the rest of the shortlist. Set with
    /// `DeepvisionEnrichmentGate.enrichmentConfidenceThreshold`: change one and re-run the sweep.
    public static let shortlistSharpness = 1.5
    /// The share of doubt left by each further hint that names the same place.
    static let doubtLeft = 0.5
    /// Confidence from here is "confident", and from `likelyFrom` "likely". Below that, ask.
    public static let confidentFrom = 0.75
    public static let likelyFrom = 0.5
    /// Confidence is at most this when a sign, a plan or friends name another place.
    public static let conflictCap = 0.45
    /// A plan and the phone agreeing is at least this sure.
    public static let lockedConfidence = 0.95
    /// A plan with nothing from the phone.
    public static let planOnlyConfidence = 0.6
    /// Confidence is at most this for a stop that may have been a moment on a ride.
    public static let transitCap = 0.3
    /// A place about one accuracy away or more is far, and is at most this sure with only its
    /// location and the hour behind it.
    static let farFrom = -0.45
    public static let farCap = 0.45
    /// The location counts as backing a place up to 1.5 accuracies away (-0.5 × 1.5²).
    static let gpsFiresFrom = -1.125

    /// Score for a place Lore's crowd logged on this block, by how busy (`CrowdVenue.strength`).
    public static let crowdBoost = [0.4, 0.7, 1.0]
    /// More for a place your friends have logged: one friend, then two or more.
    public static let friendsBeenBoost = [0.5, 0.8]
    /// The crowd counts as naming a place from here: busy, or a friend's place.
    static let crowdAgreesFrom = 0.7
    /// Score for the venue friends at the stop logged: one friend, a confident group, and more when
    /// one of them clearly chose it (`VenueConsensus.strongVote`).
    public static let colocationBoost = 1.0
    public static let confidentColocationBoost = 2.0
    public static let strongVoteBoost = 1.0
    /// A crowd place's pin is rounded to about 100 m, so it's the same place as a candidate of the
    /// same name this close, and its own pin is off by up to about this much.
    static let crowdSameMeters = 150.0
    static let crowdPinMeters = 75.0
    /// How many options go with an unsure pick.
    public static let optionCount = 3
    /// Listings this close (meters) are on the very same pin: a building's directory, not
    /// storefronts side by side. From `sharedPinCount` of them filed the same way, they share one
    /// place's belief (`tenants`).
    static let samePinMeters = 1.5
    static let sharedPinCount = 3

    /// How many places of one kind are at each candidate's pin, itself among them, in order.
    /// A directory is a building's tenants that the map can't place, all filed alike: a dozen
    /// restaurants on one point. So only listings filed the same way count. A shop or a cafe at a
    /// bar's address is no rival of the bar's, and a bar over a restaurant is two places.
    /// Every one of them has to be on the same pin as the rest: of three bars in a row, a step
    /// apart, the middle one is near both others and is no more a tenant than they are.
    /// A place listed again isn't another tenant.
    static func tenants<P: GuessablePlace>(_ candidates: [P]) -> [Int] {
        func filedAlike(_ a: P, _ b: P) -> Bool { a.category == b.category && (a.category != .other || a.kind == b.kind) }
        let sharing = candidates.map { place in
            candidates.indices.filter {
                filedAlike(place, candidates[$0])
                    && distanceMeters(place.latitude, place.longitude, candidates[$0].latitude, candidates[$0].longitude) <= samePinMeters
            }
        }
        let counts = sharing.map { Set($0.map { PlaceChoices.key(candidates[$0].name) }).count }
        return sharing.map { $0.map { counts[$0] }.min() ?? 1 }
    }

    // MARK: The scorer

    /// `candidates`, your own places and the crowd's places near `fix`, best first, each with what
    /// every hint added and its share of belief. A place is considered when it's within `radius`
    /// (a block-sized one a little further: `PlaceKind.extraReachMeters`), or when you corrected
    /// Lore to it from a stop near here. `.other` (shops, banks) only when
    /// `allowsOther`, when it's one of your own places, or when it's somewhere people visit (a
    /// hotel, a landmark, a place of worship: `PlaceKind.isVisitable`). A sign, a plan and friends
    /// favor places that are in the running; they never add one.
    public static func rank<P: GuessablePlace>(_ candidates: [P], at fix: StopFix, hour: Int?,
                                               history: PlaceHistory = .empty, signals: DeepvisionSignals = .none,
                                               radius: Double, allowsOther: Bool) -> DeepvisionRanking<P> {
        let photoText = signals.photoText.map(PlaceText.Photo.init)
        let textKinds = PlaceTextKind.read(signals.photoText)
        func away(_ lat: Double, _ lon: Double) -> Double {
            distanceMeters(fix.latitude, fix.longitude, lat, lon)
        }
        let corrections = history.corrections
            .filter { away($0.latitude, $0.longitude) <= PlaceGuess.correctionMeters }
            .sorted { $0.pickedAt > $1.pickedAt }
        let logged = history.logged.filter { away($0.latitude, $0.longitude) <= radius }
        let crowd = (signals.crowd?.venues ?? []).filter { away($0.latitude, $0.longitude) <= radius + crowdPinMeters }
        func crowdVenue(for place: P) -> CrowdVenue? {
            crowd.first { $0.isSame(name: place.name, latitude: place.latitude, longitude: place.longitude) }
        }

        // In a stadium, it's the stadium: never one of its stands (StadiumGrounds.swift).
        let stadium = StadiumGrounds.around(latitude: fix.latitude, longitude: fix.longitude, in: candidates)
        // Your own places join what Apple found, once each. Then the crowd's.
        var pool = candidates
        var fromHistory: [P] = []
        for known in corrections.map(\.place) + logged where !pool.contains(where: { PlaceGuess.same($0, known) }) {
            let place = P(known: known)
            pool.append(place)
            fromHistory.append(place)
        }
        var fromCrowd: [P] = []
        for venue in crowd where !pool.contains(where: { venue.isSame(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) }) {
            let place = P(known: venue.known)
            pool.append(place)
            fromCrowd.append(place)
        }

        let tenants = self.tenants(candidates)
        var seen: [P] = []
        var scored: [(place: P, distance: Double, score: Double, parts: [DeepvisionSignal: Double])] = []
        for place in pool where !seen.contains(place) {
            seen.append(place)
            guard !place.name.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let d = away(place.latitude, place.longitude)
            // The newest correction near here for this place, measured from where it was made.
            let corrected = corrections.first { PlaceGuess.same(place, $0.place) }
            let known = logged.first { PlaceGuess.same(place, $0) }
            let crowdOnly = fromCrowd.contains(place)
            let kind = place.kind
            // A place you've been to or picked here before still counts: you know which it was.
            if let stadium, corrected == nil, known == nil, StadiumGrounds.isStand(place, in: stadium) { continue }
            let isHere = stadium == place
            if isHere {
                // Its pin is on the field; you're on its grounds wherever you sit.
            } else if corrected == nil {
                // A block-sized place (a landmark, a cathedral) may be further from its pin.
                guard d <= radius + kind.extraReachMeters + (crowdOnly ? crowdPinMeters : 0) else { continue }
                guard place.category != .other || allowsOther || known != nil || kind.isVisitable else { continue }
            } else if d > max(radius, 400) {
                continue
            }
            // A crowd place's pin is rounded, so it may be further than it looks: counted as half
            // the rounding further away, never nearer.
            let reach = isHere ? 0 : corrected.map { away($0.latitude, $0.longitude) } ?? (crowdOnly ? d + crowdPinMeters / 2 : d)
            // A big place (a hotel, a landmark) has more room around its pin than a bar.
            let width = PlaceGuess.spread(fix.accuracy, pin: kind.pinMeters)
            var parts: [DeepvisionSignal: Double] = [
                .gps: -0.5 * (reach / width) * (reach / width),
                .hour: PlaceGuess.timeFit(of: place, kind: kind, hour: hour),
            ]
            // What the listing is: an office loses a lot, a counter a little. One of many listings
            // on the very same pin is one tenant of a building, and they share one place's belief.
            // Never for a place of your own or the crowd's: someone really went there.
            if corrected == nil, known == nil, !crowdOnly {
                let sharing = candidates.firstIndex(of: place).map { tenants[$0] } ?? 1
                parts[.kind] = kind.prior - (sharing >= sharedPinCount ? log(Double(sharing)) : 0)
            }
            if isHere { parts[.kind, default: 0] += StadiumGrounds.boost }
            var own = corrected != nil ? PlaceGuess.correctionBoost : 0
            if let known {
                own += min(PlaceGuess.loggedMaxBoost,
                           PlaceGuess.loggedBoost + PlaceGuess.loggedRepeatBoost * Double(max(0, known.count - 1)))
            }
            parts[.yourPlaces] = own
            parts[.ocr] = PlaceGuess.photoTextBoost * PlaceText.strength(of: place.name, in: photoText)
            parts[.textKind] = PlaceTextKind.boost(textKinds, name: place.name, category: place.category, kind: kind)
            if signals.plans.contains(where: { $0.names(place) }) { parts[.calendar] = CalendarVenueMatch.plannedBoost }
            if let venue = crowdVenue(for: place) { parts[.crowd] = venue.boost }
            if let friends = signals.crowd?.consensus, PlaceGuess.sameName(friends.name, place.name) {
                parts[.colocation] = friends.boost
            }
            if let level = signals.level { parts[.altitude] = PhotoMetadataSignals.boost(name: place.name, at: level) }
            // What the photos look like, and what the stay's length, its place in the night and
            // the kind's opening hours say. Each is small: a tie-breaker, not a verdict.
            // A restaurant that's a bar too is whichever of the two fits better.
            let ways = place.isBarToo && kind == .usual ? [place.category, .drinks] : [place.category]
            if let scene = signals.scene {
                parts[.scene] = ways.map { DeepvisionScene.prior(scene, category: $0, kind: kind) }.max()
            }
            if let stay = signals.stay {
                parts[.sequence] = ways.map { DeepvisionSequence.prior(stay, category: $0, kind: kind) }.max()
                var enrichment = signals.enrichments.first {
                    $0.isAbout(name: place.name, latitude: place.latitude, longitude: place.longitude)
                } ?? DeepvisionPlaceEnricher.onDevice([PlaceEnrichmentRequest(place)]).first
                if ways.count > 1, enrichment?.hours?.source == .typical {
                    enrichment?.hours = DeepvisionPlaceEnricher.typicalHours(category: .drinks, kind: kind)
                }
                // The hours a kind of place usually keeps are a guess. When something names this
                // very place for the stop (a sign in its photos, a plan, your own correction), it
                // was open, and the guess doesn't count against it. The same when the photos say
                // the very thing the place's name says it serves. Listed hours are a fact, and
                // still do.
                let named = (parts[.ocr] ?? 0) >= PlaceGuess.photoTextBoost * PlaceText.wholeName
                    || (parts[.textKind] ?? 0) >= PlaceTextKind.namedFrom
                    || parts[.calendar] != nil || corrected != nil
                if named, enrichment?.hours?.source == .typical { enrichment?.hours = nil }
                parts[.hours] = hoursPrior(enrichment, stay: stay)
            }
            parts = parts.filter { $0.value != 0 || $0.key == .gps }
            // Summed in a fixed order, so the same hints always give the same score.
            let score = DeepvisionSignal.allCases.reduce(0.0) { $0 + (parts[$1] ?? 0) }
            scored.append((place, isHere ? 0 : d, score, parts))
        }
        // Every tie is broken the same way whatever order Apple Maps answered in: by name, then the
        // nearer listing of that name, then where it is.
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.place.name != b.place.name { return a.place.name < b.place.name }
            return (a.distance, a.place.latitude, a.place.longitude) < (b.distance, b.place.latitude, b.place.longitude)
        }

        // Shares of belief: each place against the shortlist (the best few, each name once) and
        // "none of these". Not against every listing: on a dense block thirty places nobody would
        // pick took most of the belief between them, and a clear winner looked like a close call.
        var names = Set<String>()
        var shortlist: [Double] = []
        for one in scored where shortlist.count < shortlistCount {
            if names.insert(PlaceChoices.key(one.place.name)).inserted { shortlist.append(one.score) }
        }
        let top = max(shortlist.first ?? noneOfThese, noneOfThese)
        func weight(_ score: Double) -> Double { exp(shortlistSharpness * (score - top)) }
        let total = shortlist.reduce(weight(noneOfThese)) { $0 + weight($1) }
        let guesses = scored.map {
            DeepvisionGuess(place: $0.place, distance: $0.distance, score: $0.score, parts: $0.parts,
                            probability: weight($0.score) / total,
                            isOnlyYours: fromHistory.contains($0.place) && crowdVenue(for: $0.place) == nil)
        }
        return DeepvisionRanking(guesses: guesses, signals: signals)
    }

    // MARK: One stop's hints

    /// The hints for a stop from `arrival` to `departure` at `latitude`, `longitude`, gathered from
    /// what the app (or the harness) read. Anything left out is a hint that isn't there.
    /// - `events`: the calendar around the stop. Only plans at its time and place are kept.
    /// - `altitudes`: the night's photos that say how high up they were, the stop's own among them.
    /// - `scene`: what the stop's photos look like (`StopScene.pooling`).
    /// - `stay`: the stop's place in the night (`StopStay`). Left out, it's worked out from the
    ///   times here: a stop on its own, as long as its visit or its photos say.
    /// - `enrichments`: what a `PlaceEnrichmentProvider` said about the places nearby.
    /// - `transit`: whether it may be a moment on a ride (`DeepvisionTransit.read`).
    public static func signals(arrival: Date, departure: Date? = nil, latitude: Double, longitude: Double,
                               timeZone: TimeZone, photoIds: [String] = [], photoText: [[String]] = [],
                               events: [ImportEvent] = [], crowd: DeepvisionCrowd? = nil,
                               altitudes: [LocatedAltitude] = [], visit: VisitReading? = nil,
                               companions: Int = 0, scene: StopScene? = nil, stay: StopStay? = nil,
                               enrichments: [PlaceEnrichment] = [],
                               transit: DeepvisionTransit.Reading = .venue) -> DeepvisionSignals {
        let plans = events.isEmpty ? [] : CalendarVenueMatch.plans(
            events, arrival: arrival, departure: departure, latitude: latitude, longitude: longitude,
            calendar: storedDayCalendar(timeZone: timeZone))
        let level = altitudes.isEmpty ? nil : PhotoMetadataSignals.level(
            photoIds: photoIds, latitude: latitude, longitude: longitude, among: altitudes)
        let stay = stay ?? self.stay(arrival: arrival, departure: departure, timeZone: timeZone,
                                     photoCount: photoIds.count, visit: visit)
        return DeepvisionSignals(photoText: photoText, plans: plans, witnessed: !photoIds.isEmpty || visit?.isStop == true,
                                 crowd: crowd, level: level, visit: visit, companions: companions, scene: scene,
                                 stay: stay, enrichments: enrichments, transit: transit)
    }

    /// A stop's stay from its times: as long as its visit says, or at least as long as its photos
    /// span. One photo, or a plan, is a moment: its length isn't known.
    public static func stay(arrival: Date, departure: Date? = nil, timeZone: TimeZone, photoCount: Int = 0,
                            visit: VisitReading? = nil, index: Int = 0, count: Int = 1, isNextDay: Bool = false,
                            earlier: [StopStay.Earlier] = []) -> StopStay {
        let left = max(arrival, departure ?? arrival)
        let measure: StopStay.Measure = visit?.isStop == true && left > arrival ? .visit
            : (photoCount >= 2 && left > arrival ? .photos : .moment)
        return StopStay(arrival: arrival, departure: left, timeZone: timeZone, measure: measure, index: index,
                        count: count, isNextDay: isNextDay, earlier: earlier)
    }

    /// The hints for a stop of a past night ("Add past nights"), from what the app read:
    /// the words in its photos, the calendar around it, the night's photos that say how high up
    /// they were, and what Lore's server said. A stop with no spot (an event with only a name) has
    /// no plans or level to line up.
    /// `position` is where the stop comes among the night's stops (from 0, and how many), and
    /// `earlier` what the stops before it turned out to be: for the order of the night
    /// (`DeepvisionSequence`).
    public static func signals(for stop: SuggestedStop, photoText: [[String]] = [], events: [ImportEvent] = [],
                               altitudes: [LocatedAltitude] = [], crowd: DeepvisionCrowd? = nil,
                               companions: Int = 0, scene: StopScene? = nil,
                               position: (index: Int, count: Int) = (0, 1), earlier: [StopStay.Earlier] = [],
                               enrichments: [PlaceEnrichment] = [],
                               transit: DeepvisionTransit.Reading = .venue) -> DeepvisionSignals {
        let stay = self.stay(arrival: stop.arrivedAt, departure: stop.departedAt, timeZone: stop.timeZone,
                             photoCount: stop.photoCount, index: position.index, count: position.count,
                             isNextDay: stop.isNextDay, earlier: earlier)
        guard let latitude = stop.latitude, let longitude = stop.longitude else {
            return DeepvisionSignals(photoText: photoText, witnessed: stop.photoCount > 0, crowd: crowd,
                                     companions: companions, scene: scene, stay: stay, enrichments: enrichments,
                                     transit: transit)
        }
        return signals(arrival: stop.arrivedAt, departure: stop.departedAt, latitude: latitude, longitude: longitude,
                       timeZone: stop.timeZone, photoIds: stop.photoIds, photoText: photoText, events: events,
                       crowd: crowd, altitudes: altitudes, companions: companions, scene: scene, stay: stay,
                       enrichments: enrichments, transit: transit)
    }

    /// The question to ask Lore's server about a past night's stops (`deepvision_signals`): the
    /// ones with a spot, each under its own id.
    public static func crowdQuery(for stops: [SuggestedStop]) -> DeepvisionCrowdQuery {
        DeepvisionCrowdQuery(stops.compactMap { stop in
            guard let latitude = stop.latitude, let longitude = stop.longitude else { return nil }
            return DeepvisionCrowdQuery.Stop(key: stop.id, latitude: latitude, longitude: longitude,
                                             arrival: stop.arrivedAt, calendar: storedDayCalendar(timeZone: stop.timeZone))
        })
    }

    // MARK: Who was there

    /// A friend to offer as a tag for a stop, and how likely.
    public struct TagSuggestion: Equatable, Sendable {
        public let friend: ColocatedFriend
        /// They logged the same venue, and the stop's photos show company. Otherwise a maybe.
        public let isLikely: Bool
    }

    /// The friends to offer as tags once the stop's place is `place`: the ones Lore found there
    /// (`DeepvisionCrowd.suggestedTags`), likelier when they logged the same venue and the photos
    /// have the same faces in more than one (`companions`). Suggestions only: nothing is tagged
    /// until the person taps.
    public static func tagSuggestions(_ signals: DeepvisionSignals, place: String?,
                                      alreadyTagged: Set<String> = []) -> [TagSuggestion] {
        guard let crowd = signals.crowd else { return [] }
        return crowd.suggestedTags(place: place, alreadyTagged: alreadyTagged).map {
            TagSuggestion(friend: $0, isLikely: $0.atVenue && signals.companions > 0)
        }
    }

    // MARK: A group's best answer

    /// One person's own answer for a stop they shared: the place and how sure their phone was.
    public struct MemberAnswer: Equatable, Sendable {
        public let userId: String
        public let venue: String
        public let verdict: DeepvisionVerdict

        public init(userId: String, venue: String, verdict: DeepvisionVerdict) {
            self.userId = userId
            self.venue = venue
            self.verdict = verdict
        }
    }

    /// The answer a group at one stop should share: the surest member's place, when it's locked or
    /// confident and nobody as sure says otherwise. One clean match (a plan, a sign) then names the
    /// stop for everyone. Nil when nobody is sure, or the sure ones disagree.
    public static func groupAnswer(_ members: [MemberAnswer]) -> MemberAnswer? {
        let sure = members.filter { $0.verdict.decision == .locked || $0.verdict.decision == .confident }
            .sorted { ($0.verdict.confidence, $1.userId) > ($1.verdict.confidence, $0.userId) }
        guard let best = sure.first else { return nil }
        return sure.allSatisfy({ PlaceGuess.sameName($0.venue, best.venue) }) ? best : nil
    }
}
