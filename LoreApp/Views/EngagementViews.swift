import SwiftUI
import UIKit
import LoreCore

// The engagement cards and sheets (mockups sheet-feed, sheet-prompts, sheet-people,
// sheet-privacy, Dec 12): hint cards, "Were you out?", Stayed in, Last night, the full
// suggestions list and Settings → Anonymous trends.

// MARK: - Small parts

/// Two or three overlapping soft dots for "friends went out": color only, never a face, an avatar
/// or a photo. Decoration, hidden from VoiceOver.
struct BlurredDots: View {
    let count: Int
    var size: CGFloat = 26
    /// The ring between dots: the card's own fill.
    var ring: Color = Theme.surface

    private static let fills: [Color] = [Theme.accent, Theme.textSecondary, Theme.accent.opacity(0.55)]

    var body: some View {
        HStack(spacing: -size * 0.38) {
            ForEach(0..<max(1, min(count, 3)), id: \.self) { i in
                Circle()
                    .fill(Self.fills[i % Self.fills.count].opacity(0.75))
                    .blur(radius: size * 0.08)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(ring, lineWidth: 2))
                    .zIndex(Double(3 - i))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A drawn mini-map for a place card: streets and a pin, in theme colors. Never a photo from
/// someone's night.
struct TrendMapTile: View {
    var seed: String = ""
    var size: CGFloat = 56

    private var variant: Int { abs(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 997 }) % 3 }

    var body: some View {
        Canvas { context, canvasSize in
            let s = canvasSize.width / 56
            func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat) {
                var p = Path()
                p.move(to: CGPoint(x: a.x * s, y: a.y * s))
                p.addLine(to: CGPoint(x: b.x * s, y: b.y * s))
                context.stroke(p, with: .color(Theme.border), style: StrokeStyle(lineWidth: w * s, lineCap: .round))
            }
            let pin: CGPoint
            switch variant {
            case 0:
                line(CGPoint(x: -5, y: 42), CGPoint(x: 61, y: 12), 4)
                line(CGPoint(x: 12, y: -5), CGPoint(x: 22, y: 61), 3)
                line(CGPoint(x: 33, y: -5), CGPoint(x: 41, y: 61), 3)
                line(CGPoint(x: -5, y: 20), CGPoint(x: 61, y: 31), 2.5)
                pin = CGPoint(x: 26, y: 27)
            case 1:
                line(CGPoint(x: -5, y: 16), CGPoint(x: 61, y: 16), 3)
                line(CGPoint(x: -5, y: 36), CGPoint(x: 61, y: 36), 3)
                line(CGPoint(x: 18, y: -5), CGPoint(x: 18, y: 61), 3)
                line(CGPoint(x: 40, y: -5), CGPoint(x: 40, y: 61), 4)
                pin = CGPoint(x: 30, y: 22)
            default:
                line(CGPoint(x: -5, y: 30), CGPoint(x: 61, y: 26), 4)
                line(CGPoint(x: 14, y: -5), CGPoint(x: 10, y: 61), 3)
                line(CGPoint(x: 36, y: -5), CGPoint(x: 44, y: 61), 3)
                line(CGPoint(x: -5, y: 50), CGPoint(x: 61, y: 44), 2.5)
                pin = CGPoint(x: 22, y: 32)
            }
            let c = CGPoint(x: pin.x * s, y: pin.y * s)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 11 * s, y: c.y - 11 * s, width: 22 * s, height: 22 * s)),
                         with: .color(Theme.accent.opacity(0.18)))
            let dot = Path(ellipseIn: CGRect(x: c.x - 5.5 * s, y: c.y - 5.5 * s, width: 11 * s, height: 11 * s))
            context.fill(dot, with: .color(Theme.accent))
            context.stroke(dot, with: .color(Theme.surface), lineWidth: 2 * s)
        }
        .frame(width: size, height: size)
        .background(Theme.background)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// The "×" on a hint card: a 44 pt tap area around a small glyph.
struct HintDismissButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Theme.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
    }
}

private extension HintKind {
    var icon: String {
        switch self {
        case .friendsOut: return "person.2"
        case .trend: return "chart.line.uptrend.xyaxis"
        case .newNeighborhood: return "safari"
        case .friendsFavorite: return "heart"
        case .popular: return "sparkles"
        }
    }
}

