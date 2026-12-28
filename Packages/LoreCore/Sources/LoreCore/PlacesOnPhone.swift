import Foundation

/// A place this phone already knows, for stop search when Apple Maps can't be reached.
public struct PhonePlace: Codable, Equatable {
    public let name: String
    public let category: Category
    public let subtype: String?
    public let area: String?
    public let latitude: Double?
    public let longitude: Double?

    public init(name: String, category: Category = .other, subtype: String? = nil, area: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil) {
        self.name = name
        self.category = category
        self.subtype = subtype
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Places you've been to. Never someone's home.
    public static func own(_ db: AppDatabase) -> [PhonePlace] {
        db.items.values.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
            .map { PhonePlace(name: $0.name, category: $0.category, subtype: $0.subtype, area: $0.area,
                              latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// Places on your friends' nights. Never someone's home.
    public static func friends(_ nights: [PlaceNight]) -> [PhonePlace] {
        nights.flatMap(\.stops).filter { !$0.isPrivate }
            .map { PhonePlace(name: $0.name, category: $0.category.flatMap(Category.init(rawValue:)) ?? .other,
                              subtype: $0.subtype, area: $0.area, latitude: $0.latitude, longitude: $0.longitude) }
    }
}

public enum PlacesOnPhone {
    /// Places whose name, or a word in it, starts with what's typed. `groups` in order of who they
    /// mean most to: yours, saved, friends'. Within a group a name that starts with it comes first.
    /// Each name once.
    public static func matches(_ typed: String, in groups: [[PhonePlace]], limit: Int = 8) -> [PhonePlace] {
        let query = fold(typed)
        guard query.count >= 2 else { return [] }
        var seen: Set<String> = []
        var out: [PhonePlace] = []
        for group in groups {
            var starts: [PhonePlace] = [], inside: [PhonePlace] = []
            for place in group {
                let name = fold(place.name)
                if name.hasPrefix(query) { starts.append(place) }
                else if name.contains(" " + query) { inside.append(place) }
            }
            for place in starts + inside where seen.insert(fold(place.name)).inserted {
                out.append(place)
                if out.count == limit { return out }
            }
        }
        return out
    }

    /// The place with exactly this name.
    public static func named(_ typed: String, in groups: [[PhonePlace]]) -> PhonePlace? {
        let name = fold(typed)
        return name.isEmpty ? nil : groups.joined().first { fold($0.name) == name }
    }

    private static func fold(_ text: String) -> String {
        PlaceMatch.key(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
