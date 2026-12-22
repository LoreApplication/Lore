import Foundation

// MARK: - What kind of place a listing is
//
// Apple Maps files every listing under one of a few kinds, and in a dense block that isn't enough
// to guess with:
//
// - Offices get filed as restaurants and bars. A management company, a concierge service or a
//   staffing agency a few floors up comes back as "Restaurant" or "Nightlife", at the same pin as
//   the building's other tenants, and wins a stop by being close.
// - Hotels, landmarks and places of worship are somewhere people go, but none of Lore's six
//   categories says so, and "Other" was never guessed from a photo.
// - A frozen yogurt counter and a sit-down restaurant are both "Restaurant".
// - A nonprofit, a promoter or a doctor's practice is filed under the building's own kind: a women's
//   network as nightlife, the company that books a concert hall as a theater next to the hall.
// - A gym, a concert hall and an event space are all an "Activity", and keep nothing like the same
//   hours.
//
// `PlaceKind.read` tells these apart from what a listing already says: its category, its subtype
// (the kind Apple gave it, when the app or the harness kept it) and the words in its name. They're
// general rules, never a list of particular places. `Deepvision.rank` weighs the answer as one more
// hint (`DeepvisionSignal.kind`): an office is heavily demoted, never ruled out, so a sign in the
// photo, a place you've logged or one you corrected Lore to still wins.

public enum PlaceKind: String, Equatable, Sendable {
    /// A bar, a restaurant, a show: what the six categories already cover.
    case usual
    case hotel
    /// A landmark or a monument.
    case landmark
    /// A church, a temple, a mosque, a synagogue.
    case worship
    /// A gym, a studio, a class: the start of an evening, never the middle of a night.
    case fitness
    /// A concert hall, a music club, a listening room.
    case musicVenue
    /// A hall, a warehouse, an arena or a stadium: block-sized, and only somewhere when there's an
    /// event on.
    case eventSpace
    /// Counter service and shops with food: frozen yogurt, a deli, a juice bar, a food cart.
    case quickBite
    /// A listing whose name suggests a business rather than a place to go, less surely than `office`.
    case business
    /// An office or a service: management, concierge, real estate, coworking, a law firm, a clinic.
    case office

    // MARK: Subtypes

    /// The subtype a hotel, a landmark and a place of worship carry from an Apple Maps lookup
    /// (`ImportPlace.subtype`, `DeepvisionVenue.kind`).
    public static let hotelSubtype = "Hotel"
    public static let landmarkSubtype = "Landmark"
    public static let worshipSubtype = "Place of worship"
    /// The same for a gym, a music venue, an event space and a stadium. "Concert" and "Sporting
    /// event" are the words the app's activity picker already uses.
    public static let fitnessSubtype = "Fitness"
    public static let musicVenueSubtype = "Concert"
    public static let eventSpaceSubtype = "Event space"
    public static let stadiumSubtype = "Sporting event"

    // MARK: Words

