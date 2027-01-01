import SwiftUI
import UIKit
import AuthenticationServices
import LoreCore

// The App Clip's screens, drawn from Noah's mockup (invite-clip, screens 14 to 23): the night, from a
// personal link or a share; "Which one are you?"; the take with Continue with Apple; "Your take is
// in." and "Asked Noah.". Sizes and spacing are the mockup's, in points.

// MARK: - The photo

/// The night's cover photo, or (in screenshots) a stand-in, drawn the way the mockup draws it
/// (`background-size: 100% auto; background-position: 50% 70%`): as wide as the frame, and moved up
/// so the point `focusY` of the way down sits `focusY` of the way down the frame. A warm dark ground
/// while it loads, or with no photo.
struct ClipPhoto: View {
    let url: URL?
    var focusY: CGFloat = 0.7

    @Environment(\.clipPhotoOverride) private var standIn
    @State private var loaded: UIImage?

    var body: some View {
        GeometryReader { geo in
            let image = standIn ?? loaded
            ZStack(alignment: .topLeading) {
                Color(hex: 0x2A2224)
                if let image {
                    let w = geo.size.width, h = geo.size.height
                    let aspect = image.size.height / max(1, image.size.width)
                    let scaledH = max(h, w * aspect)
                    let scaledW = scaledH == h && w * aspect < h ? h / max(0.01, aspect) : w
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: scaledW, height: scaledH)
                        .offset(x: (w - scaledW) / 2, y: -(scaledH - h) * focusY)
                        .transition(.opacity)
                }
            }
            // Top-leading, where the offset above is measured from. A photo bigger than the frame
            // makes the stack bigger too, and centring it moved the photo a second time, leaving
            // the ground showing as a band under it.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
        .task(id: url) {
            guard standIn == nil, loaded == nil, let url else { return }
            guard let answer = try? await URLSession.shared.data(from: url), let image = UIImage(data: answer.0) else { return }
            withAnimation(.easeOut(duration: 0.3)) { loaded = image }
        }
        .accessibilityHidden(true)
    }
}

private struct ClipPhotoOverrideKey: EnvironmentKey {
    static let defaultValue: UIImage? = nil
}

extension EnvironmentValues {
    /// Screenshots draw a stand-in photo instead of loading one.
    var clipPhotoOverride: UIImage? {
        get { self[ClipPhotoOverrideKey.self] }
        set { self[ClipPhotoOverrideKey.self] = newValue }
    }
}

// MARK: - The night block (`.nb`)

/// The photo on top, untouched; under it, on dark ground, the date and the night's name with the
/// faint real sky behind them.
struct ClipNightBlock: View {
    let night: ClipNight
    var photoHeight: CGFloat = 292

    var body: some View {
        let sky = night.sky
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                ClipPhoto(url: night.coverURL)
                LinearGradient(stops: [.init(color: .black.opacity(0.32), location: 0), .init(color: .clear, location: 0.28)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(height: photoHeight)
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
            .zIndex(2)

            VStack(alignment: .leading, spacing: 5) {
                Text(ClipDates.nightLine(night.date, stops: night.stops.count))
                    .font(ClipStyle.font(.mono, 12, relativeTo: .caption))
                    .foregroundStyle(ClipStyle.nightSmall)
                ClipBalancedTitle(text: night.title)
            }
            .padding(EdgeInsets(top: 15, leading: 22, bottom: 22, trailing: 22))
            .frame(maxWidth: .infinity, alignment: .leading)
            .zIndex(3)
        }
        .background(alignment: .top) {
            if let sky {
                ClipSkyView(sky: sky.sky, layout: .night)
                    .frame(height: 230)
                    .offset(y: photoHeight - 58)
            }
        }
        .background(ClipStyle.nightGround)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([night.title, ClipDates.nightLine(night.date, stops: night.stops.count), sky?.line]
            .compactMap { $0 }.joined(separator: ". "))
    }
}

/// The night's name, Gelasio italic 31, wrapped like the mockup's `text-wrap: balance`
/// (BalancedLines in LoreCore): "WV Holiday / Bar Crawl".
struct ClipBalancedTitle: View {
    let text: String
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Text(width > 0 ? balanced(width) : text)
            .font(ClipStyle.font(.serifItalic, 31, relativeTo: .largeTitle))
            .tracking(-0.015 * 31)
            .lineSpacing(5)
            .foregroundStyle(ClipStyle.nightText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { _, w in width = w }
            })
            .accessibilityLabel(text)
    }

    private func balanced(_ available: CGFloat) -> String {
        let size = UIFontMetrics(forTextStyle: .largeTitle)
            .scaledValue(for: 31, compatibleWith: UITraitCollection(preferredContentSizeCategory: Self.category(typeSize)))
        guard let font = UIFont(name: ClipStyle.Face.serifItalic.rawValue, size: size) else { return text }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: -0.015 * 31]
        // A point of slack, so rounding never pushes a line over.
        let lines = BalancedLines.lines(text, maxWidth: Double(available) - 1) {
            Double(($0 as NSString).size(withAttributes: attrs).width)
        }
        return lines.joined(separator: "\n")
    }

    private static func category(_ size: DynamicTypeSize) -> UIContentSizeCategory {
        switch size {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }
}

