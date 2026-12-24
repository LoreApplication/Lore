import XCTest
@testable import LoreCore

/// The facelift's pure pieces (Facelift.swift): contrast of its palette, the matte face tone pick,
/// the initial on a face, the haptic plans and the grain tile. Nothing on screen uses them yet.
final class FaceliftTests: XCTestCase {

    // MARK: Palette contrast (WCAG 2)

    private func ratio(_ a: UInt32, _ b: UInt32) -> Double { ColorMath.contrastRatio(a, b) }

    private func assertPair(_ fg: ColorPair, on bg: ColorPair, atLeast min: Double, _ name: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let light = ratio(fg.light, bg.light), dark = ratio(fg.dark, bg.dark)
        XCTAssertGreaterThanOrEqual(light, min, "\(name), light: \(String(format: "%.2f", light)):1",
                                    file: file, line: line)
        XCTAssertGreaterThanOrEqual(dark, min, "\(name), dark: \(String(format: "%.2f", dark)):1",
                                    file: file, line: line)
    }

    func testTextLevelsReadOnEveryGround() {
        for (ground, name) in [(FaceliftPalette.background, "background"), (FaceliftPalette.card, "card"),
                               (FaceliftPalette.fill, "fill")] {
            assertPair(FaceliftPalette.text, on: ground, atLeast: 4.5, "text on \(name)")
            assertPair(FaceliftPalette.textSecondary, on: ground, atLeast: 4.5, "text2 on \(name)")
        }
    }

