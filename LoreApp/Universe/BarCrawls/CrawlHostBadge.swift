import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the marks a bar gets. "Hosted by Juniper Room" on
// the crawl's page (a plan's own words, `PlanInviteCopy.hosted`), "Host" on that bar's stop, and
// "Partner" on the stop of a bar that has said yes. A bar that's only been asked gets no mark.
// There is nothing else to say about a bar: no deal, no price (G9).

/// "Hosted by Juniper Room", over the crawl's name.
struct CrawlHostBadge: View {
    let text: String

    static let peach = Color(red: 0xFB / 255, green: 0xC8 / 255, blue: 0x93 / 255)
    static let ink = Color(red: 0.16, green: 0.07, blue: 0.05)

    var body: some View {
        Text(text).font(WeekType.mono(14, medium: true)).foregroundColor(Self.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 13).padding(.vertical, 6)
            .background(Self.peach, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// "Host" or "Partner", beside a stop's name.
struct CrawlStopMark: View {
    let text: String

    var body: some View {
        Text(text).font(WeekType.mono(11.5, medium: true)).foregroundColor(CrawlHostBadge.ink)
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(CrawlHostBadge.peach, in: Capsule())
            .fixedSize()
    }
}
