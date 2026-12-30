import SwiftUI
import LoreCore

// Reactions as stars (Noah and Ben, Dec 29 2026): the five you pick from, and the constellation they
// make in a night's sky. Which kinds there are, and where each star goes, are LoreCore's
// (`ReactionKind`, `Constellation`).

/// What the night's stars and the row under them share: whose star was tapped, and when yours went in.
struct StarPick: Equatable {
    var who: String?
    var joined: Date?
}

// MARK: - The five

/// Draws one star around the middle of a 40 x 40 square.
enum StarPainter {
    private static let light = skyInk(0xFFFDF8)

    static func color(_ kind: ReactionKind) -> Color {
        switch kind {
        case .shootingStar: return skyInk(0xFFCBA4)
        case .northStar: return skyInk(0xFFE3A0)
        case .planet: return skyInk(0xCDB4F6)
        case .eclipse: return skyInk(0xF9A8C9)
        case .supernova: return skyInk(0xFF9E8A)
        case .other: return skyInk(0xFFF1E4)
        }
    }

    private static func disc(_ radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    /// A tapered ray through the middle, reaching `length` each way.
    private static func ray(_ angle: Double, _ length: Double, _ width: Double) -> Path {
        let dx = cos(angle), dy = sin(angle)
        var path = Path()
        path.addLines([CGPoint(x: dx * length, y: dy * length), CGPoint(x: -dy * width, y: dx * width),
                       CGPoint(x: -dx * length, y: -dy * length), CGPoint(x: dy * width, y: -dx * width)])
        path.closeSubpath()
        return path
    }

    static func glow(_ kind: ReactionKind, in context: GraphicsContext) {
        let color = color(kind)
        context.fill(disc(26), with: .radialGradient(Gradient(stops: [
            .init(color: color.opacity(0.76), location: 0), .init(color: color.opacity(0.3), location: 0.28),
            .init(color: color.opacity(0), location: 1),
        ]), center: .zero, startRadius: 0, endRadius: 26))
    }

    static func draw(_ kind: ReactionKind, in context: GraphicsContext) {
        let light = GraphicsContext.Shading.color(light), tint = color(kind)
        switch kind {
        case .shootingStar:
            var c = context
            c.translateBy(x: -6, y: 5)
            var tail = Path()
            tail.addLines([CGPoint(x: -2.3, y: -2.7), CGPoint(x: 26, y: -21), CGPoint(x: 2.3, y: 2.7)])
            tail.closeSubpath()
            c.fill(tail, with: .linearGradient(Gradient(colors: [skyInk(0xFFF6EC).opacity(0.95), tint.opacity(0)]),
                                               startPoint: CGPoint(x: -2.3, y: 2.7), endPoint: CGPoint(x: 26, y: -21)))
            c.fill(disc(4), with: light)
        case .northStar:
            context.fill(ray(.pi / 2, 20, 1.9), with: light)
            context.fill(ray(0, 13, 1.7), with: light)
            context.fill(ray(.pi / 4, 7, 1.4), with: light)
            context.fill(ray(-.pi / 4, 7, 1.4), with: light)
            context.fill(disc(3.2), with: light)
        case .planet:
            var c = context
            c.rotate(by: .degrees(-22))
            let ring = GraphicsContext.Shading.color(skyInk(0xFFE3C8))
            c.stroke(Path(ellipseIn: CGRect(x: -14, y: -4.2, width: 28, height: 8.4)), with: ring, lineWidth: 1.7)
            c.fill(disc(7.6), with: .linearGradient(Gradient(colors: [skyInk(0xF1E6FF), skyInk(0x8E6FC9)]),
                                                    startPoint: CGPoint(x: -7.6, y: -7.6), endPoint: CGPoint(x: 7.6, y: 7.6)))
            // The near half of the ring, in front of it.
            var near = Path()
            near.addLines((0...24).map { i in
                let t = Double(i) / 24 * .pi
                return CGPoint(x: 14 * cos(t), y: 4.2 * sin(t))
            })
            c.stroke(near, with: ring, lineWidth: 1.7)
        case .eclipse:
            context.fill(disc(11.6), with: .color(tint.opacity(0.35)))
            context.fill(disc(9.8), with: light)
            context.fill(disc(9.3, x: -0.9, y: 0.9), with: .color(skyInk(0x0B0918)))
            var c = context
            c.translateBy(x: 6.7, y: -6.7)
            c.fill(ray(.pi / 2, 7, 1.2), with: light)
            c.fill(ray(0, 7, 1.2), with: light)
            c.fill(disc(2.5), with: light)
        case .supernova:
            for k in 0..<6 {
                context.fill(ray(Double(k) * .pi / 6 + 0.26, k.isMultiple(of: 2) ? 10.5 : 16, 1.15), with: light)
            }
            context.stroke(disc(12.5), with: .color(tint.opacity(0.75)), lineWidth: 1)
            context.fill(disc(4.6), with: light)
        case .other:
            context.fill(ray(.pi / 2, 11, 1.6), with: light)
            context.fill(ray(0, 11, 1.6), with: light)
            context.fill(disc(3.4), with: light)
        }
    }
}

/// One star on its own, in a row or the tray. They're made of light, so on a light page it keeps a
/// round piece of night behind it.
struct StarIcon: View {
    let kind: ReactionKind
    var size: CGFloat = 34
    /// It's already on something dark.
    var onDark = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = !onDark && scheme == .light
        Canvas { context, canvas in
            var c = context
            c.translateBy(x: canvas.width / 2, y: canvas.height / 2)
            let scale = canvas.width / 42 * (night ? 0.72 : 1)
            c.scaleBy(x: scale, y: scale)
            StarPainter.draw(kind, in: c)
        }
        .frame(width: size, height: size)
        .background { if night { Circle().fill(StarTray.ink) } }
        .accessibilityHidden(true)
    }
}

