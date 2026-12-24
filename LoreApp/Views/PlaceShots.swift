#if DEBUG
import SwiftUI
import LoreCore

/// Debug builds only: the place page for PR screenshots, opened with `-LoreShotScreen <name>`, and
/// the made-up friends' nights and saved places the Lists screenshots share. No network calls.
/// - `place-photos`: a bar you and two friends have been to, with photos. Saved.
/// - `place-map`: a bar you've been to with no photos: the map takes the top.
/// - `place-new`: a place nobody has been to, not saved.
/// - `place-unknown`: only a name is known: its color and glyph take the top.
/// Each also as `-dark`.
enum PlaceShots {
    static let screens = ["place-photos", "place-map", "place-new", "place-unknown"].flatMap { [$0, $0 + "-dark"] }

    static func place(_ screen: String) -> PlaceRef {
        switch screen.replacingOccurrences(of: "-dark", with: "") {
        case "place-photos":
            return PlaceRef(name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036, area: "West Village")
        case "place-map":
            return PlaceRef(name: "Employees Only", latitude: 40.7337, longitude: -74.0060, area: "West Village")
        case "place-new":
            return PlaceRef(name: "Union Pool", latitude: 40.7149, longitude: -73.9514)
        default:
            return PlaceRef(name: "Ray's")
        }
    }

    private static func friend(_ id: String, _ who: String, _ title: String, _ date: String,
                               _ spots: [(name: String, lat: Double, lng: Double)]) -> PlaceNight {
        PlaceNight(id: id, owner: PlaceNight.Owner(id: "shot-\(who.lowercased())", name: who), title: title, date: date,
                   stops: spots.enumerated().map { i, s in
                       PlaceStop(stopId: "\(id)-\(i)", order: i, name: s.name, category: "Drinks",
                                 latitude: s.lat, longitude: s.lng)
                   })
    }

    static let friendNights: [PlaceNight] = [
        friend("shot-f1", "Sam", "Smalls, then one more", "2026-12-18",
               [("Smalls", 40.7343, -74.0027), ("Bar Pisellino", 40.7323, -74.0036)]),
        friend("shot-f2", "Maya", "Negronis before the show", "2026-12-05",
               [("Bar Pisellino", 40.7323, -74.0036), ("Joe's Pub", 40.7291, -73.9917)]),
        friend("shot-f3", "Jake", "Avenue A and back", "2026-11-21", [("Death & Co", 40.7259, -73.9846)]),
    ]

    /// Who took what where: a night, its stop, and one of the mockup's photos.
    private static let photos: [(night: String, stop: String, photo: String)] = [
        ("ln1", "ls1", "pisellino"), ("ln2", "ls3", "highline"), ("ln2", "ls4", "dante"),
        ("shot-f1", "shot-f1-0", "jazz"), ("shot-f1", "shot-f1-1", "wine"),
        ("shot-f2", "shot-f2-0", "neon"), ("shot-f2", "shot-f2-1", "candles"),
        ("shot-f3", "shot-f3-0", "dante"),
    ]

    /// A store that answers from the made-up nights.
    @MainActor
    static func store(friends: Bool = true) -> PlaceNightsStore {
        let store = PlaceNightsStore()
        let nights = friends ? friendNights : []
        store.fetchFriends = { nights }
        store.fetchPhotos = { ids in
            photos.filter { ids.contains($0.night) }.compactMap { p in
                WeekShots.photoFiles[p.photo].map { PlacePhotoRow(nightId: p.night, stopId: p.stop, url: $0) }
            }
        }
        store.fetchStops = { ids in
            nights.filter { ids.contains($0.id) }.flatMap { night in
                night.stops.map { PlaceStopRow(id: $0.stopId ?? "", nightId: night.id, name: $0.name, order: $0.order) }
            }
        }
        store.sign = { stored in Dictionary(stored.map { ($0, $0) }, uniquingKeysWith: { a, _ in a }) }
        store.me = { "shot-me" }
        return store
    }

    /// Want to try, newest first.
    static let savedRows: [SBWantToTry] = {
        let places: [(String, Double?, Double?)] = [
            ("Smalls", 40.7343, -74.0027), ("Death & Co", 40.7259, -73.9846), ("Union Pool", 40.7149, -73.9514),
            ("Joe's Pub", 40.7291, -73.9917), ("Bar Pisellino", 40.7323, -74.0036), ("Westlight", 40.7223, -73.9569),
        ]
        return places.enumerated().map { i, p in
            SBWantToTry(id: "shot-want-\(i)", userId: "shot-me", placeName: p.0, placeId: nil, lat: p.1, lng: p.2,
                        note: nil, sourceNightId: nil, createdAt: "2026-12-\(20 - i)T20:00:00Z", doneAt: nil)
        }
    }()

    @MainActor
    static func saved(_ rows: [SBWantToTry] = savedRows) -> WantToTryModel {
        let model = WantToTryModel()
        model.fetch = { rows }
        model.items = rows
        model.loaded = true
        return model
    }
}

struct PlaceShotScreen: View {
    let name: String
    @StateObject private var model = AppModel()
    @StateObject private var store = PlaceShots.store()
    @StateObject private var saved = PlaceShots.saved(PlaceShots.savedRows.filter { $0.placeName == "Bar Pisellino" })
    @StateObject private var lists = ListsShots.userLists(places: [])
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                PlaceSheet(place: PlaceShots.place(name), model: model, isPresented: .constant(true),
                           wantToTry: saved, lists: lists, placeNights: store)
            } else {
                Theme.background.ignoresSafeArea()
            }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
        .onAppear {
            model.db = ListsShots.database
            ready = true
        }
    }
}
#endif
