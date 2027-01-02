import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): one stop of the crawl being made. Its time, "Partner
// bar" on or off, and taking it off. A time set here is kept whatever the walks turn out to be.
//
// "Partner bar" is there only when the hosts flag is on and the stop is a bar Lore knows
// (`CrawlHostRules.partnerVenue`): naming a bar a partner asks it, and it says "Partner" on the
// crawl's page only once the bar has said yes. There's nothing else to set: no deal, no price (G9).

struct CrawlStopSheet: View {
    /// Where the stop stands with a partner bar.
    enum Partner: Equatable {
        /// A bar Lore knows is here, and hasn't been asked.
        case off
        case asked
        case confirmed

        /// Nil when there's no bar to name here: the switch isn't shown.
        init?(stop: CrawlDraft.Stop, venue: CrawlVenue?) {
            switch stop.partner?.status {
            case .confirmed: self = .confirmed
            case .asked: self = .asked
            case nil:
                guard venue != nil else { return nil }
                self = .off
            }
        }

        var isOn: Bool { self != .off }

        var line: String {
            switch self {
            case .off: return CrawlCopy.partnerLine
            case .asked: return CrawlCopy.partnerAsked
            case .confirmed: return CrawlCopy.partnerConfirmed
            }
        }
    }

    let line: CrawlPageContent.StopLine
    let arrivesAt: Date
    /// The first bar's time is when the crawl starts: the whole night moves with it.
    let isFirst: Bool
    let calendar: Calendar
    /// Nil: no "Partner bar" switch.
    var partner: Partner?
    let onTime: (Date) -> Void
    let onPartner: (Bool) -> Void
    let onRemove: () -> Void
    let onDone: () -> Void

    @State private var time: Date?
    @State private var partnerOn: Bool?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shownPartner: Partner? {
        guard let partner else { return nil }
        guard let partnerOn else { return partner }
        // Turned on just now: asked. Turned off: nothing's been asked.
        return partnerOn ? (partner == .off ? .asked : partner) : .off
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LNSheetHeader(kicker: isFirst ? CrawlCopy.startKicker : CrawlCopy.arriveKicker, title: line.name)
                DatePicker("Time", selection: Binding(get: { time ?? arrivesAt }, set: { time = $0; onTime($0) }),
                           displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden()
                    .frame(maxWidth: .infinity)
                    // The crawl's own time zone, wherever the phone is.
                    .environment(\.timeZone, calendar.timeZone)
                    .environment(\.calendar, calendar)
                if let shown = shownPartner {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: Binding(get: { shown.isOn }, set: { partnerOn = $0; onPartner($0) })) {
                            Text(CrawlCopy.partnerBar).scaledFont(size: 16, weight: .semibold).foregroundColor(LN.text)
                        }
                        .tint(Theme.accent)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("crawl.stop.partner")
                        Text(shown.line).scaledFont(size: 13.5).foregroundColor(LN.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 6).padding(.bottom, 10)
                }
                WeekType.row(typeSize, spacing: 10) {
                    WeekPill(title: CrawlCopy.takeOff, height: 54, horizontal: 20, action: onRemove)
                    LNButton(title: CrawlCopy.done, disabled: false, glow: false, action: onDone)
                }
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents(partner == nil ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}
