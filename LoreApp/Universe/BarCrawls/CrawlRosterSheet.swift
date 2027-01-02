import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the host's list. Asked, Going and Waitlist, as
// names and faces, with no totals in the headers (G1). Someone who asked gets "Yes" or "Not this
// time"; anyone but the host can be taken off, with the plan's own quiet line.
//
// It draws LoreCore's `CrawlRosterContent`, which only puts into words what the snapshot holds. On
// a bar's crawl whoever set it up is shown what the bar is shown: the friends they follow by name,
// and the number. Never who asked, never who's waiting. That reading is one value,
// `CrawlVisibility.organizerOfABarsCrawlSees`, and this sheet doesn't decide it.

struct CrawlRosterSheet: View {
    let content: CrawlRosterContent
    /// The store is being asked: the buttons wait.
    var working = false
    /// Why the last change didn't take. Here: the page's own line is behind this sheet.
    var problem: String?
    let onYes: (CrawlPerson) -> Void
    let onNotThisTime: (CrawlPerson) -> Void
    let onTakeOff: (CrawlPerson) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: CrawlRSVPCopy.rosterKicker, title: content.title)
                if let headcount = content.headcount {
                    Text(headcount).scaledFont(size: 17, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6)
                        .accessibilityIdentifier("crawl.roster.headcount")
                }
                if let privacy = content.privacy {
                    fine(privacy).padding(.top, 4).padding(.bottom, 8)
                }
                ForEach(content.groups) { group in
                    if !group.rows.isEmpty {
                        Text(group.title).lnMono(12).foregroundColor(LN.text2)
                            .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row in
                            self.row(row)
                        }
                    }
                }
                if let empty = content.empty {
                    Text(empty).scaledFont(size: 15).foregroundColor(LN.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.top, 8)
                }
                if let problem {
                    Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.top, 12)
                }
                if let line = content.fine {
                    fine(line).padding(.top, 14)
                }
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }

    private func fine(_ text: String) -> some View {
        Text(text).scaledFont(size: 13.5).foregroundColor(LN.text2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }

    /// A face and a name. Someone who asked has their two answers on a line of their own, so a
    /// long name never squeezes them.
    private func row(_ row: CrawlRosterContent.Row) -> some View {
        let person = row.person
        return VStack(alignment: .leading, spacing: 8) {
            WeekType.row(typeSize, spacing: 12) {
                HStack(spacing: 12) {
                    MatteFace(id: person.id, name: person.name, photoURL: person.avatarURL.flatMap { URL(string: $0) }, size: 40, ring: false)
                        .accessibilityHidden(true)
                    Text(person.name).scaledFont(size: 16, weight: .semibold).foregroundColor(LN.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if row.canTakeOff, !row.canAnswer { takeOff(person) }
            }
            if row.canAnswer {
                WeekType.row(typeSize, spacing: 8) {
                    WeekPill(title: CrawlRSVPCopy.yes, gradient: true, horizontal: 20) { onYes(person) }
                        .accessibilityLabel(CrawlRSVPCopy.yesLabel(person.firstName))
                        .accessibilityIdentifier("crawl.roster.yes")
                    WeekPill(title: CrawlRSVPCopy.notThisTime, fill: LN.fill, ink: LN.text) { onNotThisTime(person) }
                        .accessibilityLabel(CrawlRSVPCopy.notThisTimeLabel(person.firstName))
                        .accessibilityIdentifier("crawl.roster.notThisTime")
                    if row.canTakeOff {
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        takeOff(person)
                    }
                }
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : 52)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 8)
        .disabled(working).opacity(working ? 0.7 : 1)
    }

    private func takeOff(_ person: CrawlPerson) -> some View {
        WeekPill(title: CrawlRSVPCopy.takeOff, fill: LN.fill, ink: LN.text) { onTakeOff(person) }
            .accessibilityLabel(CrawlRSVPCopy.takeOffLabel(person.firstName))
            .accessibilityIdentifier("crawl.roster.takeOff")
    }
}
