import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the night's status card. "Stop 2 of 4", the bar,
// "next Employees Only, 10:30 PM · 6 min walk", and who's here by first name.
//
// The status is the crawl's, never a person's (G2): it moves when the host taps, or by the plan's
// own times. Who's here is the people who tapped "I'm here", as far as this viewer may see them:
// first names, "and others" past three, never a count. Every word is LoreCore's `CrawlLiveContent`.

struct CrawlLiveCard: View {
    let card: CrawlLiveContent.Card

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(card.kicker).font(WeekType.mono(13.5, medium: true)).foregroundColor(CrawlHostBadge.peach)
                .fixedSize(horizontal: false, vertical: true)
            Text(card.title)
                .font(WeekType.serif(32, .title)).tracking(-0.5).foregroundColor(WeekDark.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let line = card.line {
                Text(line).font(WeekType.mono(14)).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            if let here = card.here {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundColor(CrawlHostBadge.peach)
                    Text(here).scaledFont(size: 15.5, weight: .semibold).foregroundColor(WeekDark.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14)
            }
            // Each in the words of whoever said it: "Sam will meet you at Employees Only."
            ForEach(card.late, id: \.self) { line in
                Text(line).scaledFont(size: 15).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, card.here == nil && line == card.late.first ? 14 : 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken)
        .accessibilityIdentifier("crawl.live.card")
    }
}
