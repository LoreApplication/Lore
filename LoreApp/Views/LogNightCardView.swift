import SwiftUI
import LoreCore

/// "Out last night?" on the feed, and the invitation to log a first night: one slim row, with one
/// button and an X, so the feed's nights stay the main thing. When it shows is LoreCore's `LogNightCard`.
struct LogNightCardView: View {
    let card: LogNightCard
    /// Opens the log. The sun's opening plays the haptics.
    let onLog: () -> Void
    let onClose: () -> Void
    /// The plan you had for that night: its name is the line, instead of the date. (Set by screenshots.)
    var planName: String?
    @ObservedObject private var plans = WeekPlans.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    private var plan: String? {
        if let planName { return planName }
        guard case .lastNight(let night) = card else { return nil }
        return AddFlowView.lastNightsPlan(for: night, plans: plans.sent)?.title
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize { stacked } else {
                // On a narrow phone the button goes under the words rather than squeezing them.
                ViewThatFits(in: .horizontal) { row; stacked }
            }
        }
        .padding(.leading, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(PermStyle.card))
        .overlay(shape.strokeBorder(PermStyle.glassline))
        .accessibilityElement(children: .contain)
    }

    private var row: some View {
        HStack(spacing: 0) {
            moon
            words.fixedSize().padding(.leading, 12)
            Spacer(minLength: 10)
            logButton
            closeButton
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                if !typeSize.isAccessibilitySize { moon }
                words.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                closeButton
            }
            logButton
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(card.title)
                .font(Facelift.Fonts.card(17, relativeTo: .headline)).foregroundColor(PermStyle.text)
                .accessibilityAddTraits(.isHeader)
            if let line = plan ?? card.detail ?? card.nightLine {
                Text(line)
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text2)
            }
        }
    }

    /// A small piece of night sky, the same in light and dark, like the night cards below it.
    private var moon: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.08, blue: 0.20), Color(red: 0.24, green: 0.14, blue: 0.27)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                Image(systemName: "moon.stars.fill").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(PermStyle.gradient)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
    }

    private var closeButton: some View {
        Button {
            FaceliftHaptics.play(.chip)
            onClose()
        } label: {
            Image(systemName: "xmark").font(.system(.footnote, weight: .semibold)).foregroundColor(PermStyle.text2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.92))
        .accessibilityLabel(card.closeLabel)
        .accessibilityIdentifier("logCard.close")
    }

    private var logButton: some View {
        Button(action: onLog) {
            Text(card.action).font(.system(.subheadline, weight: .bold)).foregroundColor(PermStyle.ink)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Capsule().fill(PermStyle.gradient))
                // The pill is slimmer than its 44-point tap area.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.95))
        .accessibilityIdentifier("logCard.log")
    }
}

/// What the card remembers on this phone, per account.
struct LogNightCardStore {
    var defaults: UserDefaults = .standard
    var userId: String? = SupabaseAPI.shared.userId

    private func key(_ name: String) -> String? {
        guard let userId, !userId.isEmpty else { return nil }
        return "lore.logNightCard.\(name).\(userId.lowercased())"
    }

    private func read(_ name: String) -> String? { key(name).flatMap { defaults.string(forKey: $0) } }
    private func write(_ name: String, _ value: String) {
        if let key = key(name) { defaults.set(value, forKey: key) }
    }

    /// The last night it won't ask about: closed, or a friend already built it with you on it.
    var skippedNight: String? { read("skippedNight") }
    func skip(_ night: String) { write("skippedNight", night) }

    /// The day the invitation was closed.
    var invitationClosedOn: String? { read("invitationClosedOn") }
    func closeInvitation(on day: String) { write("invitationClosedOn", day) }
}
