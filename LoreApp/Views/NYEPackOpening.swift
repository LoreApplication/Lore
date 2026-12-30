import SwiftUI
import LoreCore

// The New Year's Eve pack opening (NewYearsPackViews.swift): what moves, and the light around it.
// About four seconds, from the shake to the last person on the card. None of it with Reduce Motion.

enum NYEOpening {
    static let shake = 0.75
    static let rip = 0.3
    static let rise = 0.34
    /// How long the last fireworks go on once everything is there.
    static let lastFireworks = 1.8

    /// Everyone is up within a second or so, however many there are.
    static func betweenPeople(_ count: Int) -> Double { min(0.2, 1.1 / Double(max(1, count))) }

    /// Degrees the sky has spun: most of it at once, then slower and slower.
    static func skyTurn(sinceBurst t: Double?) -> Double {
        guard let t, t > 0 else { return 0 }
        return 90 * (1 - exp(-1.5 * t))
    }
}

/// Where the paper and the card are.
struct NYEPackMotion: Equatable {
    /// 0 to 1: how hard it shakes, and how much gold shows.
    var charge: CGFloat = 0
    /// 0 to 1: how far the strip is ripped.
    var tear: CGFloat = 0
    var stripFlown = false
    var paperFalls = false
    var tornAt: Date?
    var burstAt: Date?
    // The card waits inside, small, with its back to you.
    var cardScale: CGFloat = 0.4
    var cardY: CGFloat = 30
    var cardOpacity: Double = 0
    var angle: Double = 540

    /// Up out of the pack.
    mutating func rise() {
        cardScale = 0.44
        cardY = -170
        cardOpacity = 1
    }

    /// Round and round, and down into place.
    mutating func land() {
        cardScale = 1
        cardY = 0
        cardOpacity = 1
        angle = 0
    }

    static var landed: NYEPackMotion {
        var motion = NYEPackMotion()
        motion.land()
        return motion
    }
}

/// Where the strip is, for the sparks.
struct NYESeamKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Shakes harder and harder, and swells a little.
struct NYEShake: ViewModifier, Animatable {
    var charge: CGFloat
    var animatableData: CGFloat {
        get { charge }
        set { charge = newValue }
    }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(Double(sin(charge * 9 * 2 * .pi) * 4.5 * charge)))
            .offset(x: sin(charge * 13 * 2 * .pi) * 4 * charge)
            .scaleEffect(1 + 0.06 * charge)
    }
}

/// The sealed pack, hanging in the air.
struct NYEFloat: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.phaseAnimator([false, true]) { view, up in
                view.offset(y: up ? -7 : 5).rotationEffect(.degrees(up ? 0.8 : -0.8))
            } animation: { _ in .easeInOut(duration: 2.1) }
        } else {
            content
        }
    }
}

/// Light sliding over the paper every few seconds.
struct NYEFoilSheen: View {
    var body: some View {
        GeometryReader { box in
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.75), NYEInk.gold.opacity(0.35), .white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 90, height: box.size.height * 1.5)
                .rotationEffect(.degrees(20))
                .phaseAnimator([false, true]) { view, across in
                    view.position(x: across ? box.size.width + 120 : -120, y: box.size.height / 2)
                } animation: { across in
                    across ? .easeInOut(duration: 1.1).delay(1.3) : .linear(duration: 0.01)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The card turning over: its back at the far side of each turn.
struct NYECardFlip: ViewModifier, Animatable {
    var angle: Double
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let front = cos(angle * .pi / 180) >= 0
        content
            .opacity(front ? 1 : 0)
            .overlay { if !front { back.scaleEffect(x: -1) } }
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
    }

    private var back: some View {
        NYETrails(strength: 0.6)
            .overlay {
                Image(LoreWordmark.imageName)
                    .renderingMode(.template).resizable().scaledToFit()
                    .frame(height: 64)
                    .foregroundStyle(NYEInk.gold)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(NYEInk.gold, lineWidth: 2))
            .accessibilityHidden(true)
    }
}

// MARK: - The light

/// Sparks along the rip and the flash (in front of the pack), rays and fireworks (behind it). One
/// Canvas each, only while the pack opens.
struct NYEFireworks: View {
    let tornAt: Date
    let burstAt: Date?
    let inFront: Bool
    let seam: CGRect

    private static let inks = [0xF3C877, 0xF9A8C9, 0xCDB4F6, 0xFFCBA4, 0xF3EEE6].map { PermStyle.hexColor(UInt32($0)) }

    private struct Shell {
        let delay: Double
        let x: CGFloat
        let y: CGFloat
        let radius: CGFloat
        let ink: Int
    }