// MARK: - Hint cards

/// "A few friends went out last night 👀": soft dots, the line, and what a tap does. The whole card
/// opens last night's nights; "×" hides it for today. VoiceOver reads it as one button with a
/// Dismiss action.
struct FriendsOutHintCard: View {
    let friendCount: Int
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spaceMD) {
            Button(action: onOpen) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
                layout {
                    BlurredDots(count: friendCount)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(friendsOutHintTitle(friendCount: friendCount))
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(friendsOutHintSubtitle(friendCount: friendCount))
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                    if !typeSize.isAccessibilitySize {
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HintDismissButton(action: onDismiss)
                .padding(.trailing, -Theme.spaceSM)
        }
        .padding(.vertical, Theme.spaceMD).padding(.leading, Theme.spaceLG).padding(.trailing, Theme.spaceSM)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(friendsOutHintTitle(friendCount: friendCount).replacingOccurrences(of: " 👀", with: "")). \(friendsOutHintSubtitle(friendCount: friendCount))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
        .accessibilityAction(named: "Dismiss") { onDismiss() }
    }
}

/// A place card: trending, new neighborhood, friends' favorites or popular. A drawn map tile, the
/// kind over the place, a line, where it comes from, and "Want to try" when a venue is named.
/// VoiceOver reads it as one element; its action saves the place, and Dismiss hides it.
struct PlaceHintCard: View {
    let hint: EngagementHint
    let onDismiss: () -> Void
    @State private var saveState: SaveState = .idle
    @Environment(\.dynamicTypeSize) private var typeSize

    enum SaveState: Equatable { case idle, saving, saved, failed(String) }

    private var text: TrendCardText { hint.cardText }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                if !typeSize.isAccessibilitySize { TrendMapTile(seed: hint.id) }
                VStack(alignment: .leading, spacing: 3) {
                    if typeSize.isAccessibilitySize { TrendMapTile(seed: hint.id).padding(.bottom, Theme.spaceXS) }
                    Label {
                        Text(text.overline)
                    } icon: {
                        Image(systemName: (hint.kind ?? .popular).icon)
                    }
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(text.headline)
                        .font(Theme.title).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(text.line)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HintDismissButton(action: onDismiss)
                    .padding(.top, -Theme.spaceMD).padding(.trailing, -Theme.spaceMD)
            }
            footer
                .padding(.top, Theme.spaceMD)
                .overlay(Rectangle().fill(Theme.border).frame(height: 1).padding(.top, Theme.spaceXS), alignment: .top)
            if case .failed(let message) = saveState {
                Text(message)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceXS)
            }
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .modifier(PlaceHintActions(canSave: text.namesVenue && saveState != .saved, save: save, dismiss: onDismiss))
    }

    private var accessibilityText: String {
        var parts = [text.overline, text.headline, text.line, text.source]
        if saveState == .saved { parts.append("Saved to Want to try") }
        return parts.joined(separator: ". ")
    }

    @ViewBuilder private var footer: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
        layout {
            Label(text.source, systemImage: "person.2")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if text.namesVenue { wantToTry }
        }
        .padding(.top, Theme.spaceSM)
    }

    private var wantToTry: some View {
        let saved = saveState == .saved
        return Button(action: save) {
            HStack(spacing: Theme.spaceXS) {
                if saveState == .saving {
                    ProgressView().scaleEffect(0.6).frame(width: 14, height: 14)
                } else {
                    Image(systemName: saved ? "checkmark" : "bookmark").font(Theme.caption).fontWeight(.semibold)
                }
                Text(saved ? "Saved" : "Want to try").font(Theme.caption).fontWeight(.semibold)
            }
            .foregroundColor(saved ? Theme.onAccent : Theme.accent)
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, 7)
            .background(saved ? Theme.accent : Theme.accentWash)
            .clipShape(Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(saveState == .saving || saved)
    }

    private func save() {
        guard text.namesVenue, saveState != .saving, saveState != .saved else { return }
        saveState = .saving
        let draft = WantToTryDraft(placeName: text.headline, placeId: hint.payload?.placeId,
                                   lat: hint.payload?.lat, lng: hint.payload?.lng)
        Task { @MainActor in
            switch await draft.save() {
            case .added, .alreadyOpen: saveState = .saved
            case .failed(let message): saveState = .failed("\(text.headline) wasn't saved. \(message)")
            }
        }
    }
}

