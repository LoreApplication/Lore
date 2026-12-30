#if DEBUG
import SwiftUI
import UIKit
import LoreCore

// Debug builds only: the profile redesign's screens for PR screenshots, one per mockup, opened
// with `-LoreShotScreen <name>` like the rest of `ScreenshotHarness`. Made-up people and places,
// drawn placeholder photos (written to a temporary folder), and no network calls.
//
// - `profile-own-top`: Riley Park's Profile (round 3): "lore." and the gear (two follow
//   requests: its dot), avatar, name, "24 nights · N people · 5 badges", Your #1 night as its
//   card, Your people, Your nights.
// - `profile-own-top-dark`: the same in dark mode.
// - `profile-own-cover`: `profile-own-top` with the #1 night's cover set to its second photo
//   (Bar Pisellino), so the hero shows that photo, not the first one added.
// - `profile-own-scrolled`: scrolled down Your nights to #5 (Your people above it).
// - `profile-own-spots`: the Spots tab.
// - `profile-own-stats`: the Stats tab.
// - `profile-empty-own`: Dana Kim, a new account: the empty #1 frame and Get started.
// - `profile-friend`: Sam Okafor's profile: Following, Sam's #1 night as its card.
// - `profile-friend-scrolled`: the same, scrolled to "You & Sam" and Sam's nights.
// - `profile-friend-private`: Jordan Reyes-Castillo, private and not followed.
// - `profile-empty-friend`: Lee Tran, followed, with no nights yet.
// - `profile-avatar-viewer`: Riley's avatar tapped: their photo full screen, with Change photo
//   and Edit profile along the bottom.
// - `profile-avatar-viewer-friend`: Sam's avatar tapped on his profile: his photo full screen,
//   to look at only.
//
// "Try this night" and Settings (`ProfileShots.tryScreens`):
// - `night-menu`: a friend's feed card with its ••• open: Try this night, Share, Report, Block.
//   simctl can't open a menu, so the open menu is drawn from the same item list the real one uses.
// - `night-menu-own`: a long press on one of your nights: Try this night, Share, Edit night, Re-rank.
// - `try-route-card`: the route card that goes with the link (the preview Messages shows).
// - `settings-privacy`: Settings, at its Privacy row.
// - `hidden-people`: Hidden from your people with two people hidden, each with Unhide.

enum ProfileShots {
    // Spots and Stats are hidden on the simplified Profile (`ProfileFlags.showsTabs`), so
    // `profile-own-spots` and `profile-own-stats` are left out while it's off.
    static let screens: [String] = ["profile-own-top", "profile-own-top-dark", "profile-own-cover", "profile-own-scrolled"]
        + (ProfileFlags.showsTabs ? ["profile-own-spots", "profile-own-stats"] : [])
        + ["profile-empty-own", "profile-friend", "profile-friend-scrolled", "profile-friend-private",
           "profile-empty-friend", "profile-avatar-viewer", "profile-avatar-viewer-friend"]

    /// "Try this night" and the Settings row (see the list at the top of the file).
    static let tryScreens = ["night-menu", "night-menu-own", "try-route-card", "settings-privacy", "hidden-people"]

    static let rileyId = "0de00000-0000-4000-8000-0000000000c1"
    // Sam, Jess, Nia and Maya have the ids the Activity and search screens use, so each has one
    // face colour on every screenshot.
    static let samId = "0de00000-0000-4000-8000-0000000000b1"
    static let jessId = "0de00000-0000-4000-8000-0000000000b3"
    static let niaId = "0de00000-0000-4000-8000-0000000000d5"
    static let mayaId = "0de00000-0000-4000-8000-0000000000d3"
    static let jordanId = "0de00000-0000-4000-8000-0000000000c3"
    static let leeId = "0de00000-0000-4000-8000-0000000000c4"

    // MARK: Photos

