import SwiftUI
import LoreCore

// First run, step 0: the 7-second intro, before the sign-up form (mockup: first-run-v3). Three
// nights land, deal into a ranked list and fold into you; your people drift into orbit. Every
// position comes from `FirstRunIntro` (LoreCore), so this file only draws one moment of it.
// There is no Skip: everyone new sees it once (Noah, Dec 22).

/// Whether this phone has watched the intro.
enum FirstRunIntroStore {
    static let key = "lore.firstRunIntroWatched"
}

struct FirstRunIntroView: View {
    /// Screenshots and tests: hold this moment (milliseconds) instead of playing.
    var holdAt: Double? = nil
    /// Draws the Reduce Motion version whatever the phone's setting (screenshots).
    var forceReduced = false
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var started: Date? = nil
    /// The 7 seconds are over: the slow drift that's left needs fewer frames.
    @State private var settled = false

    private var reduced: Bool { forceReduced || systemReduceMotion }

    var body: some View {
        TimelineView(.animation(minimumInterval: settled ? 1.0 / 30.0 : nil,
                                paused: holdAt != nil || (settled && reduced))) { timeline in
            stage(at: holdAt ?? started.map { timeline.date.timeIntervalSince($0) * 1000 } ?? 0)
        }
        .background(PermStyle.bg.ignoresSafeArea())
        .task { await play() }
    }

    /// Starts the clock, and plays each tap as its card or face lands.
    private func play() async {
        guard holdAt == nil, started == nil else { return }
        let start = Date()
        started = start
        for beat in FirstRunIntro.beats(reduceMotion: reduced) {
            guard await wait(until: beat.ms, from: start) else { return }
            OnboardingHaptics.play(beat.beat == .ranked ? .chip : .faceLanded)
        }
        guard await wait(until: FirstRunIntro.duration, from: start) else { return }
        settled = true
    }

    /// False when the intro closed first.
    private func wait(until ms: Double, from start: Date) async -> Bool {
        let left = ms / 1000 - Date().timeIntervalSince(start)
        if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
        return !Task.isCancelled
    }

    private func stage(at ms: Double) -> some View {
        let button = FirstRunIntro.buttonShown(at: ms, reduceMotion: reduced)
        return PermCanvas {
            PermAura()
            headline(at: ms).permAt(0, 150)
            orbit(at: ms)
                .opacity(FirstRunIntro.orbitOpacity(at: ms, reduceMotion: reduced))
                .permAt(26, CGFloat(FirstRunIntro.orbitTop))
            stack(at: ms)
                .opacity(FirstRunIntro.listOpacity(at: ms, reduceMotion: reduced))
                .permAt(46, CGFloat(FirstRunIntro.stackTop))
            PermCTA(title: FirstRunIntro.action, identifier: "intro.go", action: onDone)
                .opacity(button)
                .allowsHitTesting(button > 0.5)
                .accessibilityHidden(button <= 0.5)
                .permAt(24, 762 + (reduced ? 0 : 16 * CGFloat(1 - button)))
        }
        // Placed point by point on the mockup's canvas, with type already at display sizes.
        .dynamicTypeSize(.large)
    }

    // MARK: Headline

    private func headline(at ms: Double) -> some View {
        let lines = FirstRunIntro.headline(at: ms, reduceMotion: reduced)
        let shown = FirstRunIntro.headlineShown(at: ms)
        return VStack(spacing: 0) {
            Text(lines[0])
                .font(Facelift.Fonts.wide(36, relativeTo: .largeTitle))
                .tracking(-0.9)
                .foregroundColor(PermStyle.text)
                .frame(height: 44)
            Text(lines[1])
                .font(Facelift.Fonts.serif(44, relativeTo: .largeTitle))
                .tracking(-0.44)
                // The italic's last letter leans past its advance; the gradient would cut it.
                .padding(.horizontal, 8)
                .foregroundStyle(PermStyle.headlineGradient(scheme))
                .frame(height: 50)
        }
        .lineLimit(1)
        .fixedSize()
        .frame(width: 393)
        .opacity(shown)
        .offset(y: reduced ? 0 : 14 * CGFloat(1 - shown))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FirstRunIntro.voiceOver)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: The nights