    /// Across the sky, one after another, away from the middle where the card is.
    private static let shells = [
        Shell(delay: 0.05, x: 0.18, y: 0.2, radius: 150, ink: 0), Shell(delay: 0.3, x: 0.85, y: 0.14, radius: 170, ink: 1),
        Shell(delay: 0.65, x: 0.1, y: 0.52, radius: 140, ink: 2), Shell(delay: 0.95, x: 0.9, y: 0.46, radius: 150, ink: 3),
        Shell(delay: 1.4, x: 0.3, y: 0.08, radius: 160, ink: 1), Shell(delay: 1.9, x: 0.78, y: 0.78, radius: 150, ink: 0),
        Shell(delay: 2.3, x: 0.14, y: 0.82, radius: 160, ink: 2), Shell(delay: 2.8, x: 0.7, y: 0.1, radius: 180, ink: 0),
        Shell(delay: 3.2, x: 0.2, y: 0.3, radius: 150, ink: 3),
    ]

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { context, size in
                var canvas = context
                canvas.blendMode = .plusLighter
                let burst = burstAt.map { time.date.timeIntervalSince($0) }
                if inFront {
                    sparks(canvas, time.date.timeIntervalSince(tornAt))
                    if let burst { flash(canvas, burst, size) }
                } else if let burst {
                    rays(canvas, burst, size)
                    for shell in Self.shells { firework(canvas, shell, burst - shell.delay, size) }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The same number for the same spark every frame, from 0 to 1.
    private func random(_ i: Int, _ salt: Int) -> Double {
        let value = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }

    /// Thrown up from the rip as it runs along the seam.
    private func sparks(_ context: GraphicsContext, _ t: Double) {
        for i in 0..<70 {
            let along = Double(i) / 70
            let life = t - along * NYEOpening.rip
            guard life > 0, life < 0.7 else { continue }
            let vx = (random(i, 1) - 0.5) * 260, vy = -120 - random(i, 2) * 320
            func at(_ s: Double) -> CGPoint {
                CGPoint(x: seam.minX + seam.width * along + vx * s, y: seam.maxY + vy * s + 620 * s * s)
            }
            var path = Path()
            path.move(to: at(max(0, life - 0.045)))
            path.addLine(to: at(life))
            context.stroke(path, with: .color(Self.inks[i % 2 == 0 ? 0 : 4].opacity(1 - life / 0.7)),
                           style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }
    }

    private func flash(_ context: GraphicsContext, _ t: Double, _ size: CGSize) {
        guard t >= 0, t < 0.55 else { return }
        let fade = 1 - t / 0.55
        let radius = CGFloat(120 + 900 * t)
        let center = CGPoint(x: seam.midX, y: seam.midY)
        let glow = Gradient(colors: [Self.inks[4].opacity(0.55 * fade), Self.inks[0].opacity(0.35 * fade), .clear])
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(glow, center: center, startRadius: 0, endRadius: radius))
    }

    /// Beams out of the pack, turning slowly.
    private func rays(_ context: GraphicsContext, _ t: Double, _ size: CGSize) {
        guard t < 2.6 else { return }
        let strength = min(1, t / 0.2) * (1 - t / 2.6)
        let center = CGPoint(x: seam.midX, y: seam.midY)
        let reach = hypot(size.width, size.height)
        for i in 0..<14 {
            let angle = Double(i) / 14 * 2 * .pi + t * 0.35, half = 0.05 + 0.06 * random(i, 5)
            var beam = Path()
            beam.move(to: center)
            beam.addLine(to: CGPoint(x: center.x + reach * CGFloat(cos(angle - half)), y: center.y + reach * CGFloat(sin(angle - half))))
            beam.addLine(to: CGPoint(x: center.x + reach * CGFloat(cos(angle + half)), y: center.y + reach * CGFloat(sin(angle + half))))
            beam.closeSubpath()
            let ink = Self.inks[i % 4]
            context.fill(beam, with: .radialGradient(Gradient(colors: [ink.opacity(0.42 * strength), ink.opacity(0)]),
                                                     center: center, startRadius: 0, endRadius: reach * 0.62))
        }
    }

    private func firework(_ context: GraphicsContext, _ shell: Shell, _ t: Double, _ size: CGSize) {
        let lasts = 1.5
        guard t > 0, t < lasts else { return }
        let center = CGPoint(x: size.width * shell.x, y: size.height * shell.y)
        let fade = pow(1 - t / lasts, 1.4)
        func at(_ angle: Double, _ speed: Double, _ s: Double) -> CGPoint {
            let out = Double(shell.radius) * speed * (1 - exp(-3.4 * s))
            return CGPoint(x: center.x + CGFloat(cos(angle) * out), y: center.y + CGFloat(sin(angle) * out + 46 * s * s))
        }
        if t < 0.25 {
            let glow = Gradient(colors: [Self.inks[4].opacity(0.8 * (1 - t / 0.25)), .clear])
            let r: CGFloat = 60
            context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                         with: .radialGradient(glow, center: center, startRadius: 0, endRadius: r))
        }
        for i in 0..<30 {
            let angle = (Double(i) + random(i, 3) * 0.6) / 30 * 2 * .pi
            let speed = 0.55 + 0.45 * random(i, 4)
            let head = at(angle, speed, t)
            var trail = Path()
            trail.move(to: at(angle, speed, max(0, t - 0.13)))
            trail.addLine(to: head)
            let ink = Self.inks[i % 5 == 0 ? 4 : shell.ink]
            context.stroke(trail, with: .color(ink.opacity(fade)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            // The ends twinkle as they go out.
            let twinkle = 0.55 + 0.45 * sin(t * 26 + Double(i))
            let r: CGFloat = 1.9
            context.fill(Path(ellipseIn: CGRect(x: head.x - r, y: head.y - r, width: r * 2, height: r * 2)),
                         with: .color(Self.inks[4].opacity(fade * twinkle)))
        }
    }
}
