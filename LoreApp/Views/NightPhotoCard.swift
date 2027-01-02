import SwiftUI
import LoreCore

// The photo cards at the top of a profile's Nights tab (ProfileShelf.swift): the night's cover
// does the work, with its title in Gelasio and one quiet line over a dark fade at the foot. The
// #1, Lately and a lone Lately night are the same card at three shapes.

/// One night as a photo card. It grows with its text, so a long title or big text is never cut.
struct NightPhotoCard: View {
    enum Size {
        /// The #1: as tall as it is wide.
        case hero
        /// A card in Lately's row: 4 by 5.
        case tall
        /// A Lately card as wide as the page: 3 by 2.
        case wide

        /// Width over height, before the text asks for more.
        var ratio: CGFloat {
            switch self {
            case .hero: return 1
            case .tall: return 4.0 / 5.0
            case .wide: return 3.0 / 2.0
            }
        }

        var titleFont: Font {
            switch self {
            case .hero: return Facelift.Fonts.card(32, relativeTo: .largeTitle)
            case .tall, .wide: return Facelift.Fonts.card(21, relativeTo: .title3)
            }
        }

        var radius: CGFloat {
            self == .hero ? CGFloat(SpruceCard.radius) : Facelift.Radius.cardLarge
        }
    }

    let photoURL: String?
    let title: String
    let detail: String?
    let size: Size
    /// Just logged: the pastel edge, as on a night card.
    var fresh = false
    /// For the lock by the date of your own Only me night.
    var nightId: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            // The card's shape, and its least height.
            Color.clear.aspectRatio(size.ratio, contentMode: .fit)
            words
        }
        .frame(maxWidth: .infinity)
        .background { NightCoverArt(url: photoURL, seed: title) }
        .clipShape(shape)
        .overlay {
            if fresh {
                shape.strokeBorder(Facelift.Gradients.pastel, lineWidth: 2)
            } else {
                shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1)
            }
        }
        .contentShape(shape)
        .contentShape(.contextMenuPreview, shape)
    }

    /// The title and its line, on a fade that is as tall as they need.
    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.isEmpty ? "A night out" : title)
                .font(size.titleFont).foregroundColor(.white)
                // A row's cards stay one height; the big cards show the whole title.
                .lineLimit(size == .tall ? 4 : nil)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                OnlyMeDated(nightId: nightId, color: .white.opacity(0.85)) {
                    Text(typeSize.isAccessibilitySize ? ProfileShelf.stacked(detail) : detail)
                        .font(Facelift.Fonts.mono(12.5, relativeTo: .caption))
                        .foregroundColor(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, size == .hero ? 20 : Theme.spaceLG)
        .padding(.bottom, size == .hero ? 20 : Theme.spaceLG)
        // Room for the fade, and clear of the chip and ••• in the #1's top corners.
        .padding(.top, 72)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(stops: [.init(color: NightCoverArt.shade.opacity(0), location: 0),
                                   .init(color: NightCoverArt.shade.opacity(0.62), location: 0.45),
                                   .init(color: NightCoverArt.shade.opacity(0.88), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// The short night card (NightBriefCard.swift) in a profile's nights, as the feed draws it (Noah, Jan 1 2027: "the
/// nights should look the same when i'm scrolling in my profile too"); nothing moves by itself here. Its place in a chip on the photo, the
/// pastel edge when it was just logged, and under it what a profile's cards have always had there.
struct RankedNightCard<Footer: View>: View {
    let night: NightBrief
    let rank: Int
    var fresh = false
    let onOpen: () -> Void
    /// Laid out as in a night card (`nightCardPadding` in from the card's edges).
    @ViewBuilder let footer: () -> Footer
    /// The photo the full-screen photos open at. Nil: they're closed.
    @State private var photosAt: IdentifiableStr?

    init(night: NightBrief, rank: Int, fresh: Bool = false, onOpen: @escaping () -> Void,
         @ViewBuilder footer: @escaping () -> Footer) {
        self.night = night
        self.rank = rank
        self.fresh = fresh
        self.onOpen = onOpen
        self.footer = footer
    }

    var body: some View {
        NightBriefCard(night: night, onOpen: onOpen, onPhotos: LaunchFlags.bigFeedPhotos ? {
            FaceliftHaptics.play(.open)
            photosAt = IdentifiableStr(value: $0)
        } : nil, bigPhoto: LaunchFlags.bigFeedPhotos) {
            VStack(alignment: .leading, spacing: 0) { footer() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], nightCardPadding - CGFloat(SpruceCard.inset))
        }
        .fullScreenCover(item: $photosAt) { photo in
            PhotoPagerView(urls: night.photos, startIndex: night.photos.firstIndex(of: photo.value) ?? 0)
        }
        .overlay(alignment: .topLeading) {
            if rank > 0 {
                PhotoChip { Text("#\(rank)").monospacedDigit() }
                    // The chip covers part of the card, so it opens the night too.
                    .onTapGesture(perform: onOpen)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Rank \(rank)")
                    .padding(CGFloat(SpruceCard.inset + NightSkyV4Layout.cardPrintInset) + Theme.spaceSM)
            }
        }
        .overlay {
            if fresh {
                RoundedRectangle(cornerRadius: CGFloat(SpruceCard.radius), style: .continuous)
                    .strokeBorder(Facelift.Gradients.pastel, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension NightBrief {
    /// One of a friend's nights on their own profile: no name on it, since every night there is
    /// theirs, and no "their #4", since the card has its rank chip.
    init(onProfileOf post: FeedPost, showScore: Bool) {
        var unranked = post
        unranked.rankPosition = nil
        let chip = FeedPostCard.cardContent(unranked, showScore: showScore, photoCount: 0).chip
        self.init(id: post.id, title: post.title, person: post.person, nightDate: post.nightDate,
                  dateLabel: post.dateLabel, posted: post.when,
                  stops: post.stops.map {
                      NightBriefStop(name: $0.name, subtype: $0.subtype, minutes: $0.timeMinutes, area: $0.area,
                                     latitude: $0.latitude, longitude: $0.longitude)
                  },
                  photos: post.photosCoverFirst,
                  score: NightSkyV4Words.score(chip, isOwn: FeedPostCard.isOwn(post)))
    }
}

/// A night's cover filling its space, over a small night sky: what you see while the photo loads,
/// if it can't, and on a night with no photos. Never a grey box.
struct NightCoverArt: View {
    let url: String?
    /// The night's title, for a sky of its own.
    let seed: String

    static let shade = Color(hex: "0A0706")

    var body: some View {
        LNSkyArt(seed: seed, category: nil, showsIcon: false)
            .overlay {
                if let url, let link = URL(string: url) {
                    CachedImage(url: link) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            // A night photo link that ran out: the screen signs its photos again.
                            Color.clear.onAppear { SignedPhotoFailure.report(url) }
                        default:
                            Color.clear
                        }
                    }
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
