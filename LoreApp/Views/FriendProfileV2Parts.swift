import SwiftUI
import UIKit
import LoreCore

// Someone else's profile (Noah, Dec 24 2026), in two sizes of one sheet:
//
// - The small one: a tap on their name or face opens your nights together, with "View full
//   profile". Pulled up, or with that button, the same sheet grows (`ProfilePopupFrame`).
// - The whole one: the header tile as on your own profile, one card for the two of you
//   (`YouAndFriendCard`), then their people, nights and gallery (`FriendProfileV2Page`).
//
// The rules and words are LoreCore's FriendProfile.swift.

// MARK: - The small sheet

/// Your nights with someone, known on this phone when their profile was opened: what the small
/// sheet shows before anything loads. Nil when they open on their whole profile.
struct ProfilePopup: Equatable {
    /// Lowercased night ids.
    let nightIds: Set<String>
    /// One night: a card in place of the film strip, and a shorter sheet. Fixed as it opened, so
    /// the sheet never changes size by itself.
    var isOne: Bool { nightIds.count == 1 }

    /// The small sheet: the navigation bar, their name, the title, the nights, the button and the
    /// room around them. The film strip's frames grow with the text, up to 1.7 times.
    func height(textScale: CGFloat) -> CGFloat {
        let scale = min(max(textScale, 1), 1.7)
        return isOne ? 270 + 100 * scale : 280 + 175 * scale
    }

    static func opening(_ ref: FriendRef) -> ProfilePopup? {
        let ids = localNights(with: ref.id)
        let me = MyNightsSnapshot.shared.me?.lowercased()
        let opening = ProfileOpening.of(nightsTogether: ids.count, asked: ref.opensFull,
                                        isMe: me == ref.id.lowercased(),
                                        blocked: SupabaseAPI.shared.isBlocked(ref.id))
        return opening == .popup ? ProfilePopup(nightIds: ids) : nil
    }

    /// Your own nights with them, from your library.
    static func localNights(with friendId: String) -> Set<String> {
        let snapshot = MyNightsSnapshot.shared
        return localTogetherNightIds(TogetherRequest(friendId: friendId, myId: snapshot.me, myLibrary: snapshot.db,
                                                     rankedCopies: RankedCopies.all, theirNights: [],
                                                     canSeeTheirNights: false))
    }
}

/// The small sheet as the page draws it, and what its button does.
struct ProfilePopupContext {
    let popup: ProfilePopup
    let onExpand: () -> Void
}

/// A profile sheet's two sizes. With a popup it opens just tall enough for it; the button or a
/// pull makes the same sheet full height, and from then on it is a full page (a swipe down
/// closes it). `content` gets the popup while it's small.
struct ProfilePopupFrame<Content: View>: View {
    let popup: ProfilePopup?
    @ViewBuilder let content: (ProfilePopupContext?) -> Content

    @State private var isLarge = false
    /// It has finished growing: the small size goes away.
    @State private var settled = false
    @ScaledMetric(relativeTo: .footnote) private var textScale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    /// The popup, when this phone can use the small size.
    private var usable: ProfilePopup? {
        ProfileOpening.popupFits(accessibilitySize: typeSize.isAccessibilitySize, voiceOver: voiceOver) ? popup : nil
    }

    private func small(_ popup: ProfilePopup) -> PresentationDetent {
        .height(popup.height(textScale: textScale))
    }

    var body: some View {
        let popup = usable
        let shown: ProfilePopup? = isLarge ? nil : popup
        content(shown.map { ProfilePopupContext(popup: $0, onExpand: { isLarge = true }) })
            .presentationDetents(detents(popup), selection: selection(popup))
            .presentationDragIndicator(shown == nil ? .automatic : .visible)
            // Full height, once, by a pull or by the button.
            .onChange(of: isLarge) { _, large in if large { FaceliftHaptics.play(.open) } }
            .task(id: isLarge) {
                guard isLarge else { return }
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { settled = true }
            }
    }

    private func detents(_ popup: ProfilePopup?) -> Set<PresentationDetent> {
        guard let popup, !settled else { return [.large] }
        return [small(popup), .large]
    }

    private func selection(_ popup: ProfilePopup?) -> Binding<PresentationDetent> {
        Binding(get: {
            guard let popup, !isLarge else { return .large }
            return small(popup)
        }, set: { picked in
            guard !settled else { return }
            isLarge = picked == .large
        })
    }
}

