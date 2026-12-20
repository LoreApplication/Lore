import SwiftUI
import UIKit
import LoreCore

// Hall of Fame (LoreCore HallOfFame.swift): the orb and everywhere it shows.
//
// - `HallOfFameOrb`: the soft glowing orb from the core-memory v1 mockup (the pastel sphere,
//   its highlight and sparkle, and a halo that breathes). Drawn, not a sticker: no white
//   outline, no tilt, no slap. Reduce Motion holds the halo still.
// - `HallOfFameTitle`: the orb next to "Hall of Fame" in Gelasio italic (the system serif italic
//   until the facelift's fonts land, #350).
// - `HallOfFameAskCard`: the quiet card on the reveal, after the rank lands. "Hall of Fame?",
//   then the orb fills and "In your Hall of Fame", with Send under it. A full year offers the swap.
// - `HallOfFameFriendsLine`: "Ben and Jake put this in their Hall of Fame", with their faces.
// - `HallOfFameShelf`: the profile's row of Hall of Fame nights.
// - `HallOfFameStub`: the share card's ticket stub.
// - `HallOfFameSend`: "Send to Ben and Jake" renders the card and opens the iOS share sheet
//   (Messages is one tap in it). Lore never sends anything itself.

// MARK: - Haptics

/// The Hall of Fame's two haptics, through UIKit's generators (System Haptics off in Settings
/// means silent). Moves to `FaceliftHaptics` once #350 lands.
enum HallOfFameHaptics {
    /// Going in: three rising taps, then success (the mockup's reward pattern).
    static func marked() {
        let taps: [(delay: Double, intensity: CGFloat)] = [(0, 0.4), (0.06, 0.6), (0.12, 0.8)]
        for tap in taps {
            DispatchQueue.main.asyncAfter(deadline: .now() + tap.delay) {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: tap.intensity)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    /// Taking it out: one light tap, nothing more.
    static func removed() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

// MARK: - Type

enum HallOfFameFont {
    /// Gelasio italic when it's in the app (the facelift's fonts, #350), else the system serif
    /// italic. Scales with Dynamic Type either way.
    static func italic(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, semibold: Bool = false) -> Font {
        let name = semibold ? "Gelasio-SemiBoldItalic" : "Gelasio-Italic"
        if UIFont(name: name, size: size) != nil { return .custom(name, size: size, relativeTo: style) }
        return .system(style, design: .serif).italic().weight(semibold ? .semibold : .regular)
    }
}

// MARK: - The orb

/// The orb, in the mockup's 64-point box scaled to `size`: a pastel sphere (cream, peach, pink,
/// lilac), its highlight and gleam, a small sparkle, and a halo that breathes every 2.8 s.
struct HallOfFameOrb: View {
    var size: CGFloat = 44
    /// False holds the halo still (Reduce Motion does too).
    var breathes = true
    /// False draws an empty dashed ring in the orb's place (the ask, before Yes).
    var filled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var breathe = false

    private var still: Bool { reduceMotion || !breathes }

    var body: some View {
        ZStack {
            if filled {
                halo
                Canvas { ctx, box in draw(in: &ctx, scale: box.width / 64) }
            } else {
                Circle()
                    .strokeBorder(Theme.textSecondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: size * 38 / 64, height: size * 38 / 64)
                    .offset(y: size / 64)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            guard filled, !still else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { breathe = true }
        }
    }

    /// The CSS halo: a soft radial glow behind the sphere.
    private var halo: some View {
        let dark = colorScheme == .dark
        let inner = dark ? Color(red: 1, green: 226 / 255, blue: 190 / 255).opacity(0.62)
                         : Color(red: 1, green: 190 / 255, blue: 150 / 255).opacity(0.55)
        let mid = dark ? Color(red: 249 / 255, green: 168 / 255, blue: 201 / 255).opacity(0.30)
                       : Color(red: 249 / 255, green: 150 / 255, blue: 190 / 255).opacity(0.30)
        return Circle()
            .fill(RadialGradient(stops: [.init(color: inner, location: 0), .init(color: mid, location: 0.52),
                                         .init(color: Color(red: 205 / 255, green: 180 / 255, blue: 246 / 255).opacity(0),
                                               location: 1)],
                                 center: .center, startRadius: 0, endRadius: size * 0.76))
            .frame(width: size * 1.52, height: size * 1.52)
            .scaleEffect(still ? 1 : (breathe ? 1.1 : 0.9))
            .opacity(still ? 0.8 : (breathe ? 1 : 0.5))
            .allowsHitTesting(false)
    }

    private func draw(in ctx: inout GraphicsContext, scale s: CGFloat) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        // The glow inside the box.
        ctx.fill(Path(ellipseIn: CGRect(x: 2 * s, y: 3 * s, width: 60 * s, height: 60 * s)),
                 with: .radialGradient(Gradient(stops: [.init(color: Color(hex: "FFE7C2").opacity(0.9), location: 0),
                                                        .init(color: Color(hex: "FFE7C2").opacity(0), location: 1)]),
                                       center: p(32, 33), startRadius: 0, endRadius: 30 * s))
        // The sphere: cream to peach to pink to lilac, lit from the top left.
        let sphere = Path(ellipseIn: CGRect(x: 13 * s, y: 14 * s, width: 38 * s, height: 38 * s))
        ctx.fill(sphere, with: .radialGradient(Gradient(stops: [
            .init(color: Color(hex: "FFFBEF"), location: 0), .init(color: Color(hex: "FFD9A8"), location: 0.35),
            .init(color: Color(hex: "F7A3C6"), location: 0.7), .init(color: Color(hex: "A98BEF"), location: 1),
        ]), center: p(27.4, 26.2), startRadius: 0, endRadius: 30.4 * s))
        // The gleam across it.
        var gleam = Path()
        gleam.move(to: p(22, 38))
        gleam.addCurve(to: p(41, 24), control1: p(26, 30), control2: p(36, 30))
        ctx.stroke(gleam, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: 2.4 * s, lineCap: .round))
        // The highlight.
        var highlight = ctx
        highlight.translateBy(x: 25 * s, y: 25 * s)
        highlight.rotate(by: .degrees(-32))
        highlight.fill(Path(ellipseIn: CGRect(x: -5.5 * s, y: -3.4 * s, width: 11 * s, height: 6.8 * s)),
                       with: .color(.white.opacity(0.85)))
        // The sparkle.
        var star = Path()
        star.move(to: p(49, 10))
        for pt in [(50.4, 13.6), (54, 15), (50.4, 16.4), (49, 20), (47.6, 16.4), (44, 15), (47.6, 13.6)] {
            star.addLine(to: p(pt.0, pt.1))
        }
        star.closeSubpath()
        ctx.fill(star, with: .color(.white))
    }
}

/// The orb next to "Hall of Fame" in Gelasio italic: the mark, wherever the night is named.
struct HallOfFameTitle: View {
    var orbSize: CGFloat = 26
    var font: Font = HallOfFameFont.italic(17, relativeTo: .body)
    var color: Color = Theme.text

    var body: some View {
        HStack(spacing: 2) {
            HallOfFameOrb(size: orbSize)
            Text(HallOfFame.title).font(font).foregroundColor(color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HallOfFame.title)
    }
}

// MARK: - The reveal's ask

/// The quiet card on the reveal, after the rank lands: "Hall of Fame?" and Put it in. Marked, the
/// orb fills (a spring, or a cross-fade under Reduce Motion), the reward haptic plays, and Send
/// comes under it. A second tap takes it out, silently. A full year says so and offers the swap.
/// Nothing pulses and there's nothing to dismiss.
struct HallOfFameAskCard: View {
    let nightId: String
    /// Stored "yyyy-MM-dd": the year it counts for.
    let day: String
    /// The people on the night, by first name, for "Send to Ben and Jake".
    let people: [String]
    /// Titles of your other nights, for the swap sheet.
    let titleFor: (String) -> String?
    let onSend: () -> Void
    /// Screenshot screens: draws the state at once.
    var animates = true

    @ObservedObject private var store = HallOfFameStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swapping = false

    private var ask: HallOfFame.Ask { store.ask(nightId: nightId, day: day) }

    var body: some View {
        switch ask {
        case .unavailable:
            EmptyView()
        case .ask:
            card(marked: false)
        case .marked:
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                card(marked: true)
                SecondaryPill(title: HallOfFame.sendTitle(people), systemImage: "square.and.arrow.up", action: onSend)
            }
        case .full(let year, let nights):
            full(year: year, nights: nights)
        }
    }

    /// The orb fills with a spring; under Reduce Motion (and on screenshots) it cross-fades.
    private var fill: Animation {
        animates && !reduceMotion ? .spring(response: 0.64, dampingFraction: 0.62) : .easeInOut(duration: 0.3)
    }

    private func card(marked: Bool) -> some View {
        Button { toggle(marked) } label: {
            HStack(spacing: Theme.spaceMD) {
                ZStack {
                    HallOfFameOrb(size: 52, filled: false).opacity(marked ? 0 : 1)
                    HallOfFameOrb(size: 52)
                        .scaleEffect(marked ? 1 : (reduceMotion ? 1 : 0.3))
                        .opacity(marked ? 1 : 0)
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(marked ? HallOfFame.markedTitle : HallOfFame.askTitle)
                        .font(HallOfFameFont.italic(20, relativeTo: .title3, semibold: true))
                        .foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(marked ? HallOfFame.markedLine : HallOfFame.askLine)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.spaceSM)
                if marked {
                    Image(systemName: "checkmark").font(Theme.body.weight(.semibold)).foregroundColor(Theme.accent)
                } else {
                    Text(HallOfFame.askYes)
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.onAccent)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.accent).clipShape(Capsule())
                        .fixedSize()
                }
            }
            .padding(Theme.spaceMD)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG)
                .stroke(marked ? HallOfFameInk.edge : Theme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marked ? HallOfFame.markedTitle : HallOfFame.askTitle)
        .accessibilityValue(marked ? HallOfFame.markedLine : HallOfFame.askLine)
        .accessibilityHint(marked ? HallOfFame.undo : HallOfFame.askYes)
        .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("hof.ask")
        .animation(fill, value: store.marks)
    }