    func testInkReadsOnEveryGradientStop() {
        for stop in FaceliftPalette.pastel {
            XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.ink, stop.hex), 4.5,
                                        String(format: "ink on %06X", stop.hex))
        }
    }

    /// The initial is a redundant label (VoiceOver and the name under the face carry the name),
    /// so it needs the 3:1 of large text and icons, not 4.5:1.
    func testFaceInitialClearsThreeToOneOnEveryTone() {
        for tone in FaceliftPalette.faceTones {
            XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.faceInk, tone), 3.0,
                                        String(format: "face ink on %06X", tone))
        }
    }

    /// Gradient text on a white page uses the deeper stops; each clears 3:1 for large text.
    func testLightGradientTextStopsShowOnWhite() {
        for stop in FaceliftPalette.gradientTextLight {
            XCTAssertGreaterThanOrEqual(ratio(stop.hex, FaceliftPalette.background.light), 3.0,
                                        String(format: "%06X on white", stop.hex))
        }
    }

    func testGradientStopsRunFromZeroToOneInOrder() {
        for stops in [FaceliftPalette.pastel, FaceliftPalette.markDark, FaceliftPalette.markLight,
                      FaceliftPalette.gradientTextLight] {
            XCTAssertEqual(stops.first?.location, 0)
            XCTAssertEqual(stops.last?.location, 1)
            XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
        }
    }

    /// The mockups' values, pinned so a typo shows up here.
    func testMockupValuesArePinned() {
        XCTAssertEqual(FaceliftPalette.background, ColorPair(light: 0xFFFFFF, dark: 0x141312))
        XCTAssertEqual(FaceliftPalette.card, ColorPair(light: 0xF6F4F1, dark: 0x1F1D1B))
        XCTAssertEqual(FaceliftPalette.text, ColorPair(light: 0x1A1614, dark: 0xF3EEE6))
        XCTAssertEqual(FaceliftPalette.pastel.map(\.hex), [0xF9A8C9, 0xFFCBA4, 0xCDB4F6])
        XCTAssertEqual(FaceliftPalette.faceTones.count, 8)
        XCTAssertEqual(Set(FaceliftPalette.faceTones).count, 8, "every tone is different")
    }

    // MARK: Face tone

    func testToneKeyPrefersTheIdAndIgnoresCaseAndSpaces() {
        XCTAssertEqual(FaceTone.key(id: "ABC-1", name: "Ben"), "u:abc-1")
        XCTAssertEqual(FaceTone.key(id: "  ", name: "  Ben   Wilson "), "n:ben wilson")
        XCTAssertEqual(FaceTone.key(id: nil, name: "BEN WILSON"), "n:ben wilson")
        XCTAssertEqual(FaceTone.key(id: nil, name: ""), "n:")
    }

    /// Published FNV-1a reference values, so the hash can't silently change (and with it every
    /// face's color).
    func testStableHashIsFNV1a() {
        XCTAssertEqual(FaceTone.stableHash(""), 2_166_136_261)
        XCTAssertEqual(FaceTone.stableHash("a"), 0xE40C_292C)
    }

    func testTonePickIsDeterministicAndPinned() {
        let id = "0de00000-0000-4000-8000-000000000001"
        XCTAssertEqual(FaceTone.index(id: id, name: "Maya"), FaceTone.index(id: id, name: "Maya"))
        XCTAssertEqual(FaceTone.index(id: id, name: "Maya"), 4)
        XCTAssertEqual(FaceTone.index(id: "ben", name: ""), 7)
        XCTAssertEqual(FaceTone.index(id: nil, name: "Ben Wilson"), 6)
        XCTAssertEqual(FaceTone.tone(id: nil, name: "Ben Wilson"), FaceliftPalette.faceTones[6])
    }

    func testRenameKeepsTheToneWhenThereIsAnId() {
        XCTAssertEqual(FaceTone.index(id: "u-42", name: "Sam"), FaceTone.index(id: "u-42", name: "Samantha"))
    }

    func testEveryToneGetsUsed() {
        let used = Set((0..<200).map { FaceTone.index(id: "user-\($0)", name: "") })
        XCTAssertEqual(used.count, FaceliftPalette.faceTones.count)
    }

    func testIndexWithAnEmptyPaletteIsZero() {
        XCTAssertEqual(FaceTone.index(id: "x", name: "y", count: 0), 0)
    }

    // MARK: Initial

    func testInitialOfOneAndTwoNames() {
        XCTAssertEqual(FaceInitial.of("Ben"), "B")
        XCTAssertEqual(FaceInitial.of("ben wilson"), "B")
        XCTAssertEqual(FaceInitial.of("  noah  "), "N")
        XCTAssertEqual(FaceInitial.of("@jake_m"), "J")
    }

    func testInitialSkipsEmoji() {
        XCTAssertEqual(FaceInitial.of("🎉 Sam"), "S")
        XCTAssertEqual(FaceInitial.of("🪩🪩"), "")
        XCTAssertEqual(FaceInitial.of("👩‍👩‍👧 Ava"), "A")
    }

    func testInitialOfEmptyNames() {
        XCTAssertEqual(FaceInitial.of(""), "")
        XCTAssertEqual(FaceInitial.of("   "), "")
        XCTAssertEqual(FaceInitial.of("..."), "")
    }

    func testInitialInOtherScripts() {
        XCTAssertEqual(FaceInitial.of("ノア"), "ノ")
        XCTAssertEqual(FaceInitial.of("نوح"), "ن")
        XCTAssertEqual(FaceInitial.of("노아"), "노")
        XCTAssertEqual(FaceInitial.of("наташа"), "Н")
        XCTAssertEqual(FaceInitial.of("élise"), "É")
        XCTAssertEqual(FaceInitial.of("e\u{301}lise"), "É", "a decomposed accent stays with its letter")
    }

    func testInitialStaysOneLetter() {
        XCTAssertEqual(FaceInitial.of("ßeta"), "ß", "not \"SS\"")
    }

    func testInitialFallsBackToADigit() {
        XCTAssertEqual(FaceInitial.of("4 Play"), "P", "a letter wins over an earlier digit")
        XCTAssertEqual(FaceInitial.of("2024"), "2")
    }

    // MARK: Haptics

    func testNothingPlaysWhenHapticsAreOff() {
        let all: [FaceliftHapticMoment] = [.tab, .logTap, .open, .chip, .faceLanded, .saved,
                                           .reveal(intensity: 1), .hallOfFame]
        for moment in all {
            XCTAssertEqual(FaceliftHapticPlan.steps(for: moment, enabled: false), [], "\(moment)")
            XCTAssertFalse(FaceliftHapticPlan.steps(for: moment, enabled: true).isEmpty, "\(moment)")
        }
    }

    func testMomentsMatchTheMockupTags() {
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .tab, enabled: true), [FaceliftHapticStep(.selection)])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .logTap, enabled: true),
                       [FaceliftHapticStep(.impact(.medium, intensity: 1)),
                        FaceliftHapticStep(.impact(.soft, intensity: 1), after: FaceliftHapticPlan.stepGap)])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .faceLanded, enabled: true),
                       [FaceliftHapticStep(.impact(.soft, intensity: 1))])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .chip, enabled: true),
                       [FaceliftHapticStep(.impact(.rigid, intensity: 1))])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .saved, enabled: true), [FaceliftHapticStep(.success)])
    }

    func testTheMainActionsFeelLikeThePlus() {
        XCTAssertEqual(FaceliftHapticPlan.answer(adds: true), .logTap, "a yes is the plus's own pair")
        XCTAssertEqual(FaceliftHapticPlan.answer(adds: false), .selection, "taking it back is one light tick")
    }

    func testSunOpeningFromTheNavDoesNotDoubleTheLogTaps() {
        XCTAssertFalse(FaceliftHapticPlan.sunOpeningPlaysOwnHaptics(openedFromNavSun: true),
                       "the nav's sun already played medium, then soft")
        XCTAssertTrue(FaceliftHapticPlan.sunOpeningPlaysOwnHaptics(openedFromNavSun: false),
                      "any other way into Log a night keeps the opening's two taps")
        // From the nav exactly one pair plays (the nav's); from elsewhere exactly one (the opening's).
        let pairSteps = FaceliftHapticPlan.steps(for: .logTap, enabled: true).count
        XCTAssertEqual(pairSteps, 2)
    }

    func testIntensityIsClamped() {
        XCTAssertEqual(FaceliftHapticPlan.clampedIntensity(-0.5), 0)
        XCTAssertEqual(FaceliftHapticPlan.clampedIntensity(0.3), 0.3)
        XCTAssertEqual(FaceliftHapticPlan.clampedIntensity(7), 1)
        XCTAssertEqual(FaceliftHapticPlan.clampedIntensity(.nan), 0)
        XCTAssertEqual(FaceliftHapticPlan.clampedIntensity(.infinity), 1)
    }

    func testRevealTapsScaleWithIntensity() {
        XCTAssertEqual(FaceliftHapticPlan.revealTaps(intensity: 0), 1)
        XCTAssertEqual(FaceliftHapticPlan.revealTaps(intensity: 0.5), 2)
        XCTAssertEqual(FaceliftHapticPlan.revealTaps(intensity: 1), 3)
        XCTAssertEqual(FaceliftHapticPlan.revealTaps(intensity: 4), 3)
        XCTAssertEqual(FaceliftHapticPlan.revealTaps(intensity: .nan), 1)
    }

    /// Every reveal ends on success, whatever its intensity: a quieter night still lands warm.
    func testRevealRisesThenEndsOnSuccess() {
        for intensity in [-1, 0, 0.25, 0.5, 0.75, 1, 2, .nan] as [Double] {
            let steps = FaceliftHapticPlan.steps(for: .reveal(intensity: intensity), enabled: true)
            XCTAssertEqual(steps.last?.kind, .success, "\(intensity)")
            let taps = steps.dropLast().map { step -> Double in
                guard case .impact(_, let strength) = step.kind else {
                    XCTFail("a reveal's build-up is impacts"); return 0
                }
                return strength
            }
            XCTAssertEqual(taps.count, FaceliftHapticPlan.revealTaps(intensity: intensity))
            XCTAssertEqual(taps, taps.sorted(), "taps never get weaker")
            XCTAssertTrue(taps.allSatisfy { (0...1).contains($0) }, "\(taps)")
            let delays = steps.map(\.delay)
            XCTAssertEqual(delays, delays.sorted())
            XCTAssertEqual(delays.first, 0)
        }
    }

    func testAStrongerRevealIsNeverWeaker() {
        func peak(_ i: Double) -> Double {
            FaceliftHapticPlan.steps(for: .reveal(intensity: i), enabled: true).compactMap { step -> Double? in
                if case .impact(_, let s) = step.kind { return s }
                return nil
            }.max() ?? 0
        }
        XCTAssertEqual(peak(0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(peak(1), 1, accuracy: 0.0001)
        XCTAssertLessThan(peak(0.3), peak(0.9))
    }

    // MARK: Grain

    func testGrainIsDeterministicAndInRange() {
        let a = FaceliftGrain.alphas()
        XCTAssertEqual(a.count, FaceliftGrain.side * FaceliftGrain.side)
        XCTAssertEqual(a, FaceliftGrain.alphas())
        XCTAssertEqual(Array(a.prefix(5)), [17, 43, 40, 126, 21])
        XCTAssertTrue(a.allSatisfy { $0 <= FaceliftGrain.maxAlpha })
        XCTAssertGreaterThan(Set(a).count, 50, "noise, not a flat fill")
        XCTAssertNotEqual(FaceliftGrain.alphas(seed: 7), a)
        XCTAssertEqual(FaceliftGrain.alphas(side: 0), [])
    }
}
