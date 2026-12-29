import SwiftUI
import UIKit
import LoreCore

// The week's rhythm on the Feed (Dec 19 mockup, "week = yes"; behind `LaunchFlags.weekRhythm`).
// Sizes, colors and type are the mockup's CSS (week-rhythm/tools/template.html): the facelift's
// pastel on dark, Gelasio semibold italic for titles and DM Mono for small labels. The logic and
// every line of copy live in LoreCore (`WeekRhythm.swift`).
//
// The recap, "On this day", the draft night's header and the plan card sit on a dark ground that
// stays dark in light mode, with a decorative sky behind their words (never on a photo).

// MARK: - Type and the dark ground

enum WeekType {
    /// Gelasio semibold italic at `size` points, growing with Dynamic Type.
    static func serif(_ size: CGFloat, _ style: Font.TextStyle = .title3) -> Font {
        Facelift.Fonts.serif(size, relativeTo: style)
    }

    /// DM Mono at `size` points.
    static func mono(_ size: CGFloat, medium: Bool = false, _ style: Font.TextStyle = .caption) -> Font {
        Facelift.Fonts.mono(size, relativeTo: style, medium: medium)
    }

    /// The system sans (Inter in the mockup) at exactly `size` points, for words drawn on the plan's
    /// sky, where the picture sets the room. Everywhere else: `scaledFont`.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight).leading(.standard)
    }

    /// Side by side, or one under the other at accessibility text sizes, where they no longer fit.
    static func row<Content: View>(_ typeSize: DynamicTypeSize, spacing: CGFloat,
                                   @ViewBuilder content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: spacing))
        return layout { content() }
    }
}

/// The mockup's `.dkg`: a dark ground that stays dark in light mode.
enum WeekDark {
    static let ground = Color(red: 0x14 / 255, green: 0x13 / 255, blue: 0x12 / 255)
    static let text = Color(red: 0xF3 / 255, green: 0xEE / 255, blue: 0xE6 / 255)
    /// Small labels on the dark ground (#BDB4AC).
    static let label = Color(red: 0xBD / 255, green: 0xB4 / 255, blue: 0xAC / 255)
    /// Body lines on the dark ground (#CEC5BD).
    static let body = Color(red: 0xCE / 255, green: 0xC5 / 255, blue: 0xBD / 255)
    /// The plan card's and On this day's kickers (#C3BAB2).
    static let kicker = Color(red: 0xC3 / 255, green: 0xBA / 255, blue: 0xB2 / 255)
    static let tile = Color(red: 0x22 / 255, green: 0x1F / 255, blue: 0x1D / 255)
}

extension View {
    /// The mockup's card edge (`1px solid var(--glassline)`) on a rounded rectangle.
    func weekCard(_ radius: CGFloat, fill: Color = Facelift.Colors.card) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
    }

    /// A dark-ground block's ring and drop shadow (`.recap`, `.mem`, `.plc`).
    func weekDarkShadow(_ radius: CGFloat, _ scheme: ColorScheme, y: CGFloat = 22, blur: CGFloat = 44) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(scheme == .dark ? Color.white.opacity(0.07) : Color(red: 26 / 255, green: 22 / 255, blue: 20 / 255).opacity(0.06),
                          lineWidth: 1))
            .shadow(color: scheme == .dark ? Color.black.opacity(0.34) : Color(red: 60 / 255, green: 40 / 255, blue: 40 / 255).opacity(0.2),
                    radius: blur / 2, y: y)
    }
}

// MARK: - The sky behind the words

