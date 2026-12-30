import Foundation

// The Home Screen widget (LoreWidget): a night you loved, over its own sky, a new one each day; or
// your plan, the day before it and the day of. The app writes a small file into the App Group
// (`WidgetSnapshotStore`) and the widget only reads it: no network, no session, no location.
//
// Anyone who sees the phone sees the widget, so the file holds only what it draws. Never an Only me
// night, someone's place, a score, a rank, or anybody else's name.

// MARK: - What the app writes

public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public var nights: [Night] = []
    public var plans: [Plan] = []

    public init(nights: [Night] = [], plans: [Plan] = []) {
        self.nights = nights
        self.plans = plans
    }

    public struct Night: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        /// "yyyy-MM-dd".
        public let date: String
        /// The stops' names, in the night's order.
        public let stops: [String]
        /// The stops as a constellation, one star each: where they were from each other, turned and
        /// scaled, so no address can be read back from it.
        public let stars: [WidgetStar]
        /// Nil when no stop's real place is known: the sky is then the calm one, never a made-up moon.
        public let sky: Sky?

        public init(id: String, title: String, date: String, stops: [String], stars: [WidgetStar], sky: Sky?) {
            self.id = id
            self.title = title
            self.date = date
            self.stops = stops
            self.stars = stars
            self.sky = sky
        }
    }

    /// Where and when a night's sky was. A whole degree is as much as the picture can show, and says
    /// no more than the city.
    public struct Sky: Codable, Equatable, Sendable {
        public let latitude: Double
        public let longitude: Double
        public let time: Date

        public init(_ moment: NightSkyMoment) {
            latitude = moment.place.latitude.rounded()
            longitude = moment.place.longitude.rounded()
            time = moment.time
        }

        public var snapshot: NightSkySnapshot {
            NightSkySnapshot(place: NightSkyPlace(latitude: latitude, longitude: longitude), time: time)
        }
    }

    public struct Plan: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let startsAt: Date
        public let expiresAt: Date
        public let stops: [String]

        public init(id: String, title: String, startsAt: Date, expiresAt: Date, stops: [String]) {
            self.id = id
            self.title = title
            self.startsAt = startsAt
            self.expiresAt = expiresAt
            self.stops = stops
        }
    }

    // MARK: Choosing

    /// The most nights kept: your top 10, as a friend's rank shows only inside their top 10.
    public static let maxNights = FriendRank.showMax
    /// The most stars in a constellation, and names under it.
    public static let maxStops = 8

    /// Your best nights, best first: ones you Loved, that aren't Only me, with somewhere to draw.
    /// A stop at someone's place is left out, and so is a night named after one.
    public static func nights(from db: AppDatabase) -> [Night] {
        var out: [Night] = []
        for id in db.eveningRank where db.eveningBucket[id] == .loved {
            guard out.count < maxNights else { break }
            guard let evening = db.evenings[id], evening.privacy == nil, let night = night(evening, items: db.items) else { continue }
            out.append(night)
        }
        return out
    }

    private static func night(_ evening: Evening, items: [String: Venue]) -> Night? {
        let title = oneLine(evening.title)
        let date = String(evening.date.prefix(10))
        // Its link opens it by its id, which has to be the server's kind.
        guard !title.isEmpty, UUID(uuidString: evening.id) != nil, WeekRhythm.parse(date) != nil else { return nil }
        let all = evening.stopIds.compactMap { items[$0] }
        let homes = all.filter { PrivatePlace.isPrivate(subtype: $0.subtype) }.map { oneLine($0.name) }
        guard !homes.contains(where: { !$0.isEmpty && title.localizedCaseInsensitiveContains($0) }) else { return nil }
        let stops = Array(all.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) && !oneLine($0.name).isEmpty }.prefix(maxStops))
        guard !stops.isEmpty else { return nil }
        let moment = NightSkyMoment.known(date: date, stops: stops.map {
            (name: $0.name, minutes: $0.timeMinutes, latitude: $0.latitude, longitude: $0.longitude)
        })
        return Night(id: evening.id.lowercased(), title: title, date: date, stops: stops.map { oneLine($0.name) },
                     stars: WidgetStars.shape(stops.map { stop in
                         guard let lat = stop.latitude, let lon = stop.longitude,
                               ImportSpot(latitude: lat, longitude: lon).isReal else { return nil }
                         return (latitude: lat, longitude: lon)
                     }),
                     sky: moment.map(Sky.init))
    }

    /// The plans you sent and joined that have a time, soonest first. Not who is on them.
    public static func plans(sent: [SentPlan], joined: [JoinedPlan], now: Date) -> [Plan] {
        let all = sent.map { (id: $0.id, title: $0.title, startsAt: $0.startsAt, expiresAt: $0.expiresAt, stops: $0.stops) }
            + joined.map { (id: $0.id, title: $0.title, startsAt: $0.startsAt, expiresAt: $0.expiresAt, stops: $0.stops) }
        return all.compactMap { plan -> Plan? in
            let title = oneLine(plan.title)
            guard let startsAt = plan.startsAt, now < plan.expiresAt, !title.isEmpty else { return nil }
            return Plan(id: plan.id.lowercased(), title: title, startsAt: startsAt, expiresAt: plan.expiresAt,
                        stops: Array(plan.stops.map(oneLine).filter { !$0.isEmpty }.prefix(maxStops)))
        }
        .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - What the widget shows

public enum WidgetContent: Equatable, Sendable {
    case night(WidgetSnapshot.Night)
    /// `isTomorrow`: it's the day before.
    case plan(WidgetSnapshot.Plan, isTomorrow: Bool)
    /// Signed out, or no night to show.
    case quiet

    /// What to show at `now`: the soonest plan for today or tomorrow, else a night, the next one each
    /// day in rank order. The day turns at 5 AM, as everywhere in Lore.
    public static func at(_ now: Date, in snapshot: WidgetSnapshot?, calendar: Calendar) -> WidgetContent {
        guard let snapshot else { return .quiet }
        let today = WeekRhythm.dayString(now, calendar: calendar)
        let tomorrow = WeekRhythm.dayString(now, offset: 1, calendar: calendar)
        for plan in snapshot.plans where now < plan.expiresAt {
            let day = WeekRhythm.dayString(plan.startsAt, calendar: calendar)
            if day == today { return .plan(plan, isTomorrow: false) }
            if day == tomorrow { return .plan(plan, isTomorrow: true) }
        }
        guard !snapshot.nights.isEmpty, let day = WeekRhythm.parse(today) else { return .quiet }
        let number = Int((day.timeIntervalSinceReferenceDate / 86_400).rounded(.down))
        let count = snapshot.nights.count
        return .night(snapshot.nights[((number % count) + count) % count])
    }

    /// The moments the picture can change over the next week: now, each 5 AM, and a plan ending.
    public static func changes(from now: Date, in snapshot: WidgetSnapshot?, calendar: Calendar, days: Int = 7) -> [Date] {
        var out = [now]
        var last = now
        for _ in 0..<days {
            guard let next = calendar.nextDate(after: last, matching: DateComponents(hour: WeekRhythm.dayStartHour, minute: 0),
                                               matchingPolicy: .nextTime) else { break }
            out.append(next)
            last = next
        }
        out += (snapshot?.plans ?? []).map(\.expiresAt).filter { $0 > now && $0 < last }
        return Array(Set(out)).sorted()
    }

    // MARK: Words

    public static let quietLine = "Your best nights will show here."

    /// The small line over the name: "Sat, Dec 19", or "tomorrow · from 9 pm".
    public func kicker(now: Date, calendar: Calendar, locale: Locale = .current) -> String? {
        switch self {
        case .night(let night):
            return NightSkyV4Words.dateLine(nightDate: night.date, dateLabel: formatShareCardDate(night.date, locale: locale),
                                            area: nil, posted: nil, now: now, locale: locale)
        case .plan(let plan, let isTomorrow):
            let hour = calendar.component(.hour, from: plan.startsAt)
            let day = isTomorrow ? "Tomorrow" : (WeekRhythm.dayStartHour..<17).contains(hour) ? "Today" : "Tonight"
            return NightPlan.cardKicker(dateLabel: day, hour: hour)
        case .quiet:
            return nil
        }
    }

    public var title: String {
        switch self {
        case .night(let night): return night.title
        case .plan(let plan, _): return plan.title
        case .quiet: return Self.quietLine
        }
    }

    /// "Dante, Bar Pisellino, Smalls", under the name on the wide one.
    public var stopsLine: String? {
        let stops: [String]
        switch self {
        case .night(let night): stops = night.stops
        case .plan(let plan, _): stops = plan.stops
        case .quiet: stops = []
        }
        return stops.isEmpty ? nil : stops.joined(separator: ", ")
    }

    public func spoken(now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        [title, kicker(now: now, calendar: calendar, locale: locale).map(NightSkyV4Words.spoken), stopsLine]
            .compactMap { $0 }.joined(separator: ". ")
    }

    // MARK: Picture

    public var stars: [WidgetStar] {
        switch self {
        case .night(let night): return night.stars
        case .plan(let plan, _): return WidgetStars.row(plan.stops.count)
        case .quiet: return []
        }
    }

    /// A plan's stars are open rings: nobody has been yet.
    public var starsAreLit: Bool { if case .plan = self { return false } else { return true } }

    public var sky: NightSkySnapshot {
        if case .night(let night) = self, let sky = night.sky { return sky.snapshot }
        return .calm
    }

    // MARK: Where a tap goes

    /// The night's own link, or the plan's page. Nil just opens Lore.
    public var url: URL? {
        switch self {
        case .night(let night): return URL(string: "lore://night/" + night.id)
        case .plan(let plan, _): return PlanPageLink.url(planId: plan.id)
        case .quiet: return nil
        }
    }
}

/// `lore://plans/<id>`: a plan you sent or joined, already yours. It opens the plan's page and joins
/// nothing (`PlanLink`, `lore://plan?t=…`, is the one that joins).
public enum PlanPageLink {
    public static func url(planId: String) -> URL? {
        UUID(uuidString: planId).flatMap { URL(string: "lore://plans/" + $0.uuidString.lowercased()) }
    }

    public static func planId(from url: URL) -> String? {
        let path = url.pathComponents.filter { $0 != "/" }
        guard url.scheme?.lowercased() == "lore", url.host?.lowercased() == "plans", path.count == 1 else { return nil }
        return UUID(uuidString: path[0])?.uuidString.lowercased()
    }

    /// When the plan can't be shown.
    public static let goneTitle = "Couldn't open that plan"
    public static let goneMessage = "It may be over or cancelled, or you may be offline."
}

// MARK: - The constellation

/// A star of the constellation. `x` runs 0 to 1 from the first stop's side to the last's; `y` is on
/// the same scale, 0 in the middle.
public struct WidgetStar: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum WidgetStars {
    /// No two stars closer than this share of the width: two bars next door are still two stars.
    static let apart = 0.18

    /// The night's own shape: its stops where they were from each other, turned so it lies along the
    /// widget with the first stop on the left. The even row when a stop's place isn't known, or they
    /// were all in one spot.
    public static func shape(_ places: [(latitude: Double, longitude: Double)?]) -> [WidgetStar] {
        let known = places.compactMap { $0 }
        guard known.count == places.count, known.count > 1 else { return row(places.count) }
        let n = Double(known.count)
        let midLat = known.map(\.latitude).reduce(0, +) / n, midLon = known.map(\.longitude).reduce(0, +) / n
        let squeeze = cos(midLat * .pi / 180)
        var points = known.map { (x: ($0.longitude - midLon) * squeeze, y: midLat - $0.latitude) }
        // Along its longest direction.
        let xx = points.map { $0.x * $0.x }.reduce(0, +), yy = points.map { $0.y * $0.y }.reduce(0, +)
        let xy = points.map { $0.x * $0.y }.reduce(0, +)
        // About 10 metres in all: one spot, whatever the numbers say.
        guard (xx + yy).squareRoot() > 0.0001 else { return row(places.count) }
        let angle = -atan2(2 * xy, xx - yy) / 2
        points = points.map { (x: $0.x * cos(angle) - $0.y * sin(angle), y: $0.x * sin(angle) + $0.y * cos(angle)) }
        if points[points.count - 1].x < points[0].x { points = points.map { (x: -$0.x, y: -$0.y) } }
        points = scaled(points)
        for _ in 0..<24 {
            var moved = false
            for i in points.indices {
                for j in points.indices where j > i {
                    var dx = points[j].x - points[i].x, dy = points[j].y - points[i].y
                    let d = (dx * dx + dy * dy).squareRoot()
                    guard d < apart - 0.001 else { continue }
                    if d < 0.0001 { dx = 1; dy = j % 2 == 0 ? 1 : -1 }
                    let length = (dx * dx + dy * dy).squareRoot(), push = (apart - d) / 2
                    points[i].x -= dx / length * push; points[i].y -= dy / length * push
                    points[j].x += dx / length * push; points[j].y += dy / length * push
                    moved = true
                }
            }
            if !moved { break }
        }
        // Two decimals: enough to draw, and too little to find anywhere with.
        return scaled(points).map { WidgetStar(x: ($0.x * 100).rounded() / 100, y: ($0.y * 100).rounded() / 100) }
    }

    /// A gentle zigzag, left to right.
    public static func row(_ count: Int) -> [WidgetStar] {
        guard count > 1 else { return count == 1 ? [WidgetStar(x: 0.5, y: 0)] : [] }
        return (0..<count).map { WidgetStar(x: Double($0) / Double(count - 1), y: $0 % 2 == 0 ? 0.08 : -0.08) }
    }

    /// Where the stars go in a `width` x `height` box: as large as fits, in the middle.
    public static func points(_ stars: [WidgetStar], width: Double, height: Double) -> [NightSkyPoint] {
        guard width > 0, height > 0, let minX = stars.map(\.x).min(), let maxX = stars.map(\.x).max(),
              let minY = stars.map(\.y).min(), let maxY = stars.map(\.y).max() else { return [] }
        let scale = min(maxX > minX ? width / (maxX - minX) : width, maxY > minY ? height / (maxY - minY) : height)
        return stars.map {
            NightSkyPoint(x: width / 2 + ($0.x - (minX + maxX) / 2) * scale, y: height / 2 + ($0.y - (minY + maxY) / 2) * scale)
        }
    }

    /// `x` from 0 to 1, `y` on the same scale about 0.
    private static func scaled(_ points: [(x: Double, y: Double)]) -> [(x: Double, y: Double)] {
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 1
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 0
        let size = max(maxX - minX, 0.000001)
        return points.map { (x: ($0.x - minX) / size, y: ($0.y - (minY + maxY) / 2) / size) }
    }
}

// MARK: - The file

/// The widget's file in the App Group's folder (`ClipHandoff.appGroup`): the app writes it, the widget
/// reads it. `folder` is nil when the build has no App Group (CI's unsigned ones): nothing is kept then.
public struct WidgetSnapshotStore {
    public static let fileName = "home-widget.json"
    /// What WidgetKit calls this widget. Changing it takes the widget off people's Home Screens.
    public static let kind = "LoreNight"

    public let folder: URL?
    public init(folder: URL?) { self.folder = folder }

    private var file: URL? { folder?.appendingPathComponent(Self.fileName) }

    public func read() -> WidgetSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Changes what is kept. True when the widget has something new to draw.
    @discardableResult
    public func update(_ change: (inout WidgetSnapshot) -> Void) -> Bool {
        guard let file else { return false }
        let old = read()
        var new = old ?? WidgetSnapshot()
        change(&new)
        guard new != old, let data = try? JSONEncoder().encode(new) else { return false }
        #if os(iOS)
        // Read while the phone is locked too: the Home Screen redraws then.
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        return (try? data.write(to: file, options: options)) != nil
    }

    /// Nothing of this account's is left. True when there was something.
    @discardableResult
    public func clear() -> Bool {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return false }
        do { try FileManager.default.removeItem(at: file) } catch { try? Data().write(to: file) }
        return true
    }
}

// MARK: - The example

extension WidgetSnapshot {
    /// The widget gallery's picture for someone with no night to show yet, and the screenshots'. It's
    /// never on a Home Screen.
    public static let example: WidgetSnapshot = {
        let stops: [(name: String, minutes: Int?, latitude: Double?, longitude: Double?)] = [
            ("Dante", 20 * 60 + 15, 40.7289, -74.0016), ("Bar Pisellino", 21 * 60 + 40, 40.7345, -74.0024),
            ("Employees Only", 23 * 60 + 5, 40.7334, -74.0061), ("Smalls", 80, 40.7344, -74.0027),
        ]
        let date = "2026-12-19"
        return WidgetSnapshot(nights: [
            Night(id: "0f0e0d0c-0000-4000-8000-000000000000", title: "WV Holiday Bar Crawl", date: date,
                  stops: stops.map(\.name),
                  stars: WidgetStars.shape(stops.map { stop in
                      stop.latitude.flatMap { lat in stop.longitude.map { (latitude: lat, longitude: $0) } }
                  }),
                  sky: NightSkyMoment.known(date: date, stops: stops).map(Sky.init)),
        ])
    }()
}