/// React's own icon: a small constellation.
struct ConstellationGlyph: View {
    var body: some View {
        Canvas { context, _ in
            let at = [(2.9, 17.3), (9, 7.5), (15, 14.5), (21.2, 5.6)].map { CGPoint(x: $0.0, y: $0.1) }
            var line = Path()
            line.addLines(at)
            context.stroke(line, with: .color(Theme.textSecondary), lineWidth: 1.4)
            for p in at {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)), with: .color(Theme.text))
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// The five to pick from, under the row. No names: VoiceOver says them.
struct StarTray: View {
    let mine: ReactionKind?
    let onPick: (ReactionKind) -> Void

    /// The tray is a piece of night in light mode too.
    static let ink = skyInk(0x2A2530)

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ReactionKind.five, id: \.self) { kind in
                Button { onPick(kind) } label: {
                    StarIcon(kind: kind, size: 42, onDark: true)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background { if mine == kind { Capsule().fill(Color.white.opacity(0.12)) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind.spoken)
                .accessibilityAddTraits(mine == kind ? .isSelected : [])
            }
        }
        .padding(6)
        .background(Self.ink, in: Capsule())
    }
}

// MARK: - The constellation

/// Everyone's stars in the night's sky, joined in the order they reacted. A tap on one says whose it
/// is; anywhere else, `onElse`. VoiceOver reads them from the line under the night.
struct NightStars: View {
    /// Newest first, as `FeedPost.stars`.
    let stars: [NightReaction]
    let night: String
    /// On the night's page: taller, with everyone's name while they fit. Else on its card.
    var onPage = false
    /// It may blink: on a card, only when it's the one nearest the middle.
    var moves = true
    @Binding var pick: StarPick
    var onElse: (() -> Void)?