/// A quiet star field behind text on the dark ground: seeded, so it's the same every time, and
/// decorative (VoiceOver skips it). Never drawn on a photo.
struct WeekSky: View {
    var seed: UInt64 = 7
    var stars = 54
    /// Faint lines between a few stars.
    var figure = true
    /// Where the moon sits (0...1 of the width and height), if it's up.
    var moon: CGPoint? = nil
    /// Fades in once when it first appears (the draft night). Off with Reduce Motion.
    var fadesIn = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private static let tints: [Color] = [
        Color(red: 0xDC / 255, green: 0xCF / 255, blue: 0xFB / 255), Color(red: 0xF6 / 255, green: 0xF1 / 255, blue: 0xEA / 255),
        Color(red: 0xFF / 255, green: 0xEB / 255, blue: 0xD0 / 255), Color(red: 0xFF / 255, green: 0xD2 / 255, blue: 0xB2 / 255),
        Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0xD4 / 255),
    ]

    var body: some View {
        Canvas { context, size in
            var rng = WeekSeeded(seed)
            var points: [CGPoint] = []
            for i in 0..<stars {
                let p = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
                let r = 0.5 + rng.next() * (i % 9 == 0 ? 1.4 : 0.8)
                let a = 0.35 + rng.next() * 0.6
                points.append(p)
                context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                             with: .color(Self.tints[i % Self.tints.count].opacity(a)))
            }
            if figure, points.count > 8 {
                var line = Path()
                let picks = [points[1], points[4], points[7], points[5], points[8]]
                line.move(to: picks[0])
                for p in picks.dropFirst() { line.addLine(to: p) }
                context.stroke(line, with: .color(WeekDark.text.opacity(0.13)), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
            }
            if let moon {
                let c = CGPoint(x: moon.x * size.width, y: moon.y * size.height)
                let glow = Path(ellipseIn: CGRect(x: c.x - 26, y: c.y - 26, width: 52, height: 52))
                context.fill(glow, with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.92, blue: 0.81).opacity(0.35), .clear]),
                                                         center: c, startRadius: 0, endRadius: 26))
                let disc = Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16))
                context.fill(disc, with: .color(Color(red: 0xFC / 255, green: 0xEB / 255, blue: 0xDC / 255)))
                let shade = Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 9, width: 16, height: 18))
                context.fill(shade, with: .color(Color(red: 0x2A / 255, green: 0x24 / 255, blue: 0x30 / 255).opacity(0.55)))
            }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .opacity(fadesIn && !reduceMotion && !shown ? 0 : 1)
        .onAppear {
            guard fadesIn, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.4)) { shown = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A tiny seeded generator (SplitMix64), so the sky is the same on every run.
struct WeekSeeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return CGFloat(z % 10_000) / 10_000
    }
}

// MARK: - Small pieces

/// A photo by link (a night's photo, or a place's), or the fill while there is none.
struct WeekPhoto: View {
    let url: String?
    var tile: CGFloat? = nil
    var body: some View {
        if let url { ProfilePhoto(url: url, tile: tile) } else { Facelift.Colors.fill }
    }
}

/// A face: a person's matte tone and initial (Facelift `MatteFace`), with a ring in `ring`.
struct WeekFace: View {
    let name: String
    var id: String? = nil
    let size: CGFloat
    var ring: Color? = nil
    var ringWidth: CGFloat = 2

    var body: some View {
        MatteFace(id: id, name: name, size: size, ring: false)
            .background { if let ring { Circle().fill(ring).padding(-ringWidth) } }
    }
}

