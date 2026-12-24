import XCTest
@testable import LoreCore

/// The motion pass: timing and sequencing of the entrances, their Reduce Motion and still forms,
/// and where each haptic pattern plays.
final class MotionPassTests: XCTestCase {

    // MARK: Cards rising in

    func testCardsRiseOneAfterAnotherAndTheStaggerStops() {
        let first = RiseIn.plan(index: 0, reduceMotion: false, still: false)
        let second = RiseIn.plan(index: 1, reduceMotion: false, still: false)
        XCTAssertTrue(first.animates)
        XCTAssertEqual(first.offset, RiseIn.distance)
        XCTAssertEqual(first.delay, 0.08, accuracy: 0.0001)
        XCTAssertEqual(second.delay - first.delay, RiseIn.stagger, accuracy: 0.0001)
        // A long list never waits on its own entrance: card 40 comes in with card 6.
        XCTAssertEqual(RiseIn.delay(index: 40), RiseIn.delay(index: RiseIn.maxStaggered), accuracy: 0.0001)
        XCTAssertEqual(RiseIn.delay(index: -3), RiseIn.firstDelay, accuracy: 0.0001)
        XCTAssertLessThan(RiseIn.delay(index: 40) + RiseIn.duration, 1.2, "the whole entrance is over in about a second")
    }

    func testReduceMotionFadesInPlaceAndStillDrawsAtOnce() {
        let reduced = RiseIn.plan(index: 4, reduceMotion: true, still: false)
        XCTAssertTrue(reduced.animates)
        XCTAssertEqual(reduced.offset, 0, "nothing travels with Reduce Motion")
        XCTAssertEqual(reduced.delay, 0)
        XCTAssertEqual(reduced.duration, RiseIn.fadeDuration)
        let still = RiseIn.plan(index: 4, reduceMotion: false, still: true)
        XCTAssertFalse(still.animates)
        XCTAssertEqual(still.offset, 0)
        // Still wins over Reduce Motion: a screenshot is never mid-fade.
        XCTAssertFalse(RiseIn.plan(index: 0, reduceMotion: true, still: true).animates)
    }

    func testOnlyTheCardsOnScreenAtOpenRise() {
        var gate = RiseInGate()
        XCTAssertTrue(gate.shouldRise("feed", at: 100))
        XCTAssertTrue(gate.shouldRise("feed", at: 100.4))
        XCTAssertFalse(gate.shouldRise("feed", at: 100 + RiseInGate.window + 0.1), "a card scrolled in later is simply there")
        XCTAssertFalse(gate.shouldRise("feed", at: 500))
        // Another screen has its own entrance.
        XCTAssertTrue(gate.shouldRise("nights", at: 500))
        // Leaving and coming back plays it again.
        gate.reset("feed")
        XCTAssertTrue(gate.shouldRise("feed", at: 501))
        // A clock that jumped back never replays it.
        XCTAssertFalse(gate.shouldRise("nights", at: 400))
    }

    // MARK: Pins and the route

    func testPinsDropInOrderAndEachLandsBeforeTheNextOne() {
        XCTAssertEqual(PinDropPlan.dropTime(0), 0.38, accuracy: 0.0001)
        XCTAssertEqual(PinDropPlan.dropTime(2), 0.38 + 0.86, accuracy: 0.0001)
        for i in 0..<5 {
            XCTAssertLessThan(PinDropPlan.dropTime(i), PinDropPlan.dropTime(i + 1))
            XCTAssertEqual(PinDropPlan.landTime(i) - PinDropPlan.dropTime(i), PinDropPlan.landAfter, accuracy: 0.0001)
            XCTAssertLessThan(PinDropPlan.landTime(i), PinDropPlan.dropTime(i + 1), "one tap at a time")
        }
        XCTAssertGreaterThan(PinDropPlan.settleTime(count: 3), PinDropPlan.landTime(2))
        XCTAssertEqual(PinDropPlan.routeHead(shown: 0), 0)
        XCTAssertEqual(PinDropPlan.routeHead(shown: 1), 0)
        XCTAssertEqual(PinDropPlan.routeHead(shown: 3), 2)
    }