    @ObservedObject private var stage = NightCardStage.shared
    /// How far your star has got, 0 to 1.
    @State private var birth = 1.0
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tabPageHidden) private var tabPageHidden

    static func plan(_ count: Int, onPage: Bool, typeSize: DynamicTypeSize) -> Constellation {
        // At accessibility sizes a name is wider than its star's place: the line under has them.
        Constellation(count: count, onPage: onPage, named: onPage && !typeSize.isAccessibilitySize)
    }

    private func allowed(inSight: Bool) -> Bool {
        NightTurns.moves(inSight: inSight, still: MotionEnv.still, reduceMotion: reduceOverride ?? systemReduceMotion,
                         lowPower: lowPower, voiceOver: false)
    }

    var body: some View {
        let sky = Self.plan(stars.count, onPage: onPage, typeSize: typeSize)
        // The first to react first, so a new star goes on the end.
        let shown = Array(stars.prefix(Constellation.most).reversed())
        let blinks = allowed(inSight: moves && (onPage || stage.active == night) && !tabPageHidden && scenePhase == .active)
        GeometryReader { geo in
            let points = sky.points(width: Double(geo.size.width), night: night)
            ZStack(alignment: .topLeading) {
                StarsCanvas(stars: zip(shown, points).map { .init(kind: $0.kind, at: CGPoint(x: $1.x, y: $1.y)) },
                            scale: CGFloat(sky.scale), newest: pick.joined != nil, blink: blinks ? 1 : 0, birth: birth)
                    .animation(.easeInOut(duration: 1.2), value: blinks)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap($0.location, shown, points) })
                ForEach(Array(zip(shown, points).enumerated()), id: \.element.0.userId) { _, star in
                    if sky.named || (onPage && pick.who == star.0.userId) {
                        name(star.0.name, under: star.1, sky: sky, width: geo.size.width)
                    }
                }
            }
        }
        .frame(height: CGFloat(sky.height))
        .accessibilityHidden(true)
        .onChange(of: pick.joined, initial: true) { _, at in
            guard let at, Date().timeIntervalSince(at) < 0.5, allowed(inSight: true) else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { birth = 0 }
            Task { @MainActor in
                withAnimation(.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.9)) { birth = 1 }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func tap(_ at: CGPoint, _ shown: [NightReaction], _ points: [NightSkyPoint]) {
        guard let i = Constellation.nearest(points, x: Double(at.x), y: Double(at.y)), shown.indices.contains(i) else {
            onElse?()
            return
        }
        pick.who = pick.who == shown[i].userId ? nil : shown[i].userId
    }

    private func name(_ name: String, under point: NightSkyPoint, sky: Constellation, width: CGFloat) -> some View {
        let room = sky.named ? width / CGFloat(sky.columns) : 140
        let x = min(max(0, CGFloat(point.x) - room / 2), max(0, width - room))
        return Text(name)
            .font(NightSkyType.mono(Theme.scaledSize(12.5, relativeTo: .caption1, at: typeSize)))
            .foregroundColor(skyInk(0xEDE4F2))
            .shadow(color: .black.opacity(0.6), radius: 3)
            .lineLimit(1)
            .frame(width: room)
            .offset(x: x, y: CGFloat(point.y + Constellation.reach * sky.scale) + 2)
            .allowsHitTesting(false)
    }
}

/// The stars, their glow and the lines between them. `blink` (0 to 1) and `birth` animate.
private struct StarsCanvas: View, Animatable {
    struct Star {
        let kind: ReactionKind
        let at: CGPoint
    }

    let stars: [Star]
    let scale: CGFloat
    /// The last star is the one being born.
    let newest: Bool
    var blink: Double
    var birth: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(blink, birth) }
        set { (blink, birth) = (newValue.first, newValue.second) }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: blink == 0)) { timeline in
            Canvas { context, _ in draw(context, at: timeline.date.timeIntervalSinceReferenceDate) }
        }
    }

    private func draw(_ context: GraphicsContext, at time: TimeInterval) {
        let last = stars.count - 1
        for i in stars.indices.dropFirst() {
            let from = stars[i - 1].at, to = stars[i].at
            // The line runs out to the new star as it comes up.
            let far = newest && i == last ? min(1, birth / 0.7) : 1
            var line = Path()
            line.move(to: from)
            line.addLine(to: CGPoint(x: from.x + (to.x - from.x) * far, y: from.y + (to.y - from.y) * far))
            context.stroke(line, with: .color(skyInk(0xFFF6EC).opacity(0.42)), lineWidth: 0.6 + 0.5 * scale)
        }
        for (i, star) in stars.enumerated() {
            let born = newest && i == last ? birth : 1
            // Up past its size, then back to it.
            let grown = born < 0.6 ? 0.2 + 1.3 * born / 0.6 : 1.5 - 0.5 * (born - 0.6) / 0.4
            var c = context
            c.opacity = Constellation.glow(i, at: time, amount: blink) * min(1, born / 0.6)
            c.translateBy(x: star.at.x, y: star.at.y)
            c.scaleBy(x: scale * grown, y: scale * grown)
            StarPainter.glow(star.kind, in: c)
            StarPainter.draw(star.kind, in: c)
        }
    }
}