    /// Placeholder night photos: warm bokeh on a dark ground, written once as JPEGs so the app
    /// loads them through its usual image path (file URLs, no network).
    static let photos: [String: String] = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lore-profile-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let looks: [(String, CGFloat, CGFloat)] = [
            ("dante", 0.08, 0.10), ("tacos", 0.07, 0.30), ("lucien", 0.95, 0.55), ("karaoke", 0.83, 0.20),
            ("neon", 0.88, 0.75), ("roof", 0.02, 0.45), ("lucia", 0.06, 0.62), ("pisellino", 0.12, 0.85),
        ]
        var out: [String: String] = [:]
        for (i, look) in looks.enumerated() {
            let url = dir.appendingPathComponent("\(look.0).jpg")
            if !FileManager.default.fileExists(atPath: url.path),
               let data = bokeh(hue: look.1, seed: look.2, index: i).jpegData(compressionQuality: 0.85) {
                try? data.write(to: url)
            }
            out[look.0] = url.absoluteString
        }
        return out
    }()

    /// Placeholder profile photos: a head-and-shoulders silhouette on a warm gradient, written
    /// once as JPEGs like `photos`.
    static let avatars: [String: String] = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lore-profile-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [String: String] = [:]
        for (name, hue) in [("riley", CGFloat(0.97)), ("sam", CGFloat(0.58))] {
            let url = dir.appendingPathComponent("avatar-\(name).jpg")
            if !FileManager.default.fileExists(atPath: url.path),
               let data = portrait(hue: hue).jpegData(compressionQuality: 0.85) {
                try? data.write(to: url)
            }
            out[name] = url.absoluteString
        }
        return out
    }()

    private static func portrait(hue: CGFloat) -> UIImage {
        let size = CGSize(width: 800, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [UIColor(hue: hue, saturation: 0.45, brightness: 0.85, alpha: 1).cgColor,
                          UIColor(hue: hue, saturation: 0.7, brightness: 0.35, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 800), options: [])
            }
            cg.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
            cg.fillEllipse(in: CGRect(x: 270, y: 170, width: 260, height: 260))
            cg.fillEllipse(in: CGRect(x: 150, y: 470, width: 500, height: 460))
        }
    }

    private static func bokeh(hue: CGFloat, seed: CGFloat, index: Int) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [UIColor(hue: hue, saturation: 0.7, brightness: 0.35, alpha: 1).cgColor,
                          UIColor(hue: hue, saturation: 0.8, brightness: 0.08, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawRadialGradient(gradient, startCenter: CGPoint(x: 300, y: 260), startRadius: 0,
                                      endCenter: CGPoint(x: 300, y: 300), endRadius: 460, options: [])
            }
            var state = UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
            func next() -> CGFloat {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(state >> 40) / CGFloat(1 << 24)
            }
            for _ in 0..<70 {
                let r = 10 + next() * 46
                let rect = CGRect(x: next() * 600 - r, y: next() * 600 - r, width: r * 2, height: r * 2)
                let h = (hue + (next() - 0.5) * 0.12 + seed * 0.05).truncatingRemainder(dividingBy: 1)
                cg.setFillColor(UIColor(hue: h < 0 ? h + 1 : h, saturation: 0.55, brightness: 0.95,
                                        alpha: 0.10 + next() * 0.35).cgColor)
                cg.fillEllipse(in: rect)
            }
        }
    }

    // MARK: Riley's library

    private struct ShotNight {
        let id: String
        let title: String
        let person: String
        let date: String
        let bucket: Bucket
        let stops: [(name: String, cat: Category, area: String, time: Int?, star: Bool)]
        var photos: [String] = []
        var likes = 0
        var comments = 0
        var tagsSam = false
        var tagsJordan = false
    }

    private static let rileyNights: [ShotNight] = {
        var nights: [ShotNight] = [
            ShotNight(id: "n1", title: "WV Holiday Bar Crawl", person: "Sam, Maya", date: "2026-12-12", bucket: .loved,
                      stops: [("Dante", .drinks, "West Village", 21 * 60 + 15, true),
                              ("Bar Pisellino", .drinks, "West Village", 22 * 60 + 45, false),
                              ("Employees Only", .drinks, "West Village", 15, false)],
                      photos: ["dante", "pisellino", "lucien"], likes: 21, comments: 4, tagsSam: true),
            ShotNight(id: "n2", title: "Birthday at Bar Lucia", person: "Jess, Theo +3", date: "2026-11-20", bucket: .loved,
                      stops: [("Bar Lucia", .drinks, "East Village", 19 * 60 + 30, false),
                              ("Bar Pisellino", .drinks, "West Village", nil, true)],
                      photos: ["lucia", "pisellino", "karaoke", "neon", "roof", "dante"], likes: 6, comments: 0),
            ShotNight(id: "n3", title: "Wildair and a nightcap", person: "Nia", date: "2026-10-30", bucket: .loved,
                      stops: [("Wildair", .dinner, "Lower East Side", 19 * 60, true),
                              ("Attaboy", .drinks, "Lower East Side", nil, false)],
                      photos: ["roof", "lucien"], likes: 9, comments: 2),
            ShotNight(id: "n4", title: "Jazz at Smalls", person: "Theo", date: "2026-10-09", bucket: .loved,
                      stops: [("Smalls", .activity, "West Village", 21 * 60, true)],
                      photos: ["neon"], likes: 6, comments: 0),
            ShotNight(id: "n5", title: "Karaoke till close", person: "Sam, Jess", date: "2026-09-25", bucket: .loved,
                      stops: [("Dante", .drinks, "West Village", 22 * 60, false),
                              ("Insa", .club, "Gowanus", nil, true)],
                      photos: ["karaoke", "neon", "lucien"], likes: 14, comments: 6, tagsSam: true, tagsJordan: true),
            ShotNight(id: "n6", title: "Pizza on the stoop", person: "", date: "2026-09-13", bucket: .fine,
                      stops: [("Joe's Pizza", .dinner, "Greenwich Village", 20 * 60, false)], likes: 2),
            ShotNight(id: "n7", title: "Late one after work", person: "Nia", date: "2026-12-10", bucket: .fine,
                      stops: [("Dante", .drinks, "West Village", 21 * 60 + 40, false),
                              ("Los Tacos No. 1", .dinner, "Chelsea Market", nil, false)],
                      photos: ["neon"], likes: 3, comments: 1),
            // With the nights above: a night out in each of the last five weeks ("5-week streak"),
            // and Sam on three weekends in a row (Nov 28, Dec 5, Dec 12), as on Sam's profile.
            ShotNight(id: "n8", title: "Noodles and neon", person: "Sam", date: "2026-12-05", bucket: .loved,
                      stops: [("Nom Wah", .dinner, "Chinatown", 20 * 60, false),
                              ("Insa", .club, "Gowanus", 22 * 60 + 30, true)],
                      photos: ["karaoke", "neon"], likes: 8, comments: 1, tagsSam: true),
            ShotNight(id: "n9", title: "Leftovers, then Le Bain", person: "Sam", date: "2026-11-28", bucket: .loved,
                      stops: [("Le Bain", .club, "Meatpacking", 23 * 60, false)], likes: 5, tagsSam: true),
            ShotNight(id: "n10", title: "Rooftop in coats", person: "Nia", date: "2026-11-13", bucket: .loved,
                      stops: [("Westlight", .drinks, "Williamsburg", 19 * 60, false)], photos: ["roof"], likes: 4),
        ]
        let fillerPlaces: [(String, Category, String)] = [
            ("Bar Pisellino", .drinks, "West Village"), ("Via Carota", .dinner, "West Village"),
            ("Death & Co", .drinks, "East Village"), ("Nowon", .dinner, "East Village"),
            ("Le Bain", .club, "Meatpacking"), ("Comedy Cellar", .activity, "Greenwich Village"),
        ]
        for i in 11...24 {
            let place = fillerPlaces[i % fillerPlaces.count]
            let month = 3 + (i % 6)
            nights.append(ShotNight(id: "n\(i)", title: "Night out \(i)", person: i % 3 == 0 ? "Sam" : "",
                                    date: String(format: "2026-%02d-%02d", month, 1 + (i * 3) % 27),
                                    bucket: i < 16 ? .loved : (i < 23 ? .fine : .meh),
                                    stops: [(place.0, place.1, place.2, 20 * 60, false)], likes: i % 5))
        }
        return nights
    }()

    static var rileyDatabase: AppDatabase {
        var db = emptyDatabase()
        let sam = SBFriend(id: samId, username: "samokafor", displayName: "Sam Okafor", avatarUrl: nil)
        let jordan = SBFriend(id: jordanId, username: "jordan_r", displayName: "Jordan Reyes-Castillo", avatarUrl: nil)
        // Ranked best first in this order, so the #1 is "WV Holiday Bar Crawl".
        let order = ["n1", "n2", "n3", "n4", "n5"] + (8...15).map { "n\($0)" } + ["n6", "n7"]
            + (16...24).map { "n\($0)" }
        for night in rileyNights {
            var stopIds: [String] = []
            for (i, stop) in night.stops.enumerated() {
                let vid = "\(night.id)-v\(i)"
                db.items[vid] = Venue(id: vid, name: stop.name, category: stop.cat, eveningId: night.id,
                                      bucket: night.bucket, area: stop.area, timeMinutes: stop.time)
                db.catRanks[stop.cat, default: []].append(vid)
                if stop.star { db.highlights.insert(vid) }
                stopIds.append(vid)
            }
            db.evenings[night.id] = Evening(id: night.id, title: night.title, person: night.person,
                                            date: night.date, stopIds: stopIds)
            db.eveningBucket[night.id] = night.bucket
            var tags: [NightTag] = []
            if night.tagsSam { tags.append(NightTag(friend: sam, stopId: nil)) }
            if night.tagsJordan { tags.append(NightTag(friend: jordan, stopId: nil)) }
            if !tags.isEmpty { db.nightTags[night.id] = tags }
        }
        db.eveningRank = order.filter { db.evenings[$0] != nil }
        return db
    }

    static var rileyFixture: ProfileFixture {
        var photos: [String: [String]] = [:]
        var social: [String: NightSocialCounts] = [:]
        for night in rileyNights {
            photos[night.id] = night.photos.compactMap { ProfileShots.photos[$0] }
            social[night.id] = NightSocialCounts(likes: night.likes, comments: night.comments)
        }
        return ProfileFixture(
            displayName: "Riley Park", username: "rileypark", bio: "Tacos, jazz, and one more stop.",
            tasteTags: ["Cocktail bars", "Live music", "Late-night eats"],
            badges: [
                BadgeProgress(kind: .explorer, value: 22, tier: .gold, nextThreshold: 40),
                BadgeProgress(kind: .regular, value: 18, tier: .silver, nextThreshold: 40),
                BadgeProgress(kind: .critic, value: 61, tier: .silver, nextThreshold: 75),
                BadgeProgress(kind: .bigNight, value: 5, tier: .silver, nextThreshold: 10),
                BadgeProgress(kind: .onARoll, value: 5, tier: .silver, nextThreshold: 10),
            ],
            followingCount: 6, photosByNight: photos, social: social,
            nightCount: 24, spotCount: 61, currentStreak: 5)
    }

    static let danaFixture = ProfileFixture(displayName: "Dana Kim", username: "danakim",
                                            followingCount: 0, showsGetStarted: true)

    // MARK: Friends

    private static func profile(_ id: String, _ username: String, _ name: String, bio: String? = nil,
                                tags: [String] = [], isPrivate: Bool = false, following: Bool,
                                avatarURL: String? = nil) -> SBFriendProfile {
        let json: [String: Any] = [
            "id": id, "username": username, "display_name": name, "bio": bio.map { $0 as Any } ?? NSNull(),
            "taste_tags": tags, "is_private": isPrivate, "i_follow": following,
            "i_requested": false, "requested_me": false,
            "avatar_url": avatarURL.map { $0 as Any } ?? NSNull(),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return try! JSONDecoder().decode(SBFriendProfile.self, from: data)
    }

    private static func serverNight(_ id: String, owner: String, title: String, person: String, date: String,
                                    score: Double, stops: [(String, String, String, Int?, Bool, String?)],
                                    photos: [String] = [], tagsRiley: Bool = false) -> SBNight {
        var json: [String: Any] = [
            "id": id, "user_id": owner, "title": title, "person": person, "date": date, "score": score,
            "created_at": "\(date)T23:00:00Z",
            "users": ["username": "samokafor", "avatar_url": NSNull()],
            "stops": stops.enumerated().map { (i, s) -> [String: Any] in
                var row: [String: Any] = ["id": "\(id)-s\(i)", "name": s.0, "category": s.1, "area": s.2,
                                          "highlight": s.4, "sort_order": i]
                if let time = s.3 { row["time_minutes"] = time }
                if let bucket = s.5 { row["bucket"] = bucket }
                return row
            },
            "night_photos": photos.compactMap { ProfileShots.photos[$0] }.map { ["url": $0] },
        ]
        if tagsRiley {
            json["night_tags"] = [["tagged_user_id": rileyId, "tagged": ["username": "rileypark", "avatar_url": NSNull()]]]
        }
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return try! JSONDecoder().decode(SBNight.self, from: data)
    }

    static var samFixture: FriendProfileFixture {
        var nights: [SBNight] = [
            serverNight("0de00000-0000-4000-8000-00000000d001", owner: samId, title: "Ade's 30th on the roof",
                        person: "Ade, Kemi +4", date: "2026-11-14", score: 9.6,
                        stops: [("Westlight", "Drinks", "Williamsburg", 19 * 60, true, "loved"),
                                ("Lilia", "Dinner", "Williamsburg", nil, false, "loved"),
                                ("Black Flamingo", "Club", "Williamsburg", nil, false, "loved")],
                        photos: ["roof", "neon", "karaoke"]),
            serverNight("0de00000-0000-4000-8000-00000000d002", owner: samId, title: "Noodles and neon",
                        person: "Riley", date: "2026-12-05", score: 9.2,
                        stops: [("Nom Wah", "Dinner", "Chinatown", 20 * 60, false, "loved"),
                                ("Insa", "Club", "Gowanus", nil, true, "loved")],
                        photos: ["karaoke", "neon"], tagsRiley: true),
            serverNight("0de00000-0000-4000-8000-00000000d003", owner: samId, title: "WV Holiday Bar Crawl",
                        person: "Riley, Maya", date: "2026-12-12", score: 9.0,
                        stops: [("Dante", "Drinks", "West Village", 21 * 60 + 15, true, "loved"),
                                ("Bar Pisellino", "Drinks", "West Village", 22 * 60 + 45, false, "loved"),
                                ("Employees Only", "Drinks", "West Village", 15, false, "fine")],
                        photos: ["pisellino", "dante"], tagsRiley: true),
            serverNight("0de00000-0000-4000-8000-00000000d004", owner: samId, title: "Smalls, then pizza",
                        person: "", date: "2026-10-17", score: 8.4,
                        stops: [("Smalls", "Activity", "West Village", 21 * 60, true, "loved"),
                                ("Joe's Pizza", "Dinner", "Greenwich Village", nil, false, "fine")],
                        photos: ["neon"]),
            // The third weekend in a row with Riley ("You and Sam · 3 weekends in a row").
            serverNight("0de00000-0000-4000-8000-00000000d005", owner: samId, title: "Leftovers, then Le Bain",
                        person: "Riley", date: "2026-11-28", score: 8.3,
                        stops: [("Le Bain", "Club", "Meatpacking", 23 * 60, false, "loved")],
                        tagsRiley: true),
        ]
        for i in 6...12 {
            nights.append(serverNight(String(format: "0de00000-0000-4000-8000-00000000d%03d", i), owner: samId,
                                      title: "Night out \(i)", person: "", date: String(format: "2026-0%d-1%d", 1 + i % 8, i % 9),
                                      score: 8.2 - Double(i) * 0.3,
                                      stops: [("Spot \(i)", "Drinks", "Brooklyn", 21 * 60, false, nil)]))
        }
        return FriendProfileFixture(profile: profile(samId, "samokafor", "Sam Okafor", following: true), nights: nights)
    }

    /// Sam with a profile photo, for `profile-avatar-viewer-friend`.
    static var samWithPhotoFixture: FriendProfileFixture {
        let sam = samFixture
        return FriendProfileFixture(profile: profile(samId, "samokafor", "Sam Okafor", following: true,
                                                     avatarURL: avatars["sam"]),
                                    nights: sam.nights, moreToLoad: sam.moreToLoad)
    }

    static let jordanFixture = FriendProfileFixture(profile: profile(
        jordanId, "jordan_r", "Jordan Reyes-Castillo",
        bio: "Natural wine, late dinners, and any karaoke bar that stays open past two.",
        tags: ["Wine bars", "Karaoke", "Late dinners"], isPrivate: true, following: false))

    static let leeFixture = FriendProfileFixture(profile: profile(leeId, "leetran", "Lee Tran", following: true))
}

