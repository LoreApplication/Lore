import SwiftUI
import LoreCore

/// "Out last night?" on the feed, and the invitation to log a first night: the guide's card, with one
/// button and an X. When it shows is LoreCore's `LogNightCard`.
struct LogNightCardView: View {
    let card: LogNightCard
    /// Opens the log. The sun's opening plays the haptics.
    let onLog: () -> Void
    let onClose: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(card.title)
                        .font(Facelift.Fonts.card(21, relativeTo: .title3)).foregroundColor(PermStyle.text)
                        .accessibilityAddTraits(.isHeader)
                    if let detail = card.detail {
                        Text(detail)
                            .font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                closeButton
            }
            logButton
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(PermStyle.card))
        .overlay(shape.strokeBorder(PermStyle.glassline))
        .accessibilityElement(children: .contain)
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
        // The glyph sits in the card's corner; the tap area reaches past it.
        .padding(.top, -12).padding(.trailing, -14)
        .accessibilityLabel(card.closeLabel)
        .accessibilityIdentifier("logCard.close")
    }

    private var logButton: some View {
        Button(action: onLog) {
            Text(card.action).font(.system(.subheadline, weight: .bold)).foregroundColor(PermStyle.ink)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(minWidth: 72, minHeight: 44)
                .background(Capsule().fill(PermStyle.gradient))
                .contentShape(Capsule())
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
