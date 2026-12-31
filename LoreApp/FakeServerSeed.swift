#if DEBUG
import Foundation
import MapKit
import LoreCore

// MARK: - Scenarios

/// What a scenario starts with.
struct FakeSeedData {
    var tables: [String: [FakeRow]] = [:]
    var authUsers: [FakeAuthUser] = []
    /// The account the app starts signed in to; nil starts on the login screen.
    var signedInUserId: String?
    /// Leave the first-run intro on for the signed-in account.
    var showOnboarding = false
}

/// Made-up people, nights and places for the fake server. Deterministic: the same scenario gives
/// the same rows on every run (ids, titles, dates relative to today), so tests can name them.
///
/// Scenarios:
/// - `new`: signed out. Sign up with invite code `LOREFAKE` (Maya's); it makes you follow her.
/// - `empty`: signed in as `newbie`, 0 nights, follows 3 friends.
/// - `regular`: signed in as `alex`, 8 nights, follows 6 (one of them private), 3 followers,
///   1 incoming follow request, tagged on Maya's latest night.
/// - `power`: signed in as `jules`, 60 nights, follows 10, a long friends feed (several pages),
///   1 sent request to a private account, 2 incoming requests.
/// - `private`: signed in as `robin`, a private account with 8 nights, 2 incoming follow
///   requests (pending invites to follow) and 1 sent.
/// - `noah`: signed in as `noah` (Noah), 2 nights, follows Maya and Leo (who follow back). The
///   inviter in the invite journey: his address book (`-LoreFakeContacts`) has a friend who isn't
///   on Lore yet.
///
/// Every account's password is `lorefake1` and its email `<username>@fake.lore`.
enum FakeSeed {
    static let scenarios = ["new", "empty", "regular", "power", "private", "noah"]
    static let inviteCode = "LOREFAKE"
    static let password = "lorefake1"
    /// Maya's newest night: in every signed-in scenario's feed, at the top.
    static let headlineTitle = "Dumplings, then dancing"
    /// The signed-in account's #1 night in `regular` and `power`.
    static let topNightTitle = "Best night of the year"

    struct Person {
        let username: String
        let name: String
        let isPrivate: Bool
        let phone: String
    }

    static let cast: [Person] = [
        Person(username: "maya", name: "Maya Chen", isPrivate: false, phone: "+12125550101"),
        Person(username: "leo", name: "Leo Park", isPrivate: false, phone: "+12125550102"),
        Person(username: "dana", name: "Dana Kim", isPrivate: false, phone: "+12125550103"),
        Person(username: "sam", name: "Sam Ortiz", isPrivate: false, phone: "+12125550104"),
        Person(username: "jordan", name: "Jordan Lee", isPrivate: false, phone: "+12125550105"),
        Person(username: "ava", name: "Ava Rossi", isPrivate: false, phone: "+12125550106"),
        Person(username: "noor", name: "Noor Haddad", isPrivate: false, phone: "+12125550107"),
        Person(username: "kai", name: "Kai Tanaka", isPrivate: true, phone: "+12125550108"),
        Person(username: "zoe", name: "Zoe Martin", isPrivate: false, phone: "+12125550109"),
        Person(username: "theo", name: "Theo Brooks", isPrivate: true, phone: "+12125550110"),
        Person(username: "ines", name: "Ines Duarte", isPrivate: false, phone: "+12125550111"),
        Person(username: "omar", name: "Omar Farouk", isPrivate: false, phone: "+12125550112"),
    ]

    private struct Me {
        let username: String
        let name: String
        let isPrivate: Bool
        let nights: Int
        let follows: [String]
        let followers: [String]
        let incoming: [String]
        let sent: [String]
        let friendNights: ClosedRange<Int>
    }