/// The `cover-pager` screens: Riley's #1 night ("WV Holiday Bar Crawl") in the full-screen pager,
/// as its owner sees it. No photo is chosen, so the first one is the cover.
struct CoverPagerShot: View {
    let startIndex: Int

    var body: some View {
        let urls = ["dante", "pisellino", "lucien"].compactMap { ProfileShots.photos[$0] }
        let refs = urls.enumerated().map { i, url in
            NightPhotoRef(id: String(format: "0de00000-0000-4000-8000-0000000000f%d", i), url: url)
        }
        PhotoPagerView(urls: urls, startIndex: startIndex,
                       cover: NightCoverControl(nightId: "0de00000-0000-4000-8000-00000000e001",
                                                viewerId: ProfileShots.rileyId, ownerId: ProfileShots.rileyId,
                                                photos: refs, starredStopIds: []))
    }
}

/// The `feed-cards` screen: the app header, then the feed's cards, as the feed lays them
/// out. Nothing loads; likes and comments aren't sent anywhere.
struct FeedCardsShot: View {
    @State var posts: [FeedPost]
    /// Profile v2 (nav v2): the Activity bell's unread dot (`nav-feed`).
    var bellDot = false
    /// The initial on your planet in the Orbit nav.
    var initial = ""

    var body: some View {
        VStack(spacing: 0) {
            // The bell shows when the launch flags give Feed one, as RootView draws it.
            HeaderView(tab: .feed, activityBell: MainNav().hasActivityBell, activityDot: bellDot)
            ScrollView {
                LazyVStack(spacing: FeedView.postSpacing) {
                    ForEach($posts) { $post in
                        FeedPostCard(post: $post, showScore: true)
                            .spruceCardBleed()
                    }
                }
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM).padding(.bottom, 90)
            }
        }
        // As RootView places the Orbit nav: an inset, so the feed scrolls under its fade.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TabBarView(tab: .feed, onTab: { _ in }, onAdd: {}, initial: initial)
        }
        // As RootView draws Feed: the star trails behind the header and the cards.
        .background { TabSkyGround(tab: .feed) }
        .modifier(TabSkyHost(following: 5))
    }
}