/// VoiceOver actions for a place card: the default action saves it (when a venue is named), and
/// Dismiss hides it.
private struct PlaceHintActions: ViewModifier {
    let canSave: Bool
    let save: () -> Void
    let dismiss: () -> Void
    func body(content: Content) -> some View {
        if canSave {
            content
                .accessibilityHint("Saves it to Want to try")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { save() }
                .accessibilityAction(named: "Want to try") { save() }
                .accessibilityAction(named: "Dismiss") { dismiss() }
        } else {
            content.accessibilityAction(named: "Dismiss") { dismiss() }
        }
    }
}

// MARK: - "Were you out?"

/// The morning card at the top of the feed: "A few friends went out last night. Were you out?"
/// Three answers, each one tap. Never a name; the dots are color only.
struct WereYouOutCard: View {
    let friendCount: Int
    var now: Date = Date()
    let onOut: () -> Void
    let onStayedIn: () -> Void
    let onNotThisTime: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "moon").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                Text(promptDayLabel(now: now, calendar: .current))
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                Spacer(minLength: Theme.spaceSM)
                BlurredDots(count: friendCount, size: 22, ring: Theme.accentWash)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(wereYouOutTitle(friendCount: friendCount))
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(wereYouOutQuestion)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
            }
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Button(action: onOut) {
                HStack(spacing: Theme.spaceSM) {
                    Text("I was out")
                    Spacer(minLength: Theme.spaceSM)
                    HStack(spacing: 6) {
                        Text("Log it")
                        Image(systemName: "arrow.right")
                    }
                }
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, Theme.spaceLG).padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(Theme.accent)
                .cornerRadius(Theme.radiusLG)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("I was out. Log it")
            .padding(.top, 14)

            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Theme.spaceSM))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                // "Stayed in" only with the Stayed-in sheet on (`FeatureFlags.stayedIn`).
                if FeatureFlags.current.stayedIn {
                    Button(action: onStayedIn) {
                        Text("Stayed in")
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, 4)
                            .background(Theme.surface)
                            .cornerRadius(Theme.radiusLG)
                            .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                Button(action: onNotThisTime) {
                    Text("Not this time")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 10)
        }
        .padding(Theme.spaceLG)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Stayed in

/// "Nice. What kind of night?": optional chips, Done or Skip (both save, with whatever was
/// picked), then the confirmation with the week streak. Private: only you see it.
struct StayedInSheet: View {
    let nightDate: String
    /// Logged nights' dates, for the streak.
    let loggedNightDates: [String]
    let onClose: () -> Void
    /// Starts on the confirmation (screenshots).
    var startConfirmed: Bool = false
    var initialKinds: Set<NightInKind> = []

    @Environment(\.engagementService) private var service
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picked: Set<NightInKind> = []
    @State private var saved: [NightInKind]? = nil
    @State private var saving = false

