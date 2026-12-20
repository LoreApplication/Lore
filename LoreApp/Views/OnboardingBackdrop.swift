import SwiftUI
import UIKit
import LoreCore

// MARK: - The living backdrop behind first run's steps 4 to 6
//
// "Stars into strings" (onboarding-perms mockup, "decision · background", direction 3, Noah's
// recommended pick): the night's stars, and each face that lands becomes a star with a string to
// you. It is one `OnboardingBackdropDesign`; another drops in the same way and nothing else in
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

/// One backdrop design. `StarsIntoStringsBackdrop` is the one the steps use; `StarFieldBackdrop`
/// (stars only) is the earlier placeholder.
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
        // Tests and screenshots get the still frame too.
        design.makeBody(state: state, reduceMotion: reduceMotion || MotionEnv.still)
            // Faded out above the buttons (the mockup's backdrop stops at 700 of 852).
            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                         .init(color: .black, location: 0.62),
                                         .init(color: .clear, location: 0.82)],
                                 startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension OnboardingBackdrop where Design == StarsIntoStringsBackdrop {
    /// The steps' backdrop: stars into strings.
    init(state: OnboardingBackdropState) {
        self.init(state: state, design: StarsIntoStringsBackdrop())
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

// MARK: - Stars into strings

/// The steps' backdrop (`StringsBackdropSpec`): the same slow star field, and each face that
/// lands in your web becomes a star with a line to you. The line shoots out straight, relaxes
/// into a hanging string and sways; every string is plucked when a face lands and on each success
/// moment. Reduce Motion: the strings already hanging, still.
struct StarsIntoStringsBackdrop: OnboardingBackdropDesign {
    func makeBody(state: OnboardingBackdropState, reduceMotion: Bool) -> some View {
        StringsBackdropView(landedFaces: state.landedFaces, pulses: state.pulses, reduceMotion: reduceMotion)
    }
}

private struct StringsBackdropView: View {
    let landedFaces: Int
    let pulses: Int
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var scheme
    /// When each string was born, and the last pluck: seconds on the timeline's clock.
    @State private var born: [Double] = []
    @State private var plucked: Double = -60

    var body: some View {
        let dark = scheme == .dark
        let stars = OnboardingBackdropSpec.stars(count: OnboardingBackdropSpec.starCount(landedFaces: landedFaces))
        let count = StringsBackdropSpec.stringCount(landedFaces: landedFaces)
        let births = born
        let pluckedAt = plucked
        let still = reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                Self.drawSky(ctx, size: size, stars: stars, time: still ? 0 : now, dark: dark, still: still)
                Self.drawStrings(ctx, size: size, count: min(count, births.count), births: births,
                                 plucked: pluckedAt, now: now, dark: dark, still: still)
            }
        }
        .onAppear { sync(count, animated: false) }
        .onChange(of: count) { _, n in sync(n, animated: true) }
        .onChange(of: pulses) { _, _ in plucked = Date().timeIntervalSinceReferenceDate }
        .ignoresSafeArea()
    }

    /// One birth time per string. Strings already there when the backdrop appears are old, so
    /// they hang at once; a new one is born now and shoots out.
    private func sync(_ count: Int, animated: Bool) {
        if born.count > count { born = Array(born.prefix(count)) }
        let at = animated ? Date().timeIntervalSinceReferenceDate : -60
        while born.count < count { born.append(at) }
    }

    /// The star field, as the placeholder draws it: a slow turn and a 4 second twinkle.
    private static func drawSky(_ ctx: GraphicsContext, size: CGSize, stars: [BackdropStar], time t: Double,
                                dark: Bool, still: Bool) {
        var sky = ctx
        let ink = dark ? PermStyle.hexColor(0xF3EEE6) : PermStyle.hexColor(0x1A1614)
        let center = CGPoint(x: size.width * StringsBackdropSpec.youX, y: size.height * StringsBackdropSpec.youY)
        sky.translateBy(x: center.x, y: center.y)
        sky.rotate(by: Angle.degrees((t * OnboardingBackdropSpec.driftDegreesPerSecond)
            .truncatingRemainder(dividingBy: 360)))
        sky.translateBy(x: -center.x, y: -center.y)
        let side = max(size.width, size.height) * 1.2
        let origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
        for star in stars {
            let tw = still ? 1 : 0.25 + 0.75 * (0.5 + 0.5 * sin(t * .pi / 4 + star.phase))
            let opacity = OnboardingBackdropSpec.maxStarOpacity * star.brightness * tw
            let r = star.radius
            let rect = CGRect(x: origin.x + star.x * side - r, y: origin.y + star.y * side - r,
                              width: r * 2, height: r * 2)
            sky.fill(Path(ellipseIn: rect), with: .color(ink.opacity(opacity)))
        }
    }

    /// The strings, their stars and you, drawn as one layer at `maxStringOpacity`: however many
    /// lines cross, nothing is brighter than the brightest star.
    private static func drawStrings(_ ctx: GraphicsContext, size: CGSize, count: Int, births: [Double],
                                    plucked: Double, now: Double, dark: Bool, still: Bool) {
        guard count > 0 else { return }
        let tint: [Color] = dark
            ? [PermStyle.hexColor(0xF9A8C9), PermStyle.hexColor(0xFFCBA4), PermStyle.hexColor(0xCDB4F6)]
            : [PermStyle.hexColor(0xD4578E), PermStyle.hexColor(0xD9773A), PermStyle.hexColor(0x8B62D6)]
        let glint = dark ? PermStyle.hexColor(0xFFF0E8) : PermStyle.hexColor(0xB2416F)
        let youPoint = CGPoint(x: size.width * StringsBackdropSpec.youX, y: size.height * StringsBackdropSpec.youY)
        let you = CirclePoint(x: Double(youPoint.x), y: Double(youPoint.y))
        var group = ctx
        group.opacity = StringsBackdropSpec.maxStringOpacity
        group.drawLayer { layer in
            for i in 0..<count {
                let spot = StringsBackdropSpec.star(i)
                let to = CirclePoint(x: spot.x * Double(size.width), y: spot.y * Double(size.height))
                let life = still ? 60 : max(0, now - births[i])
                let pluckAge = still ? 60 : now - max(plucked, births[i])
                let points = StringsBackdropSpec.points(from: you, to: to, life: life, pluckAge: pluckAge,
                                                        time: still ? 0 : now, strings: count, reduceMotion: still)
                var path = Path()
                for (k, p) in points.enumerated() {
                    let point = CGPoint(x: p.x, y: p.y)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                // A new string fades in over its first 300 ms.
                let shown = still ? 1 : min(1, life / 0.3)
                let end = CGPoint(x: to.x, y: to.y)
                layer.stroke(path, with: .color(tint[0].opacity(0.3 * shown)),
                             style: StrokeStyle(lineWidth: 6, lineCap: .round))
                layer.stroke(path, with: .linearGradient(Gradient(colors: tint.map { $0.opacity(shown) }),
                                                         startPoint: youPoint, endPoint: end),
                             style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                // Its star: a glint that flares when the string is plucked.
                let flare = still ? 0 : max(0, 1 - pluckAge / 1.2)
                let k = max(0.32, flare)
                let halo = CGFloat(11 + 12 * k)
                layer.fill(Path(ellipseIn: CGRect(x: end.x - halo, y: end.y - halo, width: halo * 2, height: halo * 2)),
                           with: .radialGradient(Gradient(colors: [glint.opacity((0.5 + 0.5 * k) * shown), glint.opacity(0)]),
                                                 center: end, startRadius: 0, endRadius: halo))
                layer.fill(Path(ellipseIn: CGRect(x: end.x - 1.6, y: end.y - 1.6, width: 3.2, height: 3.2)),
                           with: .color(glint.opacity(shown)))
            }
            // You, where every string starts, and a ring that spreads from you on a success moment.
            layer.fill(Path(ellipseIn: CGRect(x: youPoint.x - 3.2, y: youPoint.y - 3.2, width: 6.4, height: 6.4)),
                       with: .color(glint))
            let ringLife = still ? 9 : now - plucked
            if ringLife >= 0 && ringLife < 1.1 {
                let k = StringsBackdropSpec.easeOut(ringLife / 1.1)
                let r = CGFloat(10 + 26 * k)
                layer.stroke(Path(ellipseIn: CGRect(x: youPoint.x - r, y: youPoint.y - r, width: r * 2, height: r * 2)),
                             with: .color(glint.opacity(1 - k)), lineWidth: 1.4)
            }
        }
    }
}

// MARK: - Haptics

/// The haptic moments first run's steps use, named as `FaceliftHapticMoment`'s.
enum OnboardingHapticMoment {
    /// A face landing on the people web: soft.
    case faceLanded
    /// A save or send that worked: success.
    case saved
    /// A chip that flips or stamps (a go-to pick, a pin landing).
    case chip
    /// Opening a card (the push sliding in): light.
    case open
}

/// First run's haptics, played by `FaceliftHaptics` (the same switch, the same patterns).
@MainActor
enum OnboardingHaptics {
    static func play(_ moment: OnboardingHapticMoment) {
        FaceliftHaptics.play(faceliftMoment(moment))
    }

    static func faceliftMoment(_ moment: OnboardingHapticMoment) -> FaceliftHapticMoment {
        switch moment {
        case .faceLanded: return .faceLanded
        case .saved: return .saved
        case .chip: return .chip
        case .open: return .open
        }
    }
}

#if DEBUG
// MARK: - Screenshots (`motion-strings`, `motion-strings-dark`, `motion-count-mid`)

enum MotionShots {
    static let screens = ["motion-strings", "motion-strings-dark", "motion-count-mid"]
}

/// States of the motion pass held still: the backdrop with five strings hung (its Reduce Motion
/// frame), and the rank at the start, part of the way and the end of its count.
struct MotionShotScreen: View {
    let name: String

    var body: some View {
        ZStack {
            PermStyle.bg.ignoresSafeArea()
            if name == "motion-count-mid" {
                VStack(spacing: 28) {
                    ForEach([0.0, 0.35, 1.0], id: \.self) { progress in
                        RankCountUpText(rank: 2, total: 15, progress: progress, size: 82)
                            .foregroundStyle(LN.gradient)
                    }
                }
            } else {
                StarsIntoStringsBackdrop()
                    .makeBody(state: OnboardingBackdropState(step: .people, landedFaces: 5, pulses: 0),
                              reduceMotion: true)
            }
        }
    }
}
#endif