// MARK: - Try this night and Settings screens

/// One of `ProfileShots.tryScreens`.
struct TryShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel

    var body: some View {
        switch name {
        case "night-menu": NightMenuShot(post: ScreenshotHarness.demoFeedWithCovers[0])
        case "night-menu-own": OwnNightMenuShot()
        case "try-route-card": RouteCardShot()
        case "settings-privacy":
            SettingsView(model: AppModel(), auth: auth, profile: ProfileModel(), privacy: AccountPrivacyModel(),
                         isPresented: .constant(true), everyone: TryShots.people)
        case "hidden-people":
            HiddenPeopleView(everyone: TryShots.people, isPresented: .constant(true),
                             fixture: ["n:theo", "u:\(ProfileShots.samId)"])
        default: EmptyView()
        }
    }
}

enum TryShots {
    /// Riley's people: Sam (an account) on three nights, Jess on two, Theo on one.
    static var people: [ProfilePerson] {
        let sam = PeopleNight.Tagged(userId: ProfileShots.samId, username: "samokafor", displayName: "Sam Okafor")
        return profilePeople([
            PeopleNight(nightId: "a", date: "2026-12-05", tagged: [sam], withText: "Jess"),
            PeopleNight(nightId: "b", date: "2026-11-20", tagged: [sam], withText: "Jess, Theo"),
            PeopleNight(nightId: "c", date: "2026-10-02", tagged: [sam], withText: ""),
        ])
    }