    private static func me(for scenario: String) -> Me? {
        switch scenario {
        case "empty":
            return Me(username: "newbie", name: "Nia Brooks", isPrivate: false, nights: 0,
                      follows: ["maya", "leo", "dana"], followers: ["maya"], incoming: [], sent: [],
                      friendNights: 3...5)
        case "regular":
            return Me(username: "alex", name: "Alex Rivera", isPrivate: false, nights: 8,
                      follows: ["maya", "leo", "dana", "sam", "jordan", "kai"],
                      followers: ["maya", "leo", "dana"], incoming: ["omar"], sent: [],
                      friendNights: 4...6)
        case "power":
            return Me(username: "jules", name: "Jules Moreau", isPrivate: false, nights: 60,
                      follows: ["maya", "leo", "dana", "sam", "jordan", "ava", "noor", "kai", "zoe", "ines"],
                      followers: ["maya", "leo", "dana", "sam", "ava", "zoe"], incoming: ["omar", "theo"],
                      sent: [], friendNights: 8...14)
        case "private":
            return Me(username: "robin", name: "Robin Hale", isPrivate: true, nights: 8,
                      follows: ["maya", "leo", "kai"], followers: ["maya", "leo"],
                      incoming: ["omar", "zoe"], sent: ["theo"], friendNights: 4...6)
        case "noah":
            return Me(username: "noah", name: "Noah", isPrivate: false, nights: 2,
                      follows: ["maya", "leo"], followers: ["maya", "leo"], incoming: [], sent: [],
                      friendNights: 2...3)
        default:
            return nil
        }
    }

    static func make(_ scenario: String) -> FakeSeedData {
        var b = Builder(scenario: scenario)
        // Everyone in the cast exists in every scenario.
        var ids: [String: String] = [:]
        for (i, p) in cast.enumerated() {
            let id = b.id(kind: 1, i)
            ids[p.username] = id
            b.addUser(id: id, username: p.username, name: p.name, isPrivate: p.isPrivate, phone: p.phone,
                      inviteCode: p.username == "maya" ? inviteCode : "\(p.username.uppercased())FAKE1")
        }
        // Friends follow each other in a ring and a few chords, so profiles have followers.
        for (i, p) in cast.enumerated() {
            let a = ids[p.username]!
            for step in [1, 3] {
                let other = cast[(i + step) % cast.count]
                b.follow(a, ids[other.username]!)
            }
        }

        let meSpec = me(for: scenario)
        var meId: String? = nil
        if let m = meSpec {
            let id = b.id(kind: 9, 0)
            meId = id
            ids[m.username] = id
            b.addUser(id: id, username: m.username, name: m.name, isPrivate: m.isPrivate, phone: "+12125550199",
                      inviteCode: "\(m.username.uppercased())FAKE9")
            for f in m.follows { b.follow(id, ids[f]!) }
            for f in m.followers { b.follow(ids[f]!, id) }
            for r in m.incoming { b.request(ids[r]!, id) }
            for r in m.sent { b.request(id, ids[r]!) }
            b.addMyNights(userId: id, count: m.nights)
            if m.nights > 0 {
                // Saved earlier, so Lists has its Want to try row.
                let place = FakePlaces.all[1]
                b.add("want_to_do", ["id": b.id(kind: 5, 200), "user_id": id, "place_name": place.name, "place_id": NSNull(),
                                     "lat": place.latitude, "lng": place.longitude, "note": NSNull(),
                                     "source_night_id": NSNull(), "done_at": NSNull(),
                                     "created_at": FakeStore.isoTimestamp(Date().addingTimeInterval(-86_400))])
            }
        }

        // Friends' nights.
        let perFriend = meSpec?.friendNights ?? 3...4
        for (i, p) in cast.enumerated() {
            let count = b.rng.int(perFriend)
            b.addFriendNights(userId: ids[p.username]!, friendIndex: i, count: count, people: ids)
        }
        // The headline night: Maya, last night, photos, likes, comments, and the signed-in
        // account tagged on it.
        b.addHeadline(maya: ids["maya"]!, me: meId, people: ids)

        var data = FakeSeedData()
        data.tables = b.tables
        data.authUsers = b.authUsers
        data.signedInUserId = meId
        return data
    }

    // MARK: Builder

    private struct Builder {
        var tables: [String: [FakeRow]] = [:]
        var authUsers: [FakeAuthUser] = []
        var rng: FakeRNG
        let tag: Int
        private var counter = 0

        init(scenario: String) {
            var h: UInt64 = 1469598103934665603
            for b in scenario.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            rng = FakeRNG(seed: h)
            tag = Int(h % 0xFFFF)
        }

