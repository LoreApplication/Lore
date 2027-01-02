import Foundation

// The night page, abbreviated (Noah, Dec 23 2026): the card a night gets in the feed and in a
// profile's nights. The page's own parts, short: the photo and the route's map side by side on the
// night's sky, its name and score, who and when, then the stops in one line. A tap opens the page.
//
// Pure: what the card says, what leads it and where the pins go. The app draws it
// (LoreApp/Views/NightBriefCard.swift).

/// One stop as the short card needs it. Someone's place never keeps a spot or a neighbourhood
/// here, whatever it was made from (`PrivatePlace`), so the card can't draw one.
public struct NightBriefStop: Equatable, Sendable {
    public let name: String
    /// Minutes after midnight, for the sky.
    public let minutes: Int?
    public let area: String?
    public let latitude: Double?
    public let longitude: Double?

    public init(name: String, subtype: String? = nil, minutes: Int? = nil, area: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.minutes = minutes
        self.area = PrivatePlace.isPrivate(subtype: subtype) ? nil : area
        let spot = PrivatePlace.coordinates(subtype: subtype, latitude: latitude, longitude: longitude)
        self.latitude = spot.latitude
        self.longitude = spot.longitude
    }
}

/// A stop on the short card's map, with its number on the night.
public struct NightBriefPin: Equatable, Sendable {
    public let number: Int
    public let latitude: Double
    public let longitude: Double

    public init(number: Int, latitude: Double, longitude: Double) {
        self.number = number
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Everything the short card shows about a night.
public struct NightBrief: Equatable, Identifiable {
    /// What fills a place in the card's top row.
    public enum Tile: Equatable {
        case photo(String)
        case map
        /// Open sky with the moon: a night with no photo and no place.
        case sky
    }

    public let id: String
    public let title: String
    /// "maya". Empty on your own nights in your profile, where everything is yours.
    public let who: String
    /// "with Sam and Ava". Nil when nobody is named.
    public let with: String?
    /// "Sat, Dec 19", with the year when it isn't this one.
    public let date: String
    public let stops: [NightBriefStop]
    /// The night's photos, its cover first.
    public let photos: [String]
    /// The ones its owner picked for the top (`NightCover.picked`).
    let picked: [String]
    public let score: NightSkyV4Score?
    /// The sky over the night's last stop. Nil when its date isn't known: the card has no stars.
    public let moment: NightSkyMoment?

    /// `person` is the night's company as stored ("Sam and Ava"). `posted` ("10h") stands in for
    /// the date only when the night has none.
    public init(id: String, title: String, who: String = "", person: String = "", nightDate: String?,
                dateLabel: String? = nil, posted: String? = nil, stops: [NightBriefStop], photos: [String] = [],
                picked: [String] = [],
                score: NightSkyV4Score? = nil, now: Date = Date(), locale: Locale = .current,
                timeZone: TimeZone = .current) {
        self.id = id
        self.title = title
        self.who = who.trimmingCharacters(in: .whitespacesAndNewlines)
        with = withLine(person)
        let day = NightSkyV4Words.dateLine(nightDate: nightDate, dateLabel: dateLabel, area: nil, posted: nil,
                                           now: now, locale: locale)
        date = day.isEmpty ? (posted ?? "") : day
        let named = stops.filter { !$0.name.isEmpty }
        self.stops = named
        var seen = Set<String>()
        self.photos = photos.filter { !$0.isEmpty && seen.insert($0).inserted }
        self.picked = picked
        self.score = score
        moment = NightSkyV4Words.moment(nightDate: nightDate, stops: named.map {
            (name: $0.name, minutes: $0.minutes, latitude: $0.latitude, longitude: $0.longitude)
        }, timeZone: timeZone)
    }

    // MARK: The top row

    /// The stops with a place, in the night's order. A stop without one leaves a gap in the
    /// numbers, as on the night page's map.
    public var pins: [NightBriefPin] {
        stops.enumerated().compactMap { i, stop in
            guard let lat = stop.latitude, let lon = stop.longitude else { return nil }
            return NightBriefPin(number: i + 1, latitude: lat, longitude: lon)
        }
    }

    /// The cover, then the map beside it. With no places a second photo takes the map's side;
    /// with no photo the map leads alone; with neither, the sky does (nothing, when its date
    /// isn't known). Never an empty box.
    public var tiles: [Tile] {
        let hasMap = !pins.isEmpty
        guard let cover = photos.first else {
            if hasMap { return [.map] }
            return moment == nil ? [] : [.sky]
        }
        if hasMap { return [.photo(cover), .map] }
        return photos.prefix(2).map { .photo($0) }
    }

    /// The photos that take turns in the lead tile, the cover first (`NightTurns`). Never the one beside it.
    public var turns: [String] {
        let tiles = tiles
        guard tiles.count > 1, case .photo(let side) = tiles[1] else {
            return NightTurns.photos(photos, picked: picked)
        }
        return NightTurns.photos(photos.filter { $0 != side }, picked: picked)
    }

    /// The same with no tile beside the lead: every photo can have its turn.
    public var allTurns: [String] { NightTurns.photos(photos, picked: picked) }

    /// The count on the cover, when there are more photos than it.
    public var photoCount: Int? { photos.count > 1 ? photos.count : nil }

    /// The map's label: the neighbourhood of the last stop that has one.
    public var area: String? { NightSkyV4Words.area(stops.map(\.area)) }

    // MARK: The words

    /// The person's part of the line: "with Sam and Ava" after a name, "With Sam and Ava" alone.
    public var company: String? {
        guard let with else { return nil }
        guard who.isEmpty else { return with }
        return with.prefix(1).uppercased() + String(with.dropFirst())
    }

    /// The route for VoiceOver: "Dante, then Smalls". Nil with no stops.
    public var routeSpoken: String? {
        stops.isEmpty ? nil : stops.map(\.name).joined(separator: ", then ")
    }
}

// MARK: - Layout

/// The short card's measurements. Every tile's height is fixed before anything loads, so nothing
/// in the feed moves when a photo arrives.
public enum NightBriefLayout {
    /// The top row with a photo in it.
    public static let photoHeight = 150.0
    /// A photo across the whole card, in the feed.
    public static let bigPhotoHeight = 280.0
    /// The route's map under that photo, as wide as it.
    public static let stripHeight = 120.0
    /// The map leading alone: its pins sit under the strip of sky the stars go in (`Constellation`).
    public static let mapHeight = 150.0
    /// The sky leading alone: the stars, with the moon at the end of them.
    public static let skyHeight = Constellation.cardHeight
    public static let moonRoom = 72.0
    /// The map, or the second photo, beside the cover.
    public static let sideWidth = 126.0
    public static let gap = 8.0
    public static let titleSize = 25.0
    public static let scoreSize = 25.0
    /// The route in words, at standard text sizes.
    public static let routeLines = 2

    /// Where the sky's moon hangs. Behind a photo or a map it is out of the words' way; with
    /// neither it has the top of the card to itself.
    public static func moonSlot(leadsWithSky: Bool) -> NightSkySlot {
        leadsWithSky ? NightSkySlot(x: -40, y: NightSkyV4Layout.cardPrintInset + skyHeight / 2) : NightSkySlot(x: 0.35, y: 70, xIsFraction: true)
    }
}

// MARK: - The map

/// A rectangle of the Mercator world, which is 1 x 1 from its top left.
public struct NightBriefGround: Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
}

/// Where the pins go: the stops' real places, north up, fitted to the tile. The same on every draw,
/// with or without the map under them.
public enum NightBriefMap {
    /// Room for a pin at every edge, and for the neighbourhood's name at the foot.
    public static let margin = 20.0
    public static let foot = 32.0
    /// Two stops on one block don't fill the tile: it always covers at least this much ground.
    public static let leastMeters = 250.0
    /// Past this many stops only the first and the last carry a number; the rest are dots.
    public static let mostNumbers = 6

