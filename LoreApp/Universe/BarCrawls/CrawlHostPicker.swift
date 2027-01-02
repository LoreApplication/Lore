import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): who hosts the crawl. "You", or a bar you speak for
// (`CrawlHostRules`). Behind the hosts flag, and not shown at all to someone with no bar to pick:
// then the host is them. A bar that hosts is a stop on the route, and its crawl is joined from the
// link, since a bar never sees who asks.

struct CrawlHostPicker: View {
    let choices: [CrawlHost]
    let picked: CrawlHost
    let onPick: (CrawlHost) -> Void
    let onDone: () -> Void

    @State private var chosen: CrawlHost?

    private var current: CrawlHost { chosen ?? picked }

    private func name(_ host: CrawlHost) -> String {
        host.venue?.name ?? CrawlCopy.hostYou
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LNSheetHeader(kicker: CrawlCopy.hostKicker, title: CrawlCopy.hostTitle)
                VStack(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, host in
                        let isPicked = host == current
                        Button {
                            chosen = host
                            onPick(host)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name(host)).scaledFont(size: 17, weight: .semibold).foregroundColor(LN.text)
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    if let area = host.venue?.area {
                                        Text(area).scaledFont(size: 13.5).foregroundColor(LN.text2)
                                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22, weight: .regular))
                                    .foregroundColor(isPicked ? LN.text : LN.text2)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .frame(minHeight: 60)
                            .background(LN.fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(WeekPressStyle(scale: 0.985))
                        .accessibilityAddTraits(isPicked ? .isSelected : [])
                    }
                }
                Text(CrawlCopy.hostBarLine).scaledFont(size: 13.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 10)
                LNButton(title: CrawlCopy.done, disabled: false, glow: false, action: onDone)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}