    /// A made-up night with places, for the route card.
    static let route = TryThisNightRoute(
        nightId: "0de00000-0000-4000-8000-000000000001", title: "Dumplings, then dancing",
        stops: TryThisNight.stops(names: ["Dumpling House", "Corner Bar", "Disco Basement", "Late Slice", "Diner"],
                                  minutes: [19 * 60, 21 * 60, 23 * 60, 25 * 60 + 30, nil],
                                  coordinates: [(lat: 40.7155, lng: -73.9975), (lat: 40.7196, lng: -73.9880),
                                                (lat: 40.7265, lng: -73.9840), (lat: 40.7231, lng: -73.9790), nil]))
}

/// An open iOS menu, drawn: the rows of a real ••• or long-press menu, for screenshots only.
struct MenuMock: View {
    struct Row: Identifiable {
        let title: String
        let symbol: String
        var destructive = false
        var id: String { title }
    }
    let rows: [Row]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                if i > 0 { Divider() }
                HStack {
                    Text(row.title)
                    Spacer(minLength: Theme.spaceLG)
                    Image(systemName: row.symbol)
                }
                .font(Theme.body)
                .foregroundColor(row.destructive ? Theme.destructive : Theme.text)
                .padding(.horizontal, Theme.spaceLG).padding(.vertical, Theme.spaceMD)
            }
        }
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
    }
}

