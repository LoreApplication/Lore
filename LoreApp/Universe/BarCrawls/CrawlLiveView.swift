import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the night itself, on a crawl's page. The status
// card, the route as a list with the stop the crawl is at lit, "I'm here" on that stop (then
// "You're here"), "Running late", and for the host, their own controls.
//
// "I'm here" is a tap. It reads no location and asks for no permission (G2): nothing in this
// folder imports CoreLocation (`CrawlCopyGuardTests`). Every word is LoreCore's `CrawlLiveContent`,
// which is made from what this viewer may see. It draws on the crawl page's night ground.

struct CrawlLiveView: View {
    let content: CrawlLiveContent
    /// The store is being asked: the buttons wait.
    var working = false
    /// Why the last tap didn't take.
    var problem: String?
    /// "Running late" starts with its two choices showing (a screenshot's).
    var lateOpen = false
    let onCheckIn: (String) -> Void
    let onLate: (CrawlLiveContent.Choice) -> Void
    let onHost: (CrawlHostControls.Tap) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CrawlLiveCopy.kicker).font(WeekType.mono(12.5)).foregroundColor(WeekDark.kicker)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            if let card = content.card { CrawlLiveCard(card: card) }
            if let host = content.host, !host.isEmpty {
                CrawlHostControls(host: host, working: working, onTap: onHost)
                    .padding(.top, 14)
            }
            if !content.rows.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(content.rows) { row in
                        CrawlLiveRow(row: row)
                        if row.canCheckIn, let title = content.checkIn {
                            checkIn(title, at: row.id)
                        }
                    }
                }
                .padding(.top, 18)
            }
            if let late = content.late {
                CrawlLateButton(late: late, working: working, startsOpen: lateOpen, onPick: onLate)
                    .padding(.top, 12)
            }
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The one button, under the bar it's for, and who'll see, before the first tap.
    private func checkIn(_ title: String, at stopId: String) -> some View {
        VStack(spacing: 0) {
            WeekCTA(title: title, systemImage: "hand.tap") { onCheckIn(stopId) }
                .disabled(working).opacity(working ? 0.7 : 1)
                .accessibilityLabel(content.checkInSpoken ?? title)
                .accessibilityIdentifier("crawl.live.here")
            if let whoSees = content.whoSees {
                Text(whoSees).scaledFont(size: 13.5).foregroundColor(WeekDark.kicker)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }
        }
        .padding(.top, 6).padding(.bottom, 14)
    }
}

/// One bar on the night's list: its number, its name, and "now", "on the way" or the time the plan
/// has for it. The viewer's own taps say "You're here" or "You were here"; nobody else's are on a row.
struct CrawlLiveRow: View {
    let row: CrawlLiveContent.Row
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CrawlPinView(number: row.number)
                .opacity(row.isDone ? 0.45 : 1)
                .overlay {
                    if row.isLit { Circle().strokeBorder(CrawlHostBadge.peach, lineWidth: 2).padding(-4) }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name).scaledFont(size: 17, weight: row.isLit ? .bold : .semibold)
                    .foregroundColor(row.isDone ? WeekDark.label : WeekDark.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                WeekType.row(typeSize, spacing: 10) {
                    if let detail = row.detail {
                        Text(detail).font(WeekType.mono(13.5, medium: row.isLit))
                            .foregroundColor(row.isLit ? CrawlHostBadge.peach : WeekDark.body)
                    }
                    if let mine = row.mine {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                            Text(mine).font(WeekType.mono(13.5))
                        }
                        .foregroundColor(row.isDone ? WeekDark.label : WeekDark.text)
                    }
                }
            }
            .padding(.top, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44, alignment: .top)
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}