/// Faces in a row, each overlapping the last by 7 pt (`.fs`, `.hf`).
struct WeekFaceStack: View {
    let names: [String]
    let size: CGFloat
    let ring: Color
    /// Your own name, for the face that says "you".
    var meName: String = "you"
    var body: some View {
        HStack(spacing: -7) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                WeekFace(name: n == "you" ? meName : n, size: size, ring: ring).zIndex(Double(names.count - i))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The feed's quiet band label (`.lbl2`): "latest".
struct WeekBandLabel: View {
    let text: String
    /// Under the label: 12 pt, or 0 in a stack that already spaces its rows.
    var bottom: CGFloat = 12
    var body: some View {
        Text(text)
            .font(WeekType.mono(12))
            .foregroundColor(Facelift.Colors.textSecondary)
            .tabSkyScrim()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6).padding(.bottom, bottom)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The line under the Feed's wordmark: "monday · dec 14". Its scrim reaches past the text, so
/// the header puts it behind the wordmark.
struct WeekKicker: View {
    let text: String
    /// What VoiceOver reads, when it isn't `text`.
    var spoken: String? = nil
    var body: some View {
        Text(text)
            .accessibilityLabel(spoken ?? text)
            .font(WeekType.mono(CGFloat(FeedHeaderSpec.kickerSize)))
            .foregroundColor(Facelift.Colors.textSecondary)
            .tabSkyScrim()
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A pill (`.pillb`): 44 pt tall, a fill or the pastel gradient.
struct WeekPill: View {
    let title: String
    var gradient = false
    var fill: Color = Facelift.Colors.fill
    var ink: Color = Facelift.Colors.text
    var height: CGFloat = 44
    var horizontal: CGFloat = 16
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 13.5, weight: .semibold)
                .foregroundColor(gradient ? Facelift.Colors.ink : ink)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .multilineTextAlignment(.center)
                .padding(.horizontal, horizontal)
                .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
                .frame(minWidth: Facelift.minTarget, minHeight: height)
                .background {
                    if gradient {
                        Capsule().fill(Facelift.Gradients.pastel).faceliftGrain()
                            .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), .clear],
                                                                           startPoint: .top, endPoint: .center), lineWidth: 1))
                            .clipShape(Capsule())
                    } else {
                        Capsule().fill(fill)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.95))
    }
}

/// The mockup's press-in (`:active{transform:scale(...)}`), with none under Reduce Motion.
struct WeekPressStyle: ButtonStyle {
    var scale: CGFloat = 0.98
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// The big pastel button (`.cta`): 54 pt, ink on the gradient.
struct WeekCTA: View {
    let title: String
    var systemImage: String? = nil
    var trailingChevron = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 16, weight: .bold)).accessibilityHidden(true)
                }
                Text(title).scaledFont(size: 16, weight: .bold).multilineTextAlignment(.center)
                if trailingChevron {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold)).accessibilityHidden(true)
                }
            }
            .foregroundColor(Facelift.Colors.ink)
            .padding(typeSize.isAccessibilitySize ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background {
                Capsule().fill(Facelift.Gradients.pastel).faceliftGrain()
                    .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), .clear],
                                                                   startPoint: .top, endPoint: .center), lineWidth: 1))
                    .clipShape(Capsule())
                    .shadow(color: Color(red: 249 / 255, green: 168 / 255, blue: 201 / 255).opacity(0.22), radius: 13, y: 10)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.97))
    }
}

// MARK: - Monday: the recap

/// One weekend tile's photo.
struct WeekTile {
    let night: WeekNight
    let photoURL: String?
}

/// "Out last week? Add it": the one warm row when you logged nothing last week.
struct WeekAddRow: View {
    /// Your name, for your face.
    let meName: String
    let onAdd: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        WeekType.row(typeSize, spacing: 12) {
            WeekFace(name: meName, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(WeekCopy.addRowTitle).font(WeekType.serif(19)).foregroundColor(Facelift.Colors.text)
                Text(WeekCopy.addRowLine).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WeekPill(title: WeekCopy.addRowButton, gradient: true, horizontal: 18, action: onAdd)
        }
        .padding(.top, 12).padding(.bottom, 12).padding(.leading, 14).padding(.trailing, 12)
        .weekCard(28)
        .accessibilityElement(children: .combine)
    }
}

