import LoreCore
import SwiftUI
import UIKit

/// The App Clip's look, taken from Noah's mockup ("Who was there? Invites and the App Clip",
/// invite-clip/tools/app.css and base.css): warm dark paper (or white), one pastel gradient for the
/// main button and anything picked, Gelasio for headings, Inter for text, DM Mono for small labels.
/// Every size here is the mockup's, in points, and grows with Dynamic Type.
enum ClipStyle {
    // MARK: Colors (#phone and #phone.light in base.css)

    static let background = adaptive(dark: 0x141312, light: 0xFFFFFF)
    static let text = adaptive(dark: 0xF3EEE6, light: 0x1A1614)
    static let text2 = adaptive(dark: 0x9E968E, light: 0x6B635C)
    static let line = adaptive(dark: 0x2D2A27, light: 0xE4E0DC)
    static let fill = adaptive(dark: 0x2B2826, light: 0xEEEBE7)
    static let card = adaptive(dark: 0x1F1D1B, light: 0xF6F4F1)
    static let glassLine = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.08) })
    /// Text on the gradient, in both modes.
    static let ink = Color(hex: 0x1A1614)

    // The night block and the take card stay dark in light mode too: the sky only works on dark.
    static let nightGround = Color(hex: 0x0E0C0B)
    static let nightText = Color(hex: 0xF3EEE6)
    static let nightSmall = Color(hex: 0xB9B0A8)
    static let cardSmall = Color(hex: 0xB0A79F)
    static let cardLine = Color(hex: 0xD2C9C0)

    /// `--g`: linear-gradient(120deg, #F9A8C9 0%, #FFCBA4 52%, #CDB4F6 100%).
    static let gradient = LinearGradient(
        stops: [.init(color: Color(hex: 0xF9A8C9), location: 0),
                .init(color: Color(hex: 0xFFCBA4), location: 0.52),
                .init(color: Color(hex: 0xCDB4F6), location: 1)],
        startPoint: UnitPoint(x: 0.08, y: 0.2), endPoint: UnitPoint(x: 0.92, y: 0.8))

    /// Face colors (MATTE in the mockup). Each person gets one from their name.
    static let mattes: [UInt32] = [0xC27C93, 0xC4835E, 0x6F977D, 0x8E7DB6, 0xBB9553, 0xBC7272,
                                   0x5F9095, 0x8DA05E, 0x7C85B8, 0xB9779C, 0x6B82A8]

    /// The night's owner is always the first (rose, as Noah is in the mockup); anyone else gets one
    /// of the others from their name.
    static func matte(for name: String, isOwner: Bool = false) -> Color {
        if isOwner { return Color(hex: mattes[0]) }
        var h: UInt32 = 2_166_136_261
        for b in name.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return Color(hex: mattes[1 + Int(h % UInt32(mattes.count - 1))])
    }

    // MARK: Type

    enum Face: String {
        case serif = "Gelasio-SemiBold"
        case serifItalic = "Gelasio-SemiBoldItalic"
        case sans = "Inter-Regular"
        case sansSemibold = "Inter-SemiBold"
        case sansBold = "Inter-Bold"
        case mono = "DMMono-Regular"
        case monoMedium = "DMMono-Medium"
    }

    static func font(_ face: Face, _ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(face.rawValue, size: size, relativeTo: style)
    }

    // MARK: Helpers

    static func adaptive(dark: UInt32, light: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - Pieces

/// The big pastel button at the bottom (`.go2`): 56 tall, fully round, Inter Bold 17 in ink.
struct ClipGradientButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ClipStyle.font(.sansBold, 17, relativeTo: .headline))
            .foregroundStyle(ClipStyle.ink)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                Capsule().fill(ClipStyle.gradient)
                    .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1).mask(
                        LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.1))))
                    .shadow(color: Color(hex: 0xF9A8C9, opacity: isEnabled ? 0.22 : 0), radius: 15, y: 10)
            )
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A round 44-point button (`.circ`): the back arrow.
struct ClipCircleButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(ClipStyle.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(ClipStyle.fill))
        }
        .accessibilityLabel(label)
    }
}

/// A face (`.fc`): a colored circle with the first letter. `notOnLore` is the dashed outline the
/// mockup uses for people who aren't on Lore yet.
struct ClipFace: View {
    let name: String
    let size: CGFloat
    var notOnLore = false
    var isOwner = false

