import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the recap card. The crawl's name, the day, the
// bars numbered in order, how far it was on foot, who by first name, and the favorite, on the
// crawl's own sky. Every line is LoreCore's `CrawlRecapCardContent`.
//
// No score, no rank and no count of people on it. It's drawn at 360 by 640 points and rendered
// at three times that: a 1080 by 1920 image, shared through the existing `ShareSheet(items:)`.
// The recap's own share button: nothing is hung on a night page's Share.

struct CrawlRecapCardView: View {
    let card: CrawlRecapCardContent
    let look: PlanLook

    /// The card in points. Times `scale` it's 1080 by 1920.
    static let size = CGSize(width: 360, height: 640)
    static let scale: CGFloat = 3

    /// Eight bars need their rows closer together than three do.
    private var tight: Bool { card.stops.count > 5 }

    var body: some View {
        ZStack {
            PlanBackdrop(look: look)
            // The words sit on the sky: a little night behind them keeps them readable on any look.
            LinearGradient(colors: [Color.black.opacity(0.28), Color.black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text(card.kicker).font(WeekType.mono(13, medium: true)).foregroundColor(CrawlHostBadge.peach)
                    .lineLimit(1)
                Text(card.title)
                    .font(WeekType.serif(tight ? 30 : 36, .largeTitle)).tracking(-0.6).foregroundColor(WeekDark.text)
                    .lineLimit(3).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Text(card.day).font(WeekType.mono(14)).foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.top, 8)
                VStack(alignment: .leading, spacing: tight ? 7 : 12) {
                    ForEach(card.stops) { stop in
                        HStack(spacing: 11) {
                            CrawlPinView(number: stop.number, size: tight ? 24 : 28)
                            Text(stop.name).font(WeekType.sans(tight ? 16.5 : 19, .semibold)).foregroundColor(WeekDark.text)
                                .lineLimit(1)
                            if stop.isFavorite {
                                Image(systemName: "heart.fill").font(.system(size: tight ? 11 : 13, weight: .bold))
                                    .foregroundColor(CrawlHostBadge.peach)
                            }
                        }
                    }
                }
                .padding(.top, tight ? 18 : 26)
                Spacer(minLength: 12)
                VStack(alignment: .leading, spacing: 6) {
                    if let favorite = card.favorite {
                        Text(favorite).font(WeekType.sans(15.5, .semibold)).foregroundColor(CrawlHostBadge.peach).lineLimit(1)
                    }
                    if let who = card.who {
                        Text(CrawlRecapCopy.with(who)).font(WeekType.sans(15.5)).foregroundColor(WeekDark.text).lineLimit(2)
                    }
                    if let distance = card.distance {
                        Text(distance).font(WeekType.mono(13)).foregroundColor(WeekDark.body).lineLimit(1)
                    }
                }
                Text(card.mark).font(WeekType.serif(20, .title3)).foregroundColor(WeekDark.text)
                    .padding(.top, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 28).padding(.top, 52).padding(.bottom, 36)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        // An image is the same for everyone: its type doesn't follow the phone's text size, and it's night in light mode too.
        .environment(\.dynamicTypeSize, .large)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken)
    }

    /// The card as a 1080 by 1920 image. Nil when it couldn't be drawn.
    @MainActor
    static func render(_ card: CrawlRecapCardContent, look: PlanLook) -> UIImage? {
        let renderer = ImageRenderer(content: CrawlRecapCardView(card: card, look: look))
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        return renderer.uiImage
    }
}