    private func stack(at ms: Double) -> some View {
        ZStack(alignment: .topLeading) {
            // Later nights are drawn over earlier ones, as they land on top.
            ForEach(FirstRunIntro.nights.indices, id: \.self) { i in
                let frame = FirstRunIntro.card(i, at: ms, reduceMotion: reduced)
                IntroNightCard(night: FirstRunIntro.nights[i], index: i, veil: frame.veil, badge: frame.badge,
                               shimmer: i == 0 ? FirstRunIntro.shimmer(at: ms, reduceMotion: reduced) : nil)
                    .rotationEffect(.degrees(frame.degrees))
                    .scaleEffect(CGFloat(frame.scale))
                    .offset(y: CGFloat(frame.y))
                    .opacity(frame.opacity)
            }
        }
        .frame(width: 301, height: 280, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    // MARK: You and your people

    private func orbit(at ms: Double) -> some View {
        let side = CGFloat(FirstRunIntro.orbitSide), c = side / 2
        let me = FirstRunIntro.me(at: ms, reduceMotion: reduced)
        return ZStack(alignment: .topLeading) {
            ForEach(FirstRunIntro.ringRadii.indices, id: \.self) { i in
                let ring = FirstRunIntro.ring(i, at: ms, reduceMotion: reduced)
                let d = CGFloat(FirstRunIntro.ringRadii[i]) * 2
                Circle()
                    .stroke(PermStyle.gradient, lineWidth: [30, 26, 24][i])
                    .frame(width: d, height: d)
                    .opacity(ring.band * [0.16, 0.12, 0.08][i] * (scheme == .dark ? 1 : 2))
                    .position(x: c, y: c)
                Circle()
                    .trim(from: 0, to: CGFloat(ring.drawn))
                    .stroke(PermStyle.gradient, lineWidth: 1)
                    .rotationEffect(.degrees(-90))
                    .frame(width: d, height: d)
                    .opacity(scheme == .dark ? 0.4 : 0.65)
                    .position(x: c, y: c)
            }
            Circle()
                .fill(RadialGradient(stops: [
                    .init(color: PermStyle.hexColor(0xF9A8C9, 0.42), location: 0),
                    .init(color: PermStyle.hexColor(0xFFCBA4, 0.2), location: 0.48),
                    .init(color: PermStyle.hexColor(0xCDB4F6, 0.08), location: 0.72),
                    .init(color: .clear, location: 1),
                ], center: .center, startRadius: 0, endRadius: 90))
                .frame(width: 180, height: 180)
                .opacity(me.glow)
                .position(x: c, y: c)
            PermFace(initial: "M", color: PermStyle.hexColor(0xC27C93), size: 62, look: .center)
                .scaleEffect(CGFloat(me.scale))
                .opacity(me.opacity)
                .position(x: c, y: c)
            ForEach(FirstRunIntro.friends.indices, id: \.self) { i in
                friend(i, at: ms, center: c)
            }
        }
        .frame(width: side, height: side, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func friend(_ i: Int, at ms: Double, center c: CGFloat) -> some View {
        let person = FirstRunIntro.friends[i]
        let frame = FirstRunIntro.friend(i, at: ms, reduceMotion: reduced)
        let d = CGFloat(person.diameter)
        return PermFace(initial: String(person.name.prefix(1)), color: PermStyle.matte(for: person.name), size: d)
            .overlay(alignment: .bottom) {
                HStack(spacing: 4) {
                    Text(person.name).font(PermStyle.sans(12.5, .semibold)).foregroundColor(PermStyle.text)
                    if person.nights >= 2 {
                        Text("\(person.nights)")
                            .font(Facelift.Fonts.mono(11, relativeTo: .caption2)).foregroundColor(PermStyle.text2)
                    }
                }
                .fixedSize()
                .offset(y: 19)
            }
            .scaleEffect(CGFloat(frame.scale))
            .opacity(frame.opacity)
            .position(x: c + CGFloat(frame.x), y: c + CGFloat(frame.y))
    }
}

/// One night in the intro: its picture, its name, who was there, and its rank.
private struct IntroNightCard: View {
    let night: FirstRunIntro.Night
    let index: Int
    let veil: Double
    let badge: Double
    let shimmer: Double?

    var body: some View {
        HStack(spacing: 12) {
            IntroNightLights(index: index)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(night.title)
                    .font(Facelift.Fonts.card(16.5, relativeTo: .headline))
                    .foregroundColor(PermStyle.text)
                HStack(spacing: 7) {
                    HStack(spacing: -5) {
                        ForEach(night.friends, id: \.self) { name in
                            PermFace(initial: String(name.prefix(1)), color: PermStyle.matte(for: name), size: 18)
                        }
                    }
                    Text(night.line)
                        .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                        .foregroundColor(PermStyle.text2)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10).padding(.trailing, 12)
        .frame(width: 301, height: CGFloat(FirstRunIntro.cardHeight))
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(PermStyle.card)
                .shadow(color: .black.opacity(0.32), radius: 15, y: 10)
        }
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(PermStyle.glassline) }
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(PermStyle.card).opacity(veil) }
        .overlay(alignment: .topTrailing) { rank }
    }

    private var isBest: Bool { night.rank == 1 }

    private var rank: some View {
        let size: CGFloat = isBest ? 46 : 34
        return Text("\(night.rank)")
            .font(Facelift.Fonts.card(isBest ? 24 : 17, relativeTo: .headline))
            .foregroundColor(isBest ? PermStyle.ink : PermStyle.text)
            .frame(width: size, height: size)
            .background {
                if isBest { Circle().fill(PermStyle.gradient) } else { Circle().fill(PermStyle.fill) }
            }
            .overlay {
                if let shimmer {
                    LinearGradient(colors: [.white.opacity(0), .white.opacity(0.85), .white.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16, height: 70)
                        .rotationEffect(.degrees(18))
                        .offset(x: -48 + 96 * CGFloat(shimmer))
                }
            }
            .clipShape(Circle())
            .shadow(color: .black.opacity(0.3), radius: 6, y: 4)
            .scaleEffect(CGFloat(badge))
            .rotationEffect(.degrees(-30 * (1 - badge)))
            .offset(x: isBest ? 12 : 8, y: isBest ? -14 : -10)
    }
}

/// Out-of-focus lights standing in for a night's photo: drawn, so nothing is bundled. The lights
/// grow with the picture (the intro's is 64 pt; `IntroPhoto` fills whole cards).
struct IntroNightLights: View {
    let index: Int

    private static let palettes: [(back: [UInt32], lights: [UInt32])] = [
        (back: [0x3A2A14, 0x15100B], lights: [0xF6C667, 0x7FA35A, 0xFFE2A6]),
        (back: [0x3B1250, 0x0E0718], lights: [0xFF5FB2, 0x8C6BFF, 0xFFB3E1]),
        (back: [0x4A230F, 0x140A06], lights: [0xFF9F45, 0xFFD08A, 0xE8633A]),
        (back: [0x12304A, 0x070D16], lights: [0x6FC3FF, 0xFFD9A0, 0x5E86E0]),
        (back: [0x4A1420, 0x14060A], lights: [0xFF7A7A, 0xFFC2A0, 0xE0567E]),
    ]

    var body: some View {
        let palette = Self.palettes[index % Self.palettes.count]
        Canvas { context, size in
            let all = CGRect(origin: .zero, size: size)
            context.fill(Path(all), with: .linearGradient(
                Gradient(colors: palette.back.map { PermStyle.hexColor($0) }),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            // The same seeded points every time, so a frame never flickers.
            let scale = max(1, min(size.width, size.height) / 64)
            let spots = OnboardingBackdropSpec.stars(count: scale > 1.5 ? 32 : 15, seed: UInt64(41 + index))
            for (i, s) in spots.enumerated() {
                let r = CGFloat(3 + s.radius * 5) * scale
                let color = PermStyle.hexColor(palette.lights[i % palette.lights.count])
                let rect = CGRect(x: CGFloat(s.x) * size.width - r, y: CGFloat(s.y) * size.height - r,
                                  width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.18 + 0.42 * s.brightness)))
            }
        }
    }
}

#if DEBUG
/// The intro held at its main moments, for PR screenshots (`intro-…`, `-dark` for dark).
struct FirstRunIntroShot: View {
    static let moments: [(name: String, ms: Double, reduced: Bool)] = [
        ("intro-stack", 1600, false), ("intro-ranked", 3000, false), ("intro-fold", 3480, false),
        ("intro-faces", 4500, false), ("intro-end", 7000, false), ("intro-reduced", 2000, true),
    ]
    static let bases = moments.map(\.name)
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String

    var body: some View {
        let base = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
        let moment = Self.moments.first { $0.name == base } ?? Self.moments[0]
        FirstRunIntroView(holdAt: moment.ms, forceReduced: moment.reduced, onDone: {})
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }
}
#endif