        /// A valid, stable uuid: kind 1 people, 2 nights, 3 stops, 4 photos, 5 social, 9 me.
        func id(kind: Int, _ n: Int) -> String {
            String(format: "%08lx-%04lx-4%03lx-8000-%012lx", 0x10DE0000 + kind, tag, kind, n)
        }

        mutating func nextId(kind: Int) -> String {
            counter += 1
            return id(kind: kind, counter)
        }

        mutating func add(_ table: String, _ row: FakeRow) { tables[table, default: []].append(row) }

        mutating func addUser(id: String, username: String, name: String, isPrivate: Bool, phone: String,
                              inviteCode: String) {
            add("users", ["id": id, "username": username, "phone": phone, "display_name": name,
                          "bio": "Fake account for simulator tests.", "avatar_url": NSNull(),
                          "taste_tags": ["Natural wine", "Live music"], "invite_code": inviteCode,
                          "is_private": isPrivate, "created_at": FakeStore.isoTimestamp(day(-400))])
            authUsers.append(FakeAuthUser(id: id, email: "\(username)@fake.lore", password: FakeSeed.password))
        }

        mutating func follow(_ a: String, _ b: String) {
            guard a != b else { return }
            if (tables["follows"] ?? []).contains(where: { fakeText($0["follower_id"]) == a && fakeText($0["following_id"]) == b }) { return }
            add("follows", ["follower_id": a, "following_id": b, "created_at": FakeStore.isoTimestamp(day(-200))])
        }

        mutating func request(_ from: String, _ to: String) {
            add("follow_requests", ["requester_id": from, "target_id": to,
                                    "created_at": FakeStore.isoTimestamp(Date().addingTimeInterval(-3 * 3600))])
        }

        func day(_ offset: Int, hour: Int = 12) -> Date {
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let d = cal.date(byAdding: .day, value: offset, to: start) ?? start
            return d.addingTimeInterval(TimeInterval(hour * 3600))
        }

        func dayString(_ offset: Int) -> String {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: day(offset))
        }

        static let myTitles = [
            "Rooftop and ramen", "Museum, then martinis", "Karaoke till close", "Oysters and a ferry ride",
            "Jazz in a basement", "Birthday dinner", "Dumplings and a movie", "Wine bar hop",
            "Comedy night", "Late-night slices", "Brunch that went long", "Gallery opening",
            "Dive bar crawl", "Picnic and sunset", "Omakase splurge", "Bowling league",
            "Trivia win", "Natural wine and noodles", "Live set in Bushwick", "Cocktails on the water",
            "Pho and pool", "Supper club", "Rooftop farewell", "Speakeasy hunt", "Night market",
        ]

        static let friendTitles = [
            "Pasta and a play", "Ramen run", "Dancing till 3", "Quiet wine night", "Taco Tuesday",
            "Sushi and karaoke", "Concert night", "Date night", "Bar trivia", "Pizza and a show",
            "Cocktail crawl", "Late brunch", "Comedy and cheap beer", "Gallery hop",
        ]

