import Foundation

// The sky over a night: where the stars, the Moon, the Sun and the bright planets were, seen from
// the night's last stop at its time. All on the phone, from the place and time the night already
// has: nothing new is collected and nothing leaves the phone.
//
// The maths is Paul Schlyter's "How to compute planetary positions" (orbital elements of date,
// the Moon's main perturbations, Jupiter and Saturn's great inequality, the Moon's topocentric
// parallax), plus precession for the catalog's J2000 stars and the standard refraction near the
// horizon. Checked against astronomy-engine 2.1.19 (MIT), which drew the mockups, on 3,000 random
// times from 2015 to 2035 at five places: stars within 0.01°, the Sun 0.02°, the planets 0.04°,
// the Moon 0.1° and its lit fraction 0.002 (NightSkyAstronomyTests has fixed cases).

/// Where something is in the sky: altitude above the horizon and azimuth from north through east,
/// in degrees. Refraction is included, as an eye would see it.
public struct SkyPosition: Equatable {
    public var altitude: Double
    public var azimuth: Double

    public init(altitude: Double, azimuth: Double) {
        self.altitude = altitude
        self.azimuth = azimuth
    }

    /// True when it's above the horizon.
    public var isUp: Bool { altitude > 0 }

    /// The angle between two positions, in degrees.
    public func degrees(to other: SkyPosition) -> Double {
        let c = sind(altitude) * sind(other.altitude)
            + cosd(altitude) * cosd(other.altitude) * cosd(azimuth - other.azimuth)
        return acos(min(1, max(-1, c))) / degree
    }
}

/// A place on Earth, in degrees (north and east positive).
public struct NightSkyPlace: Equatable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Manhattan: for a night none of whose stops has a place (older nights, unresolved names).
    /// Lore launches in New York, so it's the sky most of those nights had.
    public static let newYork = NightSkyPlace(latitude: 40.7306, longitude: -73.9866)
}

/// The Moon as the night saw it.
public struct NightSkyMoon: Equatable {
    public var position: SkyPosition
    /// Geocentric ecliptic longitude of the Moon minus the Sun's, 0..<360: 0 new, 90 first
    /// quarter, 180 full, 270 last quarter.
    public var phase: Double
    /// How much of the disc is lit, 0...1.
    public var litFraction: Double

    public init(position: SkyPosition, phase: Double, litFraction: Double) {
        self.position = position
        self.phase = phase
        self.litFraction = litFraction
    }

    /// "waxing gibbous", "full", "new", "last quarter"...
    public var phaseName: String {
        if litFraction < 0.03 { return "new" }
        if litFraction > 0.97 { return "full" }
        let waxing = phase < 180
        if litFraction >= 0.45 && litFraction <= 0.55 { return waxing ? "first quarter" : "last quarter" }
        return (waxing ? "waxing " : "waning ") + (litFraction < 0.5 ? "crescent" : "gibbous")
    }
}

public struct NightSkyPlanet: Equatable {
    public var name: String
    public var position: SkyPosition
    /// Visual magnitude: smaller is brighter.
    public var magnitude: Double

    public init(name: String, position: SkyPosition, magnitude: Double) {
        self.name = name
        self.position = position
        self.magnitude = magnitude
    }
}

/// Everything in the sky at one place and time.
public struct NightSkySnapshot: Equatable {
    public var place: NightSkyPlace
    public var time: Date
    /// Every catalog star, by key ("aOri" is Betelgeuse).
    public var stars: [String: SkyPosition]
    public var moon: NightSkyMoon
    public var sun: SkyPosition
    /// Venus, Mars, Jupiter and Saturn, in that order.
    public var planets: [NightSkyPlanet]

    public init(place: NightSkyPlace, time: Date, stars: [String: SkyPosition], moon: NightSkyMoon,
                sun: SkyPosition, planets: [NightSkyPlanet]) {
        self.place = place
        self.time = time
        self.stars = stars
        self.moon = moon
        self.sun = sun
        self.planets = planets
    }

    /// The sky at `place` at `time`.
    public init(place: NightSkyPlace, time: Date) {
        self = NightSkyAstronomy.snapshot(place: place, time: time)
    }
}

public enum NightSkyAstronomy {
    /// The planets the sky draws, in order.
    public static let planetNames = ["Venus", "Mars", "Jupiter", "Saturn"]