/// `night-menu`: the feed with the first card's ••• open.
struct NightMenuShot: View {
    let post: FeedPost

    var body: some View {
        let target = ReportTarget.night(id: post.nightId ?? post.id, ownerId: post.ownerId ?? "", ownerName: post.who)
        let items = feedCardMenuItems(canModerate: true, canTry: post.offersTryThisNight(me: nil, ownPrivate: nil))
        let rows: [MenuMock.Row] = items.map { item in
            switch item {
            case .tryThisNight: return MenuMock.Row(title: TryThisNight.title, symbol: "paperplane")
            case .share: return MenuMock.Row(title: "Share", symbol: "square.and.arrow.up")
            case .report: return MenuMock.Row(title: target.reportLabel, symbol: "flag")
            case .block: return MenuMock.Row(title: "Block \(target.handle)", symbol: "hand.raised", destructive: true)
            }
        }
        ZStack(alignment: .topTrailing) {
            FeedCardsShot(posts: [post])
            Color.black.opacity(0.12).ignoresSafeArea()
            MenuMock(rows: rows)
                .padding(.trailing, Theme.pageEdge)
                .padding(.top, 440)
        }
    }
}

/// `night-menu-own`: Your nights with a long press on the first row.
struct OwnNightMenuShot: View {
    var body: some View {
        let offered = TryThisNight.isOffered(isServerNight: true, stopCount: 3, isOwnNight: true, ownNightIsPrivate: false)
        let rows = (offered ? [MenuMock.Row(title: TryThisNight.title, symbol: "paperplane")] : [])
            + [MenuMock.Row(title: "Share", symbol: "square.and.arrow.up"),
               MenuMock.Row(title: "Edit night", symbol: "pencil"),
               MenuMock.Row(title: "Re-rank", symbol: "arrow.up.arrow.down")]
        VStack(alignment: .leading, spacing: 0) {
            HeaderView(tab: .profile)
            SimpleSectionHeading(title: "Your nights", count: 24)
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
            VStack(alignment: .leading, spacing: 0) {
                SimpleNightRow(rank: 2, coverURL: ProfileShots.photos["dante"], title: "WV Holiday Bar Crawl",
                               meta: nightRowMeta(person: "Sam, Maya", date: "2026-12-12"), score: "9.1")
                    .background(Theme.background)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
                MenuMock(rows: rows).padding(.top, Theme.spaceSM)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM)
            Spacer(minLength: 0)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// `try-route-card`: the text that's shared, and the link's preview card at its real size (it
/// goes with the link once Ben's `NightLink` and the night page are live).
struct RouteCardShot: View {
    static var message: TryThisNight.Message {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let friday9pm = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 21))!
        return TryThisNight.message(title: TryShots.route.title, stops: TryShots.route.stops.map(\.name),
                                    nightLink: nil, isPublic: true, at: friday9pm, calendar: calendar)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text(Self.message.text).font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            RoutePreviewCard(route: TryShots.route)
                .scaleEffect(345 / RoutePreviewCard.size.width, anchor: .topLeading)
                .frame(width: 345, height: RoutePreviewCard.size.height * 345 / RoutePreviewCard.size.width,
                       alignment: .topLeading)
            Spacer(minLength: 0)
        }
        .padding(Theme.pageEdge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background.ignoresSafeArea())
    }
}