    var body: some View {
        Group {
            if let saved {
                StayedInConfirmationView(nightDate: nightDate, kinds: saved,
                                         loggedNightDates: loggedNightDates, onDone: onClose)
            } else {
                picker
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if picked.isEmpty { picked = initialKinds }
            if startConfirmed, saved == nil { saved = NightInKind.allCases.filter { initialKinds.contains($0) } }
        }
    }

    private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Nice. What kind of night?")
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Tap any that fit.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.top, 6)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                         count: typeSize.isAccessibilitySize ? 1 : 2),
                          spacing: 10) {
                    ForEach(NightInKind.allCases, id: \.self) { kind in tile(kind) }
                }
                .padding(.top, 18)
                privateLine.padding(.top, Theme.spaceLG)
                PrimaryButton(title: saving ? "Saving…" : "Done", disabled: saving) { save() }
                    .padding(.top, 18)
                Button(action: save) {
                    Text("Skip")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(saving)
                .padding(.top, Theme.spaceXS)
            }
            .padding(18)
            .padding(.top, Theme.spaceSM)
        }
    }

    private func tile(_ kind: NightInKind) -> some View {
        let on = picked.contains(kind)
        return Button {
            if on { picked.remove(kind) } else { picked.insert(kind) }
        } label: {
            HStack(spacing: 10) {
                Text(kind.emoji).font(Theme.body)
                Text(kind.label)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if on {
                    Image(systemName: "checkmark.circle.fill")
                        .font(Theme.body).foregroundColor(Theme.accent)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, Theme.spaceMD)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(on ? Theme.accentWash : Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD)
                .stroke(on ? Theme.accent : Theme.border, lineWidth: on ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var privateLine: some View {
        Label(stayedInPrivateLine, systemImage: "lock")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
    }

    /// Done and Skip both save, with whatever is picked (none is fine). It's kept on the phone
    /// first, so the streak counts it even if the server can't take it yet.
    private func save() {
        guard !saving else { return }
        saving = true
        let kinds = NightInKind.allCases.filter { picked.contains($0) }
        NightsInStore.record(nightDate: nightDate, kinds: kinds)
        Task { @MainActor in
            try? await service.saveNightIn(nightDate: nightDate, kinds: kinds)
            saving = false
            withAnimation(.easeOut(duration: 0.2)) { saved = kinds }
        }
    }
}

/// "Recharged. Your streak's safe ✨": the flame with the streak, the last six weeks (a moon for a
/// week kept by a night in), the picked kinds, and "Only you can see this."
struct StayedInConfirmationView: View {
    let nightDate: String
    let kinds: [NightInKind]
    let loggedNightDates: [String]
    let onDone: () -> Void
    var nightsInDates: [String] = NightsInStore.dates()
    @Environment(\.dynamicTypeSize) private var typeSize

    private var allNightsIn: [String] { Array(Set(nightsInDates + [String(nightDate.prefix(10))])) }
    private var streak: Int {
        recapWeekStreak(nightDates: loggedNightDates, nightsInDates: allNightsIn, weekEnd: nightDate)
    }
    private var copy: StayedInConfirmation { stayedInConfirmation(streak: streak) }
    private var weeks: [StreakWeek] {
        streakWeeks(nightDates: loggedNightDates, nightsInDates: allNightsIn, through: nightDate)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                flame.padding(.top, Theme.spaceXL)
                Text(copy.title)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .padding(.top, Theme.spaceLG)
                Text(copy.subtitle)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .padding(.top, Theme.spaceXS)
                if let detail = copy.detail {
                    Text(detail)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .padding(.top, 6)
                }
                if streak > 0 { strip.padding(.top, Theme.spaceXL) }
                if !kinds.isEmpty {
                    WrapHStack(spacing: 6) {
                        ForEach(kinds, id: \.self) { kind in
                            Text("\(kind.emoji) \(kind.label)")
                                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .background(Theme.surface)
                                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                                .clipShape(Capsule())
                        }
                    }
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                    .padding(.top, Theme.spaceXL)
                }
                Label(stayedInPrivateLine, systemImage: "lock")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.top, Theme.spaceLG)
                TextLinkButton(title: "Done", action: onDone)
                    .padding(.top, Theme.spaceMD)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(18)
        }
        .task {
            // Closes by itself after a moment, unless VoiceOver is reading it.
            guard !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { onDone() }
        }
    }

    private var flame: some View {
        Image(systemName: "flame.fill")
            .font(Theme.display).foregroundColor(Theme.accent)
            .frame(width: 76, height: 76)
            .background(Theme.accentWash).clipShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                if streak > 0 {
                    Text("\(streak)")
                        .font(Theme.title)
                        .foregroundColor(Theme.onAccent)
                        .padding(.horizontal, Theme.spaceSM)
                        .frame(minWidth: 30, minHeight: 30)
                        .background(Theme.accent).clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.background, lineWidth: 3))
                        .offset(x: 4, y: 2)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(streak > 0 ? "\(streak)-week streak" : "Night in saved")
    }

    private var strip: some View {
        WrapHStack(spacing: 6) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { i, week in
                let thisWeek = i == weeks.count - 1
                VStack(spacing: 6) {
                    weekMark(week.mark, thisWeek: thisWeek)
                    Text(thisWeek ? "This week" : formatDateLabel(week.start))
                        .font(Theme.caption).fontWeight(thisWeek ? .semibold : .medium)
                        .foregroundColor(thisWeek ? Theme.accent : Theme.textSecondary)
                        .lineLimit(1).fixedSize()
                }
                .frame(minWidth: 50)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(weekLabel(week, thisWeek: thisWeek))
            }
        }
        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
    }

    @ViewBuilder private func weekMark(_ mark: StreakWeekMark, thisWeek: Bool) -> some View {
        switch mark {
        case .out:
            Image(systemName: "flame.fill").font(Theme.body).foregroundColor(Theme.onAccent)
                .frame(width: 36, height: 36).background(Theme.accent).clipShape(Circle())
        case .stayedIn:
            Image(systemName: "moon.fill").font(Theme.body).foregroundColor(Theme.accent)
                .frame(width: 36, height: 36).background(Theme.accentWash).clipShape(Circle())
                .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
        case .none:
            Circle().stroke(Theme.border, lineWidth: 2).frame(width: 36, height: 36)
        }
    }

    private func weekLabel(_ week: StreakWeek, thisWeek: Bool) -> String {
        let when = thisWeek ? "This week" : "Week of \(formatDateLabel(week.start))"
        switch week.mark {
        case .out: return "\(when): out"
        case .stayedIn: return "\(when): night in"
        case .none: return "\(when): no nights"
        }
    }
}