/// The one recap of last week (`.recap`): a curated look at your nights and your friends' on the dark
/// ground, Monday to Wednesday until its X. "See your recap" opens your own numbers and Share
/// (`WeeklyRecapView`).
struct WeekRecapCard: View {
    let recap: WeekRecap
    /// Each tile's cover, by night id.
    let photos: [String: String]
    /// Your name, for your face on your tile.
    var meName: String = "you"
    var onOpen: (WeekNight) -> Void = { _ in }
    var onAll: () -> Void = {}
    /// Your week in numbers. Nil when none of last week's nights is yours.
    var onNumbers: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    static let openWords = "See your recap"
    static let closeLabel = "Hide last week's recap"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            grid.padding(.horizontal, 8)
            footer
        }
        .background(WeekDark.ground)
        .faceliftGrain(opacity: 0.35)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .weekDarkShadow(34, scheme)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(recap.title)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Text(recap.dates).font(WeekType.mono(11.5)).foregroundColor(WeekDark.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundColor(WeekDark.label)
                            .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // 44 pt to tap, in the header's own padding, so the line beside it stays put.
                    .padding(.top, -15).padding(.trailing, -15).padding(.bottom, -15)
                    .accessibilityLabel(Self.closeLabel)
                }
            }
            .zIndex(1)
            Text(recap.title)
                .font(WeekType.serif(29, .title))
                .tracking(-0.018 * 29)
                .foregroundColor(WeekDark.text)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            Text(recap.line)
                .scaledFont(size: 13.5)
                .lineSpacing(2.5)
                .foregroundColor(WeekDark.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if let onNumbers {
                Button(action: onNumbers) {
                    // The arrow is in the same Text after a no-break space, so it never wraps alone.
                    (Text(Self.openWords + "\u{00A0}") + Text(Image(systemName: "arrow.right")))
                        .scaledFont(size: 13.5, weight: .semibold)
                        .foregroundColor(WeekDark.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: Facelift.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.openWords)
                .accessibilityHint("Your nights, new spots and people, and Share")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 22).padding(.horizontal, 22).padding(.bottom, onNumbers == nil ? 18 : 8)
        .background(alignment: .top) {
            WeekSky(seed: 11).frame(height: 168).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var grid: some View {
        let tiles = recap.tiles
        if typeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                ForEach(tiles.prefix(3), id: \.id) { t in tile(t, big: true) }
            }
        } else {
            columns(tiles)
        }
    }

    private func columns(_ tiles: [WeekNight]) -> some View {
        GeometryReader { geo in
            let gap: CGFloat = 6
            let bigW = (geo.size.width - gap) * 1.16 / 2.16
            HStack(spacing: gap) {
                if let first = tiles.first {
                    tile(first, big: true).frame(width: bigW, height: 134 * 2 + gap)
                }
                if tiles.count > 1 {
                    VStack(spacing: gap) {
                        ForEach(tiles.dropFirst().prefix(2), id: \.id) { t in tile(t, big: false).frame(height: 134) }
                        if tiles.count == 2 { Color.clear.frame(height: 134) }
                    }
                }
            }
        }
        .frame(height: 134 * 2 + 6)
    }

    private func tile(_ n: WeekNight, big: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: big ? 26 : 22, bottomLeadingRadius: big ? 26 : 22,
                                           bottomTrailingRadius: 22, topTrailingRadius: 22, style: .continuous)
        return Button { onOpen(n) } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    // As tall as its words need, with the photo above them.
                    tileWords(n, big: big)
                        .padding(.top, 70)
                        .frame(maxWidth: .infinity, minHeight: 200, alignment: .bottomLeading)
                        .background { tileArt(n) }
                } else {
                    ZStack(alignment: .bottomLeading) {
                        tileArt(n)
                        tileWords(n, big: big)
                    }
                }
            }
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(WeekPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WeekRecap.tileLabel(n))
        .accessibilityHint("Opens the night")
    }

    private func tileArt(_ n: WeekNight) -> some View {
        // Larger words start higher up the photo, so the dark does too.
        let dark: (clear: CGFloat, half: CGFloat, full: CGFloat) = typeSize.isAccessibilitySize ? (0.05, 0.3, 0.55) : (0.38, 0.6, 1)
        return ZStack {
            WeekDark.tile
            WeekPhoto(url: photos[n.id])
            LinearGradient(stops: [.init(color: .clear, location: dark.clear),
                                   .init(color: Color(red: 10 / 255, green: 8 / 255, blue: 7 / 255).opacity(0.5), location: dark.half),
                                   .init(color: Color(red: 10 / 255, green: 8 / 255, blue: 7 / 255).opacity(0.94), location: dark.full)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func tileWords(_ n: WeekNight, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(n.title)
                .font(WeekType.serif(big ? 20 : 15))
                .tracking(-0.01 * (big ? 20 : 15))
                .foregroundColor(.white)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                WeekFace(name: n.isMine ? meName : n.ownerName, id: n.isMine ? nil : n.ownerId, size: 18,
                         ring: Color.black.opacity(0.25), ringWidth: 1.5)
                Text(WeekRecap.tileMeta(n)).font(WeekType.mono(10.5)).foregroundColor(.white.opacity(0.92))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
        }
        .shadow(color: Color(red: 8 / 255, green: 6 / 255, blue: 5 / 255).opacity(0.6), radius: 4, y: 1)
        .padding(.leading, big ? 14 : 12).padding(.trailing, 10).padding(.bottom, big ? 14 : 11)
    }

    private var footer: some View {
        WeekType.row(typeSize, spacing: 12) {
            WeekFaceStack(names: recap.faces, size: 26, ring: WeekDark.ground)
            (Text(recap.footLead).fontWeight(.semibold).foregroundColor(WeekDark.text)
             + Text(recap.footRest).foregroundColor(WeekDark.label))
                .scaledFont(size: 13)
                .lineLimit(typeSize > .large ? nil : 2)
                .fixedSize(horizontal: false, vertical: typeSize > .large)
                .frame(maxWidth: .infinity, alignment: .leading)
            WeekPill(title: recap.allLabel, fill: Color.white.opacity(0.09), ink: WeekDark.text, action: onAll)
                .accessibilityHint("Opens every night from last week")
        }
        .padding(.top, 12).padding(.bottom, 12).padding(.leading, 18).padding(.trailing, 10)
    }
}

// MARK: - The lead row and the day's row

/// One row in the lead's slot (`.leadr`): two stacked thumbnails, a kicker, a title and a line.
/// Thursday's "Build your night", Saturday's "An idea for tonight", and the day's row.
struct WeekLeadRow: View {
    let kicker: String
    let title: String
    let line: String
    let photos: [String?]
    /// One picture of this place, in place of the two thumbnails.
    var place: WeekPlace? = nil
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            WeekType.row(typeSize, spacing: 14) {
                Group {
                    if let place {
                        PlacePicture(name: place.name, area: place.area, coordinate: place.coordinate, photoURL: photos.first ?? nil)
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    } else {
                        ZStack(alignment: .topLeading) {
                            thumb(photos.first ?? nil)
                            thumb(photos.count > 1 ? photos[1] : nil).offset(x: 24, y: 24)
                        }
                        .frame(width: 76, height: 76, alignment: .topLeading)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(kicker).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                    Text(title).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                        .padding(.top, 2)
                    Text(line).scaledFont(size: 13).lineSpacing(2).foregroundColor(Facelift.Colors.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Facelift.Colors.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 14).padding(.bottom, 14).padding(.leading, 14).padding(.trailing, 12)
            .weekCard(30)
            .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(line)")
        .accessibilityHint("Opens Explore")
    }

    private func thumb(_ url: String?) -> some View {
        WeekPhoto(url: url, tile: 52)
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .background(RoundedRectangle(cornerRadius: 17 + 2.5, style: .continuous).fill(Facelift.Colors.card).padding(-2.5))
    }
}

// MARK: - The feed's tail

/// A public night's quiet source line, over its card: "from people who go to Smalls".
struct WeekSourceLine: View {
    let text: String
    var body: some View {
        Text(text)
            .font(WeekType.mono(11.5))
            .foregroundColor(Facelift.Colors.textSecondary)
            .tabSkyScrim()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
    }
}

/// "On this day" (`.mem`): one of your own nights from a year ago, on the dark ground.
struct WeekOnThisDayCard: View {
    let night: WeekNight
    let photoURL: String?
    let onOpen: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 0) {
                WeekPhoto(url: photoURL)
                    .frame(width: 120)
                    .frame(maxHeight: .infinity)
                    .background(WeekDark.tile)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.vertical, 8).padding(.leading, 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(WeekFeed.onThisDayKicker(night)).font(WeekType.mono(11)).foregroundColor(WeekDark.kicker)
                    Text(night.title).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(WeekDark.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                    if let rank = WeekFeed.onThisDayRank(night) {
                        Text(rank).scaledFont(size: 12.5).foregroundColor(WeekDark.body).padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 18).padding(.horizontal, 18).padding(.bottom, 16)
                .background { WeekSky(seed: 23, stars: 30, figure: false, moon: CGPoint(x: 0.82, y: 0.2)) }
            }
            .frame(minHeight: 132)
            .background(WeekDark.ground)
            .faceliftGrain(opacity: 0.35)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .weekDarkShadow(30, scheme, y: 16, blur: 34)
            .environment(\.colorScheme, .dark)
        }
        .buttonStyle(WeekPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On this day: \(night.title), \(night.nightDate.prefix(4))" + (WeekFeed.onThisDayRank(night).map { ", " + $0 } ?? ""))
        .accessibilityHint("Opens your night from a year ago")
    }
}

/// A place card (`.pc`): a 158 x 200 photo with a save button, the name, the neighbourhood and
/// whose favorite it is.
struct WeekPlaceCardView: View {
    let name: String
    let area: String?
    let why: String
    /// The why line is a friend's favorite or "saved": it reads in the text color.
    let whyIsPersonal: Bool
    let photoURL: String?
    var coordinate: ExploreCoordinate? = nil
    let saved: Bool
    let onOpen: () -> Void
    let onSave: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                PlacePicture(name: name, area: area, coordinate: coordinate, photoURL: photoURL)
                    .frame(width: 158, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .buttonStyle(WeekPressStyle(scale: 0.97))
            .accessibilityLabel([name, area, why].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint("Opens the place")
            .overlay(alignment: .topTrailing) {
                Button {
                    FaceliftHaptics.answer(adds: !saved)
                    onSave()
                    if !saved && !reduceMotion {
                        pop = true
                        withAnimation(Facelift.Motion.pop) { pop = false }
                    }
                } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(saved ? Color(red: 0xC2 / 255, green: 0x45 / 255, blue: 0x7B / 255) : .white)
                        .frame(width: 32, height: 32)
                        .background {
                            if saved { Circle().fill(Color(red: 0xFF / 255, green: 0xF6 / 255, blue: 0xEE / 255)) }
                            else { Circle().fill(.ultraThinMaterial).overlay(Circle().fill(Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.42))) }
                        }
                        .scaleEffect(pop ? 1.18 : 1)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel(saved ? "Saved \(name)" : "Save \(name)")
                .accessibilityAddTraits(saved ? .isSelected : [])
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(WeekType.serif(17)).tracking(-0.17).foregroundColor(Facelift.Colors.text).lineLimit(2)
                if let area {
                    Text(area).font(WeekType.mono(11)).foregroundColor(Facelift.Colors.textSecondary).padding(.top, 3)
                }
                Text(why).font(WeekType.mono(11))
                    .foregroundColor(whyIsPersonal ? Facelift.Colors.text : Facelift.Colors.textSecondary)
                    .padding(.top, 1)
            }
            .padding(.top, 10).padding(.leading, 4)
            .accessibilityHidden(true)
        }
        .frame(width: 158, alignment: .leading)
        .tabSkyScrim()
    }
}

/// One place on a shelf.
struct WeekShelfPlace: Identifiable, Equatable {
    var id: String { WeekPlace.key(name) }
    let name: String
    let area: String?
    let why: String
    let whyIsPersonal: Bool
    let photoURL: String?
    var coordinate: ExploreCoordinate? = nil

    var place: WeekPlace {
        WeekPlace(name: name, area: area, latitude: coordinate?.latitude, longitude: coordinate?.longitude)
    }
}

/// A sideways shelf of place cards (`.pcards`), 16 pt in, 12 pt apart.
struct WeekPlaceShelf: View {
    let places: [WeekShelfPlace]
    let saved: Set<String>
    var onOpen: (WeekShelfPlace) -> Void = { _ in }
    var onSave: (WeekShelfPlace) -> Void = { _ in }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(places) { p in
                    WeekPlaceCardView(name: p.name, area: p.area, why: p.why, whyIsPersonal: p.whyIsPersonal,
                                      photoURL: p.photoURL, coordinate: p.coordinate, saved: saved.contains(p.id),
                                      onOpen: { onOpen(p) }, onSave: { onSave(p) })
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16).padding(.bottom, 2)
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

/// The end of the feed (`.caught`): warm, and it leads on into Explore. Never a dead end.
struct WeekCaughtUp: View {
    let onExplore: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "moon")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(Facelift.Colors.text)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Facelift.Colors.fill))
                .accessibilityHidden(true)
            Text(WeekCopy.caughtUpTitle).font(WeekType.serif(22)).foregroundColor(Facelift.Colors.text)
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            Text(WeekCopy.caughtUpLine).scaledFont(size: 13.5).foregroundColor(Facelift.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .padding(.top, 4)
                .zIndex(-1)
            Button(action: onExplore) {
                HStack(spacing: 12) {
                    Image(systemName: "map").font(.system(size: 17, weight: .medium)).accessibilityHidden(true)
                    Text(WeekCopy.browseExplore).scaledFont(size: 15, weight: .semibold)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
                }
                .foregroundColor(Facelift.Colors.text)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .weekCard(28)
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
            .buttonStyle(WeekPressStyle())
            .padding(.top, 18)
        }
        .padding(.top, 34).padding(.bottom, 10)
    }
}

