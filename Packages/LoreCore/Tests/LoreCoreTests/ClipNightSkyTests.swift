import XCTest
@testable import LoreCore

/// The real sky behind a night's name (NightSky.swift), checked against astronomy-engine 2.1.19 (the
/// mockup's library) on three nights over Manhattan. The reference values were computed once with
/// astronomy-engine and are written in here, so the test is offline. Within 1.5 degrees is plenty
/// for the drawing.
// Launch 1.1: #368's own sky (LoreClip), moved here from NightSkyTests.swift, which #367 also adds.
final class ClipNightSkyTests: XCTestCase {
    struct Ref {
        let iso: String, lat: Double, lon: Double
        let moon: (Double, Double), sun: (Double, Double), fraction: Double, phase: Double
        let betelgeuse: (Double, Double), polaris: (Double, Double)
    }

    let refs = [
        Ref(iso: "2026-12-20T06:20:00Z", lat: 40.7344, lon: -74.0027, moon: (19.64, 276.58), sun: (-64.74, 52.96),
            fraction: 0.803, phase: 127.4, betelgeuse: (51.77, 215.15), polaris: (40.98, 359.07)),
        Ref(iso: "2026-07-04T03:00:00Z", lat: 40.73, lon: -74.0, moon: (0.86, 107.57), sun: (-20.01, 330.45),
            fraction: 0.848, phase: 226.0, betelgeuse: (-39.39, 339.64), polaris: (40.15, 0.55)),
        Ref(iso: "2027-03-01T01:30:00Z", lat: 40.7, lon: -73.95, moon: (-63.08, 70.25), sun: (-31.14, 288.67),
            fraction: 0.421, phase: 279.3, betelgeuse: (52.9, 211.24), polaris: (40.98, 359.09)),
    ]

    private func near(_ h: NightSky.Horizontal, _ ref: (Double, Double), _ what: String, tolerance: Double = 1.5) {
        XCTAssertEqual(h.alt, ref.0, accuracy: tolerance, "\(what) altitude")
        var dAz = abs(h.az - ref.1).truncatingRemainder(dividingBy: 360)
        if dAz > 180 { dAz = 360 - dAz }
        // Near the zenith azimuth swings fast; weigh it by how far from the zenith it is.
        XCTAssertLessThan(dAz * cos(h.alt * .pi / 180), tolerance, "\(what) azimuth")
    }

    func testMatchesAstronomyEngine() throws {
        let iso = ISO8601DateFormatter()
        for r in refs {
            let date = try XCTUnwrap(iso.date(from: r.iso))
            let sky = NightSky.sky(at: date, latitude: r.lat, longitude: r.lon)
            near(sky.moon.position, r.moon, "\(r.iso) moon")
            near(sky.sun, r.sun, "\(r.iso) sun")
            XCTAssertEqual(sky.moon.fraction, r.fraction, accuracy: 0.02, "\(r.iso) moon fraction")
            XCTAssertEqual(sky.moon.phase, r.phase, accuracy: 2, "\(r.iso) moon phase")
            near(sky.stars[0], r.betelgeuse, "\(r.iso) Betelgeuse")
            let polaris = NightSky.horizontal(raHours: 2.5303, decDegrees: 89.2641, latitude: r.lat, longitude: r.lon, date: date)
            near(polaris, r.polaris, "\(r.iso) Polaris")
        }
    }

    func testTheCrawlsSky() throws {
        // WV Holiday Bar Crawl's last stop, Smalls at 1:20 AM: a waxing gibbous moon low in the west,
        // and Orion up.
        let date = try XCTUnwrap(NightSky.moment(date: "2026-12-19", minutes: 80))
        let sky = NightSky.sky(at: date, latitude: 40.7344, longitude: -74.0027)
        XCTAssertTrue(sky.moon.isUp)
        XCTAssertTrue(sky.moon.isWaxing)
        XCTAssertEqual(NightSky.phaseName(sky.moon), "waxing gibbous")
        XCTAssertEqual(NightSky.figuresUp(sky).first, "Orion")
        XCTAssertEqual(NightSky.spokenLine(sky, stopName: "Smalls", time: "1:20 AM"),
                       "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion.")
    }

    func testMomentTreatsSmallHoursAsTheNextMorning() throws {
        let iso = ISO8601DateFormatter()
        XCTAssertEqual(NightSky.moment(date: "2026-12-19", minutes: 80), iso.date(from: "2026-12-20T06:20:00Z"))
        XCTAssertEqual(NightSky.moment(date: "2026-12-19", minutes: 21 * 60 + 10), iso.date(from: "2026-12-20T02:10:00Z"))
        XCTAssertEqual(NightSky.moment(date: "2026-12-31", minutes: 60), iso.date(from: "2027-01-01T06:00:00Z"))
        XCTAssertEqual(NightSky.moment(date: "2026-07-04", minutes: nil), iso.date(from: "2026-07-05T03:00:00Z"))
        XCTAssertNil(NightSky.moment(date: "someday", minutes: 60))
    }

    func testProjectionPutsNorthUpAndEastLeft() {
        let r = 100.0
        let zenith = NightSky.project(.init(alt: 90, az: 0), radius: r)
        XCTAssertEqual(zenith.x, 0, accuracy: 1e-9)
        XCTAssertEqual(zenith.y, 0, accuracy: 1e-9)
        let north = NightSky.project(.init(alt: 0, az: 0), radius: r)
        XCTAssertEqual(north.y, -r, accuracy: 1e-9)
        let east = NightSky.project(.init(alt: 0, az: 90), radius: r)
        XCTAssertEqual(east.x, -r, accuracy: 1e-9)
    }

    func testCatalogIsWhole() {
        XCTAssertGreaterThan(NightSky.catalog.count, 150)
        XCTAssertEqual(NightSky.figures.count, 23)
        for f in NightSky.figures {
            for (a, b) in f.segments {
                XCTAssertTrue(NightSky.catalog.indices.contains(a) && NightSky.catalog.indices.contains(b), f.name)
            }
        }
        XCTAssertEqual(Set(NightSky.figures.map(\.name)), Set(NightSky.fame))
    }

    func testLimbAngle() throws {
        let date = try XCTUnwrap(NightSky.moment(date: "2026-12-19", minutes: 80))
        let sky = NightSky.sky(at: date, latitude: 40.7344, longitude: -74.0027)
        // The mockup's own formula (a small step from the Moon toward the Sun, projected), worked
        // out once by hand for this night: the lit edge faces up and to the right.
        XCTAssertEqual(NightSky.limbAngle(sky, radius: 200), -28.1, accuracy: 5)
    }
}
