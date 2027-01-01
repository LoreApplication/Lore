import SwiftUI
import LoreCore

// The facelift's shared building blocks: a matte face, the glowing period and the gradient pill.
// No screen uses them yet; each has dark and light previews at the end of this file.

// MARK: - MatteFace

/// A person's face: their photo, or (with no photo, or while it loads) a matte tone picked from
/// their id or name with their initial on it. A fine grain and a ring in the page color keep it
/// from looking flat and keep overlapping faces apart. VoiceOver reads the name.
struct MatteFace: View {
    /// The account id, when they're on Lore. Keeps their color through a rename.
    let id: String?
    let name: String
    var photoURL: URL? = nil
    /// The face's diameter, in points.
    var size: CGFloat = Facelift.minTarget
    /// The ring in the page color, for faces drawn over other faces.
    var ring: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            matte
            if let photoURL {
                CachedImage(url: photoURL, tile: size) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default: Color.clear
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.2), lineWidth: 1))
        .background {
            if ring {
                Circle().fill(Facelift.Colors.faceRing).padding(-1.5)
            }
        }
        .shadow(color: shadowColor, radius: 6, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
    }

    /// The tone, lit from above, with the grain and the initial.
    private var matte: some View {
        ZStack {
            Facelift.Colors.faceTone(id: id, name: name)
            LinearGradient(colors: [Color.white.opacity(0.09), Color.black.opacity(0.08)],
                           startPoint: .top, endPoint: .bottom)
            Text(FaceInitial.of(name))
                .font(.system(size: max(9, size * 0.4), weight: .semibold))
                .foregroundColor(Facelift.Colors.faceInk)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .faceliftGrain(opacity: 0.35)
    }

    private var shadowColor: Color {
        colorScheme == .dark ? Color.black.opacity(0.28) : Color(red: 60 / 255, green: 40 / 255, blue: 40 / 255).opacity(0.16)
    }
}

// MARK: - Streak heat

/// A streak's flame in its heat (`StreakHeatTier`): grey while cold, then gold, orange, coral,
/// magenta and white-hot, with a soft glow that grows with it. It holds still, so there's nothing
/// for Reduce Motion to stop. Decorative: the words beside it carry the count.
struct StreakFlame: View {
    let heat: StreakHeatTier
    var font: Font = Theme.caption

    var body: some View {
        Image(systemName: heat.symbol)
            .font(font)
            .foregroundStyle(heat.gradient)
            .shadow(color: heat.glowColor, radius: CGFloat(heat.style.glowRadius))
            .accessibilityHidden(true)
    }
}

extension StreakHeatTier {
    /// The number and words on the page or a card.
    var inkColor: Color { faceliftAdaptive(style.ink) }
    /// The tint behind a streak pill.
    var washColor: Color { faceliftAdaptive(style.wash) }

    /// The flame's gradient.
    var gradient: LinearGradient {
        LinearGradient(colors: [faceliftAdaptive(style.flameTop), faceliftAdaptive(style.flameBottom)],
                       startPoint: .top, endPoint: .bottom)
    }

    var glowColor: Color { faceliftAdaptive(style.glow) }
}

/// "5-week streak" with its flame, in its heat: the weekly recap's card, sheet and share image.
struct StreakLine: View {
    let line: String
    let weeks: Int
    var alignment: TextAlignment = .leading

