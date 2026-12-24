import SwiftUI
import LoreCore

// Explore's pieces (Noah, Dec 23 2026): one friend's night at a time, big; the places your friends go;
// and one quiet row of suggested spots.

/// The face beside a name on a night's card, here and on the feed's (`NightBriefCard`).
struct NightCardFace {
    let key: String
    let name: String
    var photoURL: String? = nil
}

/// A night's picture: its photo, over its own night sky, so with no photo, offline or while one loads
/// there is always something to look at. Fills the frame it's given.
struct ExploreNightPicture: View {
    let route: ExploreRoute
    @ObservedObject private var index = ExplorePhotoIndex.shared

    /// Where the moon hangs: clear of the words at the foot of the card.
    private static let moon = NightSkySlot(x: 0.62, y: 52, xIsFraction: true)

    /// The sky over the night's last stop. Nil when its date can't be read.
    static func moment(of route: ExploreRoute) -> NightSkyMoment? {
        NightSkyV4Words.moment(nightDate: route.nightDate, stops: route.stops.map {
            (name: $0.name, minutes: $0.timeMinutes, latitude: Optional($0.coordinate.latitude),
             longitude: Optional($0.coordinate.longitude))
        })
    }

    var body: some View {
        sky
            .overlay {
                if let link = index.cover(nightId: route.nightId), let url = URL(string: link) {
                    AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            // A link that ran out: Explore signs its photos again.
                            Color.clear.onAppear { SignedPhotoFailure.report(link) }
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    @ViewBuilder private var sky: some View {
        if let moment = Self.moment(of: route) {
            NightSkyView(sky: NightSkyCache.sky(moment), slot: Self.moon)
        } else {
            NightCoverSky()
        }
    }
}

/// One friend's night, nearly the panel's width: the picture is the whole card, with whose night it
/// was, who with, when, its name and where it went on a dark fade at its foot.
struct ExploreNightCard: View {
    let route: ExploreRoute
    let now: Date
    let height: CGFloat
    /// False under "last night", which says it already (`ExploreLatest.cardsSayWhen`).
    var saysWhen = true

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var faceBase: CGFloat = 32

    private var large: Bool { typeSize.isAccessibilitySize }

    /// How dark the fade is behind the top of the words, and at the card's foot: enough for the
    /// words on a white photo.
    static let shadeTop = 0.68
    static let shadeFoot = 0.84
    private static let shadeInk = skyInk(NightSkyInk.textShadow)
    /// The fade's run-in above the words.
    private static let runIn: CGFloat = 56

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous)
        words
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.spaceLG)
            .padding(.top, Self.runIn)
            .background { fade }
            .frame(minHeight: height, maxHeight: large ? .infinity : height, alignment: .bottom)
            .background { ExploreNightPicture(route: route) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ExploreNightWords.spoken(route, now: now))
    }

    private var fade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Self.shadeInk.opacity(0), Self.shadeInk.opacity(Self.shadeTop)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Self.runIn)
            LinearGradient(colors: [Self.shadeInk.opacity(Self.shadeTop), Self.shadeInk.opacity(Self.shadeFoot)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            whoAndWhen
            Text(route.title)
                .font(Facelift.Fonts.serif(26, relativeTo: .title))
                .foregroundColor(skyInk(NightSkyInk.title))
                .lineLimit(large ? nil : 2)
                .minimumScaleFactor(0.85)
            Text(FeedPostCard.routeText(route.stopNames, large: large))
                .font(Facelift.Fonts.mono(13, relativeTo: .footnote))
                .foregroundColor(skyInk(NightSkyInk.route))
                .lineLimit(large ? nil : 1)
        }
        .multilineTextAlignment(.leading)
    }

    private var whoAndWhen: some View {
        let row = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
        return row {
            HStack(spacing: Theme.spaceSM) {
                PastelFaceView(key: route.ownerId ?? route.id, name: ExploreNightWords.owner(route),
                               photoURL: route.ownerAvatarURL, size: min(faceBase, 48))
                who
                    .font(Theme.body)
                    .lineLimit(large ? nil : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if saysWhen, let when = exploreCardWhen(nightDate: route.nightDate, now: now) {
                Text(when)
                    .font(Facelift.Fonts.mono(13, relativeTo: .footnote))
                    .foregroundColor(skyInk(NightSkyInk.route))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
    }

    private var who: Text {
        let name = Text(ExploreNightWords.owner(route)).fontWeight(.semibold).foregroundColor(skyInk(NightSkyInk.title))
        guard let with = route.withLine else { return name }
        return name + Text(" with \(with)").foregroundColor(skyInk(NightSkyInk.route))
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

/// A suggested spot: its kind, its name and its neighborhood. No picture, so it stays quieter than a
/// friend's night.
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
