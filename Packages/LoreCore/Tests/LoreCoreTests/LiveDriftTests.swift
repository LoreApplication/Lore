import XCTest
@testable import LoreCore

/// Live background drift: the night's sky floats and turns a little about its moon, and the
/// profile header's two lights wander. Small, slow, bounded, and completely still under Reduce
/// Motion and on held-still screens.
final class LiveDriftTests: XCTestCase {
    /// A day of moments, a little off any period.
    private let moments = stride(from: 0.0, to: 86_400.0, by: 7.3).map { $0 }

    // MARK: The night's sky

    func testTheSkyHoldsStillUnderReduceMotionAndOnHeldStillScreens() {
        for t in [0.0, 12.5, 1_000.25, 765_432.1] {
            XCTAssertEqual(NightSkyDrift.state(at: t, seed: 0.4, reduceMotion: true, still: false), .rest)
            XCTAssertEqual(NightSkyDrift.state(at: t, seed: 0.4, reduceMotion: false, still: true), .rest)
            XCTAssertEqual(NightSkyDrift.state(at: t, seed: 0.4, reduceMotion: true, still: true), .rest)
        }
        XCTAssertFalse(NightSkyDrift.isLive(reduceMotion: true, still: false))
        XCTAssertFalse(NightSkyDrift.isLive(reduceMotion: false, still: true))
        XCTAssertTrue(NightSkyDrift.isLive(reduceMotion: false, still: false))
        XCTAssertEqual(NightSkyDriftState.rest, NightSkyDriftState(dx: 0, dy: 0, degrees: 0))
    }

    func testTheSkyMovesButOnlyALittle() {
        var seenX = Set<Int>(), seenTurn = Set<Int>()
        for t in moments {
            let s = NightSkyDrift.state(at: t, seed: 0.37, reduceMotion: false, still: false)
            XCTAssertLessThanOrEqual(abs(s.dx), NightSkyDrift.amplitudeX + 1e-9)
            XCTAssertLessThanOrEqual(abs(s.dy), NightSkyDrift.amplitudeY + 1e-9)
            XCTAssertLessThanOrEqual(abs(s.degrees), NightSkyDrift.swing + 1e-9)
            seenX.insert(Int((s.dx * 10).rounded()))
            seenTurn.insert(Int((s.degrees * 100).rounded()))
        }
        XCTAssertGreaterThan(seenX.count, 20, "it does float")
        XCTAssertGreaterThan(seenTurn.count, 20, "it does turn")
        // Subtle: a few points and under a degree, so the photo stays the thing you look at.
        XCTAssertLessThanOrEqual(NightSkyDrift.amplitudeX, 4)
        XCTAssertLessThanOrEqual(NightSkyDrift.amplitudeY, 4)
        XCTAssertLessThan(NightSkyDrift.swing, 1)
    }

    /// Calm: under half a point a second, and no jump from one frame to the next.
    func testTheSkyMovesSlowly() {
        let dt = NightSkyDrift.frameInterval
        for t in stride(from: 0.0, to: 600.0, by: 0.61) {
            let a = NightSkyDrift.state(at: t, seed: 0.2, reduceMotion: false, still: false)
            let b = NightSkyDrift.state(at: t + dt, seed: 0.2, reduceMotion: false, still: false)
            XCTAssertLessThan(abs(b.dx - a.dx) / dt, 0.5)
            XCTAssertLessThan(abs(b.dy - a.dy) / dt, 0.5)
            XCTAssertLessThan(abs(b.degrees - a.degrees) / dt, 0.05, "degrees a second")
        }
        XCTAssertGreaterThanOrEqual(min(NightSkyDrift.periodX, NightSkyDrift.periodY, NightSkyDrift.periodSwing), 30)
    }