    private func full(year: Int, nights: [HallOfFameMark]) -> some View {
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            HallOfFameOrb(size: 44, breathes: false).opacity(0.6)
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text(HallOfFame.fullTitle(year: year))
                    .font(HallOfFameFont.italic(18, relativeTo: .headline, semibold: true)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(HallOfFame.fullLine()).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextLinkButton(title: HallOfFame.swapAction) { swapping = true }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $swapping) {
            HallOfFameSwapSheet(year: year, nights: nights, titleFor: titleFor) { out in
                swapping = false
                Task {
                    if await store.swap(out: out, for: nightId, day: day) { HallOfFameHaptics.marked() }
                }
            }
        }
    }

    private func toggle(_ marked: Bool) {
        if marked {
            HallOfFameHaptics.removed()
            Task { await store.unmark(nightId: nightId) }
            UIAccessibility.post(notification: .announcement, argument: HallOfFame.askTitle)
            return
        }
        HallOfFameHaptics.marked()
        Task { await store.mark(nightId: nightId, day: day) }
        UIAccessibility.post(notification: .announcement, argument: HallOfFame.markedTitle)
    }
}

/// The edge of a marked card: a soft peach.
enum HallOfFameInk {
    static let edge = Color(hex: "F2925A").opacity(0.45)
}