    var body: some View {
        let letter = name.first.map { String($0).uppercased() } ?? "?"
        Group {
            if notOnLore {
                Text(letter)
                    .font(ClipStyle.font(.sansSemibold, size * 0.38))
                    .foregroundStyle(ClipStyle.text2)
                    .frame(width: size, height: size)
                    .background(Circle().fill(ClipStyle.background))
                    .overlay(Circle().strokeBorder(ClipStyle.text2, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
            } else {
                Text(letter)
                    .font(ClipStyle.font(.sansSemibold, size * 0.38))
                    .foregroundStyle(Color(hex: 0xFFF8F1))
                    .frame(width: size, height: size)
                    .background(
                        Circle().fill(ClipStyle.matte(for: name, isOwner: isOwner))
                            .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.09), .black.opacity(0.08)],
                                                                  startPoint: .top, endPoint: .bottom)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    )
                    .overlay(Circle().stroke(ClipStyle.background, lineWidth: 1.5).padding(-0.75))
                    .shadow(color: .black.opacity(0.28), radius: 6, y: 4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The round check on a picked row (`.rad`): an empty ring, or the gradient with a check.
struct ClipRadio: View {
    let on: Bool

    var body: some View {
        ZStack {
            if on {
                Circle().fill(ClipStyle.gradient)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(ClipStyle.ink)
            } else {
                Circle().strokeBorder(ClipStyle.line, lineWidth: 1.5)
            }
        }
        .frame(width: 26, height: 26)
        .animation(.easeOut(duration: 0.2), value: on)
        .accessibilityHidden(true)
    }
}

/// Chips that wrap onto as many lines as they need (the favorite stops).
struct ClipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// The mockup's small mono labels (`.lbl`, `.mono`).
extension Text {
    func clipMono(_ size: CGFloat = 12.5, color: Color = ClipStyle.text2) -> some View {
        self.font(ClipStyle.font(.mono, size, relativeTo: .caption)).foregroundStyle(color)
    }
}

/// The App Clip's waits: the app's loading drawing (LoreLoader.swift, LoreCore's `RouteLoader`), in the
/// button's own ink on a button and in the pastels on the page.
struct ClipRouteStyle: ProgressViewStyle {
    var size = RouteLoaderSize.inline
    var inTint = true
    func makeBody(configuration: Configuration) -> some View { ClipRouteLoader(look: size, inTint: inTint) }
}

private struct ClipRouteLoader: View {
    let look: RouteLoaderSize
    let inTint: Bool
    @State private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `ClipStyle.gradient`'s three.
    private static let pastels = [Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255),
                                  Color(red: 1, green: 0xCB / 255, blue: 0xA4 / 255),
                                  Color(red: 0xCD / 255, green: 0xB4 / 255, blue: 0xF6 / 255)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let frame = RouteLoader.frame(at: reduceMotion ? nil : look.time(timeline.date.timeIntervalSince(began)))
            Canvas { [look, inTint] canvas, size in Self.draw(frame, look: look, inTint: inTint, in: canvas, size: size) }
        }
        .frame(width: CGFloat(look.width), height: CGFloat(look.height))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    private static func draw(_ frame: RouteLoader.Frame, look: RouteLoaderSize, inTint: Bool,
                             in canvas: GraphicsContext, size: CGSize) {
        let points = RouteLoader.routes[frame.route].map { look.place($0, width: Double(size.width), height: Double(size.height)) }
        func ink(_ share: Double) -> GraphicsContext.Shading {
            inTint ? .style(.tint) : .color(pastels[min(2, Int((share * 2).rounded()))])
        }
        func dot(_ point: CGPoint, _ radius: Double, _ opacity: Double, _ shading: GraphicsContext.Shading) {
            var context = canvas
            context.opacity = opacity * frame.opacity
            let r = CGFloat(radius)
            context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)), with: shading)
        }
        var path = Path()
        path.move(to: points[0])
        var head = points[0]
        for (i, leg) in RouteLeg.through(points).enumerated() where i <= frame.wholeLegs {
            let part = i < frame.wholeLegs ? leg : leg.first(frame.share)
            path.addCurve(to: part.to, control1: part.control1, control2: part.control2)
            head = part.to
        }
        var line = canvas
        line.opacity = frame.opacity
        line.stroke(path, with: inTint ? .style(.tint) : .linearGradient(Gradient(colors: pastels), startPoint: .zero,
                                                                          endPoint: CGPoint(x: size.width, y: 0)),
                    style: StrokeStyle(lineWidth: CGFloat(look.lineWidth), lineCap: .round))
        for (i, point) in points.enumerated() {
            let color = ink(Double(i) / Double(points.count - 1))
            dot(point, look.waitingDot, RouteLoader.waiting * (1 - frame.lit[i]), color)
            if !inTint { dot(point, look.stopGlow * 0.6, 0.22 * frame.lit[i], color) }
            dot(point, look.litDot, frame.lit[i], color)
        }
        if !inTint { dot(head, look.headGlow * 0.6, 0.3 * frame.head, ink(0)) }
        dot(head, look.headDot, frame.head, ink(0))
    }
}