    var body: some View {
        let heat = StreakHeatTier(weeks: weeks)
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceXS) {
            StreakFlame(heat: heat)
            Text(line).font(Theme.caption).fontWeight(.semibold).foregroundColor(heat.inkColor)
                .multilineTextAlignment(alignment)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - GlowDot

/// The glowing period: the pastel dot at the end of "lore." and "core memory.". It breathes
/// slowly; with Reduce Motion it holds still. Decorative, so VoiceOver skips it (the words
/// around it carry the meaning).
struct GlowDot: View {
    @ScaledMetric private var diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    /// `size` points at the standard text size, growing with Dynamic Type like `style`. The
    /// mockups draw it at 0.22 em: 4.4 pt after 20 pt type.
    init(size: CGFloat = 5, relativeTo style: Font.TextStyle = .title3) {
        _diameter = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    var body: some View {
        Circle()
            .fill(Facelift.Gradients.mark)
            .frame(width: diameter, height: diameter)
            .shadow(color: Facelift.Colors.markGlow, radius: diameter * 0.34)
            .background {
                Circle()
                    .fill(RadialGradient(colors: [Facelift.Colors.markGlow, .clear], center: .center,
                                         startRadius: 0, endRadius: diameter * 1.28))
                    .frame(width: diameter * 2.56, height: diameter * 2.56)
                    .scaleEffect(reduceMotion ? 1 : (breathing ? 1.15 : 0.85))
                    .opacity(reduceMotion ? 0.75 : (breathing ? 1 : 0.55))
            }
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion, !MotionEnv.still, !MotionEnv.savesPower else { return }
                withAnimation(Facelift.Motion.breathe) { breathing = true }
            }
            .onChange(of: reduceMotion) { _, reduce in
                if reduce { breathing = false }
            }
    }
}

// MARK: - GradientPill

/// The pastel gradient pill: ink on the gradient, at least 44 pt tall, a small press-in. Off
/// (disabled), it's a plain fill with secondary text, so it never looks like an error.
struct GradientPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Facelift.Fonts.bodyStrong)
            .foregroundColor(isEnabled ? Facelift.Colors.ink : Facelift.Colors.textSecondary)
            .padding(.horizontal, 20)
            .frame(minWidth: Facelift.minTarget, minHeight: Facelift.minTarget)
            .background {
                if isEnabled {
                    Capsule()
                        .fill(Facelift.Gradients.pastel)
                        .faceliftGrain()
                        .overlay(Capsule().strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.55), .clear],
                                           startPoint: .top, endPoint: .center),
                            lineWidth: 1))
                        .clipShape(Capsule())
                } else {
                    Capsule().fill(Facelift.Colors.fill)
                }
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion),
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == GradientPillStyle {
    /// `.buttonStyle(.gradientPill)`.
    static var gradientPill: GradientPillStyle { GradientPillStyle() }
}

// MARK: - Previews

private struct FaceliftPiecesPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Facelift.Space.xl) {
            HStack(spacing: Facelift.Space.md) {
                MatteFace(id: "0de00000-0000-4000-8000-000000000001", name: "Maya")
                MatteFace(id: nil, name: "Ben Wilson")
                MatteFace(id: nil, name: "ノア")
                MatteFace(id: nil, name: "🎉", size: 56)
                MatteFace(id: "sam", name: "Sam Park", size: 72)
            }
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("core memory")
                    .font(Facelift.Fonts.section)
                    .foregroundColor(Facelift.Colors.text)
                GlowDot()
            }
            Text("12 nights together")
                .font(Facelift.Fonts.label)
                .foregroundColor(Facelift.Colors.textSecondary)
            HStack(spacing: Facelift.Space.md) {
                Button("Post") {}.buttonStyle(.gradientPill)
                Button("Post") {}.buttonStyle(.gradientPill).disabled(true)
            }
        }
        .padding(Facelift.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Facelift.Colors.background)
    }
}

#Preview("Facelift pieces · dark") {
    FaceliftPiecesPreview().preferredColorScheme(.dark)
}

#Preview("Facelift pieces · light") {
    FaceliftPiecesPreview().preferredColorScheme(.light)
}
// MARK: - The motion pass: cards rising in, and a press you can feel

/// Where motion is drawn at its end state at once, so a picture or a test never catches an
/// entrance midway: the screenshot harness, unit tests and the simulator journeys.
enum MotionEnv {
    static var still: Bool { !playsForTest && heldStill }
    /// Set by a unit test that watches a screen's real motion. Put it back after.
    nonisolated(unsafe) static var playsForTest = false

    private static let heldStill: Bool = {
        if UserDefaults.standard.string(forKey: "LoreShotScreen") != nil { return true }
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil { return true }
        if let dir = env["LORE_FAKE_CONTROL_DIR"], !dir.isEmpty { return true }
        return ProcessInfo.processInfo.arguments.contains("-LoreMotionStill")
    }()

    /// Low Power Mode: what only moves to look alive (a glow breathing, a sky drifting) holds still.
    static var savesPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// Which screens' entrances are still playing (`RiseInGate`).
    @MainActor static var gate = RiseInGate()
}

/// Something that came late to a page already on screen: what's under it moves down in one calm go
/// instead of jumping. `reduceMotion` nil: the system's.
@MainActor
func arriveCalmly(reduceMotion: Bool? = nil, _ change: () -> Void) {
    let still = MotionEnv.still || (reduceMotion ?? UIAccessibility.isReduceMotionEnabled)
    withAnimation(still ? nil : Facelift.Motion.push, change)
}