// MARK: - The seen nights

/// The friends' nights you've scrolled past, on this phone only (no new server data): older ones
/// leave the feed's "earlier · you haven't seen these" band for "nights you've seen" at its end
/// (`SeenAgainStore`). Keeps the most recent 1500.
final class WeekSeenStore {
    static let shared = WeekSeenStore(defaults: .standard)
    static let key = "week.seenNights"
    static let limit = 1500

    private let defaults: UserDefaults
    private var ids: [String]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        ids = defaults.stringArray(forKey: Self.key) ?? []
    }

    /// The seen ids, lowercased.
    var seen: Set<String> { Set(ids) }

    func markSeen(_ id: String) {
        let k = id.lowercased()
        guard !ids.contains(k) else { return }
        ids.append(k)
        if ids.count > Self.limit { ids.removeFirst(ids.count - Self.limit) }
        defaults.set(ids, forKey: Self.key)
    }

    func clear() {
        ids = []
        defaults.removeObject(forKey: Self.key)
    }
}

// MARK: - Your own nights

/// Your own nights as the feed's week cards read them (the week's recap, On this day). Read again
/// on every load of the feed: kept from the first one, the recap still asked if you were out after
/// you added your night, and On this day offered a night you had deleted.
@MainActor
final class WeekOwnNights: ObservableObject {
    @Published private(set) var posts: [FeedPost] = []
    /// Whether the server has answered.
    private(set) var loaded = false
    /// Only the newest read counts.
    private var latest = 0
    /// Where they come from. Tests swap these.
    var fetch: () async throws -> [SBNight] = { try await SupabaseAPI.shared.fetchMyNights() }
    var details: ([SBNight]) async -> [SBNight] = { await SupabaseAPI.shared.withCardDetails($0) }

