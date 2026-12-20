import Foundation

// The faint real sky behind a night's name (Noah's design, Dec 19): the stars, the stick figures and
// the moon as they stood over the night's last stop at its time. It sits on the dark ground under
// the photo, never on the photo. The App Clip draws it (LoreClip/ClipSky.swift); this file is the
// sky itself, all on the phone, Foundation only: no network, no location.
//
// Accuracy is about a degree, which is plenty for a 393-point-wide drawing:
//   - stars: J2000 positions (the catalog in NightSkyCatalog.swift), Greenwich mean sidereal time,
//     no precession or refraction;
//   - the Sun: the Astronomical Almanac's low-precision formula;
//   - the Moon: the main terms of Meeus, Astronomical Algorithms (ch. 47), with its parallax;
//   - the phase: the Moon's illuminated fraction (Meeus ch. 48).
// NightSkyTests checks it against astronomy-engine (the mockup's library) on three nights.

public enum NightSky {
    public enum Tint: String, Equatable { case b, w, y, o, r }

    public struct Star: Equatable {
        public let ra: Double
        public let dec: Double
        public let mag: Double
        public let tint: Tint
    }

    public struct Figure {
        public let name: String
        public let segments: [(Int, Int)]
    }

    /// Altitude above the horizon and azimuth from north through east, in degrees.
    public struct Horizontal: Equatable {
        public let alt: Double
        public let az: Double
        public init(alt: Double, az: Double) {
            self.alt = alt
            self.az = az
        }
    }

    public struct Moon: Equatable {
        public let position: Horizontal
        /// 0 (new) to 1 (full).
        public let fraction: Double
        /// The Moon's ecliptic longitude minus the Sun's, 0..<360: under 180 is waxing.
        public let phase: Double
        public var isUp: Bool { position.alt > 0 }
        public var isWaxing: Bool { phase < 180 }
    }

    /// The whole sky at one moment over one place.
    public struct Sky {
        public let date: Date
        public let latitude: Double
        public let longitude: Double
        /// One per catalog star, in catalog order.
        public let stars: [Horizontal]
        public let moon: Moon
        public let sun: Horizontal
    }

    /// Where Lore's nights are when a stop has no coordinates: the West Village.
    public static let defaultLatitude = 40.7336
    public static let defaultLongitude = -74.0027

    // MARK: Time

    static let d2r = Double.pi / 180

    /// Days since J2000.0 (2000-01-01 12:00 TT, taken as UT here).
    static func daysSinceJ2000(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545.0
    }

    /// Greenwich mean sidereal time, in hours (0..<24).
    public static func siderealTime(_ date: Date) -> Double {
        let d = daysSinceJ2000(date)
        return wrap(18.697_374_558 + 24.065_709_824_419_08 * d, 24)
    }

    // MARK: Positions

    /// Equatorial (RA hours, Dec degrees) to the horizon, for an observer at `latitude`,
    /// `longitude` (east positive).
    public static func horizontal(raHours: Double, decDegrees: Double, latitude: Double,
                                  longitude: Double, date: Date) -> Horizontal {
        let lst = siderealTime(date) + longitude / 15
        let ha = (lst - raHours) * 15 * d2r
        let dec = decDegrees * d2r, lat = latitude * d2r
        let sinAlt = sin(dec) * sin(lat) + cos(dec) * cos(lat) * cos(ha)
        let alt = asin(max(-1, min(1, sinAlt)))
        let az = atan2(-sin(ha) * cos(dec), sin(dec) * cos(lat) - cos(dec) * sin(lat) * cos(ha))
        return Horizontal(alt: alt / d2r, az: wrap(az / d2r, 360))
    }

    /// The Sun's RA (hours), Dec and ecliptic longitude (degrees).
    static func sun(_ date: Date) -> (ra: Double, dec: Double, lon: Double) {
        let n = daysSinceJ2000(date)
        let l = 280.460 + 0.985_647_4 * n
        let g = (357.528 + 0.985_600_3 * n) * d2r
        let lambda = wrap(l + 1.915 * sin(g) + 0.020 * sin(2 * g), 360)
        let eps = (23.439 - 0.000_000_4 * n) * d2r
        let lr = lambda * d2r
        let ra = atan2(cos(eps) * sin(lr), cos(lr))
        let dec = asin(sin(eps) * sin(lr))
        return (wrap(ra / d2r, 360) / 15, dec / d2r, lambda)
    }

