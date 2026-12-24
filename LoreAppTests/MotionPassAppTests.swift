import CoreHaptics
import LoreCore
import SwiftUI
import XCTest
@testable import LoreApp

/// The motion pass in the app: entrances hold still under tests and screenshots, haptic patterns
/// reach Core Haptics one tap per beat, and first run's moments play the facelift's haptics.
/// Offline; nothing here needs a Taptic Engine.
@MainActor
final class MotionPassAppTests: XCTestCase {

    func testEntrancesHoldStillUnderTests() {
        XCTAssertTrue(MotionEnv.still, "a test or a screenshot never catches an entrance midway")
    }

    func testTheRiseInGateIsOnePerScreenAndRearms() {
        let scope = "motion-pass-test-\(UUID().uuidString)"
        XCTAssertTrue(MotionEnv.gate.shouldRise(scope, at: 10))
        XCTAssertFalse(MotionEnv.gate.shouldRise(scope, at: 10 + RiseInGate.window + 1))
        MotionEnv.gate.reset(scope)
        XCTAssertTrue(MotionEnv.gate.shouldRise(scope, at: 20))
        MotionEnv.gate.reset(scope)
    }

    func testAPatternBecomesOneTransientTapPerBeat() {
        let events = MotionHapticPattern.events(RevealTier.great.haptics)
        let taps = MotionHapticEngine.hapticEvents(events)
        XCTAssertEqual(taps.count, 5, "a success (two taps), then three heavies")
        XCTAssertEqual(taps.map(\.relativeTime), events.map(\.time))
        XCTAssertTrue(taps.allSatisfy { $0.type == .hapticTransient })
    }

    func testWithoutATapticEngineThePatternReportsItDidNotPlay() {
        XCTAssertFalse(MotionHapticEngine.shared.play([]), "nothing to play")
        let played = MotionHapticEngine.shared.play(MotionHapticPattern.events(RevealTier.great.haptics))
        if !FaceliftHaptics.hardwareSupportsHaptics {
            XCTAssertFalse(played, "the caller falls back to UIKit's generators")
        }
    }

    func testEveryRitualHapticPlaysWithoutAnEngine() {
        // The simulator has no Taptic Engine: each of these must simply do nothing.
        for tier in [RevealTier.great, .good, .meh] { FaceliftHaptics.play(tier.haptics) }
        FaceliftHaptics.play(RevealTier.great.haptics, after: 0.01)
        FaceliftHaptics.play(RevealHaptic.soft)
        LNHaptics.play(.medium)
        LNHaptics.play([ClimbMotion.landHaptic(isNewNumberOne: true)], after: 0)
        LNHaptics.selection()
    }

    func testFirstRunMomentsPlayTheFaceliftHaptics() {
        XCTAssertEqual(OnboardingHaptics.faceliftMoment(.faceLanded), .faceLanded)
        XCTAssertEqual(OnboardingHaptics.faceliftMoment(.saved), .saved)
        XCTAssertEqual(OnboardingHaptics.faceliftMoment(.chip), .chip)
        XCTAssertEqual(OnboardingHaptics.faceliftMoment(.open), .open)
        OnboardingHaptics.play(.faceLanded)
    }

    func testTheRankCountUpAnimatesItsProgress() {
        var text = RankCountUpText(rank: 2, total: 15, progress: 0, size: 60)
        XCTAssertEqual(text.animatableData, 0)
        text.animatableData = 0.5
        XCTAssertEqual(text.progress, 0.5)
        XCTAssertEqual(RankCountUp.shown(rank: text.rank, total: text.total, progress: 1), 2)
    }

    func testTheAppsOtherHapticsGoThroughLoresSwitch() {
        // The Hall of Fame, overlapping nights and the light taps elsewhere play through
        // `FaceliftHaptics` now; on the simulator (no Taptic Engine) each simply does nothing.
        HallOfFameHaptics.marked()
        HallOfFameHaptics.removed()
        OverlapHaptics.success()
        FaceliftHaptics.play(RevealHaptic.light)
        FaceliftHaptics.play(.hallOfFame)
        FaceliftHaptics.answer()
        FaceliftHaptics.answer(adds: false)
    }

    func testEachSharedHapticIsAskedForOnce() {
        var played: [String] = []
        FaceliftHaptics.onPlay = { played.append($0) }
        defer { FaceliftHaptics.onPlay = nil }
        func plays(_ play: () -> Void) -> [String] {
            played = []
            play()
            return played
        }
        XCTAssertEqual(plays { FaceliftHaptics.answer() }, ["logTap"])
        XCTAssertEqual(plays { FaceliftHaptics.answer(adds: false) }, ["selection"])
        XCTAssertEqual(plays { FaceliftHaptics.selection() }, ["selection"])
        XCTAssertEqual(plays { FaceliftHaptics.play(.open) }, ["open"])
        XCTAssertEqual(plays { FaceliftHaptics.success() }, ["saved"])
        XCTAssertEqual(plays { FaceliftHaptics.error() }, ["failed"])
        XCTAssertEqual(plays { LNHaptics.selection() }, ["tab"])
        XCTAssertEqual(plays { LNHaptics.play(.soft) }.count, 1)
        XCTAssertEqual(plays { LNHaptics.play(RevealTier.great.haptics) }.count, 1, "a pattern is one haptic")
    }

    func testThePressesDipALittle() {
        XCTAssertEqual(LNPressStyle().scale, 0.97)
        XCTAssertNil(LNPressStyle().onPress, "a press reports itself only where a button asks")
        XCTAssertLessThan(PermPress(scale: 0.95).scale, 1)
    }

    func testThePressResponseDipsALittle() {
        let style = PressResponseStyle()
        XCTAssertEqual(style.scale, 0.97)
        XCTAssertLessThan(PressResponseStyle(scale: 0.95).scale, 1)
    }
}
