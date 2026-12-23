import SwiftUI
import LoreCore

// Explore's night card.
//
// Top to bottom: the cover (4:3, inset 6 pt, the score or Top 10 chip at its top left and the
// photo count at its top right), the title in Gelasio, who it was and when, then the route in
// mono. What it says comes from LoreCore's `NightCardContent`, built from a feed post or from an
// Explore route, so the words, the chip and the hierarchy can't drift apart.
//
// The feed drew its nights with it too until Dec 23 2026; it has its own short card now
// (`NightBriefCard`), and this one is Explore's, unchanged.

/// What the cover draws.
enum NightCardCover {
    /// A night photo the feed already loaded and signed.
    case photo(String)
    /// An Explore route: its own photo, else a picture of its first place, else the soft
    /// placeholder (`ExploreNightPhoto`).
    case route(ExploreRoute)
    /// No cover: the card starts at its title.
    case none

    var isShown: Bool {
        if case .none = self { return false }
        return true
    }
}

/// The face beside the name.
struct NightCardFace {
    let key: String
    let name: String
    var photoURL: String? = nil
}

struct SharedNightCard<Footer: View>: View {
    let content: NightCardContent
    let cover: NightCardCover
    let face: NightCardFace?
    /// Who a tap on the name opens. Nil where the whole card is already a button.
    let ownerRef: FriendRef?
    /// Explore's rows keep a title to two lines so a row's cards stay close in height.
    let titleLines: Int?
    /// Room under the route when there's no footer.
    let bottomRoom: CGFloat
    /// A tap on the cover (Feed: the night's photos full screen).
    let onCover: (() -> Void)?
    let footer: () -> Footer