    func testEachNightStartsAtItsOwnPointOfThePath() {
        let a = NightSkyDrift.seed("0de00000-0000-4000-8000-000000000011")
        let b = NightSkyDrift.seed("0de00000-0000-4000-8000-000000000012")
        XCTAssertEqual(a, NightSkyDrift.seed("0de00000-0000-4000-8000-000000000011"), "the same night, the same start")
        XCTAssertNotEqual(a, b)
        for key in ["", "a", "night", "0de00000-0000-4000-8000-000000000011"] {
            let s = NightSkyDrift.seed(key)
            XCTAssertGreaterThanOrEqual(s, 0)
            XCTAssertLessThan(s, 1)
        }
        // FNV-1a of nothing is its offset basis: a fixed value, not this launch's `hashValue`.
        XCTAssertEqual(NightSkyDrift.seed(""), Double(UInt64(0xcbf2_9ce4_8422_2325) % 10_000) / 10_000)
        let one = NightSkyDrift.state(at: 100, seed: a, reduceMotion: false, still: false)
        let two = NightSkyDrift.state(at: 100, seed: b, reduceMotion: false, still: false)
        XCTAssertNotEqual(one, two, "two cards on screen don't move in step")
    }

    func testAClockThatIsntANumberIsRest() {
        XCTAssertEqual(NightSkyDrift.state(at: .nan, reduceMotion: false, still: false), .rest)
        XCTAssertEqual(NightSkyDrift.state(at: .infinity, reduceMotion: false, still: false), .rest)
        let odd = NightSkyDrift.state(at: 10, seed: .nan, reduceMotion: false, still: false)
        XCTAssertTrue(odd.dx.isFinite && odd.dy.isFinite && odd.degrees.isFinite)
    }

    /// The sky is drawn `overscan` larger on every side. However it has floated and turned, it
    /// still covers every corner of its block: no edge ever shows.
    func testTheLargerSkyAlwaysCoversItsBlock() {
        let blocks: [(w: Double, h: Double, px: Double, py: Double)] = [
            (381, 520, 190.5, 24),     // the Feed card
            (381, 160, 190.5, 24),     // a card with no photo
            (393, 640, 196.5, 81),     // the night page
            (430, 900, 215, 81),       // a big phone at a large text size
            (306, 544, 266, 474),      // the share card's corner slot
        ]
        for block in blocks {
            let bleed = NightSkyDrift.overscan(width: block.w, height: block.h, pivotX: block.px, pivotY: block.py)
            XCTAssertGreaterThan(bleed, max(NightSkyDrift.amplitudeX, NightSkyDrift.amplitudeY))
            XCTAssertLessThanOrEqual(bleed, 16, "a margin, not a second sky")
            let corners = [(0.0, 0.0), (block.w, 0.0), (0.0, block.h), (block.w, block.h)]
            for t in stride(from: 0.0, to: 4_000.0, by: 3.7) {
                let s = NightSkyDrift.state(at: t, seed: 0.61, reduceMotion: false, still: false)
                let a = -s.degrees * Double.pi / 180
                for corner in corners {
                    // Where on the (unmoved) larger sky this corner of the block is looking.
                    let x = corner.0 - s.dx - block.px, y = corner.1 - s.dy - block.py
                    let sx = x * cos(a) - y * sin(a) + block.px
                    let sy = x * sin(a) + y * cos(a) + block.py
                    XCTAssertGreaterThanOrEqual(sx, -bleed)
                    XCTAssertLessThanOrEqual(sx, block.w + bleed)
                    XCTAssertGreaterThanOrEqual(sy, -bleed)
                    XCTAssertLessThanOrEqual(sy, block.h + bleed)
                }
            }
        }
        XCTAssertGreaterThan(NightSkyDrift.overscan(width: 0, height: 0, pivotX: 0, pivotY: 0), 0)
    }

