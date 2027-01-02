import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the one question a crawl can ask before you join.
// One line, "This crawl is 21 and over.", and two buttons. "I'm 21 or older" is kept as a time on
// the RSVP (`Crawl21Gate`): never a birthday, never an ID. "Not now" closes it, and nothing is
// kept or said.

struct Crawl21Sheet: View {
    let onConfirm: () -> Void
    let onNotNow: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(CrawlRSVPCopy.over21Title).lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.bottom, 22)
                    .accessibilityAddTraits(.isHeader)
                WeekType.row(typeSize, spacing: 10) {
                    WeekPill(title: CrawlRSVPCopy.notNow, height: 54, horizontal: 20, action: onNotNow)
                        .accessibilityIdentifier("crawl.21.notNow")
                    LNButton(title: CrawlRSVPCopy.over21Confirm, disabled: false, glow: false, action: onConfirm)
                        .accessibilityIdentifier("crawl.21.confirm")
                }
            }
            .padding(.horizontal, LN.edge).padding(.top, 30).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(typeSize.isAccessibilitySize ? [.medium, .large] : [.height(230), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}
