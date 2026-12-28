#if DEBUG
import SwiftUI
import LoreCore

/// Debug builds only: the place page for PR screenshots, opened with `-LoreShotScreen <name>`, and
/// the made-up friends' nights and saved places the Lists screenshots share. No network calls.
/// - `place-photos`: a bar you and two friends have been to, with photos. Saved.
/// - `place-map`: a bar you've been to with no photos: the map takes the top.
/// - `place-new`: a place nobody has been to, not saved.
/// - `place-unknown`: only a name is known: its color and glyph take the top.
/// - `place-venue`: a bar with a page of its own (invented: Juniper Room), two friends' nights there.
/// Each also as `-dark`.
enum PlaceShots {
    static let screens = ["place-photos", "place-map", "place-new", "place-unknown", "place-venue"].flatMap { [$0, $0 + "-dark"] }

    static func place(_ screen: String) -> PlaceRef {
        switch screen.replacingOccurrences(of: "-dark", with: "") {
        case "place-photos":
            return PlaceRef(name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036, area: "West Village")
        case "place-map":
            return PlaceRef(name: "Employees Only", latitude: 40.7337, longitude: -74.0060, area: "West Village")
        case "place-new":
            return PlaceRef(name: "Union Pool", latitude: 40.7149, longitude: -73.9514)
        case "place-venue":
            return juniper.placeRef
        default:
            return PlaceRef(name: "Ray's")
        }
    }

    /// Invented, like its example.com links. Its logo and photos are drawn here: never a real bar's.
    static let juniper = VenueInfo(
        id: "shot-venue", name: "Juniper Room", latitude: 40.7352, longitude: -74.0021, logoPath: "logo",
        photoPaths: ["1", "2", "3", "4", "5"],
        hours: ["Mon to Thu, 5 PM to 1 AM", "Fri and Sat, 5 PM to 2 AM", "Sun, 4 PM to midnight"],
        website: "https://example.com", booking: "https://example.com/book", instagram: "example")

    @MainActor
    static func venues() -> VenueStore {
        let store = VenueStore()
        store.fetch = { [juniper] }
        store.fetchPairs = { _ in
            [PopularSpotRow(name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036),
             PopularSpotRow(name: "Smalls", latitude: 40.7343, longitude: -74.0027)]
        }
        store.sign = { paths in
            Dictionary(uniqueKeysWithValues: paths.map { ($0, $0 == "logo" ? logoFile : photoFile($0)) })
        }
        return store
    }

    /// Lamps over a bar, in outline.
    private static func photoFile(_ name: String) -> String {
        drawn("shot-juniper-\(name).png", CGSize(width: 780, height: 640)) { ctx, size in
            UIColor(red: 0.12, green: 0.17, blue: 0.15, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for i in 0..<4 {
                let x = CGFloat(120 + 180 * i), y = CGFloat(130 + 24 * ((i + (Int(name) ?? 0)) % 3))
                UIColor(red: 0.96, green: 0.79, blue: 0.5, alpha: 0.16).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: x - 78, y: y - 78, width: 156, height: 156))
                UIColor(red: 0.98, green: 0.86, blue: 0.62, alpha: 1).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: x - 20, y: y - 20, width: 40, height: 40))
                ctx.fill(CGRect(x: x - 1, y: 0, width: 2, height: y - 20))
            }
            UIColor(red: 0.33, green: 0.23, blue: 0.17, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 450, width: size.width, height: 190))
        }
    }

    private static func drawn(_ file: String, _ size: CGSize,
                              _ draw: (UIGraphicsImageRendererContext, CGSize) -> Void) -> String {
        let image = UIGraphicsImageRenderer(size: size).image { draw($0, size) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(file)
        try? image.pngData()?.write(to: url)
        return url.absoluteString
    }

    /// "J" on a dark square.
    private static var logoFile: String {
        drawn("shot-juniper-logo.png", CGSize(width: 156, height: 156)) { ctx, full in
            let side = full.width
            UIColor(red: 0.13, green: 0.2, blue: 0.17, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let letter = NSAttributedString(string: "J", attributes: [
                .font: UIFont(name: "Georgia-Italic", size: 96) ?? .systemFont(ofSize: 96),
                .foregroundColor: UIColor(red: 0.93, green: 0.9, blue: 0.82, alpha: 1)])
            let size = letter.size()
            letter.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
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

    /// Only on `place-venue`: the other screens' nights are all at real places.
    private static let juniperNights: [PlaceNight] = [
        friend("shot-j1", "Ava", "One round, then Smalls", "2026-12-12",
               [("Juniper Room", 40.7352, -74.0021), ("Smalls", 40.7343, -74.0027)]),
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
    static func store(friends: Bool = true, venue: Bool = false) -> PlaceNightsStore {
        let store = PlaceNightsStore()
        let nights = venue ? juniperNights : friends ? friendNights : []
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
    @StateObject private var store: PlaceNightsStore
    @StateObject private var venues = PlaceShots.venues()
    @StateObject private var saved = PlaceShots.saved(PlaceShots.savedRows.filter { $0.placeName == "Bar Pisellino" })
    @StateObject private var lists = ListsShots.userLists(places: [])
    @State private var ready = false

    @MainActor
    init(name: String) {
        self.name = name
        _store = StateObject(wrappedValue: PlaceShots.store(venue: name.hasPrefix("place-venue")))
    }

    var body: some View {
        Group {
            if ready {
                PlaceSheet(place: PlaceShots.place(name), model: model, isPresented: .constant(true),
                           wantToTry: saved, lists: lists, placeNights: store, venues: venues)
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