    /// Names with one of these are an office or a service, whatever Apple filed them under.
    static let officeWords: Set<String> = [
        "management", "concierge", "consulting", "consultants", "consultancy", "realty", "realtors", "properties",
        "holdings", "staffing", "coworking", "headquarters", "associates", "enterprises", "logistics", "wholesale",
        "insurance", "attorney", "attorneys", "atty", "accounting", "accountants", "investments", "advisors",
        "advisory", "corporate", "corporation", "incorporated", "inc", "llc", "ltd", "llp", "pllc", "corp",
        "solutions", "technologies", "technology", "software", "marketing", "recruiting", "brokerage", "leasing",
        "mortgage", "payroll", "escorts", "offices",
        // Services nobody logs as a night out.
        "massage", "therapy", "therapeutic", "dental", "dentist", "medical", "clinic", "pharmacy", "salon", "barber",
        "barbershop", "nails", "laser", "esthetics", "chiropractic", "veterinary", "laundromat", "laundry",
        "cleaners", "cleaning", "storage", "parking", "plumbing",
        // Practices and nonprofits.
        "nonprofit", "therapist", "therapists", "psychotherapy", "counseling", "counselling", "physicians",
        "orthodontics", "orthodontist", "dermatology", "acupuncture", "physiotherapy", "lmhc", "lcsw", "dds", "dmd",
        "cpa",
    ]
    /// A name that ends with one of these is an organization or a practice ("… Womens Network", "…
    /// Arts Foundation", "Jane Roe, MD"). Only at the end, and only after another word: a bar can be
    /// "The Foundation" or have a "Foundation Room". Never with one of `venueWords` in the name.
    static let organizationEndings: Set<String> = [
        "network", "networks", "foundation", "association", "assoc", "alliance", "coalition", "council",
        "committee", "federation", "initiative", "charity", "charities", "fund", "ministries", "md", "phd", "esq",
    ]
    /// A name that ends with one of these books or sells nights out at other places: a promoter or a
    /// ticket seller, filed at the venue's own address. A lighter demotion, as for `businessWords`.
    static let promoterEndings: Set<String> = [
        "presents", "promotions", "promoters", "entertainment", "tickets", "ticketing", "touring",
    ]
    /// Two last words that say the same: a company that performs, not the room it performs in.
    static let companyEndings: [[String]] = [["dance", "company"], ["theater", "company"], ["theatre", "company"],
                                             ["ballet", "company"], ["opera", "company"]]
    /// Words that say a name is somewhere to go, whatever it ends with.
    static let venueWords: Set<String> = [
        "bar", "pub", "tavern", "saloon", "lounge", "club", "grill", "kitchen", "cafe", "coffee", "restaurant",
        "bistro", "brewery", "taproom", "diner", "pizza", "theater", "theatre", "hall", "ballroom", "arena",
    ]
    /// Two words in a row that say the same.
    static let officePhrases: [[String]] = [
        ["real", "estate"], ["law", "office"], ["law", "offices"], ["law", "firm"], ["check", "cashing"],
        ["co", "working"], ["career", "center"], ["store", "planning"],
    ]
    /// Names with one of these are probably a business, but real bars carry them too ("Southern
    /// Hospitality", "The Agency"): a lighter demotion.
    static let businessWords: Set<String> = [
        "group", "grp", "hospitality", "services", "agency", "productions", "institute", "research",
        "construction", "cafeteria", "catering", "caterers",
    ]
    /// Counter service, dessert and shops with food: a stop on the way, rarely the place the night's
    /// photo was taken.
    static let quickBiteWords: Set<String> = [
        "frozen", "yogurt", "froyo", "deli", "delicatessen", "smoke", "vape", "bagel", "bagels", "donut", "donuts",
        "doughnut", "doughnuts", "juice", "smoothie", "smoothies", "cart", "truck", "express", "gelato", "creamery",
        "boba", "pretzel", "pretzels", "candy", "cupcake", "cupcakes", "cookies", "market", "marketplace", "grocery",
        "gourmet", "bodega", "convenience", "mart", "kiosk", "newsstand",
    ]
    static let worshipWords: Set<String> = [
        "church", "cathedral", "chapel", "synagogue", "temple", "mosque", "basilica", "parish", "shrine", "abbey",
        "monastery", "tabernacle",
    ]
    static let hotelWords: Set<String> = ["hotel", "inn", "hostel", "motel", "resort", "suites"]

    // MARK: Reading a listing

    /// The kind of place a listing is, from its category, its subtype and the words in its name.
    public static func read(name: String, category: Category, subtype: String? = nil) -> PlaceKind {
        let words = nameWords(name)
        let set = Set(words)
        // Someone's place is the person's own pick, never a business.
        if PrivatePlace.isPrivate(subtype: subtype) { return .usual }
        let named = subtype.map { $0.lowercased() }
        let isHotel = named == hotelSubtype.lowercased()
        let isLandmark = named == landmarkSubtype.lowercased()
        let isWorship = named == worshipSubtype.lowercased()

        // An office is an office whatever it's filed under. A hotel's own name can hold one of the
        // words ("… Hotel & Suites Management" is rare), so the hotel's listing wins.
        if !isHotel, !isLandmark, !isWorship {
            if !officeWords.isDisjoint(with: set) || hasPhrase(words, in: officePhrases) || isOrganization(words) {
                return .office
            }
        }
        if isHotel { return .hotel }
        if isWorship { return .worship }
        if isLandmark { return worshipWords.isDisjoint(with: set) ? .landmark : .worship }
        // Apple said what it is: a bar called "Temple Bar" or "The Abbey" is a bar.
        if category == .other {
            if !worshipWords.isDisjoint(with: set) { return .worship }
            if !hotelWords.isDisjoint(with: set) { return .hotel }
        }
        if !businessWords.isDisjoint(with: set) || isPromoter(words) || isPractice(words) {
            return .business
        }
        // Apple's word for what the six categories only call an activity.
        switch named {
        case fitnessSubtype.lowercased(): return .fitness
        case musicVenueSubtype.lowercased(): return .musicVenue
        case eventSpaceSubtype.lowercased(), stadiumSubtype.lowercased(): return .eventSpace
        default: break
        }
        if category == .dinner || category == .coffee || category == .other {
            if !quickBiteWords.isDisjoint(with: set) || words.contains(where: isCents) { return .quickBite }
        }
        return .usual
    }

    /// "Riverside Womens Network", "Jane Roe, MD": the last word says it's an organization or a
    /// practice, with a name in front of it and nothing in it that says it's a venue.
    private static func isOrganization(_ words: [String]) -> Bool {
        guard let last = words.last, organizationEndings.contains(last) else { return false }
        return words.filter { !PlaceText.fillers.contains($0) }.count >= 2 && venueWords.isDisjoint(with: words)
    }

    /// "The Corner Presents", "Riverside Dance Company".
    private static func isPromoter(_ words: [String]) -> Bool {
        let named = words.filter { !PlaceText.fillers.contains($0) }
        guard named.count >= 2, let last = named.last else { return false }
        return promoterEndings.contains(last) || companyEndings.contains(Array(named.suffix(2)))
    }

