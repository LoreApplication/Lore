import SwiftUI
import LoreCore

// Explore's pieces: a night's card in the list, the places your friends go, and a suggested spot.

/// The face beside a name on a night's card, here and on the feed's (`NightBriefCard`).
struct NightCardFace {
    let key: String
    let name: String
    var photoURL: String? = nil
}

/// A night in Explore's list, top to bottom: the cover (4:3, inset 6 pt, the score at its top left and
/// the photo count at its top right), the title in Gelasio, who it was and when, then the route in mono.
/// What it says comes from LoreCore's `NightCardContent`. The whole card is one button (`ExploreView`).
struct ExploreNightCard: View {
    let content: NightCardContent
    let route: ExploreRoute
    var face: NightCardFace? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    /// Grows with the name beside it, up to 44 pt.
    @ScaledMetric(relativeTo: .body) private var faceBase: CGFloat = 32

    private var large: Bool { typeSize.isAccessibilitySize }
    private var textInset: CGFloat { CGFloat(SpruceCard.textInset) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover
            ZStack(alignment: .topLeading) {
                fullest.hidden()
                words
            }
            .padding(.horizontal, textInset)
        }
        .padding(.bottom, 12)
        .padding(CGFloat(SpruceCard.inset))
        .spruceNightCard()
    }

    // MARK: The cover

    /// The picture big, with a soft shade at its top and bottom so the chips read on any photo.
    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(SpruceCard.coverRadius), style: .continuous)
        return Color.clear
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay(ExploreNightPhoto(route: route))
            .overlay(FeedPostCard.coverShade)
            .clipShape(shape)
            .overlay(alignment: .topLeading) { scoreChip.padding(12) }
            .overlay(alignment: .topTrailing) { FeedPhotoCountChip(count: content.photoCount).padding(12) }
    }

    /// The score where it may show; nothing on a Pick or a crowd favorite.
    @ViewBuilder private var scoreChip: some View {
        if case .score(let text, let visible) = content.chip {
            FeedRankChip(rank: nil, scoreText: text, scoresVisible: visible)
        }
    }

    // MARK: The words

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(content.title)
                .font(FeedPostCard.titleFont)
                .foregroundColor(Theme.text)
                .lineLimit(Self.mostLines)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.spaceMD)
            whoAndWhen
            routeLine
        }
    }

    /// The most lines a title, a name or a route takes in a row's card.
    static let mostLines = 2

    /// The room the longest words take, so every card in a row is one height: a lazy row is as tall as
    /// its first card, and cut the bottom off a fuller one further along.
    private var fullest: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: " ").font(FeedPostCard.titleFont).lineLimit(Self.mostLines, reservesSpace: true)
                .padding(.top, Theme.spaceMD)
            Text(verbatim: " ").font(FeedPostCard.bylineFont).lineLimit(Self.mostLines, reservesSpace: true)
                .frame(minHeight: 48)
                .padding(.vertical, Theme.spaceXS)
            Text(verbatim: " ").font(FeedPostCard.routeFont).lineLimit(Self.mostLines, reservesSpace: true)
                .padding(.top, 3)
        }
    }

    /// The face and the name, with when it happened at the row's end. At accessibility sizes the date
    /// goes under the name; a Pick's or a crowd favorite's label is a whole line, so what follows it
    /// always goes under it.
    private var whoAndWhen: some View {
        let stacked = large || content.label != nil
        let row = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
        return row {
            who
                // All the width the date leaves.
                .frame(maxWidth: .infinity, alignment: .leading)
            if !content.when.isEmpty {
                OnlyMeDated(nightId: route.kind == .mine ? route.nightId : nil) {
                    ChoiceCardView.MetaLine(line: content.when)
                        .font(FeedPostCard.metaFont).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                }
                .layoutPriority(1)
            }
        }
        .padding(.vertical, Theme.spaceXS)
    }

    /// "Sam with Jake and Maya", or a Pick's or a crowd favorite's label in its own ink.
    @ViewBuilder private var who: some View {
        if let label = content.label {
            ChoiceCardView.MetaLine(line: label)
                .font(FeedPostCard.bylineFont.weight(.semibold))
                .foregroundColor(labelInk)
        } else {
            HStack(spacing: 10) {
                if let face {
                    PastelFaceView(key: face.key, name: face.name, photoURL: face.photoURL, size: min(faceBase, 44))
                }
                personWords
                    .font(FeedPostCard.bylineFont)
                    .lineLimit(large ? nil : Self.mostLines)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 48)
        }
    }

    private var personWords: Text {
        let name = Text(content.who).fontWeight(.semibold).foregroundColor(Theme.text)
        guard let with = content.with else { return name }
        return name + Text(" \(with)").foregroundColor(Theme.textSecondary)
    }

    private var labelInk: Color {
        switch content.tone {
        case .pick: return Color(uiColor: ExploreInk.pickText(scheme == .dark))
        case .crowd: return Color(uiColor: ExploreInk.crowdText(scheme == .dark))
        case .person: return Theme.textSecondary
        }
    }

    /// "Dante → Bar Pisellino" in DM Mono 12.5.
    @ViewBuilder private var routeLine: some View {
        let line = FeedPostCard.routeText(content.stops, large: large)
        if !line.isEmpty {
            Text(line)
                .font(FeedPostCard.routeFont).foregroundColor(Theme.textSecondary)
                .lineLimit(large ? nil : Self.mostLines)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
    }
}

/// One place friends have been: their faces, its name, and who.
struct ExploreFriendPlaceRow: View {
    let place: ExploreFriendPlace
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    static let faceSize: CGFloat = 36
    /// The most faces in a row; the line says there are others.
    static let mostFaces = 3

    var body: some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
        Button(action: action) {
            row {
                faces
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name).font(Facelift.Fonts.card(19, relativeTo: .title3)).foregroundColor(Theme.text)
                    Text(place.line).font(Theme.body).foregroundColor(Theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "chevron.right").font(Theme.caption.weight(.semibold))
                        .foregroundColor(Theme.textSecondary)
                }
            }
            .padding(.horizontal, Theme.spaceXL).padding(.vertical, Theme.spaceMD)
            .frame(minHeight: Facelift.minTarget)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(place.name). \(place.line).")
        }
        .buttonStyle(.pressResponse)
        .accessibilityHint("Shows it on the map")
    }

    /// As wide for one face as for three, so the names line up.
    private var faces: some View {
        HStack(spacing: -12) {
            ForEach(place.friends.prefix(Self.mostFaces)) { friend in
                PastelFaceView(key: friend.id, name: friend.name, photoURL: friend.avatarURL, size: Self.faceSize, ring: 2)
            }
        }
        .frame(width: Self.faceSize * CGFloat(Self.mostFaces) - 12 * CGFloat(Self.mostFaces - 1), alignment: .leading)
    }
}

/// A suggested spot as a row: its kind, its name and its neighborhood. For an open neighborhood, and for
/// the list's places at the accessibility sizes.
struct ExploreSuggestionCard: View {
    let spot: ExploreSuggestion
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Facelift.Radius.tile, style: .continuous)
        Button(action: action) {
            HStack(spacing: Theme.spaceMD) {
                ExplorePlaceGlyph(type: spot.type, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(spot.place.name).font(ExploreView.nameFont).foregroundColor(Theme.text)
                    if let area = spot.place.area {
                        Text(area).font(ExploreView.smallFont).foregroundColor(Theme.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
            }
            .padding(Theme.spaceMD)
            .frame(minHeight: Facelift.minTarget)
            .background(Theme.surface, in: shape)
            .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.pressResponse)
        .accessibilityHint("Shows it on the map")
    }
}