/// New night out's secondary option while the form is empty: "Stayed in last night". It closes the
/// add flow and opens the Stayed-in sheet (RootView, through `EngagementRouter`).
struct StayedInLastNightLink: View {
    var body: some View {
        Button {
            EngagementRouter.shared.stayedIn = yesterdayNightDate()
        } label: {
            Label("Stayed in last night", systemImage: "moon")
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Saves a night in instead of logging a night out")
    }
}

// MARK: - Last night

/// What the friends-went-out card opens: the nights from last night already in the feed, and a
/// soft "Out too? Log your night →" at the bottom.
struct LastNightSheet: View {
    let nightDate: String
    @State var posts: [FeedPost]
    let showScores: Bool
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text("\(formatDateLabel(nightDate)) · \(posts.count == 1 ? "1 night" : "\(posts.count) nights") from people you follow")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach($posts) { $post in
                        FeedPostCard(post: $post, showScore: showScores)
                    }
                    PrimaryButton(title: "Out too? Log your night →") {
                        EngagementRouter.shared.logNight = nightDate
                        onClose()
                    }
                    .padding(.top, Theme.spaceSM)
                }
                .padding(Theme.spaceLG)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Last night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done", action: onClose).foregroundColor(Theme.accent)
                }
            }
        }
        .friendProfileHost()
        .environment(\.nightScoresVisible, showScores)
    }
}

// MARK: - Suggested follows, full list

/// "See all": the same people, reasons and Follow buttons as the feed's row, as a list.
struct SuggestedFollowsListView: View {
    let suggested: [SBProfile]
    let reasons: [String: String]
    @Binding var following: Set<String>
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                SuggestedRow(suggested: suggested, following: $following, reasons: reasons, layout: .list)
                    .padding(Theme.spaceLG)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("People you might know")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done", action: onClose).foregroundColor(Theme.accent)
                }
            }
        }
        .friendProfileHost()
    }
}

// MARK: - Settings → Anonymous trends

/// Settings → Privacy → Anonymous trends: the switch, what it means, a preview of a trend card,
/// and the impact line. Off asks once, calmly, with both answers the same size.
struct AnonymousTrendsView: View {
    @Environment(\.engagementService) private var service
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isOn: Bool = TrendsPreference.isOn()
    @State private var confirmOff = false
    @State private var saving = false
    @State private var failure: String? = nil
    @State private var impact: Int = 0
    /// Screenshots: open with the off sheet up.
    var startWithOffSheet = false
    var previewImpact: Int? = nil

