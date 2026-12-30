import SwiftUI
import LoreCore

// The New Year's Eve pack opening (NewYearsPackViews.swift): the foil, what moves, and the light around
// it. About five seconds, from the first tick to the last person on the card. None of it with Reduce
// Motion.

enum NYEOpening {
    /// When each part starts, in seconds.
    static let cut = 0.35
    static let rise = 1.3
    static let turn = 1.95
    /// How long the light takes along the seam, and the card to turn over.
    static let cutting = 0.8
    static let turning = 1.4
    /// How long the dust and the last fireworks go on once everything is there.
    static let lastLight = 3.2

    /// Slow to start and slow to stop.
    static func smooth(_ duration: Double) -> Animation { .timingCurve(0.65, 0, 0.35, 1, duration: duration) }

    /// Everyone is up within a second or so, however many there are.
    static func betweenPeople(_ count: Int) -> Double { min(0.14, 1.1 / Double(max(1, count))) }

    /// The same curve for the light, which is drawn rather than animated.
    static func eased(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        return x * x * x * (x * (6 * x - 15) + 10)
    }
}

/// Where the foil and the card are.
struct NYEPackMotion: Equatable {
    enum Pose: Equatable {
        /// In the pack, out of sight.
        case inside
        /// Coming up out of it, its back to you.
        case rising(started: Bool)
        case landed
    }

    /// 0 to 1: how close the pack has come.
    var press: CGFloat = 0
    /// 0 to 1: how far along the seam the light is.
    var cut: CGFloat = 0
    var lifted = false
    var falls = false
    var pose = Pose.inside
    /// The card's back is at 180.
    var angle: Double = 180
    /// 0 to 1: light passing over the card.
    var glint: CGFloat = 0
    var startedAt: Date?

    static var landed: NYEPackMotion {
        var motion = NYEPackMotion()
        motion.pose = .landed
        motion.angle = 0
        motion.glint = 1
        return motion
    }
}

/// Where the seam is, for the light.
struct NYESeamKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The same number for the same thing every time, from 0 to 1.
enum NYENoise {
    static func at(_ i: Int, _ salt: Int) -> Double {
        let value = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }
}

// MARK: - The foil

/// Midnight foil: soft folds of light and shade down the pack.
struct NYEFoilPaper: View {
    private static let folds: [(Double, Color)] = [
        (0, .white.opacity(0)), (0.07, .white.opacity(0.13)), (0.16, .white.opacity(0.02)), (0.3, .black.opacity(0.28)),
        (0.44, .white.opacity(0.05)), (0.55, .white.opacity(0.1)), (0.72, .black.opacity(0.18)),
        (0.88, .white.opacity(0.07)), (1, .black.opacity(0.35)),
    ]

