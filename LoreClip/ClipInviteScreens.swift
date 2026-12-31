import SwiftUI
import UIKit
import AuthenticationServices
import LoreCore

// The clip with the night first and one button (`LaunchFlags.inviteIsTheNight`; `ClipInvite` in LoreCore
// has the rules and the words): the night, "I was there", your name and Apple, "How was the night?" in one
// tap, then done. Someone who wasn't added gets "Ask Sam to add you" in that button's place.

// MARK: - 1. The night

struct ClipInviteNightScreen: View {
    @ObservedObject var model: ClipModel
    let night: ClipNight
    let link: ClipLink

    var body: some View {
        let button = model.inviteButton
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ClipNightBlock(night: night)
                HStack(alignment: .center, spacing: 12) {
                    ClipFace(name: night.ownerName.isEmpty ? "?" : night.ownerName, size: 44, isOwner: true)
                    Text(button == .wasThere ? ClipInvite.addedTitle(owner: night.ownerName)
                         : ClipInvite.sharedTitle(owner: night.ownerName))
                        .font(ClipStyle.font(.serif, 22, relativeTo: .title2))
                        .tracking(-0.015 * 22)
                        .foregroundStyle(ClipStyle.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(EdgeInsets(top: 20, leading: 22, bottom: 16, trailing: 22))
                .accessibilityElement(children: .combine)
                if !night.stops.isEmpty { ClipStopList(stops: night.stops, showsTimes: false) }
                Color.clear.frame(height: 40)
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .safeAreaInset(edge: .bottom) {
            Button { model.goOn() } label: {
                if model.starting { ProgressView().tint(ClipStyle.ink) } else { Text(title(button)) }
            }
            .buttonStyle(ClipGradientButtonStyle())
            .disabled(model.starting)
            .accessibilityIdentifier("clip.main")
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(ClipStyle.background.ignoresSafeArea(edges: .bottom))
        }
    }

    private func title(_ button: ClipInvite.Button) -> String {
        switch button {
        case .wasThere: return ClipInvite.wasThere
        case .ask: return ClipCopy.askRow(owner: night.ownerName)
        case .none: return ClipCopy.getApp
        }
    }
}

// MARK: - 2. Name and Apple

struct ClipNameScreen: View {
    @ObservedObject var model: ClipModel
    let night: ClipNight
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(ClipInvite.nameTitle)
                    .clipMono(13, color: ClipStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                TextField(ClipInvite.namePlaceholder, text: $model.name)
                    .font(ClipStyle.font(.serifItalic, 46, relativeTo: .largeTitle))
                    .tracking(-0.8)
                    .foregroundStyle(ClipStyle.text)
                    .minimumScaleFactor(0.5)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($typing)
                    .frame(minHeight: 60)
                    .accessibilityLabel(ClipInvite.nameTitle)
                    .accessibilityIdentifier("clip.name")
                Capsule().fill(ClipStyle.gradient).frame(height: 2)
                if model.nameIsFromOwner {
                    Text(ClipInvite.nameNote(owner: night.ownerName))
                        .clipMono(12)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
                // The link was passed on to someone else: their name isn't the one it was made for.
                if night.canAsk, let title = ClipRules.notYouTitle(for: model.choice, night: night) {
                    Button(title) { model.changeWho() }
                        .font(ClipStyle.font(.sansSemibold, 14, relativeTo: .footnote))
                        .foregroundStyle(ClipStyle.text)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(model.busy)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            ClipTopBar(title: night.title.lowercased()) { model.back() }
                .disabled(model.busy)
                .background(ClipStyle.background)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if model.isAsking {
                    Text(NightAskRules.askNote(owner: night.ownerName.isEmpty ? nil : night.ownerName))
                        .clipMono(11.5)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SignInWithAppleButton(.continue) { model.prepare($0) } onCompletion: { result in
                    Task { await model.finishApple(result) }
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(height: 56)
                .clipShape(Capsule())
                .disabled(model.busy)
                .opacity(model.busy ? 0.35 : 1)
                .overlay { if model.busy { ProgressView().tint(scheme == .dark ? .black : .white) } }
                Text(LocalizedStringKey(ClipCopy.terms))
                    .font(ClipStyle.font(.sans, 11.5, relativeTo: .caption))
                    .foregroundStyle(ClipStyle.text2)
                    .tint(ClipStyle.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(ClipStyle.background.ignoresSafeArea(edges: .bottom))
        }
    }
}

// MARK: - 3. How was the night?

struct ClipRankScreen: View {
    @ObservedObject var model: ClipModel
    let night: ClipNight
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    if !typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 0) {
                            ClipPhoto(url: night.coverURL).frame(height: 262)
                            Text(ClipDates.short(night.date).lowercased())
                                .clipMono(11.5)
                                .padding(.horizontal, 18).padding(.vertical, 14)
                        }
                        .frame(maxWidth: 300)
                        .background(ClipStyle.card)
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(ClipStyle.glassLine, lineWidth: 1))
                        .rotationEffect(.degrees(-2.5))
                        .padding(.top, 34)
                        .accessibilityHidden(true)
                    }
                    Spacer(minLength: 28)
                    Text(ClipInvite.rankTitle)
                        .font(ClipStyle.font(.serif, 31, relativeTo: .largeTitle))
                        .tracking(-0.62)
                        .foregroundStyle(ClipStyle.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(model.isAsking ? ClipCopy.askNote(owner: night.ownerName) : ClipInvite.rankNote)
                        .clipMono(12)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8).padding(.bottom, 20)
                    let row = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    row {
                        ForEach(ClipGut.allCases, id: \.self) { gut in button(gut) }
                    }
                    .disabled(model.busy)
                    .padding(.bottom, 40)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func button(_ gut: ClipGut) -> some View {
        let on = model.gut == gut
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            Task { await model.rate(gut) }
        } label: {
            VStack(spacing: 11) {
                ClipGutFace(gut: gut).frame(width: 44, height: 44)
                    .foregroundStyle(on ? ClipStyle.ink : ClipStyle.text)
                Text(ClipInvite.gutTitle(gut))
                    .font(ClipStyle.font(.sansBold, 15.5))
                    .foregroundStyle(on ? ClipStyle.ink : ClipStyle.text)
            }
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 88 : 132)
            .background(shape.fill(on ? AnyShapeStyle(ClipStyle.gradient) : AnyShapeStyle(ClipStyle.card)))
            .overlay(shape.strokeBorder(ClipStyle.glassLine, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(ClipPressStyle())
        .accessibilityLabel(ClipInvite.gutTitle(gut))
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("clip.gut.\(gut.rawValue)")
    }
}

/// The app's three faces (`ReactionFace`), on the same 24 pt grid. The clip shares no app views.
private struct ClipGutFace: View {
    let gut: ClipGut

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var line = Path(ellipseIn: CGRect(x: 2.4 * s, y: 2.4 * s, width: 19.2 * s, height: 19.2 * s))
            switch gut {
            case .loved:
                line.move(to: p(7.6, 10.4)); line.addQuadCurve(to: p(10.6, 10.4), control: p(9.1, 8.3))
                line.move(to: p(13.4, 10.4)); line.addQuadCurve(to: p(16.4, 10.4), control: p(14.9, 8.3))
                line.move(to: p(7.4, 13.6))
                line.addCurve(to: p(16.6, 13.6), control1: p(8.5, 17.2), control2: p(15.5, 17.2))
                line.closeSubpath()
            case .fine:
                line.move(to: p(8.4, 14.3))
                line.addCurve(to: p(15.6, 14.3), control1: p(10.1, 16.2), control2: p(13.9, 16.2))
            case .meh:
                line.move(to: p(8.8, 15.2)); line.addLine(to: p(15.2, 15.2))
            }
            context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round, lineJoin: .round))
            guard gut != .loved else { return }
            for x in [9.1, 14.9] {
                context.fill(Path(ellipseIn: CGRect(x: (x - 1.1) * s, y: 8.7 * s, width: 2.2 * s, height: 2.2 * s)), with: .foreground)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 4. Done, or asked

struct ClipInviteEndScreen: View {
    let night: ClipNight
    let result: ClipTakeResult
    let gut: ClipGut?

    var body: some View {
        let asked = result.endsAsAsk
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(asked ? ClipCopy.askedTitle(owner: night.ownerName) : ClipInvite.endTitle)
                    .font(ClipStyle.font(.serif, 36, relativeTo: .largeTitle))
                    .tracking(-0.02 * 36)
                    .foregroundStyle(ClipStyle.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(asked ? ClipInvite.askedDetail(owner: night.ownerName)
                     : ClipInvite.endDetail(owner: night.ownerName, onLore: night.onLore, hasPhotos: night.coverURL != nil))
                    .font(ClipStyle.font(.sans, 15.5))
                    .lineSpacing(4)
                    .foregroundStyle(ClipStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                if let gut {
                    ClipTakeCard(night: night, gut: gut, favorite: nil,
                                 line: asked ? ClipCopy.askedCardLine : ClipCopy.doneCardLine(date: night.date),
                                 gutTitle: ClipInvite.gutTitle(gut))
                        .padding(.top, 22)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 62)
            // Room for "Get the full app", which comes up over the bottom once.
            .padding(.bottom, 140)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }
}