    public static func snapshot(place: NightSkyPlace, time: Date) -> NightSkySnapshot {
        let d = dayNumber(time)
        let ecl = obliquity(d)
        let lst = localSiderealTime(time, longitude: place.longitude)
        let lat = place.latitude
        // Precession since J2000 (d = 1.5), along the ecliptic.
        let precession = 3.82394e-5 * (d - 1.5)

        var stars: [String: SkyPosition] = [:]
        for star in NightSkyCatalog.stars {
            let e = equatorialToEcliptic(ra: star.raHours * 15, dec: star.decDegrees, obliquity: 23.4393)
            let q = eclipticToEquatorial(lon: e.lon + precession, lat: e.lat, obliquity: ecl)
            stars[star.key] = horizontal(ra: q.ra, dec: q.dec, lst: lst, latitude: lat)
        }

        let sun = sunEcliptic(d)
        let sunEq = eclipticToEquatorial(lon: sun.lon, lat: 0, obliquity: ecl)
        let sunPos = horizontal(ra: sunEq.ra, dec: sunEq.dec, lst: lst, latitude: lat)

        let moon = moonEcliptic(d)
        let moonEq = eclipticToEquatorial(lon: moon.lon, lat: moon.lat, obliquity: ecl)
        // Topocentric: the Moon is close enough that where you stand moves it by up to a degree.
        let parallax = asind(1 / moon.r)
        let gclat = lat - 0.1924 * sind(2 * lat)
        let rho = 0.99833 + 0.00167 * cosd(2 * lat)
        let ha = lst - moonEq.ra
        let g = atan2d(tand(gclat), cosd(ha))
        let topRA = moonEq.ra - parallax * rho * cosd(gclat) * sind(ha) / cosd(moonEq.dec)
        let topDec: Double
        if abs(g) < 1e-9 {
            topDec = moonEq.dec - parallax * rho * sind(-moonEq.dec) * cosd(ha)
        } else {
            topDec = moonEq.dec - parallax * rho * sind(gclat) * sind(g - moonEq.dec) / sind(g)
        }
        let moonPos = horizontal(ra: topRA, dec: topDec, lst: lst, latitude: lat)
        let elongation = acos(min(1, max(-1, cosd(moon.lat) * cosd(moon.lon - sun.lon)))) / degree
        let moonState = NightSkyMoon(position: moonPos, phase: rev(moon.lon - sun.lon),
                                     litFraction: (1 - cosd(elongation)) / 2)

        let planets = planetNames.map { name -> NightSkyPlanet in
            let p = planetGeocentric(name, d)
            let q = eclipticToEquatorial(lon: p.lon, lat: p.lat, obliquity: ecl)
            return NightSkyPlanet(name: name, position: horizontal(ra: q.ra, dec: q.dec, lst: lst, latitude: lat),
                                  magnitude: p.magnitude)
        }
        return NightSkySnapshot(place: place, time: time, stars: stars, moon: moonState, sun: sunPos,
                                planets: planets)
    }

    // MARK: Time

    /// Days since 2000 Jan 0.0 UT (Schlyter's day number).
    static func dayNumber(_ time: Date) -> Double {
        time.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_543.5
    }

    static func obliquity(_ d: Double) -> Double { 23.4393 - 3.563e-7 * d }

    /// Local sidereal time in degrees.
    static func localSiderealTime(_ time: Date, longitude: Double) -> Double {
        let d = dayNumber(time)
        let sun = sunEcliptic(d)
        let meanLongitude = rev(sun.meanAnomaly + sun.perihelion)
        let seconds = time.timeIntervalSince1970
        let hours = (seconds / 3600).truncatingRemainder(dividingBy: 24)
        let ut = hours < 0 ? hours + 24 : hours
        return rev(meanLongitude + 180 + ut * 15 + longitude)
    }

    // MARK: Coordinates

    static func eclipticToEquatorial(lon: Double, lat: Double, obliquity ecl: Double) -> (ra: Double, dec: Double) {
        let x = cosd(lon) * cosd(lat), y = sind(lon) * cosd(lat), z = sind(lat)
        let ye = y * cosd(ecl) - z * sind(ecl)
        let ze = y * sind(ecl) + z * cosd(ecl)
        return (rev(atan2d(ye, x)), atan2d(ze, (x * x + ye * ye).squareRoot()))
    }

    static func equatorialToEcliptic(ra: Double, dec: Double, obliquity ecl: Double) -> (lon: Double, lat: Double) {
        let x = cosd(ra) * cosd(dec), y = sind(ra) * cosd(dec), z = sind(dec)
        let ye = y * cosd(ecl) + z * sind(ecl)
        let ze = -y * sind(ecl) + z * cosd(ecl)
        return (rev(atan2d(ye, x)), atan2d(ze, (x * x + ye * ye).squareRoot()))
    }

    /// Altitude and azimuth (north through east), refraction included.
    static func horizontal(ra: Double, dec: Double, lst: Double, latitude lat: Double) -> SkyPosition {
        let ha = lst - ra
        let x = cosd(ha) * cosd(dec), y = sind(ha) * cosd(dec), z = sind(dec)
        let xh = x * sind(lat) - z * cosd(lat)
        let zh = x * cosd(lat) + z * sind(lat)
        let az = rev(atan2d(y, xh) + 180)
        let alt = atan2d(zh, (xh * xh + y * y).squareRoot())
        return SkyPosition(altitude: alt + refraction(alt), azimuth: az)
    }

