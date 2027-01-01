import SwiftUI
import UIKit
import LoreCore

// The engagement cards and sheets (mockups sheet-feed, sheet-prompts, sheet-people,
// sheet-privacy, Dec 12): hint cards, "Were you out?", Last night, the full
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

/// "Fresh stories from last night": soft dots, the line, and what a tap does. The whole card
/// opens last night's nights; "×" hides it for today. VoiceOver reads it as one button with a
/// Dismiss action.
struct FriendsOutHintCard: View {
    let friendCount: Int
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the card is tall: "×" stays in its top corner.
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Theme.spaceMD) {
            Button(action: onOpen) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
                layout {
                    BlurredDots(count: friendCount)
                    HStack(alignment: .center, spacing: Theme.spaceSM) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(friendsOutHintTitle(friendCount: friendCount))
                                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(friendsOutHintSubtitle(friendCount: friendCount))
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        .accessibilityLabel("\(friendsOutHintTitle(friendCount: friendCount)). \(friendsOutHintSubtitle(friendCount: friendCount))")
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
                // All the width left. A Spacer here took half of it, so the headline wrapped early.
                .frame(maxWidth: .infinity, alignment: .leading)
                HintDismissButton(action: onDismiss)
                    .padding(.top, -Theme.spaceMD).padding(.trailing, -Theme.spaceMD)
            }
            footer
                .padding(.top, Theme.spaceMD)
                .overlay(Rectangle().fill(Theme.border).frame(height: 1).padding(.top, Theme.spaceMD), alignment: .top)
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
                    ProgressView().scaleEffect(0.7).frame(width: 28, height: 14)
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
        FaceliftHaptics.answer()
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

/// The morning card at the top of the feed: "Were you out last night?" Two answers, each one
/// tap. It's about you only: no friends' dots or count beside the question. There is no "Stayed
/// in": Lore is about nights out (Noah, Dec 19 2026).
struct WereYouOutCard: View {
    var now: Date = Date()
    let onOut: () -> Void
    let onNotThisTime: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility sizes "I was out" and "Add a night →" side by side each wrapped mid-phrase
    /// ("I was / out … Add / a night"). There they stack: "I was out" on its line, "Add a night →" under it.
    /// Standard sizes keep the one-line button.
    static func stacksOutButton(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        let outLayout = Self.stacksOutButton(at: typeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "moon").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                Text(promptDayLabel(now: now, calendar: .current))
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                Spacer(minLength: Theme.spaceSM)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(wereYouOutTitle)
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(wereYouOutLine)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
            }
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Button(action: onOut) {
                outLayout {
                    Text("I was out")
                        .fixedSize(horizontal: false, vertical: true)
                    if !Self.stacksOutButton(at: typeSize) { Spacer(minLength: Theme.spaceSM) }
                    HStack(spacing: 6) {
                        Text("Add a night")
                        Image(systemName: "arrow.right")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, Theme.spaceLG).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accent)
                .cornerRadius(Theme.radiusLG)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("I was out. Add a night")
            .padding(.top, 14)

            Button(action: onNotThisTime) {
                Text("Not this time")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
        .padding(Theme.spaceLG)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Last night

/// What the friends-went-out card opens: the nights from last night already in the feed, and a
/// soft EmptyStateAction.logNight.buttonTitle at the bottom.
struct LastNightSheet: View {
    let nightDate: String
    @State var posts: [FeedPost]
    let showScores: Bool
    let onClose: () -> Void
    /// Screenshots: the moment it is.
    var now = Date()
    @ObservedObject private var blocks = BlockList.shared

    init(nightDate: String, posts: [FeedPost], showScores: Bool, onClose: @escaping () -> Void, now: Date = Date()) {
        self.nightDate = nightDate
        _posts = State(initialValue: posts)
        self.showScores = showScores
        self.onClose = onClose
        self.now = now
    }

    /// What the sheet says about the nights on it. The week's recap and On this day open it too: it
    /// called your own night from last year "Last night", from "people you follow", and offered to
    /// log that date again.
    struct Words: Equatable {
        let title: String
        let line: String
        /// "Log a night" is for last night, while none of these is yours.
        let offersLog: Bool
    }

    static func words(nightDate: String, nights: [(date: String?, mine: Bool)], now: Date,
                      calendar: Calendar = .current) -> Words {
        let night = String(nightDate.prefix(10))
        let dates = Set(nights.map { String(($0.date ?? night).prefix(10)) }).sorted()
        let count = nights.count == 1 ? "1 night" : "\(nights.count) nights"
        let own = nights.filter(\.mine).count
        let allOwn = own > 0 && own == nights.count
        let isLastNight = dates.count <= 1 && night == yesterdayNightDate(now: now, calendar: calendar)
        let title: String
        if allOwn {
            title = own == 1 ? "Your night" : "Your nights"
        } else if isLastNight {
            title = "Last night"
        } else {
            let day = WeekRhythm.weekday(ofNightDate: night)
            let weekend = dates.allSatisfy { ["Friday", "Saturday", "Sunday"].contains(WeekRhythm.weekday(ofNightDate: $0)) }
            title = dates.count > 1 ? (weekend ? "The weekend" : "The week") : day.isEmpty ? "Nights" : day
        }
        var line = formatNightDate(dates.first ?? night, now: now)
        if let last = dates.last, dates.count > 1 { line += " to " + formatNightDate(last, now: now) }
        if !allOwn { line += " · " + count + (own == 0 ? " from people you follow" : "") }
        return Words(title: title, line: line, offersLog: isLastNight && own == 0)
    }

    var body: some View {
        let words = Self.words(nightDate: nightDate,
                               nights: posts.map { (date: $0.nightDate, mine: FeedPostCard.isOwn($0)) }, now: now)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text(words.line)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach($posts) { $post in
                        FeedPostCard(post: $post, showScore: showScores)
                            .spruceCardBleed(containerEdge: Theme.spaceLG)
                    }
                    if words.offersLog {
                        PrimaryButton(title: EmptyStateAction.logNight.buttonTitle) {
                            EngagementRouter.shared.logNight = nightDate
                            onClose()
                        }
                        .padding(.top, Theme.spaceSM)
                    }
                }
                .padding(Theme.spaceLG)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(words.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done", action: onClose).foregroundColor(Theme.accent)
                }
            }
        }
        .friendProfileHost()
        .environment(\.nightScoresVisible, showScores)
        // The sheet holds its own copy of the cards, so the feed's re-signing doesn't reach it.
        .signedPhotoReload(id: nightDate) { await resignPhotos() }
        .task { await loadSocial() }
        // Blocked from a card in here: their nights go at once, as they do in the feed behind it.
        .onChange(of: blocks.ids) { _, ids in
            posts = posts.leavingOut(ids)
            posts.removeFriendPhotos(addedBy: ids)
            if posts.isEmpty { onClose() }
        }
    }

    /// Reactions, comments and Hall of Fame for these nights. The feed loads them for its own
    /// cards, but a night of yours opened from the recap or On this day isn't one of those.
    @MainActor
    func loadSocial() async {
        let api = SupabaseAPI.shared
        let ids = posts.filter { $0.isServerNight }.map(\.id)
        guard api.isLoggedIn, !ids.isEmpty else { return }
        let likedBefore = Dictionary(posts.map { ($0.id, $0.likedByMe) }, uniquingKeysWith: { first, _ in first })
        let mineBefore = Dictionary(posts.map { ($0.id, $0.myReaction) }, uniquingKeysWith: { first, _ in first })
        let stamps = ReactionWrites.shared.stamps(ids)
        async let counts = try? api.fetchNightSocial(nightIds: ids)
        async let reactions = api.fetchReactions(nightIds: ids)
        async let flags = api.fetchHallOfFameFlags(nightIds: ids)
        async let people = api.fetchHallOfFamePeople(nightIds: ids)
        let (c, r, f, p) = await (counts, reactions, flags, people)
        guard !Task.isCancelled else { return }
        if let c { posts.apply(c, likedBefore: likedBefore, stamps: stamps) }
        posts.apply(reactions: r, flags: f, people: p, asked: ids, mineBefore: mineBefore, stamps: stamps, me: api.userId)
    }

    /// Signs the cards' photo links again before they run out (and after one didn't load).
    @MainActor
    func resignPhotos() async {
        let urls = posts.allPhotoURLs
        guard !urls.isEmpty else { return }
        let links = await SupabaseAPI.shared.refreshedPhotoLinks(urls)
        guard !Task.isCancelled else { return }
        posts.replacePhotoURLs(links)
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

// Settings → Anonymous trends: #198's screen here (preview card, impact line, "Turn off?" sheet)
// gave way to the plain switch on Who can see what (`WhoCanSeeView`).
// Still no prompts (Ben, Dec 15).
