import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): what Explore shows, under "Plan a night". One row,
// "Plan a crawl", and a row for each crawl you host or are on. No tab, no feed card, no badge, and a
// crawl is never listed for anyone it isn't theirs: the link is the only way in (G10).

/// "Plan a crawl": the twin of `PlanMakeRow`.
struct CrawlMakeRow: View {
    var showsHosts = CrawlSwitch.isOn(.hosts)
    @State private var making = false

    var body: some View {
        Button {
            FaceliftHaptics.play(.open)
            making = true
        } label: {
            HStack(spacing: 12) {
                PlanBackdrop(look: .ember, stars: 14)
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundColor(.white))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .environment(\.colorScheme, .dark)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CrawlCopy.make).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                    Text(CrawlCopy.makeLine).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .weekCard(26)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("crawl.make")
        .fullScreenCover(isPresented: $making) {
            CrawlMakerView(model: .new(), showsHosts: showsHosts, onClose: { making = false })
        }
    }
}

/// One of your crawls: when, its name, whose it is and how many bars. Never how many people.
struct CrawlRow: View {
    let snapshot: CrawlSnapshot
    let action: () -> Void

    private var when: String { PlanInviteCopy.when(snapshot.plan.startsAt, calendar: snapshot.plan.calendar) }
    private var line: String { CrawlCopy.rowLine(snapshot) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(when).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(snapshot.plan.name).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    Text(line).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .weekCard(26)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([snapshot.plan.name, when, line].joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(CrawlCopy.rowHint)
    }
}

/// "Your crawls", then "Plan a crawl". With no crawls and nobody to make one, nothing at all.
struct CrawlExploreRows: View {
    let crawls: [CrawlSnapshot]
    /// The row that makes a crawl: only for someone who can save one.
    var canMake = true
    var showsHosts = CrawlSwitch.isOn(.hosts)
    let onOpen: (CrawlSnapshot) -> Void

    var body: some View {
        if !crawls.isEmpty || canMake {
            VStack(alignment: .leading, spacing: 0) {
                if !crawls.isEmpty {
                    WeekSectionHeader(kicker: CrawlCopy.sectionKicker, title: CrawlCopy.sectionTitle)
                }
                VStack(spacing: 10) {
                    ForEach(crawls) { crawl in
                        CrawlRow(snapshot: crawl) {
                            FaceliftHaptics.play(.open)
                            onOpen(crawl)
                        }
                    }
                    if canMake { CrawlMakeRow(showsHosts: showsHosts) }
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
    }
}