    /// The moon is the pivot, so only the float moves it: never as far as its clear radius.
    func testTheMoonBarelyMoves() {
        XCTAssertLessThan(NightSkyDrift.maxTravelAtPivot, 3)
        XCTAssertLessThan(NightSkyDrift.maxTravelAtPivot, NightSkyV4Layout.heroClearRadius / 2)
        for t in moments.prefix(2_000) {
            let s = NightSkyDrift.state(at: t, seed: 0.9, reduceMotion: false, still: false)
            XCTAssertLessThanOrEqual((s.dx * s.dx + s.dy * s.dy).squareRoot(), NightSkyDrift.maxTravelAtPivot + 1e-9)
        }
    }

    // MARK: The profile header

    func testTheProfileHeadersLightsHoldStillWhenAsked() {
        for light in 0..<ProfileHeaderDrift.count {
            for t in [0.0, 33.3, 98_765.4] {
                let reduced = ProfileHeaderDrift.offset(light: light, at: t, reduceMotion: true, still: false)
                XCTAssertEqual(reduced.x, 0)
                XCTAssertEqual(reduced.y, 0)
                let held = ProfileHeaderDrift.offset(light: light, at: t, reduceMotion: false, still: true)
                XCTAssertEqual(held.x, 0)
                XCTAssertEqual(held.y, 0)
            }
        }
        XCTAssertFalse(ProfileHeaderDrift.isLive(reduceMotion: true, still: false))
        XCTAssertFalse(ProfileHeaderDrift.isLive(reduceMotion: false, still: true))
        XCTAssertTrue(ProfileHeaderDrift.isLive(reduceMotion: false, still: false))
    }

    func testTheLightsWanderAFewPointsSlowly() {
        XCTAssertEqual(ProfileHeaderDrift.count, 2, "the header has two lights")
        XCTAssertEqual(ProfileHeaderDrift.periods.count, ProfileHeaderDrift.amplitudes.count)
        let dt = ProfileHeaderDrift.frameInterval
        for light in 0..<ProfileHeaderDrift.count {
            let amplitude = ProfileHeaderDrift.amplitudes[light]
            XCTAssertLessThanOrEqual(max(amplitude.x, amplitude.y), 14, "a few points")
            var seen = Set<Int>()
            for t in stride(from: 0.0, to: 1_200.0, by: 1.3) {
                let p = ProfileHeaderDrift.offset(light: light, at: t, reduceMotion: false, still: false)
                XCTAssertLessThanOrEqual(abs(p.x), amplitude.x + 1e-9)
                XCTAssertLessThanOrEqual(abs(p.y), amplitude.y + 1e-9)
                let q = ProfileHeaderDrift.offset(light: light, at: t + dt, reduceMotion: false, still: false)
                XCTAssertLessThan(abs(q.x - p.x) / dt, 2, "points a second")
                XCTAssertLessThan(abs(q.y - p.y) / dt, 2)
                seen.insert(Int(p.x.rounded()))
            }
            XCTAssertGreaterThan(seen.count, 8, "it does move")
        }
    }

    func testTheTwoLightsDontMoveTogetherAndAMissingOneIsStill() {
        var apart = 0
        for t in stride(from: 0.0, to: 300.0, by: 5.0) {
            let a = ProfileHeaderDrift.offset(light: 0, at: t, reduceMotion: false, still: false)
            let b = ProfileHeaderDrift.offset(light: 1, at: t, reduceMotion: false, still: false)
            if abs(a.x - b.x) > 1 || abs(a.y - b.y) > 1 { apart += 1 }
        }
        XCTAssertGreaterThan(apart, 40)
        for index in [-1, 2, 99] {
            let none = ProfileHeaderDrift.offset(light: index, at: 10, reduceMotion: false, still: false)
            XCTAssertEqual(none.x, 0)
            XCTAssertEqual(none.y, 0)
        }
        let odd = ProfileHeaderDrift.offset(light: 0, at: .nan, reduceMotion: false, still: false)
        XCTAssertEqual(odd.x, 0)
        XCTAssertEqual(odd.y, 0)
    }
}
