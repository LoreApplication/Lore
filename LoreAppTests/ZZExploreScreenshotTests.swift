import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of Explore v1 (#239) and Activity for #202: the map with your
/// people's routes, a route picked, the empty map's Picks, the sheet at half, search before and
/// after typing, and Activity, each in light, dark, XL and XL dark (Explore is always dark, so its
/// light frames show it in a light-mode app). PNGs go to `Screens/` as
/// `<screen>-<light|dark|xl|xl-dark>.png`. Made-up people and nights (mockups/EXAMPLES.md);
/// nothing goes over the network except Apple's map tiles.
@MainActor
final class ZZExploreScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private typealias Variant = (style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)
    /// Explore fills one phone screen at any text size; Activity scrolls, so its XL is taller.
    private let mapVariants: [Variant] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852),
        (.light, .accessibility3, "xl", 852), (.dark, .accessibility3, "xl-dark", 852),
    ]
    private let listVariants: [Variant] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852),
        (.light, .accessibility3, "xl", 1800), (.dark, .accessibility3, "xl-dark", 1800),
    ]

    /// Sunday Dec 13 2026, 9 PM in New York: "This weekend" is Fri–Sun Dec 11–13.
    private let now: Date = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 21))!
    }()

    func testExploreAndActivityScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)

        try snap("explore-map", settle: 5) { self.explore(friends: true) }
        try snap("explore-route", settle: 5) { self.explore(friends: true, selected: "friend:n-karaoke") }
        try snap("explore-half", settle: 4) { self.explore(friends: true, detent: .half) }
        try snap("explore-cold", settle: 5) { self.explore(friends: false, firstRun: true) }
        // v2 (#240's live data, once its thresholds are met): heat, a crowd route, trends.
        try snap("explore-v2", settle: 5) { self.explore(friends: true, modules: self.v2, detent: .half) }
        try snap("explore-crowd", settle: 5) {
            self.explore(friends: true, modules: self.v2, selected: "crowd:0:Lilia|Union Pool|Westlight")
        }
        try snap("explore-pick", settle: 5) { self.explore(friends: false, selectFirstPick: true) }
        try snap("explore-search", settle: 2) {
            self.explore(friends: true, search: PeopleSearchFixture(recent: self.recent, suggestions: self.suggestions))
        }
        try snap("explore-search-typed", settle: 2) {
            self.explore(friends: true, search: PeopleSearchFixture(query: "okafor", results: self.okafors,
                                                                    following: ["u-sam"]))
        }
        try snap("activity", settle: 1.5, variants: listVariants) { self.activity(self.activityEvents) }
        try snap("activity-empty", settle: 1, variants: listVariants) { self.activity([]) }
    }

    // MARK: Screens

    private func explore(friends: Bool, modules: ExploreServerModules = .none, selected: String? = nil,
                         selectFirstPick: Bool = false,
                         detent: ExploreDetent = .peek, search: PeopleSearchFixture? = nil,
                         firstRun: Bool = false) -> some View {
        let app = AppModel()
        app.db = rileyNights
        let model = ExploreModel(friendRoutes: friends ? friendRoutes : [], window: friends ? .weekend : .tonight,
                                 modules: modules)
        model.now = { self.now }
        var pick: String? = nil
        if selectFirstPick {
            pick = model.picks(near: nil).first?.id
        }
        return withTabBar(.explore) {
            ExploreView(model: app, explore: model, loads: false, selected: selected ?? pick, detent: detent,
                        search: search, firstRunNote: firstRun)
        }
        .environment(\.nightScoresVisible, true)
    }

    private func activity(_ events: [ActivityEvent]) -> some View {
        let app = AppModel()
        app.db = rileyNights
        return withTabBar(.activity, dot: false) {
            ActivityView(model: app, activity: ActivityModel(events: events), loads: false, now: { self.now })
        }
    }

    private func withTabBar<V: View>(_ tab: AppTab, dot: Bool = true, @ViewBuilder _ content: () -> V) -> some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                content()
                // Explore turns the whole window dark (preferredColorScheme), tab bar included.
                if tab == .explore {
                    TabBarView(tab: tab, onTab: { _ in }, onAdd: {}, activityDot: dot, fiveSlots: true)
                        .environment(\.colorScheme, .dark)
                } else {
                    TabBarView(tab: tab, onTab: { _ in }, onAdd: {}, activityDot: dot, fiveSlots: true)
                }
            }
        }
    }

    // MARK: Made-up data (mockups/EXAMPLES.md)

    private func stop(_ name: String, _ order: Int, _ lat: Double, _ lng: Double, _ minutes: Int? = nil) -> ExploreStopInput {
        ExploreStopInput(name: name, sortOrder: order, timeMinutes: minutes, latitude: lat, longitude: lng)
    }

    private var friendRoutes: [ExploreRoute] {
        [
            ExploreRouteBuilder.route(
                id: "friend:n-karaoke", kind: .friend, nightId: "n-karaoke", ownerId: "u-sam", ownerUsername: "samokafor",
                ownerDisplayName: "Sam Okafor", title: "Karaoke for Kemi", score: 9.2, nightDate: "2026-12-12",
                withLine: "Kemi",
                stops: [stop("Noodle Bar", 0, 40.7290, -73.9846, 19 * 60), stop("Sing Sing", 1, 40.7262, -73.9838, 22 * 60),
                        stop("Veselka", 2, 40.7290, -73.9871, 60)]),
            ExploreRouteBuilder.route(
                id: "friend:n-oysters", kind: .friend, nightId: "n-oysters", ownerId: "u-nia", ownerUsername: "niabrooks",
                ownerDisplayName: "Nia Brooks", title: "Oysters, then a secret disco", score: 8.9, nightDate: "2026-12-11",
                stops: [stop("Maison Premiere", 0, 40.7143, -73.9614), stop("Union Pool", 1, 40.7151, -73.9516),
                        stop("Westlight", 2, 40.7221, -73.9573)]),
            ExploreRouteBuilder.route(
                id: "friend:n-jazz", kind: .friend, nightId: "n-jazz", ownerId: "u-jess", ownerUsername: "jessr",
                ownerDisplayName: "Jess Rivera", title: "Jazz at midnight, pizza at 3", score: 9.0, nightDate: "2026-12-13",
                stops: [stop("Smalls", 0, 40.7346, -74.0027), stop("Joe's Pizza", 1, 40.7305, -74.0021)]),
        ].compactMap { $0 }
    }

    private var v2: ExploreServerModules {
        func c(_ lat: Double, _ lng: Double) -> ExploreCoordinate { ExploreCoordinate(latitude: lat, longitude: lng) }
        return ExploreServerModules(
            hotPlaces: [.init(name: "Westlight", coordinate: c(40.722, -73.957), area: "Brooklyn"),
                        .init(name: "Maison Premiere", coordinate: c(40.714, -73.961), area: "Brooklyn"),
                        .init(name: "Bar Pisellino", coordinate: c(40.733, -74.003), area: "New York")],
            heat: [.init(coordinate: c(40.718, -73.957), strength: 3), .init(coordinate: c(40.722, -73.955), strength: 2),
                   .init(coordinate: c(40.714, -73.961), strength: 2), .init(coordinate: c(40.726, -73.985), strength: 1),
                   .init(coordinate: c(40.733, -74.003), strength: 1)],
            crowdRoutes: [.init(stops: [ExploreStop(name: "Lilia", coordinate: c(40.718, -73.952)),
                                        ExploreStop(name: "Union Pool", coordinate: c(40.715, -73.952)),
                                        ExploreStop(name: "Westlight", coordinate: c(40.722, -73.957))],
                                bucket: "10+", title: "Dinner, a bar, then another bar")],
            trends: ["Clubs are up this week", "Brooklyn is up this month"])
    }

    private var rileyNights: AppDatabase {
        var db = AppDatabase()
        db.evenings["e1"] = Evening(id: "e1", title: "Wrong bar, best night", person: "Sam", date: "2026-12-05",
                                    stopIds: ["v1", "v2"])
        db.evenings["e2"] = Evening(id: "e2", title: "Last call at Smalls", person: "Maya", date: "2026-11-28",
                                    stopIds: ["v3", "v4"])
        db.items["v1"] = Venue(id: "v1", name: "Bar Pisellino", category: .drinks, eveningId: "e1", area: "West Village",
                               timeMinutes: 21 * 60, latitude: 40.7330, longitude: -74.0034)
        db.items["v2"] = Venue(id: "v2", name: "Employees Only", category: .drinks, eveningId: "e1", area: "West Village",
                               timeMinutes: 23 * 60, latitude: 40.7334, longitude: -74.0061)
        db.items["v3"] = Venue(id: "v3", name: "Balthazar", category: .dinner, eveningId: "e2", area: "SoHo",
                               timeMinutes: 19 * 60, latitude: 40.7226, longitude: -73.9981)
        db.items["v4"] = Venue(id: "v4", name: "Smalls", category: .activity, eveningId: "e2", area: "West Village",
                               timeMinutes: 23 * 60 + 30, latitude: 40.7346, longitude: -74.0027)
        db.eveningRank = ["e1", "e2"]
        db.catRanks[.drinks] = ["v1", "v2"]
        db.catRanks[.dinner] = ["v3"]
        db.catRanks[.activity] = ["v4"]
        return db
    }

    private var recent: [RecentSearch] {
        [.person(id: "u-sam", username: "samokafor", displayName: "Sam Okafor", avatarURL: nil),
         .query("rooftop"),
         .place(name: "Bar Pisellino", meta: "Place · West Village", latitude: 40.7330, longitude: -74.0034)]
    }

    private var suggestions: [SearchPerson] {
        [SearchPerson(id: "u-samira", username: "samira.h", displayName: "Samira Haddad", reason: "4 mutual friends"),
         SearchPerson(id: "u-dev", username: "devp", displayName: "Dev Patel", reason: "Out with Sam and Jess 2×"),
         SearchPerson(id: "u-kemi", username: "kemi", displayName: "Kemi Adeyemi",
                      reason: "Tagged you on Oysters, then a secret disco"),
         SearchPerson(id: "u-maya", username: "mayachen", displayName: "Maya Chen", reason: "1 mutual friend")]
    }

    private var okafors: [SearchPerson] {
        [SearchPerson(id: "u-sam", username: "samokafor", displayName: "Sam Okafor"),
         SearchPerson(id: "u-jbot", username: "jbot", displayName: "Jérémy Okafor")]
    }

    private var activityEvents: [ActivityEvent] {
        func e(_ id: String, _ kind: ActivityEvent.Kind, _ minutesAgo: Double, _ actor: String, _ name: String,
               night: String? = nil, title: String? = nil, detail: String? = nil) -> ActivityEvent {
            ActivityEvent(id: id, kind: kind, createdAt: now.addingTimeInterval(-minutesAgo * 60), actorId: actor,
                          actorUsername: actor, actorDisplayName: name, nightId: night, nightTitle: title, detail: detail)
        }
        return [
            e("fr1", .followRequest, 30, "u-jordan", "Jordan Reyes-Castillo"),
            e("fr2", .followRequest, 90, "u-samira", "Samira Haddad"),
            e("fr3", .followRequest, 200, "u-dev", "Dev Patel"),
            e("tag1", .tag, 120, "u-sam", "Sam Okafor", night: "n-karaoke", title: "Karaoke for Kemi"),
            e("l1", .like, 300, "u-nia", "Nia Brooks", night: "e1", title: "Birthday that ended on a ferry"),
            e("l2", .like, 320, "u-jess", "Jess Rivera", night: "e1", title: "Birthday that ended on a ferry"),
            e("l3", .like, 340, "u-kemi", "Kemi Adeyemi", night: "e1", title: "Birthday that ended on a ferry"),
            e("l4", .like, 360, "u-maya", "Maya Chen", night: "e1", title: "Birthday that ended on a ferry"),
            e("c1", .comment, 380, "u-jess", "Jess Rivera", night: "e1", title: "Birthday that ended on a ferry",
              detail: "the ferry was the move"),
            e("p1", .photos, 480, "u-kemi", "Kemi Adeyemi", night: "n-karaoke", title: "Karaoke for Kemi", detail: "4"),
            e("n1", .nudge, 60 * 26, "u-maya", "Maya Chen", night: "e2", title: "Rooftop till sunrise"),
            e("s1", .stop, 60 * 40, "u-dev", "Dev Patel", night: "e2", title: "Rooftop till sunrise", detail: "Westlight"),
            e("f1", .follower, 60 * 50, "u-devp2", "Dev Patel"),
        ]
    }

    // MARK: Drawing (as ZZAllOpenScreenshotTests)

    private func snap<V: View>(_ name: String, settle: TimeInterval, variants: [Variant]? = nil,
                               _ make: () -> V) throws {
        for v in variants ?? mapVariants {
            let view = make()
                .environment(\.dynamicTypeSize, v.size)
                .environment(\.colorScheme, v.style == .dark ? .dark : .light)
            let host = UIHostingController(rootView: AnyView(view))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: v.height)
            window.overrideUserInterfaceStyle = v.style
            if v.size.isAccessibilitySize {
                window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            }
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(settle))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            host.dismiss(animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            window.isHidden = true
            window.rootViewController = nil
            let file = "\(name)-\(v.label).png"
            let png = try XCTUnwrap(image.pngData(), file)
            try png.write(to: Self.outDir.appendingPathComponent(file))
            let attachment = XCTAttachment(image: image)
            attachment.name = file
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
