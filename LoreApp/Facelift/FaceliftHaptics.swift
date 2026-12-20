import CoreHaptics
import Foundation
import LoreCore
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
    static var hardwareSupportsHaptics: Bool {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    /// Whether anything plays.
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        userEnabled(defaults) && hardwareSupportsHaptics
    }

    /// Plays `moment`'s steps, each at its delay.
    static func play(_ moment: FaceliftHapticMoment) {
        for step in FaceliftHapticPlan.steps(for: moment, enabled: isEnabled()) {
            if step.delay <= 0 {
                fire(step.kind)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + step.delay) {
                    MainActor.assumeIsolated { fire(step.kind) }
                }
            }
        }
    }

    private static func fire(_ kind: FaceliftHapticKind) {
        switch kind {
        case .selection:
            UISelectionFeedbackGenerator().selectionChanged()
        case .impact(let style, let intensity):
            UIImpactFeedbackGenerator(style: uiStyle(style)).impactOccurred(intensity: CGFloat(intensity))
        case .success:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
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
