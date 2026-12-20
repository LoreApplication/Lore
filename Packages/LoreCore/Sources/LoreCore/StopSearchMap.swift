import Foundation

/// Stop search's map (New night out): the results as numbered pins over the list, so three places
/// called "Dante" can be told apart. Pure logic: which rows get a number, the address line under
/// each name, the distance, which pin is picked, and where the map looks.
public struct StopSearchMapModel: Equatable {
    /// One search result, as much of it as the map and the row need.
    public struct Spot: Equatable {
        public var name: String
        /// "79 MacDougal St".
        public var street: String?
        /// "Greenwich Village".
        public var neighborhood: String?
        /// The city line ("New York, NY"), used when there's no neighbourhood.
        public var area: String?
        public var latitude: Double?
        public var longitude: Double?

        public init(name: String, street: String? = nil, neighborhood: String? = nil, area: String? = nil,
                    latitude: Double? = nil, longitude: Double? = nil) {
            self.name = name
            self.street = street
            self.neighborhood = neighborhood
            self.area = area
            self.latitude = latitude
            self.longitude = longitude
        }

        /// It can go on the map.
        public var isPinned: Bool {
            guard let latitude, let longitude else { return false }
            return ListsMap.isUsable(latitude: latitude, longitude: longitude)
        }
    }

    /// A pin on the map: the row it stands for and its number.
    public struct Pin: Equatable {
        public let index: Int
        public let number: Int
        public let latitude: Double
        public let longitude: Double
    }

    public private(set) var spots: [Spot]
    /// The row whose pin was tapped, if any.
    public private(set) var selected: Int?

    public init(spots: [Spot] = [], selected: Int? = nil) {
        self.spots = spots
        self.selected = nil
        if let selected { select(selected) }
    }

    /// New results: a pick from the last ones no longer means anything.
    public mutating func update(_ newSpots: [Spot]) {
        guard newSpots != spots else { return }
        spots = newSpots
        selected = nil
    }

    /// Each row's number, 1, 2, 3… counting only the rows with a pin, so a row and its pin always
    /// match. Nil for a row with no map spot.
    public var numbers: [Int?] {
        var next = 0
        return spots.map { spot in
            guard spot.isPinned else { return nil }
            next += 1
            return next
        }
    }

    public func number(at index: Int) -> Int? {
        let all = numbers
        return all.indices.contains(index) ? all[index] : nil
    }

    public var pins: [Pin] {
        zip(spots.indices, numbers).compactMap { index, number in
            guard let number, let lat = spots[index].latitude, let lng = spots[index].longitude else { return nil }
            return Pin(index: index, number: number, latitude: lat, longitude: lng)
        }
    }

    /// Tapping a pin picks it; tapping the picked pin again puts it down.
    public mutating func tapPin(_ index: Int) {
        if selected == index { selected = nil } else { select(index) }
    }

    public mutating func clearSelection() { selected = nil }

    private mutating func select(_ index: Int) {
        guard spots.indices.contains(index), spots[index].isPinned else { return }
        selected = index
    }

    public func isHighlighted(_ index: Int) -> Bool { selected == index }

    public var selectedSpot: Spot? { selected.map { spots[$0] } }

    /// The map shows when there's a pin, and not at accessibility text sizes or with VoiceOver on,
    /// where the list (with addresses and distances) does the job on its own.
    public func showsMap(accessibilitySize: Bool, voiceOver: Bool) -> Bool {
        !pins.isEmpty && !Self.mapHidden(accessibilitySize: accessibilitySize, voiceOver: voiceOver)
    }

    public static func mapHidden(accessibilitySize: Bool, voiceOver: Bool) -> Bool {
        accessibilitySize || voiceOver
    }

    // MARK: Where the map looks

    /// You're framed in with the pins only when you're this close to one (a search near home).
    public static let userFramingMeters: Double = 10_000

    /// The share of the map's height kept clear at its top for the picked pin's callout, so the
    /// callout never sits on a pin (or on you).
    public static let calloutInset: Double = 0.3

    /// Fits every pin, and you when you're near them. Nil with no pins. `topInset` (0 up to 0.8) is
    /// the share of the map's height to leave empty above them.
    public func region(userLatitude: Double? = nil, userLongitude: Double? = nil,
                       topInset: Double = 0) -> ListsMapRegion? {
        var points = pins.map { ListsMapPin(number: $0.number, venueId: "", name: "",
                                            latitude: $0.latitude, longitude: $0.longitude) }
        guard !points.isEmpty else { return nil }
        if let userLatitude, let userLongitude,
           ListsMap.isUsable(latitude: userLatitude, longitude: userLongitude),
           let nearest = pins.map({ Self.distanceMeters(fromLatitude: userLatitude, longitude: userLongitude,
                                                        toLatitude: $0.latitude, longitude: $0.longitude) }).min(),
           nearest <= Self.userFramingMeters {
            points.append(ListsMapPin(number: 0, venueId: "", name: "", latitude: userLatitude,
                                      longitude: userLongitude))
        }
        guard let fitted = ListsMap.region(for: points), topInset > 0 else { return ListsMap.region(for: points) }
        // Taller at the top only: the bottom edge stays where it was.
        let tall = min(180, fitted.latitudeDelta / (1 - min(topInset, 0.8)))
        let center = min(90, fitted.centerLatitude + (tall - fitted.latitudeDelta) / 2)
        return ListsMapRegion(centerLatitude: center, centerLongitude: fitted.centerLongitude,
                              latitudeDelta: tall, longitudeDelta: fitted.longitudeDelta)
    }

