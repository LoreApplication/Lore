import SwiftUI
import LoreCore

// Adding a night in three short screens (`LaunchFlags.nightInSteps`): where you went, who was there, its
// name. One question each. `LogNightView` holds the night and moves between them; these are the two pieces
// only they have. Everything else on them is the one page's own.

/// Which question is up.
enum LogNightStep: Int, CaseIterable {
    case places, people, name

    /// Where a night picked up again opens: the first question with no answer yet.
    static func firstUnfinished(stops: Int, asksPeople: Bool, hasPeople: Bool) -> LogNightStep {
        if stops == 0 { return .places }
        return asksPeople && !hasPeople ? .people : .name
    }
}

/// The night's date as one small pill, "Last night · dec 30". A tap swaps it for the choices.
struct LNNightPill: View {
    let date: String
    let now: Date
    var openedOn: String? = nil
    let action: () -> Void

    var body: some View {
        let night = LogNightDates.quick(now: now, calendar: .current, openedOn: openedOn).first { $0.date == date }
            ?? LogNightDates.other(date, now: now, calendar: .current)
        Button(action: { FaceliftHaptics.play(.open); action() }) {
            HStack(spacing: 7) {
                Text(night.label).ln(14, .semibold).foregroundColor(LN.text)
                Text(night.day).ln(11.5, .regular, .mono).foregroundColor(LN.text2)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundColor(LN.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(Capsule().fill(LN.card))
            .overlay(Capsule().stroke(LN.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityLabel(NightDate.accessibilityLabel)
        .accessibilityValue("\(night.spoken), \(formatDateLabelLong(date))")
        .accessibilityHint(NightDate.accessibilityHint)
        .accessibilityIdentifier("log.night")
    }
}

/// Who will see the night, in one quiet line. A tap switches Only me, as the switch on the one page does.
struct LNWhoSees: View {
    @Binding var onlyMe: Bool
    @ObservedObject private var account = MyAccountPrivacy.shared

    var body: some View {
        let words = NightAudience.logLine(onlyMe: onlyMe, isPrivateAccount: account.isPrivate)
        Button {
            FaceliftHaptics.answer(adds: !onlyMe)
            onlyMe.toggle()
        } label: {
            (Text(words + " ").foregroundColor(LN.text2) + Text(NightAudience.change).foregroundColor(LN.text).bold())
                .ln(13.5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(LNPressStyle(scale: 0.98))
        .accessibilityLabel(OnlyMeCopy.title)
        .accessibilityValue(onlyMe ? "On" : "Off")
        .accessibilityHint(words)
        .accessibilityIdentifier("night.onlyMe.switch")
        .task { await account.refresh() }
    }
}

#if DEBUG
// MARK: - Screenshots: each screen as it first looks, with nothing answered on it

struct LogStepShotScreen: View {
    /// `sky-…`: with the night on the sky over them. One place, a full night, and its name.
    static let screens = ["step-where", "step-who", "step-name", "sky-one", "sky-full", "sky-name"]
        .flatMap { ["lognight-\($0)", "lognight-\($0)-dark"] }

    static func memory(_ step: LogNightStep) -> LogNightMemory {
        var m = LogNightMemory()
        m.step = step
        return m
    }

    let name: String

    var body: some View {
        let full = name.contains("sky-full")
        let step: LogNightStep = name.contains("who") || full ? .people : name.contains("name") ? .name : .places
        var flow = LogNightShotScreen.flow(named: name.contains("sky-name"))
        if step == .places { flow.stops = name.contains("sky") ? Array(flow.stops.prefix(1)) : [] }
        if full || name.contains("sky-name") {
            // More than there's room for on the full one: four, then "+2".
            flow.person = full ? "Ava, Leo, Mia, Jo, Sam and Nia" : "Ava and Leo"
        }
        return LogNightView(flow: .constant(flow), auth: LogNightShotScreen.auth, onClose: {},
                            pastPlaces: LogNightShotScreen.pastPlaces, animatesIn: false, clock: LogNightShotScreen.clock,
                            memory: .constant(Self.memory(step)), whoFaces: LogNightShotScreen.faces)
            .background(LN.bg.ignoresSafeArea())
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }
}
#endif