        mutating func addMyNights(userId: String, count: Int) {
            guard count > 0 else { return }
            // Scores spread over the bands; the first one is the clear #1.
            var nights: [(id: String, title: String, offset: Int, score: Double)] = []
            for i in 0..<count {
                let title: String
                if i == 0 {
                    title = FakeSeed.topNightTitle
                } else {
                    let base = Self.myTitles[(i - 1) % Self.myTitles.count]
                    let round = (i - 1) / Self.myTitles.count
                    title = round == 0 ? base : "\(base) \(round + 1)"
                }
                let score = i == 0 ? 9.7 : max(1.2, 9.4 - Double(i) * (8.0 / Double(max(count, 2))) + rng.double() * 0.3)
                // Never today or yesterday: those bring up the morning debrief.
                let offset = -(3 + i * 3 + rng.int(0...1))
                nights.append((nextId(kind: 2), title, offset, (score * 10).rounded() / 10))
            }
            let ranked = nights.sorted { $0.score > $1.score }
            var stopRanks: [String: [(id: String, score: Double)]] = [:]
            var stopRows: [FakeRow] = []
            for n in nights {
                let rank = ranked.firstIndex { $0.id == n.id } ?? 0
                let bucket = n.score >= 6.8 ? "loved" : (n.score >= 3.4 ? "fine" : "meh")
                let who = rng.int(0...2) == 0 ? "" : ["Maya", "Leo", "Dana", "Sam"][rng.int(0...3)]
                add("nights", ["id": n.id, "user_id": userId, "title": n.title, "person": who,
                               "date": dayString(n.offset), "score": n.score,
                               "created_at": FakeStore.isoTimestamp(day(n.offset + 1, hour: 11)),
                               "bucket": bucket, "rank_index": rank, "tagged_from_night_id": NSNull(),
                               "visibility": "public", "card_url": NSNull()])
                let places = FakePlaces.pick(count: rng.int(2...4), rng: &rng)
                for (order, place) in places.enumerated() {
                    let sid = nextId(kind: 3)
                    let stopScore = min(10, max(0, n.score + rng.double() * 2 - 1))
                    stopRanks[place.category.rawValue, default: []].append((sid, stopScore))
                    stopRows.append(stopRow(id: sid, night: n.id, place: place, order: order,
                                            highlight: order == places.count - 1,
                                            bucket: stopScore >= 6.8 ? "loved" : (stopScore >= 3.4 ? "fine" : "meh")))
                }
                if rng.int(0...9) < 4 {
                    for p in 0..<rng.int(1...2) {
                        add("night_photos", ["id": nextId(kind: 4), "night_id": n.id, "user_id": userId,
                                             "url": "\(FakeServer.baseURL)/storage/v1/object/public/night-photos/\(userId)/\(n.id)/\(p).jpg",
                                             "stop_id": NSNull(), "created_at": FakeStore.isoTimestamp(day(n.offset + 1, hour: 12))])
                    }
                }
            }
            // category_rank: best first within each category.
            var rankOf: [String: Int] = [:]
            for (_, list) in stopRanks {
                for (i, s) in list.sorted(by: { $0.score > $1.score }).enumerated() { rankOf[s.id] = i }
            }
            for var row in stopRows {
                row["category_rank"] = rankOf[fakeText(row["id"]) ?? ""] ?? 0
                add("stops", row)
            }
        }

        func stopRow(id: String, night: String, place: FakePlace, order: Int, highlight: Bool,
                     bucket: Any) -> FakeRow {
            ["id": id, "night_id": night, "name": place.name, "category": place.category.rawValue,
             "subtype": place.subtype, "area": place.area, "highlight": highlight, "sort_order": order,
             "time_minutes": (19 * 60 + order * 90) % (24 * 60), "latitude": place.latitude,
             "longitude": place.longitude, "bucket": bucket, "category_rank": NSNull(),
             "created_at": FakeStore.isoTimestamp(Date())]
        }

        mutating func addFriendNights(userId: String, friendIndex: Int, count: Int, people: [String: String]) {
            for i in 0..<count {
                let nid = nextId(kind: 2)
                let offset = -(2 + friendIndex + i * (4 + rng.int(0...3)))
                let score = ((5.0 + rng.double() * 4.8) * 10).rounded() / 10
                let title = Self.friendTitles[(friendIndex * 3 + i) % Self.friendTitles.count]
                add("nights", ["id": nid, "user_id": userId, "title": title, "person": "",
                               "date": dayString(offset), "score": min(9.9, score),
                               "created_at": FakeStore.isoTimestamp(day(offset + 1, hour: 10 + friendIndex % 8)),
                               "bucket": score >= 6.8 ? "loved" : "fine", "rank_index": i,
                               "tagged_from_night_id": NSNull(), "visibility": "public", "card_url": NSNull()])
                let places = FakePlaces.pick(count: rng.int(2...3), rng: &rng)
                for (order, place) in places.enumerated() {
                    add("stops", stopRow(id: nextId(kind: 3), night: nid, place: place, order: order,
                                         highlight: order == 0, bucket: NSNull()))
                }
                if rng.int(0...9) < 5 {
                    for p in 0..<rng.int(1...3) {
                        add("night_photos", ["id": nextId(kind: 4), "night_id": nid, "user_id": userId,
                                             "url": "\(FakeServer.baseURL)/storage/v1/object/public/night-photos/\(userId)/\(nid)/\(p).jpg",
                                             "stop_id": NSNull(), "created_at": FakeStore.isoTimestamp(day(offset + 1))])
                    }
                }
                // A few likes from the rest of the cast.
                let likers = people.values.sorted().filter { $0 != userId }
                for liker in likers.prefix(rng.int(0...3)) {
                    add("night_likes", ["night_id": nid, "user_id": liker, "created_at": FakeStore.isoTimestamp(day(offset + 1))])
                }
            }
        }