/// The small sheet: their face, name and Following, "12 nights together", those nights, and
/// "View full profile". Nothing in it scrolls up and down, so a pull anywhere grows the sheet.
struct FriendTogetherPopup<Bar: View>: View {
    let popup: ProfilePopup
    let friendFirstName: String
    /// Nil until they have all loaded.
    let nights: Int?
    let rows: [FriendSharedNightRow]
    @ViewBuilder let bar: () -> Bar
    let onOpenNight: (String) -> Void
    let onExpand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar()
            Text(FriendProfileCopy.popupTitle(nights: nights))
                .font(Facelift.Fonts.serifUpright(27, relativeTo: .title))
                .foregroundColor(Facelift.Colors.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 12)
            if popup.isOne {
                if let row = rows.first {
                    FriendOneNightCard(row: row, friendFirstName: friendFirstName, isFirst: nights == 1) {
                        onOpenNight(row.id)
                    }
                    .padding(.horizontal, 16)
                }
            } else {
                NightsFilmStrip(rows: rows, onOpen: onOpenNight)
            }
            Button(action: onExpand) {
                Text(PeopleWebCopy.viewProfile).frame(maxWidth: .infinity)
            }
            .buttonStyle(.gradientPill)
            .padding(.horizontal, 24).padding(.top, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - The header

/// Follow, Requested or Following on the header tile, where yours has Edit profile. Follow is ink
/// on the pastel, so it's the one that stands out; the others are the tile's own glass pill.
struct FriendTileFollowPill: View {
    let state: FollowState
    var busy = false
    let action: () -> Void

    var body: some View {
        let outset = CGFloat(ProfileBannerSpec.buttonHitOutset)
        Button {
            FaceliftHaptics.answer(adds: state == .none)
            action()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                if state == .following {
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                }
            }
            .font(.system(.footnote, weight: .semibold))
            .foregroundColor(state == .none ? Color.white : Facelift.Colors.ink)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(minHeight: CGFloat(ProfileBannerSpec.button))
            .background(Capsule().fill(ground))
            .overlay(Capsule().strokeBorder(Facelift.Colors.ink.opacity(ProfileBannerSpec.buttonEdgeOpacity), lineWidth: 1))
            .opacity(busy ? 0.6 : 1)
            .padding(.vertical, outset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.vertical, -outset)
        .accessibilityHint(hint)
    }

    private var ground: Color {
        state == .none ? Facelift.Colors.ink : Color.white.opacity(ProfileBannerSpec.buttonFillOpacity)
    }

    private var title: String {
        switch state {
        case .none: return "Follow"
        case .requested: return "Requested"
        case .following: return "Following"
        }
    }

    private var hint: String {
        switch state {
        case .none: return ""
        case .requested: return "Cancels your request"
        case .following: return "Unfollows"
        }
    }
}

/// What someone likes: a few, then "+5", which shows the rest in place (`ProfileTastes`).
struct TasteChips: View {
    let tags: [String]
    let ink: Color
    let fill: Color
    @State private var expanded = false

    var body: some View {
        let shown = ProfileTastes.shown(tags, expanded: expanded)
        WrapHStack(spacing: 6) {
            ForEach(shown.tags, id: \.self) { tag in chip(tag) }
            if shown.more > 0 {
                Button {
                    FaceliftHaptics.selection()
                    expanded = true
                } label: {
                    chip(ProfileTastes.moreLabel(shown.more))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ProfileTastes.moreSpoken(shown.more))
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption).foregroundColor(ink)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(fill))
    }
}

/// Under the tile: their bio, as yours, and what they like. Nothing without them.
struct FriendProfileAbout: View {
    let bio: String?
    let tags: [String]

    private var shownBio: String { bio?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    var body: some View {
        if !shownBio.isEmpty || !tags.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if !shownBio.isEmpty {
                    Text(shownBio)
                        .font(.system(size: 14)).foregroundColor(Facelift.Colors.text)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !tags.isEmpty {
                    TasteChips(tags: tags, ink: Facelift.Colors.text, fill: Facelift.Colors.fill)
                }
            }
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - You and them

/// The two of you on one card, the size of your "2026 in review": both faces, "12 nights
/// together", and See all. The same size while it loads.
struct YouAndFriendCard: View {
    let me: CircleOwner
    let friend: CircleOwner
    let summary: TogetherSummary
    /// The one night, for its "Only me" lock.
    var onlyNightId: String? = nil
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if summary.tap == .nothing {
            card.accessibilityElement(children: .combine)
        } else {
            Button(action: onTap) { card }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.isButton)
        }
    }

    private var spoken: String {
        let night = summary.tap == .onlyNight ? OwnNightVisibility.shared.spokenSuffix(onlyNightId) : ""
        return "\(summary.title), \(summary.caption)\(night)"
    }

    private var card: some View {
        Group {
            if yearCardStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    faces
                    words
                    action
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Theme.spaceMD) {
                    faces
                    words
                    Spacer(minLength: 0)
                    action
                }
            }
        }
        .padding(14)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private var faces: some View {
        HStack(spacing: -10) {
            PeopleMatteFace(id: me.id, name: me.firstName, initial: me.initial, photo: me.avatarURL, size: 32,
                            shadowRadius: 0, shadowY: 0, shadowOpacity: 0)
            PeopleMatteFace(id: friend.id, name: friend.firstName, initial: friend.initial, photo: friend.avatarURL,
                            size: 32, shadowRadius: 0, shadowY: 0, shadowOpacity: 0)
        }
        .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary.title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            OnlyMeDated(nightId: summary.tap == .onlyNight ? onlyNightId : nil) {
                Text(summary.tap == .logNight ? summary.caption + " \u{2192}" : summary.caption)
                    .font(Theme.caption.weight(summary.tap == .logNight ? .semibold : .regular))
                    .foregroundColor(summary.tap == .logNight ? Theme.accent : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder private var action: some View {
        if let title = summary.action {
            Text(summary.tap == .retry ? title : title + " \u{2192}")
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                .fixedSize()
        }
    }
}