    /// The Moon's geocentric RA (hours), Dec, ecliptic longitude (degrees), distance (km) and
    /// illuminated fraction.
    static func moon(_ date: Date) -> (ra: Double, dec: Double, lon: Double, km: Double, fraction: Double) {
        let t = daysSinceJ2000(date) / 36_525
        let lp = 218.316_447_7 + 481_267.881_234_21 * t
        let d = (297.850_192_1 + 445_267.111_403_4 * t) * d2r
        let m = (357.529_109_2 + 35_999.050_290_9 * t) * d2r
        let mp = (134.963_396_4 + 477_198.867_505_5 * t) * d2r
        let f = (93.272_095_0 + 483_202.017_523_3 * t) * d2r
        let lon = lp + 6.288_774 * sin(mp) + 1.274_027 * sin(2 * d - mp) + 0.658_314 * sin(2 * d)
            + 0.213_618 * sin(2 * mp) - 0.185_116 * sin(m) - 0.114_332 * sin(2 * f)
            + 0.058_793 * sin(2 * d - 2 * mp) + 0.057_066 * sin(2 * d - m - mp) + 0.053_322 * sin(2 * d + mp)
            + 0.045_758 * sin(2 * d - m) - 0.040_923 * sin(m - mp) - 0.034_720 * sin(d) - 0.030_383 * sin(m + mp)
        let lat = 5.128_122 * sin(f) + 0.280_602 * sin(mp + f) + 0.277_693 * sin(mp - f)
            + 0.173_237 * sin(2 * d - f) + 0.055_413 * sin(2 * d - mp + f) + 0.046_271 * sin(2 * d - mp - f)
        let km = 385_000.56 - 20_905.355 * cos(mp) - 3_699.111 * cos(2 * d - mp) - 2_955.968 * cos(2 * d)
            - 569.925 * cos(2 * mp)
        let eps = (23.439_291 - 0.013_004_2 * t) * d2r
        let lr = wrap(lon, 360) * d2r, br = lat * d2r
        let ra = atan2(sin(lr) * cos(eps) - tan(br) * sin(eps), cos(lr))
        let dec = asin(sin(br) * cos(eps) + cos(br) * sin(eps) * sin(lr))
        // Meeus 48.4: the phase angle from the elongation terms.
        let i = 180 - d / d2r - 6.289 * sin(mp) + 2.100 * sin(m) - 1.274 * sin(2 * d - mp)
            - 0.658 * sin(2 * d) - 0.214 * sin(2 * mp) - 0.110 * sin(d)
        let fraction = (1 + cos(i * d2r)) / 2
        return (wrap(ra / d2r, 360) / 15, dec / d2r, wrap(lon, 360), km, fraction)
    }

    /// The sky over (`latitude`, `longitude`) at `date`.
    public static func sky(at date: Date, latitude: Double, longitude: Double) -> Sky {
        let stars = catalog.map {
            horizontal(raHours: $0.ra, decDegrees: $0.dec, latitude: latitude, longitude: longitude, date: date)
        }
        let s = sun(date)
        let sunPos = horizontal(raHours: s.ra, decDegrees: s.dec, latitude: latitude, longitude: longitude, date: date)
        let m = moon(date)
        let geo = horizontal(raHours: m.ra, decDegrees: m.dec, latitude: latitude, longitude: longitude, date: date)
        // Seen from the ground the Moon sits lower than from the Earth's centre, by up to a degree.
        let parallax = asin(6_378.14 / m.km) / d2r
        let topo = Horizontal(alt: geo.alt - parallax * cos(geo.alt * d2r), az: geo.az)
        let moon = Moon(position: topo, fraction: max(0, min(1, m.fraction)), phase: wrap(m.lon - s.lon, 360))
        return Sky(date: date, latitude: latitude, longitude: longitude, stars: stars, moon: moon, sun: sunPos)
    }

    // MARK: The night's moment

    /// The moment of a night's last stop: `date` (yyyy-MM-dd) and `minutes` after midnight, local
    /// time in `timeZone`. Lore stores after-midnight stops on the night's own date, so a time
    /// before 6 AM is the next morning (1:20 AM on Dec 19's night is Dec 20). With no time, 11 PM.
    public static func moment(date: String, minutes: Int?,
                              timeZone: TimeZone = TimeZone(identifier: "America/New_York") ?? .current) -> Date? {
        guard let day = ymd(date) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let m = minutes.map { (($0 % 1440) + 1440) % 1440 } ?? 23 * 60
        let comps = DateComponents(year: day.y, month: day.m, day: day.d, hour: m / 60, minute: m % 60)
        guard let at = cal.date(from: comps) else { return nil }
        return m < 6 * 60 ? cal.date(byAdding: .day, value: 1, to: at) : at
    }

