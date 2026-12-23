import Foundation

// "+ Add places", from inside one of the person's own lists. Pure logic only: which places the
// picker offers and in what order, searching them, telling which are already on the list, and the
// copy. The views live in LoreApp/Views/ListsHomeView.swift.
//
// Everything offered is the person's own: their top 10s, the places on their nights and their
// Want to try. Nothing here comes from anyone else.

/// A place on the person's Want to try, as the picker needs it.
public struct ListSavedPlace: Equatable, Sendable {
    public let name: String
    public let placeId: String?
    public let latitude: Double?
    public let longitude: Double?
    /// Set when the row is a whole saved night, which isn't a place to add.
    public let sourceNightId: String?

    public init(name: String, placeId: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                sourceNightId: String? = nil) {
        self.name = name
        self.placeId = placeId
        self.latitude = latitude
        self.longitude = longitude
        self.sourceNightId = sourceNightId
    }
}

/// One place the picker offers.
public struct ListPlaceCandidate: Identifiable, Equatable, Sendable {
    /// The name's matching key: each place is offered once.
    public let id: String
    public let name: String
    /// The quiet line under the name (where it is), when known.
    public let area: String?
    public let placeId: String?
    public let latitude: Double?
    public let longitude: Double?

    public init(name: String, area: String? = nil, placeId: String? = nil, latitude: Double? = nil,
                longitude: Double? = nil) {
        let clean = UserLists.cleanName(name)
        self.id = ListsShelves.nameKey(clean)
        self.name = clean
        let a = area.map(UserLists.cleanName)
        self.area = (a?.isEmpty ?? true) ? nil : a
        self.placeId = placeId
        // Both or neither: half a spot is no spot.
        let located = latitude != nil && longitude != nil
        self.latitude = located ? latitude : nil
        self.longitude = located ? longitude : nil
    }
}

/// A headed group in the picker.
public struct ListPlaceSection: Identifiable, Equatable, Sendable {
    public let title: String
    public let places: [ListPlaceCandidate]
    public var id: String { title }

    public init(title: String, places: [ListPlaceCandidate]) {
        self.title = title
        self.places = places
    }
}

public enum ListAddPlaces {
    /// The table's limit on a place name, in code points (lists.sql).
    public static let maxPlaceNameLength = 200

    public static let loggedTitle = "From your nights"
    public static let wantToTryTitle = "Want to try"
    public static let onListTitle = "Also on this list"

    /// The person's places: the top 10s (bars, restaurants, clubs), then the other places on
    /// their nights by name, then Want to try. A place shows once, in the first group that has
    /// it; empty groups are left out.
    public static func sections(db: AppDatabase, scores: [String: Double],
                                saved: [ListSavedPlace]) -> [ListPlaceSection] {
        var seen: Set<String> = []
        var out: [ListPlaceSection] = []
        func add(_ title: String, _ candidates: [ListPlaceCandidate]) {
            let fresh = candidates.filter {
                !$0.id.isEmpty && $0.name.unicodeScalars.count <= maxPlaceNameLength
                    && seen.insert($0.id).inserted
            }
            if !fresh.isEmpty { out.append(ListPlaceSection(title: title, places: fresh)) }
        }

        for shelf in ListsShelves.shelves(db: db, scores: scores) {
            add(shelf.kind.title, shelf.topTen.map {
                ListPlaceCandidate(name: $0.name, area: $0.area, latitude: $0.latitude, longitude: $0.longitude)
            })
        }
        // By name, and among visits to one place the one with a spot first, so it keeps it.
        let logged = db.items.values.sorted { a, b in
            let ka = ListsShelves.nameKey(a.name), kb = ListsShelves.nameKey(b.name)
            if ka != kb { return ka < kb }
            if (a.latitude == nil) != (b.latitude == nil) { return a.latitude != nil }
            return a.id < b.id
        }
        add(loggedTitle, logged.map {
            ListPlaceCandidate(name: $0.name, area: $0.area, latitude: $0.latitude, longitude: $0.longitude)
        })
        add(wantToTryTitle, saved.filter { UserLists.nightId($0.sourceNightId) == nil }.map {
            ListPlaceCandidate(name: $0.name, placeId: $0.placeId, latitude: $0.latitude, longitude: $0.longitude)
        })
        return out
    }

    /// The sections narrowed to what's typed: every word has to be in the name or the area,
    /// whatever the case or accents.
    public static func filter(_ sections: [ListPlaceSection], query: String) -> [ListPlaceSection] {
        let words = ListsShelves.nameKey(query).split(separator: " ")
        guard !words.isEmpty else { return sections }
        return sections.compactMap { section in
            let places = section.places.filter { place in
                let text = ListsShelves.nameKey("\(place.name) \(place.area ?? "")")
                return words.allSatisfy { text.contains($0) }
            }
            return places.isEmpty ? nil : ListPlaceSection(title: section.title, places: places)
        }
    }

    /// The typed name to offer as a new place ("Add “Smalls”"): nil when nothing is typed, it's
    /// too long, or it is already one of the offered places (tap that one instead).
    public static func typedPlace(_ query: String, in sections: [ListPlaceSection]) -> ListPlaceCandidate? {
        let typed = ListPlaceCandidate(name: query)
        guard !typed.id.isEmpty, typed.name.unicodeScalars.count <= maxPlaceNameLength,
              !sections.contains(where: { $0.places.contains { $0.id == typed.id } }) else { return nil }
        return typed
    }

    /// The sections, led by the places on the list that none of them offers (typed by name, or
    /// saved from somewhere else), so each shows its tick and can be taken off. Nights are left out.
    public static func includingOnList(_ sections: [ListPlaceSection], listId: String,
                                       entries: [ListEntry]) -> [ListPlaceSection] {
        var seen = Set(sections.flatMap(\.places).map(\.id))
        let others = entries
            .filter { $0.listId == listId && UserLists.nightId($0.sourceNightId) == nil }
            .map { ListPlaceCandidate(name: $0.placeName) }
            .filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        return others.isEmpty ? sections : [ListPlaceSection(title: onListTitle, places: others)] + sections
    }

    /// True when a row on a list is this place. A saved whole night never is, whatever its title.
    public static func isSamePlace(_ place: ListPlaceCandidate, itemName: String, sourceNightId: String?) -> Bool {
        UserLists.nightId(sourceNightId) == nil && ListsShelves.nameKey(itemName) == place.id
    }

    /// True when the place is already on that list.
    public static func isAdded(_ place: ListPlaceCandidate, to listId: String, entries: [ListEntry]) -> Bool {
        entries.contains {
            $0.listId == listId && isSamePlace(place, itemName: $0.placeName, sourceNightId: $0.sourceNightId)
        }
    }

    // MARK: Copy

    /// The button on a list's page, and the picker's title.
    public static let buttonTitle = "+ Add places"
    public static let title = "Add places"
    public static let searchPrompt = "Search or type a name"
    /// Nothing logged or saved yet, and nothing typed.
    public static let emptyLine = "Type a place's name to add it."

    public static func typedTitle(_ name: String) -> String { "Add “\(name)”" }

    /// VoiceOver's hint for a row.
    public static func hint(added: Bool) -> String { added ? "Removes it from the list" : "Adds it to the list" }
}