// MARK: - 1. The night

struct ClipNightScreen: View {
    @ObservedObject var model: ClipModel
    let night: ClipNight
    let kind: ClipLink.Kind

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ClipNightBlock(night: night)

                HStack(alignment: .center, spacing: 12) {
                    ClipFace(name: night.ownerName.isEmpty ? "?" : night.ownerName, size: 44, isOwner: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind == .added ? ClipCopy.addedTitle(owner: night.ownerName) : ClipCopy.sharedTitle)
                            .font(ClipStyle.font(.serif, 23, relativeTo: .title2))
                            .tracking(-0.015 * 23)
                            .foregroundStyle(ClipStyle.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(kind == .added ? ClipCopy.addedDetail : ClipCopy.sharedDetail(owner: night.ownerName))
                            .font(ClipStyle.font(.mono, 11.5, relativeTo: .caption))
                            .foregroundStyle(ClipStyle.text2)
                    }
                }
                .padding(EdgeInsets(top: 20, leading: 22, bottom: 0, trailing: 22))
                .accessibilityElement(children: .combine)

                HStack(alignment: .firstTextBaseline) {
                    Text(ClipCopy.stopsLabel).clipMono()
                    Spacer()
                    if let area = night.area { Text(area).clipMono() }
                }
                .padding(EdgeInsets(top: 22, leading: 24, bottom: 10, trailing: 24))

                ClipStopList(stops: night.stops)
                Color.clear.frame(height: 40)
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .safeAreaInset(edge: .bottom) {
            // The take is one tap, right here. Signing in comes after it.
            VStack(spacing: 10) {
                Text(ClipCopy.takePrompt(kind))
                    .font(ClipStyle.font(.serif, 23, relativeTo: .title2))
                    .foregroundStyle(ClipStyle.text)
                    .accessibilityAddTraits(.isHeader)
                ClipGutRow(selected: model.gut, compact: true) { model.startTake($0) }
                    .disabled(model.starting)
                    .overlay { if model.starting { ProgressView().tint(ClipStyle.text) } }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .frame(maxWidth: .infinity)
            .background(ClipStyle.background.ignoresSafeArea(edges: .bottom))
        }
    }
}

/// The stops (`.tlist`): a number, the name, the time.
struct ClipStopList: View {
    let stops: [ClipNight.Stop]
    var showsTimes = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.offset) { i, stop in
                if i > 0 { Rectangle().fill(ClipStyle.line).frame(height: 1) }
                HStack(spacing: 12) {
                    Text("\(i + 1)")
                        .font(ClipStyle.font(.monoMedium, 12, relativeTo: .caption))
                        .foregroundStyle(ClipStyle.text)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(ClipStyle.fill))
                    Text(stop.name)
                        .font(ClipStyle.font(.sansSemibold, 16))
                        .foregroundStyle(stop.isPrivatePlace ? ClipStyle.text2 : ClipStyle.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if showsTimes, let t = stop.timeMinutes {
                        Text(ClipDates.clock(t))
                            .font(ClipStyle.font(.mono, 12, relativeTo: .caption))
                            .foregroundStyle(ClipStyle.text2)
                    }
                }
                .padding(.vertical, 6)
                .frame(minHeight: 54)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(ClipStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(ClipStyle.glassLine, lineWidth: 1))
        .padding(.horizontal, 16)
    }
}

// MARK: - The top bar on the inner screens (`.cltop`)

struct ClipTopBar: View {
    let title: String
    let back: () -> Void

    var body: some View {
        HStack {
            ClipCircleButton(systemName: "chevron.left", label: "Back", action: back)
            Spacer()
            Text(title).clipMono(12.5).lineLimit(1)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }
}

// MARK: - 2. Which one are you?

struct ClipWhichOneScreen: View {
    @ObservedObject var model: ClipModel
    let night: ClipNight
    let link: ClipLink