    static func ymd(_ s: String) -> (y: Int, m: Int, d: Int)? {
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    // MARK: The drawing

    /// A point on the drawing: a stereographic sky chart held overhead, zenith in the middle, the
    /// horizon on a circle of radius `radius`, north up and east on the left.
    public static func project(_ h: Horizontal, radius: Double) -> (x: Double, y: Double) {
        let r = radius * tan((90 - h.alt) * d2r / 2)
        return (-r * sin(h.az * d2r), -r * cos(h.az * d2r))
    }

    /// The figures mostly above the horizon (60% of their stars, centre above 10 degrees), best
    /// known first. The first is drawn a little brighter.
    public static func figuresUp(_ sky: Sky) -> [String] {
        figures.compactMap { fig -> (String, Int)? in
            let keys = Set(fig.segments.flatMap { [$0.0, $0.1] })
            let up = keys.filter { sky.stars[$0].alt > 0 }
            guard !keys.isEmpty, Double(up.count) / Double(keys.count) >= 0.6 else { return nil }
            var v = (0.0, 0.0, 0.0)
            for k in up {
                let h = sky.stars[k]
                v.0 += cos(h.alt * d2r) * cos(h.az * d2r)
                v.1 += cos(h.alt * d2r) * sin(h.az * d2r)
                v.2 += sin(h.alt * d2r)
            }
            let n = (v.0 * v.0 + v.1 * v.1 + v.2 * v.2).squareRoot()
            guard n > 0, asin(v.2 / n) / d2r > 10 else { return nil }
            return (fig.name, fame.firstIndex(of: fig.name) ?? fame.count)
        }
        .sorted { $0.1 < $1.1 }
        .map { $0.0 }
    }

    static let fame = ["Orion", "Big Dipper", "Scorpius", "Cygnus", "Cassiopeia", "Leo", "Gemini", "Taurus",
                       "Lyra", "Pegasus", "Canis Major", "Sagittarius", "Aquila", "Bootes", "Perseus", "Auriga",
                       "Little Dipper", "Corona Borealis", "Hercules", "Virgo", "Andromeda", "Cepheus", "Canis Minor"]

    /// Which way the Moon's lit edge faces on the drawing, in degrees (0 is +x, y down): a small
    /// step from the Moon toward the Sun, projected.
    public static func limbAngle(_ sky: Sky, radius: Double) -> Double {
        func vec(_ h: Horizontal) -> (Double, Double, Double) {
            (cos(h.alt * d2r) * cos(h.az * d2r), cos(h.alt * d2r) * sin(h.az * d2r), sin(h.alt * d2r))
        }
        let m = vec(sky.moon.position), s = vec(sky.sun)
        let dot = m.0 * s.0 + m.1 * s.1 + m.2 * s.2
        let d = (s.0 - dot * m.0, s.1 - dot * m.1, s.2 - dot * m.2)
        let q = (m.0 + 0.03 * d.0, m.1 + 0.03 * d.1, m.2 + 0.03 * d.2)
        let n = (q.0 * q.0 + q.1 * q.1 + q.2 * q.2).squareRoot()
        let qh = Horizontal(alt: asin(q.2 / n) / d2r, az: wrap(atan2(q.1, q.0) / d2r, 360))
        let a = project(sky.moon.position, radius: radius), b = project(qh, radius: radius)
        return atan2(b.y - a.y, b.x - a.x) / d2r
    }

    /// The moon for VoiceOver: "waxing gibbous", "full", ...
    public static func phaseName(_ moon: Moon) -> String {
        let k = moon.fraction
        if k < 0.03 { return "new" }
        if k > 0.97 { return "full" }
        if (0.45...0.55).contains(k) { return moon.isWaxing ? "first quarter" : "last quarter" }
        return (moon.isWaxing ? "waxing " : "waning ") + (k < 0.5 ? "crescent" : "gibbous")
    }

    /// "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion." The line VoiceOver reads.
    public static func spokenLine(_ sky: Sky, stopName: String, time: String?) -> String {
        let at = time.map { " at \($0)" } ?? ""
        let moon = sky.moon.isUp ? phaseName(sky.moon) + " moon" : "no moon yet"
        let figure = figuresUp(sky).first.map { ", " + ($0 == "Bootes" ? "Boötes" : $0) } ?? ""
        return "Sky over \(stopName)\(at): \(moon)\(figure)."
    }

    static func wrap(_ x: Double, _ m: Double) -> Double {
        let r = x.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }
}
