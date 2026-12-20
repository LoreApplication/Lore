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
                AsyncImage(url: photoURL) { phase in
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
                guard !reduceMotion else { return }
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