    /// "Dr Jane Roe" filed as a restaurant. Somewhere can be called that too, so it's a lighter
    /// demotion than an office, and a venue's word in the name settles it.
    private static func isPractice(_ words: [String]) -> Bool {
        words.first == "dr" && (2...4).contains(words.count) && venueWords.isDisjoint(with: words)
    }

    /// "99cents", "cents": a dollar-slice counter.
    private static func isCents(_ word: String) -> Bool { word == "cent" || word.hasSuffix("cents") }

    private static func hasPhrase(_ words: [String], in phrases: [[String]]) -> Bool {
        phrases.contains { phrase in
            guard words.count >= phrase.count else { return false }
            return (0...(words.count - phrase.count)).contains { Array(words[$0..<($0 + phrase.count)]) == phrase }
        }
    }

    // MARK: Weighing it

    /// Somewhere people visit that the six categories file under Other: guessed from a photo like
    /// any bar, when the location points there.
    public var isVisitable: Bool { self == .hotel || self == .landmark || self == .worship }

    /// Not somewhere people go out to. Never offered as a one-tap option.
    public var isNotAPlaceToGo: Bool { self == .office }

    /// What the kind adds to a place's score (`Deepvision.rank`), in the scorer's units: an office
    /// loses about as much as being two and a half accuracies away.
    public var prior: Double {
        switch self {
        case .office: return -3.0
        case .business: return -1.5
        case .quickBite: return -0.6
        case .usual, .hotel, .landmark, .worship, .fitness, .musicVenue, .eventSpace: return 0
        }
    }

    /// How well the kind fits the hour a stop started (0 to 23, local; nil: a night out in
    /// general), for the kinds the six categories don't cover. Nil: go by the category
    /// (`PlaceGuess.timeFit`).
    public func timeFit(hour: Int?) -> Double? {
        switch self {
        case .hotel:
            // Getting ready, the hotel bar, back for the night: plausible at any hour, never the
            // likeliest.
            guard let hour else { return 0.3 }
            switch hour {
            case 17...20: return 0.4
            case 21...23: return 0.3
            case 0..<7: return 0.4
            default: return 0.3
            }
        case .landmark:
            guard let hour else { return 0.3 }
            switch hour {
            case 17...20: return 0.4
            case 21...23: return 0
            case 0..<7: return -0.5
            default: return 0.6
            }
        case .worship:
            guard let hour else { return -0.3 }
            switch hour {
            case 17...20: return 0
            case 21...23: return -0.5
            case 0..<7: return -1.0
            default: return 0.4
            }
        case .fitness:
            // After work, and hardly after dinner. Under a bar or a restaurant at any hour of the
            // night: they're everywhere, and it takes a photo that looks like one to say so.
            guard let hour else { return -0.5 }
            switch hour {
            // Straight after work is when most evening classes are.
            case 17...19: return 0.65
            case 20: return 0.2
            case 21...23: return -0.7
            case 0..<5: return -1.5
            default: return 0.6
            }
        case .musicVenue:
            // A matinee, doors at 7, the headliner at 10, a late set after midnight.
            guard let hour else { return 0.6 }
            switch hour {
            case 12...16: return 0.6
            case 17...20: return 0.8
            case 21...23: return 0.9
            case 0..<5: return 0.6
            default: return 0
            }
        case .eventSpace:
            guard let hour else { return 0.4 }
            switch hour {
            case 12...16: return 0.5
            case 17...20: return 0.7
            case 21...23: return 0.7
            case 0..<5: return 0.4
            default: return 0.3
            }
        case .usual, .quickBite, .business, .office:
            return nil
        }
    }

    /// How far from its pin a photo taken there can be (meters), on top of how vague the photo's
    /// own location is. A bar is a room; a landmark or a cathedral can fill a block, with its pin
    /// in the middle. A hotel keeps the usual size: on a real night a wider hotel pin let every
    /// hotel on the block crowd the bars out of the top choices.
    public var pinMeters: Double {
        switch self {
        case .landmark, .worship, .eventSpace: return 50
        case .usual, .hotel, .fitness, .musicVenue, .quickBite, .business, .office: return PlaceGuess.placePinMeters
        }
    }

    /// How much further than an ordinary place this kind may be from a stop and still be a
    /// candidate (meters): the part of its pin's slack a bar doesn't have. A cathedral's pin is in
    /// the middle of its block, so a photo on its steps is further from the pin than the bar next
    /// door is from its own.
    public var extraReachMeters: Double { pinMeters - PlaceGuess.placePinMeters }

    /// The most any kind adds (`extraReachMeters`): how much further out a lookup asks, so a
    /// block-sized place isn't missed.
    public static let widestExtraReachMeters = 30.0

    /// "Hotel", "Landmark", "Place of worship": what to call the kind next to a place's name. Nil
    /// for the kinds a category already names.
    public var label: String? {
        switch self {
        case .hotel: return Self.hotelSubtype
        case .landmark: return Self.landmarkSubtype
        case .worship: return Self.worshipSubtype
        case .fitness: return Self.fitnessSubtype
        case .musicVenue: return "Music venue"
        case .eventSpace: return Self.eventSpaceSubtype
        case .usual, .quickBite, .business, .office: return nil
        }
    }
}