    public static func isNumbered(_ index: Int, of count: Int) -> Bool {
        count <= mostNumbers || index == 0 || index == count - 1
    }

    /// Each pin's centre in a `width` x `height` tile, in the pins' order.
    public static func points(_ pins: [NightBriefPin], width: Double, height: Double,
                              head: Double = NightBriefMap.margin, foot: Double = NightBriefMap.foot) -> [NightSkyPoint] {
        guard let fit = fit(pins, width: width, height: height, head: head, foot: foot) else { return [] }
        return fit.places.map { NightSkyPoint(x: ($0.x - fit.left) * fit.scale, y: ($0.y - fit.top) * fit.scale) }
    }

    /// The ground the tile covers, as fractions of the whole Mercator world from its top left: a real
    /// map of it lies exactly under `points`. Nil with no pins.
    public static func ground(_ pins: [NightBriefPin], width: Double, height: Double,
                              head: Double = NightBriefMap.margin, foot: Double = NightBriefMap.foot) -> NightBriefGround? {
        fit(pins, width: width, height: height, head: head, foot: foot).map {
            NightBriefGround(x: $0.left, y: $0.top, width: width / $0.scale, height: height / $0.scale)
        }
    }

    private static func fit(_ pins: [NightBriefPin], width: Double, height: Double, head: Double, foot: Double)
        -> (places: [(x: Double, y: Double)], left: Double, top: Double, scale: Double)? {
        guard !pins.isEmpty else { return nil }
        let places = pins.map { mercator(latitude: $0.latitude, longitude: $0.longitude) }
        let xs = places.map(\.x), ys = places.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let roomX = max(1, width - 2 * margin), roomY = max(1, height - head - foot)
        let latitude = pins.map(\.latitude).reduce(0, +) / Double(pins.count)
        let metersAcross = 40_075_017 * max(0.01, cos(latitude * .pi / 180))
        var scale = min(roomX, roomY) * metersAcross / leastMeters
        if maxX > minX { scale = min(scale, roomX / (maxX - minX)) }
        if maxY > minY { scale = min(scale, roomY / (maxY - minY)) }
        let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
        return (places, midX - (margin + roomX / 2) / scale, midY - (head + roomY / 2) / scale, scale)
    }

    /// Web Mercator, the whole world as 1 x 1 with north at the top.
    static func mercator(latitude: Double, longitude: Double) -> (x: Double, y: Double) {
        let lat = min(85, max(-85, latitude)) * .pi / 180
        return ((longitude + 180) / 360, 0.5 - log(tan(.pi / 4 + lat / 2)) / (2 * .pi))
    }
}