/// One profile screenshot screen. `ScreenshotHarness` opens it for any `profile-` name.
struct ProfileShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil
    @State private var showFriend = false
    @State private var followRequests = 0

    private var isFriend: Bool { name.contains("friend") }
    private var isDana: Bool { name == "profile-empty-own" }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: followRequests)
                ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                            headerSheet: $headerSheet,
                            onFollowRequests: { followRequests = $0 },
                            fixture: fixture)
                    .id(isDana)
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
        .sheet(isPresented: $showFriend) {
            NavigationStack {
                FriendProfileView(ref: friendRef, fixture: friendFixture, v2Fixture: friendV2Fixture)
                    .environment(\.nightScoresVisible, model.nightScoresVisible)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFriend = false }.foregroundColor(Theme.accent)
                        }
                    }
            }
        }
        .onAppear {
            let db = isDana ? emptyDatabase() : ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            switch name {
            case "profile-own-spots": tab = .spots
            case "profile-own-stats": tab = .stats
            case "profile-own-scrolled":
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    scroll = ProfileScrollRequest(id: 1, target: .night("n5"))
                }
            default: break
            }
            if isFriend {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showFriend = true }
            }
            // simctl can't tap: the same notifications the avatar buttons' DEBUG hooks listen for.
            switch name {
            case "profile-avatar-viewer":
                post(ScreenshotHarness.tapOwnAvatarNotification, after: 0.8)
            case "profile-avatar-viewer-friend":
                post(ScreenshotHarness.tapFriendAvatarNotification, after: 1.5)
            case "profile-friend-scrolled":
                post(ScreenshotHarness.scrollFriendProfileNotification, after: 1.5)
            default: break
            }
        }
    }

    private func post(_ notification: Notification.Name, after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            NotificationCenter.default.post(name: notification, object: nil)
        }
    }

    /// `profile-own-top` has two follow requests waiting, so the gear shows its dot.
    /// `profile-avatar-viewer` has a profile photo to open.
    /// With `LaunchFlags.profileV2` on, these screens draw v2 with the same people and nights
    /// (`ProfileV2Shots.legacyOwnFixture`), so nothing loads.
    private var fixture: ProfileFixture {
        if isDana {
            var dana = ProfileShots.danaFixture
            if LaunchFlags.profileV2 { dana.v2 = ProfileV2Shots.legacyOwnFixture(name) }
            return dana
        }
        var riley = ProfileShots.rileyFixture
        if name == "profile-own-top" { riley.followRequests = 2 }
        if name == "profile-own-cover", let pisellino = ProfileShots.photos["pisellino"] {
            // Fixture photos use their URL as their id.
            riley.coverPhotoIds["n1"] = pisellino
        }
        if name == "profile-avatar-viewer" { riley.avatarURL = ProfileShots.avatars["riley"] }
        if LaunchFlags.profileV2 { riley.v2 = ProfileV2Shots.legacyOwnFixture(name) }
        return riley
    }

    /// A friend's v2 data with `LaunchFlags.profileV2` on; nil (the page before v2) with it off.
    private var friendV2Fixture: ProfileV2Fixture? {
        LaunchFlags.profileV2 ? ProfileV2Shots.legacyFriendFixture(name) : nil
    }

    private var friendRef: FriendRef {
        switch name {
        case "profile-friend-private": return FriendRef(id: ProfileShots.jordanId, username: "jordan_r")
        case "profile-empty-friend": return FriendRef(id: ProfileShots.leeId, username: "leetran")
        default: return FriendRef(id: ProfileShots.samId, username: "samokafor")
        }
    }

    private var friendFixture: FriendProfileFixture {
        switch name {
        case "profile-friend-private": return ProfileShots.jordanFixture
        case "profile-empty-friend": return ProfileShots.leeFixture
        case "profile-avatar-viewer-friend": return ProfileShots.samWithPhotoFixture
        default: return ProfileShots.samFixture
        }
    }
}
#endif
