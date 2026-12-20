import SwiftUI
import UIKit
import LoreCore

// MARK: - The living backdrop behind first run's steps 4 to 6
//
// Still being designed: Noah is choosing between stars and strings (onboarding-perms mockup,
// "decision · background"). Until then this is a placeholder, a slow, faint star field that grows
// as faces land. The final design drops in as another `OnboardingBackdropDesign`; nothing else in
// the steps changes. Every design keeps the rules in LoreCore's `OnboardingBackdropSpec`: faint
// enough, under the scrim, that text stays 4.5:1 or better, and Reduce Motion gets a still frame.

/// What the backdrop is told about the steps. A design reads only this.
struct OnboardingBackdropState: Equatable {
    var step: PermissionStep = .people
    /// Faces that have landed in your web so far (follows, go-to picks).
    var landedFaces = 0
    /// Goes up on each success moment: Select all done, the inner ring set, You're set.
    var pulses = 0
}

/// One backdrop design. The placeholder is `StarFieldBackdrop`; the final one conforms the same way.
protocol OnboardingBackdropDesign {
    associatedtype Body: View
    /// The whole backdrop for `state`. With `reduceMotion`, a still frame of it.
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> Body
}

/// The backdrop as the steps place it: full screen, behind everything, never tappable or read
/// out, faded away above the buttons.
struct OnboardingBackdrop<Design: OnboardingBackdropDesign>: View {
    let state: OnboardingBackdropState
    let design: Design
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: OnboardingBackdropState, design: Design) {
        self.state = state
        self.design = design
    }

    var body: some View {
        design.makeBody(state: state, reduceMotion: reduceMotion)
            // Faded out above the buttons (the mockup's backdrop stops at 700 of 852).
            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                         .init(color: .black, location: 0.62),
                                         .init(color: .clear, location: 0.82)],
                                 startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension OnboardingBackdrop where Design == StarFieldBackdrop {
    /// The placeholder, until the final design is picked.
    init(state: OnboardingBackdropState) {
        self.init(state: state, design: StarFieldBackdrop())
    }
}

/// Under every word and button: the background again, at `OnboardingBackdropSpec.scrimOpacity`,
/// with soft edges, so text over any backdrop keeps its contrast.
struct OnboardingScrim: ViewModifier {
    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(PermStyle.bg.opacity(OnboardingBackdropSpec.scrimOpacity))
                .padding(-6)
                .blur(radius: 6)
        )
    }
}

extension View {
    func backdropScrim() -> some View { modifier(OnboardingScrim()) }
}

/// The placeholder: a slow, faint star field. Stars twinkle and the sky turns under a degree a
/// second; each landed face adds a few stars (old ones never move). Reduce Motion: still.
struct StarFieldBackdrop: OnboardingBackdropDesign {
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> some View {
        StarFieldView(count: OnboardingBackdropSpec.starCount(landedFaces: state.landedFaces),
                      pulses: state.pulses, reduceMotion: reduceMotion)
    }
}

private struct StarFieldView: View {
    let count: Int
    let pulses: Int
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var pulse = false

    var body: some View {
        let stars = OnboardingBackdropSpec.stars(count: count)
        let ink = scheme == .dark ? PermStyle.hexColor(0xF3EEE6) : PermStyle.hexColor(0x1A1614)
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let angle = Angle.degrees((t * OnboardingBackdropSpec.driftDegreesPerSecond)
                    .truncatingRemainder(dividingBy: 360))
                let center = CGPoint(x: size.width / 2, y: size.height * 0.42)
                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: angle)
                ctx.translateBy(x: -center.x, y: -center.y)
                // A bigger square than the screen, so turning never shows an empty corner.
                let side = max(size.width, size.height) * 1.2
                let origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
                for star in stars {
                    // A 4 second twinkle, from a quarter to full (the mockup's specks).
                    let tw = reduceMotion ? 1 : 0.25 + 0.75 * (0.5 + 0.5 * sin(t * .pi / 4 + star.phase))
                    let opacity = OnboardingBackdropSpec.maxStarOpacity * star.brightness * tw
                    let r = star.radius
                    let rect = CGRect(x: origin.x + star.x * side - r, y: origin.y + star.y * side - r,
                                      width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(ink.opacity(opacity)))
                }
            }
        }
        .scaleEffect(pulse && !reduceMotion ? 1.015 : 1)
        .onChange(of: pulses) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.25)) { pulse = true }
            withAnimation(.easeInOut(duration: 0.6).delay(0.25)) { pulse = false }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Haptics

// TODO(#350): FaceliftHaptics (PR #350, facelift groundwork) isn't on main yet. When it lands,
// replace `OnboardingHaptics.play(.x)` with `FaceliftHaptics.play(.x)` (same moment names) and
// delete this shim. The patterns below copy #350's for these four moments.

/// The haptic moments first run's steps use, named as in #350's `FaceliftHapticMoment`.
enum OnboardingHapticMoment {
    /// A face landing on the people web: soft.
    case faceLanded
    /// A save or send that worked: success.
    case saved
    /// A chip that flips or stamps (a go-to pick, a pin landing): light.
    case chip
    /// Opening a card (the push sliding in): light.
    case open
}

@MainActor
enum OnboardingHaptics {
    /// The same switch #350 reads. Missing means on.
    static let enabledKey = "faceliftHapticsEnabled"

    static func play(_ moment: OnboardingHapticMoment) {
        guard UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true else { return }
        switch moment {
        case .faceLanded: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
        case .saved: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .chip: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.8)
        case .open: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        }
    }
}