/// A quiet pill button under a card: icon and words, 44 pt tall.
struct SecondaryPill: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                .padding(.horizontal, Theme.spaceLG)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                .background(Theme.surface)
                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// "Make room": that year's Hall of Fame, each with Take out. Picking one swaps it for tonight.
struct HallOfFameSwapSheet: View {
    let year: Int
    let nights: [HallOfFameMark]
    let titleFor: (String) -> String?
    let onSwap: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text(HallOfFame.swapSheetLine(year: year))
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(nights, id: \.nightId) { night in
                        HStack(spacing: Theme.spaceMD) {
                            HallOfFameOrb(size: 32, breathes: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(titleFor(night.nightId) ?? "A night")
                                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(formatDateLabel(night.day)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            }
                            Spacer(minLength: Theme.spaceSM)
                            Button(HallOfFame.swapOut) { onSwap(night.nightId) }
                                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                                .accessibilityLabel("\(HallOfFame.swapOut): \(titleFor(night.nightId) ?? "this night")")
                        }
                        .padding(.vertical, Theme.spaceXS)
                        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                    }
                }
                .padding(Theme.pageEdge)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(HallOfFame.swapSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundColor(Theme.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Friends' marks

/// "Ben and Jake put this in their Hall of Fame", with their faces and the orb, and "Yours too"
/// when your side is in yours. Draws nothing with nobody to name.
struct HallOfFameFriendsLine: View {
    let people: [HallOfFamePerson]
    var youToo = false
    /// On a friend's night: the owner put it in theirs. Named first ("In Maya's Hall of Fame").
    var ownerName: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private var line: String? {
        if let ownerName {
            let others = HallOfFame.friendsLine(people.map(\.name))
            guard let others else { return HallOfFame.ownerLine(ownerName) }
            return HallOfFame.friendsLine([ownerName] + people.map(\.name)) ?? others
        }
        return HallOfFame.friendsLine(people.map(\.name))
    }

    var body: some View {
        if let line {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
                : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
            layout {
                ZStack(alignment: .bottomTrailing) {
                    HStack(spacing: -8) {
                        ForEach(Array(people.prefix(HallOfFame.namedMax).enumerated()), id: \.offset) { _, p in
                            AvatarView(url: p.avatarURL, initial: String(p.name.prefix(1)).uppercased(), size: 30,
                                       bg: personFaceColor(p.userId))
                                .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                        }
                    }
                    .padding(.trailing, people.isEmpty ? 0 : 12)
                    HallOfFameOrb(size: 30).offset(x: 6, y: 6)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line)
                        .font(HallOfFameFont.italic(16, relativeTo: .subheadline)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if youToo {
                        Text(HallOfFame.youToo).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.spaceMD)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(youToo ? "\(line). \(HallOfFame.youToo)." : line)
        }
    }
}

// MARK: - The profile's shelf

/// One night on the Hall of Fame shelf.
struct HallOfFameShelfNight: Identifiable, Equatable {
    let id: String
    let title: String
    let day: String
    let photoURL: String?
}

/// "Hall of Fame" with the orb, then the nights as photo tiles, newest first, each with a small
/// orb. No count and no empty state: with none, nothing at all. At accessibility sizes, a list.
struct HallOfFameShelf: View {
    let nights: [HallOfFameShelfNight]
    let onOpen: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !nights.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                HallOfFameTitle(orbSize: 30, font: HallOfFameFont.italic(20, relativeTo: .title3, semibold: true))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Theme.pageEdge)
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        ForEach(nights) { night in row(night) }
                    }
                    .padding(.horizontal, Theme.pageEdge)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: Theme.spaceMD) {
                            ForEach(nights) { night in tile(night) }
                        }
                        .padding(.horizontal, Theme.pageEdge)
                    }
                }
            }
            .padding(.top, Theme.spaceLG)
            .accessibilityIdentifier("hof.shelf")
        }
    }

    private func tile(_ night: HallOfFameShelfNight) -> some View {
        Button { onOpen(night.id) } label: {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                ZStack(alignment: .topLeading) {
                    Group {
                        if let url = night.photoURL {
                            ProfilePhoto(url: url)
                        } else {
                            LinearGradient(colors: [Color(hex: "FFD9A8").opacity(0.55), Color(hex: "F7A3C6").opacity(0.5),
                                                    Color(hex: "A98BEF").opacity(0.5)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        }
                    }
                    .frame(width: 128, height: 164)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
                    LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                        .frame(width: 128, height: 164)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
                    HallOfFameOrb(size: 40).padding(2)
                    VStack(alignment: .leading, spacing: 1) {
                        Spacer(minLength: 0)
                        Text(night.title)
                            .font(HallOfFameFont.italic(15, relativeTo: .subheadline, semibold: true))
                            .foregroundColor(Theme.onScrim)
                            .lineLimit(3).multilineTextAlignment(.leading)
                        Text(formatDateLabel(night.day))
                            .font(Theme.caption).foregroundColor(Theme.onScrim.opacity(0.85))
                    }
                    .padding(Theme.spaceSM)
                    .frame(width: 128, height: 164, alignment: .bottomLeading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HallOfFame.tileAccessibilityLabel(title: night.title, day: night.day))
        .accessibilityAddTraits(.isButton)
    }

    private func row(_ night: HallOfFameShelfNight) -> some View {
        Button { onOpen(night.id) } label: {
            HStack(spacing: Theme.spaceMD) {
                HallOfFameOrb(size: 36, breathes: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(night.title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(formatDateLabel(night.day)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.spaceSM)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HallOfFame.tileAccessibilityLabel(title: night.title, day: night.day))
        .accessibilityAddTraits(.isButton)
    }
}

/// Your Hall of Fame on your own profile, from `HallOfFameStore` and this phone's nights.
struct OwnHallOfFameShelf: View {
    @ObservedObject var model: AppModel
    let photosByNight: [String: [String]]
    var isPreview = false
    var visit = 0
    @ObservedObject private var store = HallOfFameStore.shared
    @State private var open: ProfileV2NightID?

    private var nights: [HallOfFameShelfNight] {
        HallOfFame.shelf(store.marks, visible: Set(model.db.evenings.keys)).compactMap { mark in
            let key = model.db.evenings.keys.first { $0.lowercased() == mark.nightId.lowercased() }
            guard let key, let ev = model.db.evenings[key] else { return nil }
            return HallOfFameShelfNight(id: key, title: ev.title, day: ev.date, photoURL: photosByNight[key]?.first)
        }
    }

    var body: some View {
        HallOfFameShelf(nights: nights, onOpen: { open = ProfileV2NightID(value: $0) })
            .task(id: visit) {
                guard !isPreview else { return }
                await store.load()
            }
            .sheet(item: $open) { item in
                NightRecapView(eveningId: item.value, model: model,
                               isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } }))
            }
    }
}

/// A friend's Hall of Fame on their profile: their marked nights that you can read.
struct FriendHallOfFameShelf: View {
    @ObservedObject var model: FriendProfileModel
    /// Screenshot screens: these nights, nothing loads.
    var preview: [SBHallOfFameNight]? = nil
    @State private var loaded: [SBHallOfFameNight] = []
    @State private var open: ProfileV2NightID?

    private var nights: [HallOfFameShelfNight] {
        let posts = Dictionary(model.posts.map { (($0.nightId ?? $0.id).lowercased(), $0) },
                               uniquingKeysWith: { first, _ in first })
        let rows = preview ?? loaded
        let byId = Dictionary(rows.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        return HallOfFame.shelf(rows.map(\.mark)).compactMap { mark in
            guard let row = byId[mark.nightId.lowercased()] else { return nil }
            return HallOfFameShelfNight(id: row.id, title: row.title, day: row.date,
                                        photoURL: posts[row.id.lowercased()]?.photosCoverFirst.first)
        }
    }

    var body: some View {
        Group {
            if model.canSeeNights { HallOfFameShelf(nights: nights, onOpen: { open = ProfileV2NightID(value: $0) }) }
        }
        .task(id: "\(model.userId)|\(model.canSeeNights)") {
            guard preview == nil, model.canSeeNights else { return }
            loaded = await SupabaseAPI.shared.fetchHallOfFame(userId: model.userId) ?? []
        }
        .sheet(item: $open) { item in NightView(nightId: item.value) }
    }
}

// MARK: - The share card's stub

/// The ticket's stub on a Hall of Fame night's card: the orb, "Hall of Fame" in Gelasio italic,
/// and the date under it, in the ticket's own ink.
struct HallOfFameStub: View {
    let dateLabel: String

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 1) {
                HallOfFameOrb(size: 22, breathes: false)
                Text(HallOfFame.title)
                    .font(UIFont(name: "Gelasio-SemiBoldItalic", size: 9.5) != nil
                          ? .custom("Gelasio-SemiBoldItalic", fixedSize: 9.5)
                          : .system(size: 9.5, weight: .semibold, design: .serif).italic())
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(dateLabel).font(.system(size: 6.5, weight: .medium)).opacity(0.75)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Send to Ben and Jake

/// "Send to Ben and Jake": the night's card with the Hall of Fame stub, rendered here and handed
/// to the iOS share sheet with one line ("In my Hall of Fame: …"). Messages is one tap in it; the
/// person picks who it goes to and sends it themselves.
struct HallOfFameSendRequest: Identifiable {
    let id = UUID()
    let data: ShareCardData
}

extension View {
    /// Renders `request`'s card and opens the share sheet with it.
    func hallOfFameSend(_ request: Binding<HallOfFameSendRequest?>) -> some View {
        modifier(HallOfFameSendModifier(request: request))
    }
}

private struct HallOfFameSendModifier: ViewModifier {
    @Binding var request: HallOfFameSendRequest?
    @State private var ready: HallOfFameShareItems?

    func body(content: Content) -> some View {
        content
            .task(id: request?.id) {
                guard let request else { return }
                ready = await HallOfFameShareItems.make(request.data)
                self.request = nil
            }
            .sheet(item: $ready) { items in
                ShareSheet(items: items.items).presentationDetents([.medium, .large])
            }
    }
}

struct HallOfFameShareItems: Identifiable {
    let id = UUID()
    let items: [Any]

    @MainActor
    static func make(_ source: ShareCardData) async -> HallOfFameShareItems? {
        var data = source
        data.hallOfFame = true
        var images = data.localImages
        for url in data.photoURLs.prefix(ShareCardView.maxPhotos) where images[url] == nil {
            if let image = await downloadCardPhoto(url) { images[url] = image }
        }
        let picked = data.photoURLs.filter { images[$0] != nil }
        let main = picked.first.flatMap { images[$0] }
        let backdrop = main.flatMap(NightBackdrop.make(from:))
        let text = HallOfFame.shareText(title: data.title)
        guard let card = ShareCardView.render(data: data, images: images, picked: picked, backdrop: backdrop) else {
            return HallOfFameShareItems(items: [text])
        }
        return HallOfFameShareItems(items: [card, text])
    }
}