/// A card or row rising into place as its screen opens (`RiseIn`): later for a later `index`,
/// a fade with Reduce Motion, and simply there when it scrolls in after the entrance.
private struct RiseInModifier: ViewModifier {
    let index: Int
    let scope: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = MotionEnv.still

    func body(content: Content) -> some View {
        content
            .opacity(up ? 1 : 0)
            .offset(y: up || reduceMotion ? 0 : CGFloat(RiseIn.distance))
            .onAppear {
                guard !up else { return }
                let rises = MotionEnv.gate.shouldRise(scope, at: ProcessInfo.processInfo.systemUptime)
                let plan = RiseIn.plan(index: index, reduceMotion: reduceMotion, still: !rises)
                if plan.animates {
                    withAnimation(Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: plan.duration).delay(plan.delay)) {
                        up = true
                    }
                } else {
                    up = true
                }
            }
    }
}

/// Lets a screen's entrance play again the next time it opens.
private struct RiseInScopeModifier: ViewModifier {
    let scope: String

    func body(content: Content) -> some View {
        content.onDisappear { MotionEnv.gate.reset(scope) }
    }
}

extension View {
    /// Rises in with the other cards of `scope` ("feed", "nights"), `index` setting its turn.
    func riseIn(_ index: Int, scope: String) -> some View {
        modifier(RiseInModifier(index: index, scope: scope))
    }

    /// On a screen whose cards use `riseIn`: leaving it re-arms the entrance.
    func riseInScope(_ scope: String) -> some View {
        modifier(RiseInScopeModifier(scope: scope))
    }
}

/// How everything gives under a finger: down to `scale` and back with a small overshoot. Reduce Motion
/// dims instead of moving. Every press style is made of this, so a button feels the same on every screen.
private struct PressFeel: ViewModifier {
    let pressed: Bool
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? scale : 1)
            // One that never moves (scale 1) never dims either.
            .opacity(pressed && reduceMotion && scale < 1 ? 0.7 : 1)
            .animation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion), value: pressed)
    }
}

extension View {
    func pressFeel(_ pressed: Bool, scale: CGFloat) -> some View {
        modifier(PressFeel(pressed: pressed, scale: scale))
    }
}

/// A card or tile that gives under a finger: it dips to 0.97 with a small overshoot back (the
/// mockups' `transition: transform .15s` on every card). Reduce Motion dims instead of moving.
struct PressResponseStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .pressFeel(configuration.isPressed, scale: scale)
    }
}

extension ButtonStyle where Self == PressResponseStyle {
    /// `.buttonStyle(.pressResponse)`.
    static var pressResponse: PressResponseStyle { PressResponseStyle() }
}

/// `PressResponseStyle` for a card that opens with a tap gesture instead of a button (a night
/// card, whose share and ••• buttons sit inside it): the same dip under a finger. The press never
/// completes, so the card's own tap and its inner buttons still win, and a scroll cancels it.
private struct PressDipModifier: ViewModifier {
    var scale: CGFloat = 0.97
    @State private var pressed = false

    func body(content: Content) -> some View {
        content
            .pressFeel(pressed, scale: scale)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 10, perform: {},
                                onPressingChanged: { pressed = $0 })
    }
}

/// A plain button style that only reports whether a finger is down, so something bigger than the
/// button's label (the label plus overlays that sit outside it) can dip with it (`pressDip(while:)`).
struct PressReportingStyle: ButtonStyle {
    @Binding var pressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in pressed = isPressed }
    }
}

/// The dip of `PressResponseStyle`, driven by a `pressed` flag from `PressReportingStyle`.
private struct PressDipWhileModifier: ViewModifier {
    let pressed: Bool
    var scale: CGFloat = 0.97

    func body(content: Content) -> some View {
        content
            .pressFeel(pressed, scale: scale)
    }
}

extension View {
    /// Dips like a `.pressResponse` button while `pressed` is true (Reduce Motion dims instead).
    func pressDip(while pressed: Bool) -> some View {
        modifier(PressDipWhileModifier(pressed: pressed))
    }
}

extension View {
    /// Dips under a finger like a `.pressResponse` button. Put it after the card's `onTapGesture`.
    func pressDip() -> some View {
        modifier(PressDipModifier())
    }
}