    /// Standard atmospheric refraction in degrees (astronomy-engine's "normal").
    static func refraction(_ altitude: Double) -> Double {
        let hd = max(altitude, -1)
        var r = 1.02 / tand(hd + 10.3 / (hd + 5.11)) / 60
        if altitude < -1 { r *= (altitude + 90) / 89 }
        return r
    }

    // MARK: Orbits

    static func kepler(_ meanAnomaly: Double, _ e: Double) -> Double {
        let m = rev(meanAnomaly)
        var ecc = m + (e / degree) * sind(m) * (1 + e * cosd(m))
        for _ in 0..<8 {
            let step = (ecc - (e / degree) * sind(ecc) - m) / (1 - e * cosd(ecc))
            ecc -= step
            if abs(step) < 1e-7 { break }
        }
        return ecc
    }

    struct SunState {
        var lon: Double
        var r: Double
        var x: Double
        var y: Double
        var meanAnomaly: Double
        var perihelion: Double
    }

    static func sunEcliptic(_ d: Double) -> SunState {
        let w = 282.9404 + 4.70935e-5 * d
        let e = 0.016709 - 1.151e-9 * d
        let m = rev(356.0470 + 0.9856002585 * d)
        let ecc = kepler(m, e)
        let xv = cosd(ecc) - e
        let yv = (1 - e * e).squareRoot() * sind(ecc)
        let v = atan2d(yv, xv)
        let r = (xv * xv + yv * yv).squareRoot()
        let lon = rev(v + w)
        return SunState(lon: lon, r: r, x: r * cosd(lon), y: r * sind(lon), meanAnomaly: m, perihelion: w)
    }

    /// Heliocentric (or, for the Moon, geocentric) ecliptic position from orbital elements.
    static func orbit(n: Double, i: Double, w: Double, a: Double, e: Double, m: Double)
        -> (lon: Double, lat: Double, r: Double) {
        let ecc = kepler(m, e)
        let xv = a * (cosd(ecc) - e)
        let yv = a * (1 - e * e).squareRoot() * sind(ecc)
        let v = atan2d(yv, xv)
        let r = (xv * xv + yv * yv).squareRoot()
        let xh = r * (cosd(n) * cosd(v + w) - sind(n) * sind(v + w) * cosd(i))
        let yh = r * (sind(n) * cosd(v + w) + cosd(n) * sind(v + w) * cosd(i))
        let zh = r * (sind(v + w) * sind(i))
        return (rev(atan2d(yh, xh)), atan2d(zh, (xh * xh + yh * yh).squareRoot()), r)
    }

    /// The Moon's geocentric ecliptic longitude and latitude (degrees) and distance (Earth radii).
    static func moonEcliptic(_ d: Double) -> (lon: Double, lat: Double, r: Double) {
        let n = 125.1228 - 0.0529538083 * d
        let w = 318.0634 + 0.1643573223 * d
        let m = 115.3654 + 13.0649929509 * d
        let o = orbit(n: n, i: 5.1454, w: w, a: 60.2666, e: 0.054900, m: m)
        let sun = sunEcliptic(d)
        let ms = sun.meanAnomaly
        let mm = rev(m)
        let ls = rev(sun.meanAnomaly + sun.perihelion)
        let lm = rev(mm + rev(w) + rev(n))
        let dm = rev(lm - ls)
        let f = rev(lm - rev(n))
        var lon = o.lon
        lon += -1.274 * sind(mm - 2 * dm) + 0.658 * sind(2 * dm) - 0.186 * sind(ms)
        lon += -0.059 * sind(2 * mm - 2 * dm) - 0.057 * sind(mm - 2 * dm + ms) + 0.053 * sind(mm + 2 * dm)
        lon += 0.046 * sind(2 * dm - ms) + 0.041 * sind(mm - ms) - 0.035 * sind(dm)
        lon += -0.031 * sind(mm + ms) - 0.015 * sind(2 * f - 2 * dm) + 0.011 * sind(mm - 4 * dm)
        var lat = o.lat
        lat += -0.173 * sind(f - 2 * dm) - 0.055 * sind(mm - f - 2 * dm) - 0.046 * sind(mm + f - 2 * dm)
        lat += 0.033 * sind(f + 2 * dm) + 0.017 * sind(2 * mm + f)
        let r = o.r - 0.58 * cosd(mm - 2 * dm) - 0.46 * cosd(2 * dm)
        return (rev(lon), lat, r)
    }

