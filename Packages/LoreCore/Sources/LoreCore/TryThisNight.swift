import Foundation

// "Try this night" (launch version, mockups/tonight/v2): the first item in a night's •••. It goes
// straight to the iOS share sheet with the night's link and one prefilled line, so the group chat
// does the rest. There is no plan, no "I'm in" and no list. Kept apart from the views so the rules
// can be tested.

public enum TryThisNight {
    /// The menu item's title.
    public static let title = "Try this night"

    /// The prefilled line that goes with the link:
    /// - "this, for NYE? 🥂" on Dec 29–31 (all day);
    /// - "this, tonight? 👀" Thursday to Saturday from 3 PM;
    /// - "this, this weekend? 👀" at any other time.
    public static func line(at date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .weekday, .hour], from: date)
        if parts.month == 12, let day = parts.day, (29...31).contains(day) {
            return nyeLine
        }
        // `weekday` is 1 for Sunday whatever the calendar's first day: 5 Thu, 6 Fri, 7 Sat.
        if let weekday = parts.weekday, (5...7).contains(weekday), let hour = parts.hour, hour >= 15 {
            return tonightLine
        }
        return weekendLine
    }

    public static let tonightLine = "this, tonight? 👀"
    public static let weekendLine = "this, this weekend? 👀"
    public static let nyeLine = "this, for NYE? 🥂"

    /// The night's web link: the invite page with `?night=<id>`.
    // TODO(Ben): invite.html needs a route view for `?night=` (title, first names, map, stops and
    // times, "Get the app"; no photos or scores). Until then the page shows the plain invite.
    public static func link(nightId: String) -> String {
        "\(Invite.baseURL)?night=\(nightId.lowercased())"
    }

    /// Whether a night's ••• offers "Try this night".
    /// - Only a night saved on the server: the link needs its id (not sample or example nights,
    ///   and not one still saving).
    /// - Only with at least one stop: there is no route to try otherwise.
    /// - Your own night only once it's known to be public. A private ("Only me") night, or one
    ///   whose visibility couldn't be loaded, hides the item.
    /// - Someone else's night: you can only see their public nights, so it shows.
    public static func isOffered(isServerNight: Bool, stopCount: Int, isOwnNight: Bool,
                                 ownNightIsPrivate: Bool?) -> Bool {
        guard isServerNight, stopCount > 0 else { return false }
        if isOwnNight { return ownNightIsPrivate == false }
        return true
    }

    /// One stop on the route preview: its name and start time ("8 PM"), when it has one.
    public struct Stop: Equatable {
        public let name: String
        public let time: String?
        /// Where it sits on the map strip, 0...1 across and down. Nil when the stop has no place.
        public let point: StripPoint?

        public init(name: String, time: String?, point: StripPoint?) {
            self.name = name
            self.time = time
            self.point = point
        }
    }

    public struct StripPoint: Equatable {
        public let x: Double
        public let y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// The route preview's stops, in the order of the night: blank names dropped, times as
    /// "8 PM", and each stop's place on the map strip (`stripPoints`).
    public static func stops(names: [String], minutes: [Int?], coordinates: [(lat: Double, lng: Double)?])
        -> [Stop] {
        let count = names.count
        let mins = (0..<count).map { $0 < minutes.count ? minutes[$0] : nil }
        let coords = (0..<count).map { $0 < coordinates.count ? coordinates[$0] : nil }
        let points = stripPoints(coords)
        return (0..<count).compactMap { i in
            let name = names[i].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return Stop(name: name, time: mins[i].map(routeStartTime), point: points[i])
        }
    }

    /// Where each stop goes on a wide map strip, 0...1 each way with a margin of `inset`.
    /// With two or more placed stops their real positions are fitted to the strip (north up,
    /// one scale for both axes, so the shape of the route is kept). With fewer, every stop is
    /// spaced evenly along the middle. A stop with no place gets nil when the others are placed.
    public static func stripPoints(_ coords: [(lat: Double, lng: Double)?], inset: Double = 0.12,
                                   aspect: Double = 3) -> [StripPoint?] {
        let placed = coords.compactMap { $0 }
        guard placed.count >= 2 else {
            let n = coords.count
            return (0..<n).map { i in
                StripPoint(x: n == 1 ? 0.5 : inset + (1 - 2 * inset) * Double(i) / Double(n - 1), y: 0.5)
            }
        }
        // Longitude degrees shrink with latitude; scale them so the shape isn't stretched.
        let midLat = placed.map(\.lat).reduce(0, +) / Double(placed.count)
        let k = cos(midLat * .pi / 180)
        let xs = placed.map { $0.lng * k }
        let ys = placed.map { $0.lat }
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let spanX = maxX - minX, spanY = maxY - minY
        // Measured in strip heights: the strip is `aspect` heights wide. `s` is strip heights per
        // degree, the largest that fits both spans inside the margins.
        let usable = 1 - 2 * inset
        let fitX = spanX > 0 ? usable * aspect / spanX : Double.infinity
        let fitY = spanY > 0 ? usable / spanY : Double.infinity
        let s = min(fitX, fitY).isFinite ? min(fitX, fitY) : 0
        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
        return coords.map { c in
            guard let c else { return nil }
            let px = 0.5 + (c.lng * k - cx) * s / aspect
            let py = 0.5 - (c.lat - cy) * s
            return StripPoint(x: min(max(px, 0), 1), y: min(max(py, 0), 1))
        }
    }
}