    var body: some View {
        LinearGradient(stops: [.init(color: PermStyle.hexColor(0x2A2546), location: 0),
                               .init(color: PermStyle.hexColor(0x1B1831), location: 0.4),
                               .init(color: PermStyle.hexColor(0x141126), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .overlay(LinearGradient(stops: Self.folds.map { .init(color: $0.1, location: $0.0) },
                                    startPoint: .leading, endPoint: .trailing))
    }
}

/// A sealed end: fine ridges pressed into the foil.
struct NYECrimp: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [PermStyle.hexColor(0x352F57), PermStyle.hexColor(0x211D3A)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for x in stride(from: CGFloat(0), to: size.width, by: 4) {
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.13)))
                context.fill(Path(CGRect(x: x + 1, y: 0, width: 2, height: size.height)), with: .color(.black.opacity(0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Light sliding over the foil every few seconds.
struct NYEFoilSheen: View {
    var body: some View {
        GeometryReader { box in
            LinearGradient(colors: [NYEFoil.bright.opacity(0), NYEFoil.bright.opacity(0.16), NYEFoil.bright.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 96, height: box.size.height * 1.5)
                .rotationEffect(.degrees(16))
                .phaseAnimator([false, true]) { view, across in
                    view.position(x: across ? box.size.width + 120 : -120, y: box.size.height / 2)
                } animation: { across in
                    across ? .easeInOut(duration: 1.7).delay(1.4) : .linear(duration: 0.01)
                }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sealed pack, hanging in the air and turning a little. It comes to rest, rather than jumping
/// straight, when it's opened.
struct NYEFloat: ViewModifier {
    let on: Bool
    @State private var sway: Double

    init(on: Bool) {
        self.on = on
        _sway = State(initialValue: on ? -1 : 0)
    }

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(5 * sway), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .offset(y: 5 * sway)
            .onAppear { if on { start() } }
            .onChange(of: on) { _, floats in
                if floats { start() } else { withAnimation(.easeOut(duration: 0.35)) { sway = 0 } }
            }
    }

    private func start() {
        withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { sway = 1 }
    }
}

// MARK: - The card

/// The card turning over: its back until it's past the edge.
struct NYECardFlip: ViewModifier, Animatable {
    var angle: Double
    var stops = 3
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let front = cos(angle * .pi / 180) >= 0
        content
            .opacity(front ? 1 : 0)
            .overlay { if !front { back.scaleEffect(x: -1) } }
            // It leans a little at the middle of the turn.
            .rotation3DEffect(.degrees(7 * sin(angle * .pi / 180)), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }

    private var back: some View {
        NYETrails(strength: 0.22)
            .overlay { NYEEmblem(stops: stops).frame(width: 160, height: 160) }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(NYEFoil.rim, lineWidth: 1.4))
            .accessibilityHidden(true)
    }
}

/// Light passing over the card once, as it lands.
struct NYEGlint: View, Animatable {
    var across: CGFloat
    var animatableData: CGFloat {
        get { across }
        set { across = newValue }
    }

    var body: some View {
        GeometryReader { box in
            LinearGradient(colors: [NYEFoil.bright.opacity(0), NYEFoil.bright.opacity(0.15), NYEFoil.bright.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: box.size.width * 0.3, height: box.size.height * 1.4)
                .rotationEffect(.degrees(14))
                .position(x: box.size.width * (-0.5 + 2 * across), y: box.size.height / 2)
                .opacity(across > 0 && across < 1 ? 1 : 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The light

/// The point of light and what it throws off (in front of the pack); the glow from inside, the gold dust
/// and the fireworks far away (behind it). One Canvas each, only while the pack opens.
struct NYELight: View {
    let since: Date
    let inFront: Bool
    let seam: CGRect

    private static let gold = PermStyle.hexColor(0xE7C47D)
    private static let light = PermStyle.hexColor(0xFFEEC8)
    private static let skyInks = [0xF3C877, 0xF9A8C9, 0xCDB4F6, 0xFFCBA4].map { PermStyle.hexColor(UInt32($0)) }

    private struct Shell {
        let at: Double
        let x: CGFloat
        let y: CGFloat
        let radius: CGFloat
        let ink: Int
    }

    /// Small, soft and off to the sides: a city's fireworks, seen from far away.
    private static let shells = [
        Shell(at: 2.3, x: 0.17, y: 0.15, radius: 52, ink: 0), Shell(at: 2.75, x: 0.84, y: 0.2, radius: 62, ink: 1),
        Shell(at: 3.3, x: 0.1, y: 0.74, radius: 46, ink: 2), Shell(at: 3.8, x: 0.88, y: 0.72, radius: 56, ink: 0),
        Shell(at: 4.4, x: 0.3, y: 0.07, radius: 44, ink: 3), Shell(at: 5, x: 0.74, y: 0.075, radius: 50, ink: 2),
    ]

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { context, size in
                var canvas = context
                canvas.blendMode = .plusLighter
                let t = time.date.timeIntervalSince(since)
                if !inFront {
                    for shell in Self.shells { firework(canvas, shell, t - shell.at, size) }
                    glow(canvas, t, size)
                }
                dust(canvas, t, size)
                if inFront {
                    offTheCut(canvas, t)
                    point(canvas, t)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dot(_ context: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color, _ opacity: Double) {
        guard opacity > 0.01 else { return }
        context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)),
                     with: .color(color.opacity(min(1, opacity))))
    }

    private func soft(_ context: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color, _ opacity: Double) {
        guard opacity > 0.005 else { return }
        context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [color.opacity(opacity), color.opacity(opacity * 0.5), color.opacity(0)]),
                                           center: at, startRadius: 0, endRadius: r))
    }

    /// Where the light is along the seam: from just before the pack to just past it.
    private func onSeam(_ share: Double) -> CGPoint {
        CGPoint(x: seam.minX - 6 + (seam.width + 12) * CGFloat(share), y: seam.maxY)
    }

    private func point(_ context: GraphicsContext, _ t: Double) {
        let share = (t - NYEOpening.cut) / NYEOpening.cutting
        guard share > 0, share < 1 else { return }
        let at = onSeam(NYEOpening.eased(share)), strength = min(1, share * 8, (1 - share) * 8)
        soft(context, at, 34, Self.gold, 0.5 * strength)
        soft(context, at, 9, Self.light, strength)
        dot(context, at, 2.4, .white, strength)
        var cross = Path()
        cross.move(to: CGPoint(x: at.x - 30, y: at.y))
        cross.addLine(to: CGPoint(x: at.x + 30, y: at.y))
        cross.move(to: CGPoint(x: at.x, y: at.y - 17))
        cross.addLine(to: CGPoint(x: at.x, y: at.y + 17))
        context.stroke(cross, with: .radialGradient(Gradient(colors: [Self.light.opacity(0.9 * strength), Self.light.opacity(0)]),
                                                    center: at, startRadius: 0, endRadius: 30), lineWidth: 0.8)
    }

    /// Fine dust the light leaves as it cuts.
    private func offTheCut(_ context: GraphicsContext, _ t: Double) {
        for i in 0..<110 {
            let along = NYENoise.at(i, 7)
            let life = t - NYEOpening.cut - along * NYEOpening.cutting
            guard life > 0, life < 1.7 else { continue }
            let start = onSeam(NYEOpening.eased(along))
            let up = (14 + NYENoise.at(i, 9) * 60) * (1 - exp(-2.2 * life))
            let at = CGPoint(x: start.x + CGFloat((NYENoise.at(i, 8) - 0.5) * 46 * life), y: start.y - CGFloat(up - 20 * life * life))
            dot(context, at, 0.45 + 0.75 * CGFloat(NYENoise.at(i, 3)), Self.light, (1 - life / 1.7) * 0.9)
        }
    }

    private func glow(_ context: GraphicsContext, _ t: Double, _ size: CGSize) {
        let up = min(1, max(0, (t - NYEOpening.cut) / (NYEOpening.rise - NYEOpening.cut)))
        let strength = up * (1 - min(1, max(0, (t - NYEOpening.turn - 0.2) / 1.1)))
        guard strength > 0 else { return }
        let center = CGPoint(x: seam.midX, y: seam.maxY)
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(Gradient(stops: [.init(color: Self.gold.opacity(0.5 * strength), location: 0),
                                                            .init(color: Self.gold.opacity(0.13 * strength), location: 0.4),
                                                            .init(color: Self.gold.opacity(0), location: 1)]),
                                           center: center, startRadius: 0, endRadius: 300))
    }

    /// Slow gold dust as the card turns. A few are near you: big, soft, and in front.
    private func dust(_ context: GraphicsContext, _ start: Double, _ size: CGSize) {
        for i in 0..<190 {
            let near = NYENoise.at(i, 12) > 0.9
            guard near == inFront else { continue }
            let t = start - NYEOpening.turn + 0.1 - NYENoise.at(i, 11) * 0.35
            let lasts = near ? 4.6 : 2.6 + NYENoise.at(i, 13) * 2.6
            guard t > 0, t < lasts else { continue }
            let angle = NYENoise.at(i, 14) * 2 * .pi, reach = near ? 230 : 90 + NYENoise.at(i, 15) * 230
            let out = 1 - exp(-1.5 * t)
            let x = Double(seam.midX) + cos(angle) * reach * out + sin(t * 1.1 + Double(i)) * 5
            let y = Double(seam.maxY) + 14 + sin(angle) * reach * 1.25 * out + 11 * t * t * (near ? 0.8 : 1)
            let fade = min(1, t * 6) * pow(1 - t / lasts, 1.2)
            let at = CGPoint(x: x, y: y)
            if near {
                soft(context, at, 9 + 12 * CGFloat(NYENoise.at(i, 16)), Self.light, fade * 0.16)
            } else {
                let twinkle = 0.55 + 0.45 * sin(t * 5 + Double(i) * 1.7)
                dot(context, at, 0.5 + 1.1 * CGFloat(NYENoise.at(i, 16)), Self.light, fade * twinkle)
            }
        }
    }

    private func firework(_ context: GraphicsContext, _ shell: Shell, _ t: Double, _ size: CGSize) {
        let lasts = 2.0
        guard t > 0, t < lasts else { return }
        let center = CGPoint(x: size.width * shell.x, y: size.height * shell.y), ink = Self.skyInks[shell.ink]
        let fade = pow(1 - t / lasts, 1.6), out = 1 - exp(-3 * t)
        soft(context, center, shell.radius * 1.5, ink, 0.16 * fade)
        for i in 0..<54 {
            // Spread evenly over the ball, as sunflower seeds are.
            let angle = Double(i) * 2.39996, reach = Double(shell.radius) * sqrt((Double(i) + 0.5) / 54) * out
            let at = CGPoint(x: center.x + CGFloat(cos(angle) * reach), y: center.y + CGFloat(sin(angle) * reach + 9 * t * t))
            dot(context, at, 0.95, ink, fade * (0.45 + 0.45 * sin(t * 14 + Double(i))))
        }
    }
}
