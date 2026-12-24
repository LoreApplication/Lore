import CoreHaptics
import Foundation
import LoreCore
import SwiftUI
import UIKit

/// Plays the facelift's named haptics (`FaceliftHapticMoment`): `FaceliftHaptics.play(.tab)`.
/// The patterns come from LoreCore's `FaceliftHapticPlan`, where they are tested; this only maps
/// each step to UIKit's feedback generators. The Orbit nav plays `.tab` and `.logTap`.
///
/// Off means silent: with System Haptics off in Settings > Sounds & Haptics, UIKit's generators
/// play nothing; on a device without a Taptic Engine nothing is played either; and when the
/// person turns Lore's own haptics off (`enabledKey`, for a Settings switch to come) the plan
/// is empty.
@MainActor
enum FaceliftHaptics {
    /// UserDefaults key for Lore's own haptics switch. Missing means on.
    static let enabledKey = "faceliftHapticsEnabled"

    /// Whether the person left Lore's haptics on.
    static func userEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Whether this device can play haptics at all.
    static let hardwareSupportsHaptics: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    /// Whether anything plays.
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        userEnabled(defaults) && hardwareSupportsHaptics
    }

    #if DEBUG
    /// Tests: told of each haptic asked for, once per call, also where there's no Taptic Engine to play it.
    static var onPlay: ((String) -> Void)?
    #endif

    /// Plays `moment`'s steps, each at its delay.
    static func play(_ moment: FaceliftHapticMoment) {
        #if DEBUG
        onPlay?("\(moment)")
        #endif
        play(FaceliftHapticPlan.steps(for: moment, enabled: isEnabled()))
    }

    // MARK: The shared set
    //
    // The ones every screen uses, so the same thing feels the same everywhere, with `play(.open)`
    // for opening something. One haptic for each tap, at the tap: none for closing, Back or Done,
    // none while scrolling, none on the system's own switches, wheels and pull to refresh (they tap
    // by themselves), and none on a button that opens Log a night (its sun plays). A screen that
    // shows a failure line uses `.failureHaptic(line)` rather than calling `error()` itself.

    /// The plus's feel, for the app's main actions: reacting, saving, following, adding someone,
    /// a take, a send. Plays at once, never after the server, and is the action's only haptic
    /// unless something was sent and the answer is news (`success()`). In a list it plays on the
    /// tap, not as the finger lands, so a scroll that starts on a button stays silent.
    static func answer(adds: Bool = true) { play(FaceliftHapticPlan.answer(adds: adds)) }

    /// It worked, when that is news: a request that reached them, a card saved to the night.
    static func success() { play(.saved) }

    /// It didn't, and the screen says so.
    static func error() { play(.failed) }

    /// On to the next one: a swipe between cards, a filter.
    static func selection() { play(.selection) }

    /// Plays `steps` on UIKit's generators, each at its delay (empty when haptics are off).
    private static func play(_ steps: [FaceliftHapticStep]) {
        for step in steps {
            if step.delay <= 0 {
                fire(step.kind)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + step.delay) {
                    MainActor.assumeIsolated { fire(step.kind) }
                }
            }
        }
    }

    // MARK: Patterns (the log ritual's tags)

    /// Plays a pattern of taps (`RevealTier.haptics`, a climb landing, a pin dropping), `delay`
    /// seconds from now. `MotionHapticPattern.route` decides where: one tap goes to UIKit's
    /// generators; two or more go to the Taptic Engine as one Core Haptics pattern, so "success,
    /// then three rising heavies" keeps its timing. If the engine can't play it, the generators do.
    static func play(_ pattern: [RevealHaptic], after delay: Double = 0) {
        #if DEBUG
        onPlay?("\(pattern)")
        #endif
        let route = MotionHapticPattern.route(pattern, enabled: isEnabled(),
                                              engineAvailable: hardwareSupportsHaptics)
        switch route {
        case .silent:
            return
        case .generators(let beats):
            schedule(beats, after: delay)
        case .engine(let events):
            let fallback = MotionHapticPattern.beats(pattern)
            if delay <= 0 {
                if !MotionHapticEngine.shared.play(events) { schedule(fallback, after: 0) }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated {
                        if !MotionHapticEngine.shared.play(events) { schedule(fallback, after: 0) }
                    }
                }
            }
        }
    }

    /// One tap of the ritual's.
    static func play(_ haptic: RevealHaptic) { play([haptic]) }

    private static func schedule(_ beats: [MotionHapticBeat], after delay: Double) {
        for beat in beats {
            let at = delay + beat.time
            if at <= 0 {
                fire(beat.haptic)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                    MainActor.assumeIsolated { fire(beat.haptic) }
                }
            }
        }
    }

    private static func fire(_ haptic: RevealHaptic) {
        switch haptic {
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .heavy(let i): UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: CGFloat(i))
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .soft: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    // Kept, not made for each tap: a new generator has to wake the Taptic Engine first, which is
    // felt as a delay. `prepare()` after each one keeps it awake for the next.
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static var impactGenerators: [FaceliftImpactStyle: UIImpactFeedbackGenerator] = [:]

    private static func impactGenerator(_ style: FaceliftImpactStyle) -> UIImpactFeedbackGenerator {
        if let kept = impactGenerators[style] { return kept }
        let made = UIImpactFeedbackGenerator(style: uiStyle(style))
        impactGenerators[style] = made
        return made
    }

    private static func fire(_ kind: FaceliftHapticKind) {
        switch kind {
        case .selection:
            selectionGenerator.selectionChanged()
            selectionGenerator.prepare()
        case .impact(let style, let intensity):
            let generator = impactGenerator(style)
            generator.impactOccurred(intensity: CGFloat(intensity))
            generator.prepare()
        case .success:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .error:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    static func uiStyle(_ style: FaceliftImpactStyle) -> UIImpactFeedbackGenerator.FeedbackStyle {
        switch style {
        case .light: return .light
        case .medium: return .medium
        case .heavy: return .heavy
        case .soft: return .soft
        case .rigid: return .rigid
        }
    }
}

/// The Taptic Engine, for patterns of two or more taps. One engine for the app, made on first
/// use and left to shut itself down when idle. Every failure (no engine, the app in the
/// background, an audio session interruption) returns false and drops the engine, so the caller
/// falls back to UIKit's generators and the next pattern starts a fresh one.
@MainActor
final class MotionHapticEngine {
    static let shared = MotionHapticEngine()

    private var engine: CHHapticEngine?

    /// The Core Haptics events for `events`: one transient tap each.
    static func hapticEvents(_ events: [MotionHapticEvent]) -> [CHHapticEvent] {
        events.map { e in
            CHHapticEvent(eventType: .hapticTransient,
                          parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(e.intensity)),
                                       CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(e.sharpness))],
                          relativeTime: e.time)
        }
    }

    /// Plays `events` now. False when nothing could be played.
    func play(_ events: [MotionHapticEvent]) -> Bool {
        guard !events.isEmpty, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        do {
            let running: CHHapticEngine
            if let engine {
                running = engine
            } else {
                running = try CHHapticEngine()
                running.playsHapticsOnly = true
                running.isAutoShutdownEnabled = true
                engine = running
            }
            try running.start()
            let pattern = try CHHapticPattern(events: Self.hapticEvents(events), parameters: [])
            let player = try running.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            engine = nil
            return false
        }
    }
}

/// The shared error haptic for a screen's own failure line: played when the line shows up or says
/// something new, never when it clears.
private struct FailureHaptic: ViewModifier {
    let line: String?

    func body(content: Content) -> some View {
        content.onChange(of: line) { old, new in
            if FaceliftHapticPlan.playsFailure(old: old, new: new) { FaceliftHaptics.error() }
        }
    }
}

extension View {
    /// Plays the shared error haptic whenever `line` (the text a screen shows when something you
    /// asked for didn't work) appears or changes.
    func failureHaptic(_ line: String?) -> some View { modifier(FailureHaptic(line: line)) }
}