    // MARK: The row's second line

    /// "79 MacDougal St · Greenwich Village · 0.2 mi": the street, the neighbourhood (or the city
    /// when there's none), and how far it is when we know where you are. Missing parts drop out.
    public static func detailLine(_ spot: Spot, userLatitude: Double? = nil, userLongitude: Double? = nil,
                                  locale: Locale = .current) -> String {
        detailParts(spot, userLatitude: userLatitude, userLongitude: userLongitude, locale: locale)
            .joined(separator: " · ")
    }

    /// The same line as drawn, so it only wraps in good places: the dot stays with the part before
    /// it, and a house number ("79 MacDougal") and a distance ("0.2 mi") are never split.
    public static func wrappingLine(_ parts: [String]) -> String {
        parts.map(unsplit).joined(separator: "\u{00A0}· ")
    }

    /// One part of the line with a no-break space after a number that starts it.
    public static func unsplit(_ part: String) -> String {
        guard let gap = part.firstIndex(of: " "), part.first?.isNumber == true else { return part }
        return part.replacingCharacters(in: gap...gap, with: "\u{00A0}")
    }

    /// The line's parts in order. At accessibility text sizes each is drawn on its own line.
    public static func detailParts(_ spot: Spot, userLatitude: Double? = nil, userLongitude: Double? = nil,
                                   locale: Locale = .current) -> [String] {
        var distance: String? = nil
        if let userLatitude, let userLongitude, spot.isPinned, let lat = spot.latitude, let lng = spot.longitude,
           ListsMap.isUsable(latitude: userLatitude, longitude: userLongitude) {
            distance = distanceText(meters: distanceMeters(fromLatitude: userLatitude, longitude: userLongitude,
                                                           toLatitude: lat, longitude: lng), locale: locale)
        }
        var parts: [String] = []
        for part in [spot.street, spot.neighborhood ?? spot.area, distance] {
            guard let text = part?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  !parts.contains(text) else { continue }
            parts.append(text)
        }
        return parts
    }

    /// What VoiceOver reads for a row: "2, Dante, 79 MacDougal St, Greenwich Village, 0.2 mi".
    public static func accessibilityLabel(number: Int?, name: String, detail: String) -> String {
        var parts: [String] = []
        if let number { parts.append("\(number)") }
        parts.append(name)
        if !detail.isEmpty { parts.append(detail.replacingOccurrences(of: " · ", with: ", ")) }
        return parts.joined(separator: ", ")
    }

    /// The picked pin's callout: "Dante · 79 MacDougal St".
    public static func calloutLine(_ spot: Spot) -> String {
        let street = spot.street?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let place = street.isEmpty ? (spot.neighborhood ?? spot.area ?? "") : street
        return place.isEmpty ? spot.name : "\(spot.name) · \(place)"
    }

    // MARK: Distance

    /// Great-circle distance in meters.
    public static func distanceMeters(fromLatitude lat1: Double, longitude lng1: Double,
                                      toLatitude lat2: Double, longitude lng2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lng2 - lng1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    /// Miles and feet where the phone uses them (US, UK), else km and m: "0.2 mi", "450 ft",
    /// "350 m", "1.2 km". Short distances are rounded so the line doesn't look over-precise.
    public static func distanceText(meters: Double, locale: Locale = .current) -> String {
        let metersValue = max(0, meters)
        if usesMiles(locale) {
            let miles = metersValue / 1609.344
            if miles < 0.1 {
                let feet = max(50, (metersValue * 3.28084 / 50).rounded() * 50)
                return format(feet, UnitLength.feet, fractionDigits: 0, locale: locale)
            }
            return format(miles, UnitLength.miles, fractionDigits: miles < 10 ? 1 : 0, locale: locale)
        }
        if metersValue < 1000 {
            let rounded = max(10, (metersValue / 10).rounded() * 10)
            return format(rounded, UnitLength.meters, fractionDigits: 0, locale: locale)
        }
        let km = metersValue / 1000
        return format(km, UnitLength.kilometers, fractionDigits: km < 10 ? 1 : 0, locale: locale)
    }

    private static func format(_ value: Double, _ unit: UnitLength, fractionDigits: Int, locale: Locale) -> String {
        // The number formatter is copied when it's set on the measurement formatter, so it's
        // finished first: fraction digits set on it afterwards are ignored ("0.193 mi").
        let numbers = NumberFormatter()
        numbers.locale = locale
        numbers.numberStyle = .decimal
        numbers.minimumFractionDigits = 0
        numbers.maximumFractionDigits = fractionDigits
        numbers.roundingMode = .halfUp
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .medium
        formatter.numberFormatter = numbers
        return formatter.string(from: Measurement(value: value, unit: unit))
    }

    /// The US and the UK give road distances in miles.
    public static func usesMiles(_ locale: Locale) -> Bool {
        switch locale.measurementSystem {
        case .us, .uk: return true
        default: return false
        }
    }
}