    static let explanation = "Only places, never you. A spot is named only when several people went; otherwise just the neighborhood. No names, times, or counts of your friends."
    static let reciprocity = "Trends are built from everyone's nights, so turning this off also hides trends from you."
    static let privateNote = "Your private nights stay private. They only ever add to a place's count."

    var body: some View {
        List {
            Section {
                toggleRow
            } header: {
                Text("Privacy").foregroundColor(Theme.textSecondary)
            } footer: {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    Text(Self.explanation)
                    Text(Self.reciprocity)
                    if let failure { Text(failure).foregroundColor(Theme.accent) }
                }
                .font(.footnote).foregroundColor(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            Section {
                TrendPreviewRow()
            } header: {
                Text("What it looks like").foregroundColor(Theme.textSecondary)
            } footer: {
                Text(Self.privateNote).font(.footnote).foregroundColor(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            if impact > 0 {
                Section {
                    Label {
                        (Text("Your nights helped ") + Text("\(impact) \(impact == 1 ? "person" : "people")").bold()
                         + Text(" find a new spot this month"))
                            .foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "sparkles").foregroundColor(Theme.accent)
                    }
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Theme.accentWash)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Anonymous trends")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $confirmOff) {
            TurnOffTrendsSheet(onKeep: { confirmOff = false },
                               onTurnOff: { confirmOff = false; set(false) })
        }
        .task {
            if startWithOffSheet { confirmOff = true }
            if let previewImpact { impact = previewImpact; return }
            if let on = try? await service.fetchShareInTrends() {
                isOn = on
                TrendsPreference.set(on)
            }
            impact = max(0, (try? await service.fetchTrendImpact()) ?? 0)
        }
    }

    @ViewBuilder private var toggleRow: some View {
        let binding = Binding(get: { isOn }, set: { on in
            // Off asks first; on is immediate.
            if on { set(true) } else { confirmOff = true }
        })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    SettingsRowLabel(title: "Include my nights in anonymous trends", icon: "chart.line.uptrend.xyaxis")
                        .accessibilityHidden(true)
                    Toggle("Include my nights in anonymous trends", isOn: binding).labelsHidden()
                }
            } else {
                Toggle(isOn: binding) {
                    SettingsRowLabel(title: "Include my nights in anonymous trends", icon: "chart.line.uptrend.xyaxis")
                }
            }
        }
        .tint(Theme.accent)
        .disabled(saving)
    }

    /// Saves the choice: on the phone straight away (the feed applies it), then on the server. A
    /// server without the setting yet keeps the phone's; any other failure puts the switch back.
    private func set(_ on: Bool) {
        let before = isOn
        isOn = on
        TrendsPreference.set(on)
        failure = nil
        saving = true
        Task { @MainActor in
            do {
                try await service.setShareInTrends(on)
            } catch let error where !isMissingEngagementFunction(error) {
                isOn = before
                TrendsPreference.set(before)
                failure = "Couldn't save. Check your connection and try again."
            } catch {}
            saving = false
        }
    }
}

/// One line of a trend card, as the feed shows it: the preview under "What it looks like".
struct TrendPreviewRow: View {
    var body: some View {
        HStack(spacing: 10) {
            TrendMapTile(seed: "preview", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Label("Trending in the West Village", systemImage: "chart.line.uptrend.xyaxis")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                Text("A few people loved a spot there lately")
                    .font(Theme.caption).foregroundColor(Theme.text)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.spaceXS)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Example: Trending in the West Village. A few people loved a spot there lately.")
    }
}

/// "Turn off anonymous trends?": "Keep trends on" first, "Turn off" just as big and just as easy.
struct TurnOffTrendsSheet: View {
    let onKeep: () -> Void
    let onTurnOff: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Turn off anonymous trends?")
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("You'll stop seeing Trending and New neighborhood hints. Your private nights stay private either way.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                PrimaryButton(title: "Keep trends on", action: onKeep)
                    .padding(.top, Theme.spaceXL)
                Button(action: onTurnOff) {
                    Text("Turn off")
                        .font(Theme.body).foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(Theme.background)
                        .cornerRadius(Theme.radiusLG)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
            .padding(18)
            .padding(.top, Theme.spaceSM)
        }
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.45), .large])
        .presentationDragIndicator(.visible)
    }
}