    /// The read `posts` came from. Nil after one that failed.
    private var read: OwnNightsRead?

    /// Coming back to the feed: nothing to ask for while the last answer still does.
    func refreshIfNeeded(now: Date = Date(), calendar: Calendar = .current) async {
        if loaded, let read, read.stillDoes(for: SupabaseAPI.shared.ownNightsRead(now: now, calendar: calendar)) { return }
        await refresh(now: now, calendar: calendar)
    }

    /// A failed read keeps what was there.
    func refresh(now: Date = Date(), calendar: Calendar = .current) async {
        latest += 1
        let turn = latest
        let asking = SupabaseAPI.shared.ownNightsRead(now: now, calendar: calendar)
        read = nil
        guard let rows = try? await fetch() else { return }
        // Your name and the photos, only for the nights a card can show: `fetchMyNights` has neither,
        // so On this day opened your night as "someone"'s, with no photos.
        let full = await details(rows.filter { Self.isShown($0.date, now: now, calendar: calendar) })
        guard turn == latest else { return }
        let byId = Dictionary(full.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        posts = rows.map { (byId[$0.id] ?? $0).toFeedPost(now: now) }
        loaded = true
        // Missing a name or its photos, it's asked for again next time.
        if full.allSatisfy({ $0.users != nil && $0.nightPhotos != nil }) { read = asking }
    }

    /// The photos' links signed again, for the ones that run out while the feed is open.
    func replacePhotoURLs(_ links: SignedPhotoLinks) { posts.replacePhotoURLs(links) }

    /// Someone was blocked: their photos leave the nights you shared.
    func removeFriendPhotos(addedBy blocked: Set<String>) {
        if posts.hasFriendPhotos(addedBy: blocked) { posts.removeFriendPhotos(addedBy: blocked) }
    }

    /// Whether a week card can show a night of this date: one from this day in an earlier year, or,
    /// Monday to Wednesday, last week's.
    static func isShown(_ nightDate: String, now: Date, calendar: Calendar) -> Bool {
        let day = String(nightDate.prefix(10)), today = WeekRhythm.dayString(now, calendar: calendar)
        if day < today, day.dropFirst(5) == today.dropFirst(5) { return true }
        return WeekRhythm.recapWeek(at: now, calendar: calendar)?.contains(nightDate: day) ?? false
    }
}

// MARK: - From the feed's posts

extension FeedPost {
    /// The post as the week's rhythm reads it.
    func weekNight(me: String?) -> WeekNight {
        let mine = me.map { ownerId?.lowercased() == $0.lowercased() } ?? false
        // "Sam", "Sam and Nia", "Sam, Nia and 2 more" (personFromNames): the names, without "2 more".
        let with = person.replacingOccurrences(of: " and ", with: ", ").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasSuffix(" more") }
        // The card's "+ Add to my night" / "You were there" (`FeedNightFooter.taggedSourceId`),
        // until you've ranked your own copy.
        let needsMyTake: Bool
        if let source = nightId, let myId = me?.lowercased(), !mine,
           tagged.contains(where: { $0.id.lowercased() == myId }) {
            needsMyTake = RankedCopies.copy(of: source) == nil
        } else {
            needsMyTake = false
        }
        return WeekNight(id: id, ownerId: ownerId ?? who, ownerName: who, isMine: mine, title: title,
                         nightDate: nightDate ?? "", withNames: with,
                         stops: stops.map { WeekStop(name: $0.name, area: $0.area, highlight: $0.highlight,
                                                     latitude: $0.latitude, longitude: $0.longitude,
                                                     isPrivate: PrivatePlace.isPrivate(subtype: $0.subtype)) },
                         ownRank: nil, score: score, needsMyTake: needsMyTake)
    }
}