    /// N, i, w, a, e, M for a planet on day `d`.
    static func elements(_ name: String, _ d: Double) -> (n: Double, i: Double, w: Double, a: Double, e: Double, m: Double) {
        switch name {
        case "Venus":
            return (76.6799 + 2.46590e-5 * d, 3.3946 + 2.75e-8 * d, 54.8910 + 1.38374e-5 * d,
                    0.723330, 0.006773 - 1.302e-9 * d, 48.0052 + 1.6021302244 * d)
        case "Mars":
            return (49.5574 + 2.11081e-5 * d, 1.8497 - 1.78e-8 * d, 286.5016 + 2.92961e-5 * d,
                    1.523688, 0.093405 + 2.516e-9 * d, 18.6021 + 0.5240207766 * d)
        case "Jupiter":
            return (100.4542 + 2.76854e-5 * d, 1.3030 - 1.557e-7 * d, 273.8777 + 1.64505e-5 * d,
                    5.20256, 0.048498 + 4.469e-9 * d, 19.8950 + 0.0830853001 * d)
        default: // Saturn
            return (113.6634 + 2.38980e-5 * d, 2.4886 - 1.081e-7 * d, 339.3939 + 2.97661e-5 * d,
                    9.55475, 0.055546 - 9.499e-9 * d, 316.9670 + 0.0334442282 * d)
        }
    }

    /// A planet's geocentric ecliptic longitude and latitude, and its magnitude.
    static func planetGeocentric(_ name: String, _ d: Double) -> (lon: Double, lat: Double, magnitude: Double) {
        let el = elements(name, d)
        let h = orbit(n: el.n, i: el.i, w: el.w, a: el.a, e: el.e, m: el.m)
        var lon = h.lon, lat = h.lat
        let mj = rev(19.8950 + 0.0830853001 * d)
        let msat = rev(316.9670 + 0.0334442282 * d)
        if name == "Jupiter" {
            lon += -0.332 * sind(2 * mj - 5 * msat - 67.6) - 0.056 * sind(2 * mj - 2 * msat + 21)
            lon += 0.042 * sind(3 * mj - 5 * msat + 21) - 0.036 * sind(mj - 2 * msat)
            lon += 0.022 * cosd(mj - msat) + 0.023 * sind(2 * mj - 3 * msat + 52) - 0.016 * sind(mj - 5 * msat - 69)
        } else if name == "Saturn" {
            lon += 0.812 * sind(2 * mj - 5 * msat - 67.6) - 0.229 * cosd(2 * mj - 4 * msat - 2)
            lon += 0.119 * sind(mj - 2 * msat - 3) + 0.046 * sind(2 * mj - 6 * msat - 69)
            lon += 0.014 * sind(mj - 3 * msat + 32)
            lat += -0.020 * cosd(2 * mj - 4 * msat - 2) + 0.018 * sind(2 * mj - 6 * msat - 49)
        }
        let sun = sunEcliptic(d)
        let r = h.r
        let xh = r * cosd(lon) * cosd(lat), yh = r * sind(lon) * cosd(lat), zh = r * sind(lat)
        let xg = xh + sun.x, yg = yh + sun.y, zg = zh
        let dist = (xg * xg + yg * yg + zg * zg).squareRoot()
        let glon = rev(atan2d(yg, xg))
        let glat = atan2d(zg, (xg * xg + yg * yg).squareRoot())
        let cosPhase = (r * r + dist * dist - sun.r * sun.r) / (2 * r * dist)
        let fv = acos(min(1, max(-1, cosPhase))) / degree
        let base = 5 * log10(r * dist)
        let magnitude: Double
        switch name {
        case "Venus": magnitude = -4.34 + base + 0.013 * fv + 4.2e-7 * fv * fv * fv
        case "Mars": magnitude = -1.51 + base + 0.016 * fv
        case "Jupiter": magnitude = -9.25 + base + 0.014 * fv
        default:
            // Saturn, with its rings' tilt toward us.
            let ir = 28.06, nr = 169.51 + 3.82e-5 * d
            let b = asind(sind(glat) * cosd(ir) - cosd(glat) * sind(ir) * sind(glon - nr))
            magnitude = -9.0 + base + 0.044 * fv + (-2.6 * abs(sind(b)) + 1.2 * sind(b) * sind(b))
        }
        return (glon, glat, magnitude)
    }
}

// MARK: - Degrees

let degree = Double.pi / 180
func rev(_ x: Double) -> Double { x - (x / 360).rounded(.down) * 360 }
func sind(_ x: Double) -> Double { sin(x * degree) }
func cosd(_ x: Double) -> Double { cos(x * degree) }
func tand(_ x: Double) -> Double { tan(x * degree) }
func asind(_ x: Double) -> Double { asin(min(1, max(-1, x))) / degree }
func atan2d(_ y: Double, _ x: Double) -> Double { atan2(y, x) / degree }