    func testTheRouteDrawsPartOfTheWay() {
        let pts = [CirclePoint(x: 0, y: 0), CirclePoint(x: 10, y: 0), CirclePoint(x: 10, y: 20)]
        XCTAssertTrue(RouteTrim.points(pts, head: 0).isEmpty)
        XCTAssertTrue(RouteTrim.points(pts, head: .nan).isEmpty)
        XCTAssertTrue(RouteTrim.points([pts[0]], head: 1).isEmpty, "one stop has no route")
        XCTAssertEqual(RouteTrim.points(pts, head: 0.5), [pts[0], CirclePoint(x: 5, y: 0)])
        XCTAssertEqual(RouteTrim.points(pts, head: 1), [pts[0], pts[1]])
        XCTAssertEqual(RouteTrim.points(pts, head: 1.25), [pts[0], pts[1], CirclePoint(x: 10, y: 5)])
        XCTAssertEqual(RouteTrim.points(pts, head: 2), pts)
        XCTAssertEqual(RouteTrim.points(pts, head: 9), pts)
    }

    // MARK: The face-off and the climb

    func testFaceOffCardsComeFromTheirOwnSides() {
        XCTAssertEqual(FaceOffMotion.startOffset(isRight: false, reduceMotion: false), -60)
        XCTAssertEqual(FaceOffMotion.startOffset(isRight: true, reduceMotion: false), 60)
        XCTAssertEqual(FaceOffMotion.startOffset(isRight: true, reduceMotion: true), 0)
        XCTAssertEqual(FaceOffMotion.enterDelay(isRight: false), 0)
        XCTAssertEqual(FaceOffMotion.enterDelay(isRight: true), 0.07, accuracy: 0.0001)
    }

    func testTheWinnerGrowsAndTheLoserStepsBackButNotWithReduceMotion() {
        XCTAssertEqual(FaceOffMotion.scale(won: true, lost: false, reduceMotion: false), 1.03)
        XCTAssertEqual(FaceOffMotion.scale(won: false, lost: true, reduceMotion: false), 0.92)
        XCTAssertEqual(FaceOffMotion.scale(won: false, lost: false, reduceMotion: false), 1)
        XCTAssertEqual(FaceOffMotion.scale(won: true, lost: false, reduceMotion: true), 1)
        XCTAssertEqual(FaceOffMotion.scale(won: false, lost: true, reduceMotion: true), 1)
        XCTAssertEqual(FaceOffMotion.drop(lost: true, reduceMotion: false), 8)
        XCTAssertEqual(FaceOffMotion.drop(lost: true, reduceMotion: true), 0)
        XCTAssertEqual(FaceOffMotion.drop(lost: false, reduceMotion: false), 0)
        XCTAssertGreaterThan(FaceOffMotion.winnerPeak, FaceOffMotion.winnerRest)
    }

    func testTheWinnerSwellsTo1_06ThenSettlesAt1_03() {
        XCTAssertEqual(FaceOffMotion.scale(won: true, lost: false, swells: true, reduceMotion: false), 1.06)
        XCTAssertEqual(FaceOffMotion.scale(won: true, lost: false, swells: false, reduceMotion: false), 1.03)
        XCTAssertEqual(FaceOffMotion.scale(won: false, lost: true, swells: true, reduceMotion: false), 0.92,
                       "only the winner swells")
        XCTAssertEqual(FaceOffMotion.scale(won: true, lost: false, swells: true, reduceMotion: true), 1)
        // It settles before the flow moves on, and within the spring's first swing.
        XCTAssertLessThan(FaceOffMotion.winnerSettleAfter, FaceOffMotion.answerResponse)
        XCTAssertLessThan(FaceOffMotion.winnerSettleAfter, FaceOffMotion.answerHold)
    }