        mutating func addHeadline(maya: String, me: String?, people: [String: String]) {
            let nid = id(kind: 2, 9999)
            // `-LoreFakeFriendsNewYearsEve YES`: it was the New Year's Eve just gone, on the clock
            // `-LoreNewYearsNow` set.
            var date = dayString(-1)
            if UserDefaults.standard.bool(forKey: "LoreFakeFriendsNewYearsEve"),
               let eve = newYearsEveToAskAbout(now: NewYearsClock.now(), calendar: .current) { date = eve }
            add("nights", ["id": nid, "user_id": maya, "title": FakeSeed.headlineTitle, "person": "Leo",
                           "date": date, "score": 9.2,
                           "created_at": FakeStore.isoTimestamp(Date().addingTimeInterval(-2 * 3600)),
                           "bucket": "loved", "rank_index": 0, "tagged_from_night_id": NSNull(),
                           "visibility": "public", "card_url": NSNull()])
            let places = [FakePlaces.all[0], FakePlaces.all[1], FakePlaces.all[2]]
            var firstStop = ""
            for (order, place) in places.enumerated() {
                let sid = nextId(kind: 3)
                if order == 0 { firstStop = sid }
                add("stops", stopRow(id: sid, night: nid, place: place, order: order, highlight: order == 2,
                                     bucket: "loved"))
            }
            for p in 0..<2 {
                add("night_photos", ["id": nextId(kind: 4), "night_id": nid, "user_id": maya,
                                     "url": "\(FakeServer.baseURL)/storage/v1/object/public/night-photos/\(maya)/\(nid)/h\(p).jpg",
                                     "stop_id": p == 0 ? firstStop as Any : NSNull() as Any,
                                     "created_at": FakeStore.isoTimestamp(Date().addingTimeInterval(-2 * 3600))])
            }
            for name in ["leo", "dana", "sam", "jordan"] {
                if let liker = people[name] {
                    add("night_likes", ["night_id": nid, "user_id": liker,
                                        "created_at": FakeStore.isoTimestamp(Date().addingTimeInterval(-3600))])
                }
            }
            let comments: [(String, String)] = [("leo", "The basement set was unreal."), ("dana", "Next time I'm coming.")]
            for (i, c) in comments.enumerated() {
                if let author = people[c.0] {
                    add("night_comments", ["id": id(kind: 5, i + 1), "night_id": nid, "user_id": author,
                                           "body": c.1,
                                           "created_at": FakeStore.isoTimestamp(Date().addingTimeInterval(TimeInterval(-3000 + i * 600)))])
                }
            }
            if let me, let leo = people["leo"] {
                add("night_tags", ["id": id(kind: 5, 100), "night_id": nid, "tagged_user_id": me,
                                   "tagged_by": maya, "stop_id": NSNull(), "created_at": FakeStore.isoTimestamp(Date())])
                add("night_tags", ["id": id(kind: 5, 101), "night_id": nid, "tagged_user_id": leo,
                                   "tagged_by": maya, "stop_id": NSNull(), "created_at": FakeStore.isoTimestamp(Date())])
            }
        }
    }
}

/// SplitMix64: small, fast and the same on every run.
struct FakeRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }

    mutating func double() -> Double { Double(next() % 1_000_000) / 1_000_000 }
}

// MARK: - Places

struct FakePlace {
    let name: String
    let category: Category
    let subtype: String
    let area: String
    let latitude: Double
    let longitude: Double
}