    init(content: NightCardContent, cover: NightCardCover = .none, face: NightCardFace? = nil,
         ownerRef: FriendRef? = nil, titleLines: Int? = nil, bottomRoom: CGFloat = 0,
         onCover: (() -> Void)? = nil, @ViewBuilder footer: @escaping () -> Footer) {
        self.content = content
        self.cover = cover
        self.face = face
        self.ownerRef = ownerRef
        self.titleLines = titleLines
        self.bottomRoom = bottomRoom
        self.onCover = onCover
        self.footer = footer
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    /// Grows with the name beside it, up to 44 pt.
    @ScaledMetric(relativeTo: .body) private var faceBase: CGFloat = 28
    /// A finger is down on the cover: the cover and its chips dip together.
    @State private var coverPressed = false

    private var large: Bool { typeSize.isAccessibilitySize }
    private var textInset: CGFloat { CGFloat(SpruceCard.textInset) }
    private var coverShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CGFloat(SpruceCard.coverRadius), style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            classicFront
            routeBlock
            footer()
        }
        .padding(.bottom, bottomRoom)
        .padding(CGFloat(SpruceCard.inset))
        .spruceNightCard()
    }

    /// The card's top: the cover, the title, who and when.
    @ViewBuilder private var classicFront: some View {
        coverBlock
        titleBlock
            .padding(.top, cover.isShown ? Theme.spaceMD : Theme.spaceLG)
            .padding(.horizontal, textInset)
        whoBlock
            .padding(.horizontal, textInset)
    }

    // MARK: The cover

    /// The chips sit over the button (so VoiceOver and taps are as before), and the whole stack
    /// dips under a finger together, so the photo never slides out from under them (the motion
    /// pass). Where the whole card is the button (Explore), the card's own style does the dip.
    @ViewBuilder private var coverBlock: some View {
        if cover.isShown {
            coverButton
                .overlay(alignment: .topLeading) { coverChip.padding(12).allowsHitTesting(false) }
                .overlay(alignment: .topTrailing) {
                    FeedPhotoCountChip(count: content.photoCount).padding(12).allowsHitTesting(false)
                }
                .pressDip(while: coverPressed)
                .onDisappear { coverPressed = false }
        }
    }

    @ViewBuilder private var coverButton: some View {
        if let onCover {
            Button(action: onCover) { coverPicture }
                .buttonStyle(PressReportingStyle(pressed: $coverPressed))
                .accessibilityLabel(content.photoCount == 1 ? "Photo" : "Photos, \(content.photoCount)")
                .accessibilityHint("Opens the photos")
        } else {
            coverPicture
        }
    }

    /// The picture big, with a soft shade at its top and bottom so the chips read on any photo.
    private var coverPicture: some View {
        Color.clear
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay(coverImage)
            .overlay(FeedPostCard.coverShade)
            .clipShape(coverShape)
            .contentShape(coverShape)
    }

    @ViewBuilder private var coverImage: some View {
        switch cover {
        case .photo(let url): ProfilePhoto(url: url)
        case .route(let route): ExploreNightPhoto(route: route)
        case .none: EmptyView()
        }
    }

    /// "#4 · 8.9" on a friend's Top 10 night, else the score alone; nothing for a Pick.
    @ViewBuilder private var coverChip: some View {
        switch content.chip {
        case .topTen(let position, let score):
            FeedTopTenChip(position: position, score: score)
        case .score(let text, let visible):
            FeedRankChip(rank: nil, scoreText: text, scoresVisible: visible)
        case .none:
            EmptyView()
        }
    }

    // MARK: The title

    /// Gelasio SemiBold: 22 pt under a cover, whose chip carries the score; 20 pt with the score
    /// beside it on a card with no cover. At accessibility sizes the score goes under the title,
    /// so the title keeps the card's width.
    private var titleBlock: some View {
        let row = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.spaceLG))
        return row {
            titleText
            if !cover.isShown { inlineChip }
        }
    }

    private var titleText: some View {
        Text(content.title)
            .font(cover.isShown ? FeedPostCard.titleFont : FeedPostCard.titleFontNoCover)
            .foregroundColor(Theme.text)
            .lineLimit(titleLines)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var inlineChip: some View {
        switch content.chip {
        case .topTen(let position, let score):
            FeedTopTenChip(position: position, score: score)
        case .score(let text, let visible):
            Text(text)
                .font(visible ? FeedPostCard.scoreFont : Theme.meta)
                .foregroundColor(visible ? Theme.text : Theme.textSecondary)
                .lineLimit(1).fixedSize()
                .accessibilityLabel(content.chipSpoken ?? text)
        case .none:
            EmptyView()
        }
    }

    // MARK: Who and when

    /// The face and the name, with when it happened at the row's end. At accessibility sizes
    /// the date goes under the name, so the name keeps the card's width; a Pick's or a crowd
    /// route's label is a whole line, so what follows it always goes under it.
    private var whoBlock: some View {
        let stacked = large || content.label != nil
        let row = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
        return row {
            whoLink
                // All the width the date leaves.
                .frame(maxWidth: .infinity, alignment: .leading)
            whenLine
        }
        .padding(.vertical, Theme.spaceXS)
    }

    @ViewBuilder private var whoLink: some View {
        if let ownerRef {
            ProfileLink(ref: ownerRef) { whoLabel }
        } else {
            whoLabel
        }
    }

    private var whoLabel: some View {
        HStack(spacing: 10) {
            faceView
            whoWords
        }
        // A 48 pt row for the face and its tap area; a label with no face needs no more than
        // its own line.
        .frame(minHeight: content.label == nil ? 48 : nil)
    }

    @ViewBuilder private var faceView: some View {
        if let face, content.tone == .person {
            PastelFaceView(key: face.key, name: face.name, photoURL: face.photoURL,
                           size: min(faceBase * 32 / 28, 44))
        }
    }

    /// "maya with Jake and Sam", or a Pick's or a crowd route's label in its own ink.
    @ViewBuilder private var whoWords: some View {
        if let label = content.label {
            ChoiceCardView.MetaLine(line: label)
                .font(FeedPostCard.bylineFont.weight(.semibold))
                .foregroundColor(labelInk)
        } else {
            personWords
                .font(FeedPostCard.bylineFont)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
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

    /// "Dec 19, 2025 · 10h" or "Last night". It wraps between its parts and VoiceOver reads it
    /// without the dots.
    @ViewBuilder private var whenLine: some View {
        if !content.when.isEmpty {
            ChoiceCardView.MetaLine(line: content.when)
                .font(FeedPostCard.metaFont).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(large || content.label != nil ? .leading : .trailing)
                .layoutPriority(1)
        }
    }

    // MARK: The route

    /// "Dante → Bar Pisellino" in DM Mono 12.5.
    @ViewBuilder private var routeBlock: some View {
        let route = FeedPostCard.routeText(content.stops, large: large)
        if !route.isEmpty {
            Text(route)
                .font(FeedPostCard.routeFont).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
                .padding(.horizontal, textInset)
        }
    }
}

extension SharedNightCard where Footer == EmptyView {
    /// The card with nothing under its route (Explore).
    init(content: NightCardContent, cover: NightCardCover = .none, face: NightCardFace? = nil,
         titleLines: Int? = nil, bottomRoom: CGFloat = 12) {
        self.init(content: content, cover: cover, face: face, ownerRef: nil, titleLines: titleLines,
                  bottomRoom: bottomRoom, onCover: nil, footer: { EmptyView() })
    }
}