    var body: some View {
        let rows = ClipRules.rows(night)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ClipCopy.whichTitle)
                        .font(ClipStyle.font(.serif, 32, relativeTo: .largeTitle))
                        .tracking(-0.02 * 32)
                        .foregroundStyle(ClipStyle.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(ClipCopy.whichDetail(owner: night.ownerName, canAsk: night.canAsk))
                        .font(ClipStyle.font(.sans, 15))
                        .lineSpacing(3)
                        .foregroundStyle(ClipStyle.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)

                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        if i > 0 { Rectangle().fill(ClipStyle.line).frame(height: 1) }
                        let on = model.choice == row.choice
                        Button { model.pick(row.choice) } label: {
                            HStack(spacing: 12) {
                                if let initial = row.initial {
                                    ClipFace(name: initial, size: 44, notOnLore: true)
                                } else {
                                    Image(systemName: "plus")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(ClipStyle.text2)
                                        .frame(width: 44, height: 44)
                                        .background(Circle().fill(ClipStyle.background))
                                        .overlay(Circle().strokeBorder(ClipStyle.text2,
                                                                       style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
                                        .accessibilityHidden(true)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title)
                                        .font(ClipStyle.font(.sansSemibold, 17, relativeTo: .headline))
                                        .foregroundStyle(ClipStyle.text)
                                    Text(row.detail)
                                        .font(ClipStyle.font(.mono, 11.5, relativeTo: .caption))
                                        .foregroundStyle(ClipStyle.text2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                ClipRadio(on: on)
                            }
                            .padding(.vertical, 8)
                            .frame(minHeight: 64)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(row.title)
                        .accessibilityHint(row.detail)
                        .accessibilityAddTraits(on ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(ClipStyle.card))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(ClipStyle.glassLine, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.top, 66)

                if let line = ClipCopy.onLoreLine(night.onLore) {
                    Text(line)
                        .font(ClipStyle.font(.mono, 12, relativeTo: .caption))
                        .lineSpacing(5)
                        .foregroundStyle(ClipStyle.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24)
                        .padding(.top, 30)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            ClipTopBar(title: night.title.lowercased()) { model.back() }
                .background(ClipStyle.background)
        }
        .safeAreaInset(edge: .bottom) {
            Button(ClipRules.continueTitle(for: model.choice, night: night, link: link)) { model.confirmWhichOne() }
                .buttonStyle(ClipGradientButtonStyle())
                .disabled(model.choice == nil)
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
    }
}

// MARK: - 3. Your take

struct ClipTakeScreen: View {
    @ObservedObject var model: ClipModel
    let night: ClipNight
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let favorites = ClipRules.favorites(night)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    ClipPhoto(url: night.coverURL, focusY: 0.66)
                        .frame(width: 46, height: 46)
                        .background(ClipStyle.nightGround)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(ClipDates.nightLine(night.date, stops: night.stops.count).lowercased())
                            .font(ClipStyle.font(.mono, 11.5, relativeTo: .caption))
                            .foregroundStyle(ClipStyle.text2)
                        Text(night.title)
                            .font(ClipStyle.font(.serifItalic, 18, relativeTo: .title3))
                            .tracking(-0.01 * 18)
                            .foregroundStyle(ClipStyle.text)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 10)
                .accessibilityElement(children: .combine)

                VStack(alignment: .leading, spacing: 6) {
                    Text(ClipCopy.takeTitle)
                        .font(ClipStyle.font(.serif, 32, relativeTo: .largeTitle))
                        .tracking(-0.02 * 32)
                        .foregroundStyle(ClipStyle.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(ClipCopy.takeDetail)
                        .font(ClipStyle.font(.sans, 15))
                        .lineSpacing(3)
                        .foregroundStyle(ClipStyle.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)

                ClipGutRow(selected: model.gut) { model.gut = $0 }
                    .padding(.horizontal, 16)
                    .padding(.top, 32)

                // A night with only private places has no stop to pick.
                if !favorites.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(ClipCopy.favoriteLabel).clipMono()
                        Spacer()
                        Text(ClipCopy.favoriteHint).clipMono()
                    }
                    .padding(EdgeInsets(top: 22, leading: 24, bottom: 10, trailing: 24))

                    ClipFlowLayout(spacing: 8) {
                        ForEach(favorites, id: \.self) { name in
                            let on = model.favorite == name
                            Button { model.favorite = on ? nil : name } label: {
                                Text(name)
                                    .font(ClipStyle.font(.sansSemibold, 15))
                                    .foregroundStyle(on ? ClipStyle.background : ClipStyle.text)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 46)
                                    .background(Capsule().fill(on ? ClipStyle.text : ClipStyle.fill))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(ClipPressStyle())
                            .accessibilityAddTraits(on ? [.isSelected] : [])
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // While it's being sent, a change here wasn't in what was sent.
            .disabled(model.busy)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            ClipTopBar(title: ClipCopy.takeTop) { model.back() }
                .disabled(model.busy)
                .background(ClipStyle.background)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if let title = ClipRules.notYouTitle(for: model.choice, night: night) {
                    Button(title) { model.changeWho() }
                        .font(ClipStyle.font(.sansSemibold, 14, relativeTo: .footnote))
                        .foregroundStyle(ClipStyle.text)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .disabled(model.busy)
                }
                Text(model.isAsking ? ClipCopy.askNote(owner: night.ownerName) : ClipCopy.claimNote)
                    .font(ClipStyle.font(.mono, 11.5, relativeTo: .caption))
                    .foregroundStyle(ClipStyle.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                SignInWithAppleButton(.continue) { model.prepare($0) } onCompletion: { result in
                    Task { await model.finishApple(result) }
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(height: 56)
                .clipShape(Capsule())
                .disabled(!model.canSignIn)
                .opacity(model.canSignIn ? 1 : 0.35)
                .overlay { if model.busy { ProgressView().tint(scheme == .dark ? .black : .white) } }
                Text(LocalizedStringKey(ClipCopy.terms))
                    .font(ClipStyle.font(.sans, 11.5, relativeTo: .caption))
                    .foregroundStyle(ClipStyle.text2)
                    .tint(ClipStyle.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background(ClipStyle.background.opacity(0.001))
        }
    }
}

/// Loved, Fine, Meh. `compact` is the row under the night (the word alone).
struct ClipGutRow: View {
    let selected: ClipGut?
    var compact = false
    let onPick: (ClipGut) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ClipGut.allCases, id: \.self) { g in
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onPick(g)
                } label: { face(g) }
                    .buttonStyle(ClipPressStyle())
                    .accessibilityLabel(g.title)
                    .accessibilityAddTraits(selected == g ? [.isSelected] : [])
            }
        }
    }

    private func face(_ g: ClipGut) -> some View {
        let on = selected == g
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(spacing: 6) {
            Text(g.title)
                .font(ClipStyle.font(.serifItalic, 22, relativeTo: .title2))
                .foregroundStyle(on ? ClipStyle.ink : ClipStyle.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !compact {
                Text(g.detail)
                    .font(ClipStyle.font(.mono, 10.5, relativeTo: .caption2))
                    .foregroundStyle(on ? ClipStyle.ink.opacity(0.66) : ClipStyle.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: compact ? 64 : 104)
        .background(shape.fill(on ? AnyShapeStyle(ClipStyle.gradient) : AnyShapeStyle(ClipStyle.card)))
        .overlay(shape.strokeBorder(on ? Color.white.opacity(0.3) : ClipStyle.glassLine, lineWidth: 1))
        .contentShape(shape)
    }
}

/// A light press for the take's buttons.
struct ClipPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - 4. Done, or asked

struct ClipEndScreen: View {
    let night: ClipNight
    let result: ClipTakeResult
    let gut: ClipGut
    let favorite: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let asked = result.endsAsAsk
        let detail = ClipCopy.doneDetail(owner: night.ownerName, onLore: night.onLore)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(asked ? ClipCopy.askedTitle(owner: night.ownerName) : ClipCopy.doneTitle)
                    .font(ClipStyle.font(.serif, 36, relativeTo: .largeTitle))
                    .tracking(-0.02 * 36)
                    .foregroundStyle(ClipStyle.text)
                    .accessibilityAddTraits(.isHeader)
                Group {
                    if asked {
                        Text(ClipCopy.askedDetail(owner: night.ownerName))
                    } else {
                        Self.bolded(detail.text, bold: detail.bold)
                    }
                }
                .font(ClipStyle.font(.sans, 15.5))
                .lineSpacing(4)
                .foregroundStyle(ClipStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

                ClipTakeCard(night: night, gut: gut, favorite: favorite,
                             line: asked ? ClipCopy.askedCardLine : ClipCopy.doneCardLine(date: night.date))
                    .padding(.top, 20)
                    .opacity(shown || reduceMotion ? 1 : 0)
                    .offset(y: shown || reduceMotion ? 0 : 16)

                if !asked {
                    let faces = ([night.ownerName] + night.onLore).filter { !$0.isEmpty }.prefix(3)
                    HStack(spacing: 12) {
                        HStack(spacing: -8) {
                            ForEach(Array(faces.enumerated()), id: \.offset) { i, name in
                                ClipFace(name: name, size: 30, isOwner: i == 0 && name == night.ownerName)
                            }
                        }
                        Text(ClipCopy.compareLine)
                            .font(ClipStyle.font(.sans, 13.5, relativeTo: .footnote))
                            .foregroundStyle(ClipStyle.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            ForEach(0..<2, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ClipStyle.fill)
                                    .frame(width: 34, height: 26)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(ClipStyle.card))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(ClipStyle.glassLine, lineWidth: 1))
                    .padding(.top, 12)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 62)
            .padding(.bottom, 140)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            withAnimation(.easeOut(duration: 0.52).delay(0.12)) { shown = true }
        }
    }

    /// "See how yours compares with **Noah's** and **Ava's** in Lore."
    static func bolded(_ text: String, bold: [String]) -> Text {
        var out = Text("")
        var rest = Substring(text)
        for word in bold {
            guard let r = rest.range(of: word) else { continue }
            out = out + Text(String(rest[..<r.lowerBound]))
            out = out + Text(word).font(ClipStyle.font(.sansSemibold, 15.5)).foregroundColor(ClipStyle.text)
            rest = rest[r.upperBound...]
        }
        return out + Text(String(rest))
    }
}

/// The take as a small card (`.tk`): the photo, then on dark ground with the sky, the line, the
/// night's name, the favorite stop and the gut as a pill.
struct ClipTakeCard: View {
    let night: ClipNight
    let gut: ClipGut
    let favorite: String?
    let line: String
    /// The gut's word: the app's ("Good") on the invite, else its own.
    var gutTitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ClipPhoto(url: night.coverURL)
                .frame(height: 176)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
                .zIndex(2)
            VStack(alignment: .leading, spacing: 0) {
                Text(line)
                    .font(ClipStyle.font(.mono, 10.5, relativeTo: .caption2))
                    .foregroundStyle(ClipStyle.cardSmall)
                Text(night.title)
                    .font(ClipStyle.font(.serifItalic, 22, relativeTo: .title2))
                    .foregroundStyle(ClipStyle.nightText)
                    .padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if let favorite {
                        (Text(ClipCopy.favoriteLabel + " ")
                            + Text(favorite).font(ClipStyle.font(.sansSemibold, 13, relativeTo: .footnote))
                                .foregroundColor(ClipStyle.nightText))
                            .font(ClipStyle.font(.sans, 13, relativeTo: .footnote))
                            .foregroundStyle(ClipStyle.cardLine)
                    }
                    Spacer(minLength: 0)
                    Text(gutTitle ?? gut.title)
                        .font(ClipStyle.font(.serifItalic, 17, relativeTo: .headline))
                        .foregroundStyle(ClipStyle.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(ClipStyle.gradient))
                }
                .padding(.top, 8)
            }
            .padding(EdgeInsets(top: 16, leading: 18, bottom: 18, trailing: 18))
            .zIndex(3)
        }
        .background(alignment: .top) {
            if let sky = night.sky {
                ClipSkyView(sky: sky.sky, layout: .card)
                    .frame(height: 170)
                    .offset(y: 118)
            }
        }
        .background(ClipStyle.nightGround)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(line). \(night.title). \(favorite.map(ClipCopy.favoriteLine) ?? ""). \(gutTitle ?? gut.title).")
    }
}

// MARK: - Waiting and unavailable

struct ClipMessageScreen: View {
    let title: String
    let detail: String
    /// "Try again", when trying again could help.
    var onRetry: (() -> Void)? = nil
    /// "Get Lore": the system's App Store overlay.
    var onGetApp: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(ClipStyle.font(.serif, 32, relativeTo: .largeTitle))
                .tracking(-0.02 * 32)
                .foregroundStyle(ClipStyle.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(ClipStyle.font(.sans, 15.5))
                .foregroundStyle(ClipStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
            if let onRetry {
                Button(ClipCopy.tryAgain, action: onRetry)
                    .buttonStyle(ClipGradientButtonStyle())
                    .padding(.top, 16)
            }
            if let onGetApp {
                Button(ClipCopy.getApp, action: onGetApp)
                    .buttonStyle(ClipGradientButtonStyle())
                    .padding(.top, 16)
                    .accessibilityIdentifier("clip.getApp")
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