/// Made-up places around Manhattan and Brooklyn, for the seeds and for fake place search.
enum FakePlaces {
    static let all: [FakePlace] = [
        FakePlace(name: "Dumpling House", category: .dinner, subtype: "Restaurant", area: "Chinatown, NY", latitude: 40.7158, longitude: -73.9970),
        FakePlace(name: "Corner Bar", category: .drinks, subtype: "Bar", area: "Lower East Side, NY", latitude: 40.7205, longitude: -73.9880),
        FakePlace(name: "Disco Basement", category: .club, subtype: "Club", area: "Bushwick, NY", latitude: 40.7050, longitude: -73.9220),
        FakePlace(name: "Ramen House", category: .dinner, subtype: "Restaurant", area: "East Village, NY", latitude: 40.7290, longitude: -73.9880),
        FakePlace(name: "Jazz Cellar", category: .activity, subtype: "Live music", area: "West Village, NY", latitude: 40.7330, longitude: -74.0030),
        FakePlace(name: "Bagel Place", category: .coffee, subtype: "Cafe", area: "Williamsburg, NY", latitude: 40.7140, longitude: -73.9610),
        FakePlace(name: "Wine Bar", category: .drinks, subtype: "Bar", area: "West Village, NY", latitude: 40.7350, longitude: -74.0050),
        FakePlace(name: "Taco Spot", category: .dinner, subtype: "Restaurant", area: "Chelsea, NY", latitude: 40.7440, longitude: -74.0020),
        FakePlace(name: "City Museum", category: .activity, subtype: "Museum", area: "Upper East Side, NY", latitude: 40.7790, longitude: -73.9630),
        FakePlace(name: "Slice Shop", category: .dinner, subtype: "Restaurant", area: "Greenpoint, NY", latitude: 40.7290, longitude: -73.9540),
        FakePlace(name: "Rooftop Lounge", category: .drinks, subtype: "Bar", area: "Midtown, NY", latitude: 40.7540, longitude: -73.9840),
        FakePlace(name: "Karaoke Box", category: .activity, subtype: "Karaoke", area: "Koreatown, NY", latitude: 40.7480, longitude: -73.9870),
        FakePlace(name: "Comedy Cave", category: .activity, subtype: "Comedy", area: "Greenwich Village, NY", latitude: 40.7300, longitude: -74.0000),
        FakePlace(name: "Noodle Bar", category: .dinner, subtype: "Restaurant", area: "Flushing, NY", latitude: 40.7590, longitude: -73.8300),
        FakePlace(name: "Espresso Stand", category: .coffee, subtype: "Cafe", area: "SoHo, NY", latitude: 40.7230, longitude: -74.0000),
        FakePlace(name: "Night Market", category: .other, subtype: "Market", area: "Queens, NY", latitude: 40.7470, longitude: -73.8460),
    ]

    static func pick(count: Int, rng: inout FakeRNG) -> [FakePlace] {
        var pool = all
        var out: [FakePlace] = []
        for _ in 0..<min(count, pool.count) {
            out.append(pool.remove(at: rng.int(0...(pool.count - 1))))
        }
        return out
    }

    static func result(_ p: FakePlace, name: String? = nil) -> PlaceResult {
        PlaceResult(name: name ?? p.name, category: p.category, tag: p.subtype, area: p.area, price: 2,
                    completion: nil, latitude: p.latitude, longitude: p.longitude, lat: p.latitude,
                    lng: p.longitude, placeId: nil, resolved: true)
    }

    /// Fake autocomplete: places whose name contains the text, best first.
    static func matches(_ query: String) -> [PlaceResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 2 else { return [] }
        let hits = all.filter { $0.name.lowercased().contains(q) }
            .sorted { $0.name.lowercased().hasPrefix(q) && !$1.name.lowercased().hasPrefix(q) }
        return hits.prefix(6).map { result($0) }
    }

    /// Fake `classifyVenue`: a known name resolves (keeping what was typed); anything else comes
    /// back unresolved, as a failed lookup does, so the picked category stays.
    static func classify(_ name: String) -> PlaceResult {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        if let hit = all.first(where: { $0.name.lowercased() == key }) { return result(hit, name: name) }
        return PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }
}

/// Fake mode's autocomplete: answers `VenueSearcher` from `FakePlaces` instead of MapKit.
@MainActor
final class FakePlaceCompleter: PlaceCompleting {
    weak var owner: VenueSearcher?
    var queryFragment: String = "" {
        didSet {
            let q = queryFragment
            guard !q.isEmpty else { return }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let self, self.queryFragment == q else { return }
                self.owner?.showSuggestions(FakePlaces.matches(q))
            }
        }
    }
}
#endif