    func testTheHallOfFameRewardIsThreeRisingSoftTapsThenSuccess() {
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .hallOfFame, enabled: true), [
            FaceliftHapticStep(.impact(.soft, intensity: 0.4)),
            FaceliftHapticStep(.impact(.soft, intensity: 0.6), after: 0.06),
            FaceliftHapticStep(.impact(.soft, intensity: 0.8), after: 0.12),
            FaceliftHapticStep(.success, after: 0.2),
        ])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .hallOfFame, enabled: false), [])
    }

    func testTheClimbTapsAsTheRowLands() {
        XCTAssertEqual(ClimbMotion.landHaptic(isNewNumberOne: true), .success)
        XCTAssertEqual(ClimbMotion.landHaptic(isNewNumberOne: false), .soft)
        XCTAssertEqual(ClimbMotion.hapticDelay(reduceMotion: false, animatesIn: true), 0.76, accuracy: 0.0001)
        XCTAssertEqual(ClimbMotion.hapticDelay(reduceMotion: true, animatesIn: true), 0)
        XCTAssertEqual(ClimbMotion.hapticDelay(reduceMotion: false, animatesIn: false), 0)
    }

    func testTheClimbPassesEachRowItBeat() {
        // Five rows, landing second: from the bottom, past three.
        XCTAssertEqual(ClimbMotion.passes(rowCount: 5, newIndex: 1), 3)
        XCTAssertEqual(ClimbMotion.order(count: 5, newIndex: 1, slot: 4), [0, 2, 3, 4, 1])
        XCTAssertEqual(ClimbMotion.order(count: 5, newIndex: 1, slot: 2), [0, 2, 1, 3, 4])
        XCTAssertEqual(ClimbMotion.order(count: 5, newIndex: 1, slot: 1), [0, 1, 2, 3, 4], "it lands in the real order")
        XCTAssertEqual(ClimbMotion.passes(rowCount: 1, newIndex: 0), 0)
        XCTAssertEqual(ClimbMotion.order(count: 1, newIndex: 0, slot: 0), [0])
        XCTAssertEqual(ClimbMotion.order(count: 0, newIndex: 0, slot: -1), [])
        // The tap waits for the landing, which is never long.
        XCTAssertEqual(ClimbMotion.landTime(passing: 0), ClimbMotion.landTime)
        XCTAssertLessThan(ClimbMotion.landTime(passing: 4), 1.2)
        XCTAssertEqual(ClimbMotion.hapticDelay(reduceMotion: false, animatesIn: true, passing: 4),
                       ClimbMotion.landTime(passing: 4))
    }

    func testTheFaceOffCardsLeanInAndPartOnAnAnswer() {
        func tilt(_ right: Bool, won: Bool = false, lost: Bool = false, reduce: Bool = false) -> Double {
            FaceOffMotion.tilt(isRight: right, won: won, lost: lost, reduceMotion: reduce)
        }
        XCTAssertEqual(tilt(false), 2)
        XCTAssertEqual(tilt(true), -2)
        XCTAssertEqual(tilt(true, won: true), 0)
        XCTAssertEqual(tilt(true, lost: true), 4)
        XCTAssertEqual(tilt(true, won: true, reduce: true), -2, "nothing turns with Reduce Motion")
        XCTAssertEqual(FaceOffMotion.slide(isRight: false, lost: true, reduceMotion: false), -12)
        XCTAssertEqual(FaceOffMotion.slide(isRight: true, lost: true, reduceMotion: true), 0)
        XCTAssertEqual(FaceOffMotion.lift(won: true, reduceMotion: false), 8)
        XCTAssertEqual(FaceOffMotion.lift(won: true, reduceMotion: true), 0)
        XCTAssertEqual(FaceOffMotion.startTilt(isRight: true, reduceMotion: true), 0)
    }

    func testTheFaceOffPhotosFillTheScreenTheyreOn() {
        XCTAssertEqual(FaceOffLayout.photoHeight(viewport: 600), 310)
        XCTAssertEqual(FaceOffLayout.photoHeight(viewport: 480), 190)
        XCTAssertEqual(FaceOffLayout.photoHeight(viewport: 900), 320)
        XCTAssertEqual(FaceOffLayout.photoHeight(viewport: 0), 180)
    }

    // MARK: The rank counting up

    func testTheRankCountsUpIntoPlace() {
        XCTAssertEqual(RankCountUp.shown(rank: 2, progress: 0), 7)
        XCTAssertEqual(RankCountUp.shown(rank: 2, progress: 1), 2)
        XCTAssertEqual(RankCountUp.steps(rank: 2), [7, 6, 5, 4, 3, 2])
        // It only ever gets better, and never passes the real rank.
        var last = Int.max
        for k in 0...20 {
            let v = RankCountUp.shown(rank: 3, progress: Double(k) / 20)
            XCTAssertLessThanOrEqual(v, last)
            XCTAssertGreaterThanOrEqual(v, 3)
            last = v
        }
        XCTAssertEqual(last, 3)
    }

    func testTheCountNeverShowsAPlaceThatDoesNotExist() {
        // #2 of your 4 nights starts at #4, never "#7 of your 4 nights".
        XCTAssertEqual(RankCountUp.shown(rank: 2, total: 4, progress: 0), 4)
        XCTAssertEqual(RankCountUp.steps(rank: 2, total: 4), [4, 3, 2])
        // The only night is #1 from the start.
        XCTAssertEqual(RankCountUp.steps(rank: 1, total: 1), [1])
        // A total that is behind the rank never pushes the number below it.
        XCTAssertEqual(RankCountUp.shown(rank: 5, total: 3, progress: 0), 5)
        XCTAssertEqual(RankCountUp.shown(rank: 2, progress: .nan), 2)
        XCTAssertEqual(RankCountUp.shown(rank: 2, progress: -4), 7)
        XCTAssertEqual(RankCountUp.shown(rank: 2, progress: 9), 2)
    }

    // MARK: Rings

    func testRingsDrawInnerFirst() {
        XCTAssertEqual(RingDraw.delay(ring: 0), 0.12, accuracy: 0.0001)
        XCTAssertEqual(RingDraw.delay(ring: 2) - RingDraw.delay(ring: 1), RingDraw.stagger, accuracy: 0.0001)
        XCTAssertEqual(RingDraw.total(rings: 3), 0.12 + 0.32 + 1.0, accuracy: 0.0001)
        XCTAssertEqual(RingDraw.total(rings: 0), RingDraw.total(rings: 1), accuracy: 0.0001)
        XCTAssertEqual(RingDraw.startDegrees, -90, "from the top, and a trim runs clockwise from there")
    }

    // MARK: Haptic routing

    func testHapticsOffIsSilentWhateverThePattern() {
        for tier in [RevealTier.great, .good, .meh] {
            XCTAssertEqual(MotionHapticPattern.route(tier.haptics, enabled: false, engineAvailable: true), .silent)
        }
        XCTAssertEqual(MotionHapticPattern.route([], enabled: true, engineAvailable: true), .silent)
    }

    func testOneBeatGoesToTheGeneratorsAndAPatternToTheEngine() {
        XCTAssertEqual(MotionHapticPattern.route(RevealTier.meh.haptics, enabled: true, engineAvailable: true),
                       .generators([MotionHapticBeat(.soft, at: 0)]))
        guard case .engine(let great) = MotionHapticPattern.route(RevealTier.great.haptics, enabled: true,
                                                                  engineAvailable: true) else {
            return XCTFail("the great reveal is one engine pattern")
        }
        XCTAssertEqual(great.count, 5, "a success (two taps), then three heavies")
        guard case .engine(let good) = MotionHapticPattern.route(RevealTier.good.haptics, enabled: true,
                                                                 engineAvailable: true) else {
            return XCTFail("medium, then light, is one engine pattern")
        }
        XCTAssertEqual(good.count, 2)
    }

    func testWithoutTheEngineAPatternFallsBackToTheGeneratorsInOrder() {
        let route = MotionHapticPattern.route(RevealTier.great.haptics, enabled: true, engineAvailable: false)
        guard case .generators(let beats) = route else { return XCTFail("generators without the engine") }
        XCTAssertEqual(beats.map(\.haptic), RevealTier.great.haptics)
        for (i, b) in beats.enumerated() {
            XCTAssertEqual(b.time, Double(i) * RevealTier.hapticGap, accuracy: 0.0001)
        }
    }

    func testTheGreatRevealIsASuccessThenThreeRisingHeavies() {
        let e = MotionHapticPattern.events(RevealTier.great.haptics)
        XCTAssertEqual(e.count, 5)
        // The success: two taps, the second stronger.
        XCTAssertEqual(e[0].time, 0)
        XCTAssertEqual(e[1].time, MotionHapticPattern.successGap, accuracy: 0.0001)
        XCTAssertGreaterThan(e[1].intensity, e[0].intensity)
        // Then the heavies: after the success, evenly apart, each stronger, all deep.
        let heavies = Array(e[2...])
        XCTAssertGreaterThan(heavies[0].time, e[1].time)
        XCTAssertEqual(heavies[1].time - heavies[0].time, RevealTier.hapticGap, accuracy: 0.0001)
        XCTAssertEqual(heavies[2].time - heavies[1].time, RevealTier.hapticGap, accuracy: 0.0001)
        XCTAssertEqual(heavies.map(\.intensity), [0.55, 0.8, 1])
        XCTAssertTrue(heavies.allSatisfy { $0.sharpness < 0.5 })
        // Times only go forward, and every value is one the engine takes.
        for (a, b) in zip(e, e.dropFirst()) { XCTAssertLessThan(a.time, b.time) }
        for ev in e {
            XCTAssertTrue((0...1).contains(ev.intensity) && (0...1).contains(ev.sharpness))
        }
        XCTAssertLessThan(e.last?.time ?? 9, 0.6, "the whole pattern is over in about half a second")
    }

    func testAnOutOfRangeHeavyIsClamped() {
        let e = MotionHapticPattern.events([.heavy(intensity: 4), .heavy(intensity: -1), .heavy(intensity: .nan)])
        XCTAssertEqual(e.map(\.intensity), [1, 0, 1])
    }

    // MARK: Stars into strings

    func testEachLandedFaceAddsAStringUpToTheMost() {
        XCTAssertEqual(StringsBackdropSpec.stringCount(landedFaces: 0), 0)
        XCTAssertEqual(StringsBackdropSpec.stringCount(landedFaces: 3), 3)
        XCTAssertEqual(StringsBackdropSpec.stringCount(landedFaces: 99), StringsBackdropSpec.maxStrings)
        XCTAssertEqual(StringsBackdropSpec.stringCount(landedFaces: -2), 0)
    }

    func testStarsStayOnTheBackdropApartAndNeverMove() {
        let stars = (0..<StringsBackdropSpec.maxStrings).map(StringsBackdropSpec.star)
        XCTAssertEqual(stars, (0..<StringsBackdropSpec.maxStrings).map(StringsBackdropSpec.star), "the same every time")
        for s in stars {
            XCTAssertTrue((0.05...0.95).contains(s.x), "x \(s.x)")
            XCTAssertTrue((0.05...0.8).contains(s.y), "y \(s.y)")
        }
        // No two stars on top of each other (in points, on the 393 by 700 backdrop).
        for i in stars.indices {
            for j in stars.indices where j > i {
                let dx = (stars[i].x - stars[j].x) * 393, dy = (stars[i].y - stars[j].y) * 700
                XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), 12, "stars \(i) and \(j)")
            }
        }
    }

    func testAStringShootsOutStraightThenHangs() {
        let a = CirclePoint(x: 100, y: 100), b = CirclePoint(x: 260, y: 100)
        let born = StringsBackdropSpec.points(from: a, to: b, life: 0, pluckAge: 99, time: 0, strings: 1, reduceMotion: false)
        XCTAssertEqual(born.count, StringsBackdropSpec.segments + 1)
        XCTAssertTrue(born.allSatisfy { abs($0.y - 100) < 0.0001 }, "straight at first")
        let hung = StringsBackdropSpec.points(from: a, to: b, life: 5, pluckAge: 99, time: 0, strings: 1, reduceMotion: false)
        let mid = hung[StringsBackdropSpec.segments / 2]
        XCTAssertEqual(mid.y - 100, StringsBackdropSpec.sag(length: 160, strings: 1, relax: 1), accuracy: 0.0001)
        XCTAssertGreaterThan(mid.y, 100, "it hangs down")
        // Both ends stay pinned.
        XCTAssertEqual(hung.first?.x ?? 0, a.x, accuracy: 0.0001)
        XCTAssertEqual(hung.first?.y ?? 0, a.y, accuracy: 0.0001)
        XCTAssertEqual(hung.last?.x ?? 0, b.x, accuracy: 0.0001)
        XCTAssertEqual(hung.last?.y ?? 0, b.y, accuracy: 0.0001)
        // More strings hang tighter, but never flat.
        XCTAssertLessThan(StringsBackdropSpec.sag(length: 160, strings: 6, relax: 1),
                          StringsBackdropSpec.sag(length: 160, strings: 1, relax: 1))
        XCTAssertGreaterThan(StringsBackdropSpec.sag(length: 160, strings: 40, relax: 1), 0)
    }

    func testAPluckDiesAway() {
        let now = StringsBackdropSpec.pluckAmplitude(length: 160, age: 0, reduceMotion: false)
        let later = StringsBackdropSpec.pluckAmplitude(length: 160, age: 1, reduceMotion: false)
        XCTAssertGreaterThan(now, later)
        XCTAssertGreaterThan(later, 0)
        XCTAssertEqual(StringsBackdropSpec.pluckAmplitude(length: 160, age: StringsBackdropSpec.pluckDuration, reduceMotion: false), 0)
        XCTAssertEqual(StringsBackdropSpec.pluckAmplitude(length: 160, age: -1, reduceMotion: false), 0)
        XCTAssertLessThanOrEqual(StringsBackdropSpec.pluckAmplitude(length: 9000, age: 0, reduceMotion: false), 10)
    }

    func testReduceMotionStringsAreAlreadyHangingAndStill() {
        let a = CirclePoint(x: 100, y: 100), b = CirclePoint(x: 260, y: 140)
        let one = StringsBackdropSpec.points(from: a, to: b, life: 0, pluckAge: 0.1, time: 3, strings: 2, reduceMotion: true)
        let two = StringsBackdropSpec.points(from: a, to: b, life: 8, pluckAge: 1.4, time: 77, strings: 2, reduceMotion: true)
        XCTAssertEqual(one, two, "no sway, no pluck, no relaxing: one still frame")
        XCTAssertEqual(StringsBackdropSpec.relax(life: 0, reduceMotion: true), 1)
        XCTAssertEqual(StringsBackdropSpec.relax(life: 0, reduceMotion: false), 0)
        XCTAssertEqual(StringsBackdropSpec.relax(life: 60, reduceMotion: false), 1)
    }

    /// The strings are no brighter than the stars, so the steps' text keeps 4.5:1 over them: each
    /// string color at its brightest over the background, under the scrim.
    func testTextOverTheStringsStaysAtLeast4_5To1() {
        XCTAssertLessThanOrEqual(StringsBackdropSpec.maxStringOpacity, OnboardingBackdropSpec.maxStarOpacity)
        let modes: [(bg: UInt32, strings: [UInt32], inks: [UInt32])] = [
            (0xFFFFFF, [0xD4578E, 0xD9773A, 0x8B62D6, 0xB2416F], [0x1A1614, 0x6B635C, 0xB83F73, 0xB0541E, 0x7444C0]),
            (0x141312, [0xF9A8C9, 0xFFCBA4, 0xCDB4F6, 0xFFF0E8], [0xF3EEE6, 0x9E968E, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6]),
        ]
        for mode in modes {
            for string in mode.strings {
                let lit = OnboardingBackdropSpec.blend(string, over: mode.bg, alpha: StringsBackdropSpec.maxStringOpacity)
                let worst = OnboardingBackdropSpec.blend(mode.bg, over: lit, alpha: OnboardingBackdropSpec.scrimOpacity)
                for ink in mode.inks {
                    XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ink, worst), 4.5,
                                                "ink \(String(ink, radix: 16)) over string \(String(string, radix: 16))")
                }
            }
        }
    }
}
