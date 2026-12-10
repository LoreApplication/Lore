import SwiftUI
import LoreCore

struct MorningDebriefView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var isPresented: Bool
    var detectedPlace: String? = nil
    var onEditNight: (String) -> Void
    var onStartNight: () -> Void

    private var recentNight: Evening? {
        let cal = Calendar.current
        let recentDates: Set<String> = [isoString(Date()),
                                        isoString(cal.date(byAdding: .day, value: -1, to: Date()) ?? Date())]
        return model.db.eveningRank
            .compactMap { model.db.evenings[$0] }
            .first { recentDates.contains($0.date) }
    }

    var body: some View {
        ZStack {
            Theme.background
                .ignoresSafeArea()
            // Scrolls, so at large text sizes the copy gets the height it needs instead of
            // being squeezed into the screen and cut off with "…".
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button(action: { isPresented = false }) {
                            Image(systemName: "xmark")
                                .font(Theme.body).fontWeight(.semibold)
                                .foregroundColor(Theme.textSecondary)
                                .frame(width: 36, height: 36)
                                .background(Theme.surface)
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Close")
                    }
                    .padding(.top, Theme.spaceSM)

                    greeting
                        .padding(.top, 20)

                    if let night = recentNight { recap(night) } else { prompt }
                }
                .padding(Theme.spaceXL)
            }
        }
    }

    /// What VoiceOver reads for the greeting, however it's laid out.
    static func greetingLabel(name: String) -> String {
        name.isEmpty ? "Good morning" : "Good morning, \(name)"
    }

    /// The greeting's font. At the accessibility sizes the display face is so large that even
    /// "Good morning," splits into one word per line, so it steps down to the title face there,
    /// which is still the largest text on the screen.
    static func greetingUsesTitleFont(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }
    private var greetingFont: Font {
        MorningDebriefView.greetingUsesTitleFont(at: typeSize) ? Theme.title : Theme.display
    }

    static let greetingFirstLine = "Good morning,"
    static let greetingShortFirstLine = "Morning,"

    private func twoLineGreeting(_ firstLine: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(firstLine)
                .fixedSize(horizontal: false, vertical: true)
            Text(name)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(greetingFont).foregroundColor(Theme.text)
        // One spoken label. `.combine` would join the two lines with its own ", ",
        // reading "Good morning,, maya_f".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MorningDebriefView.greetingLabel(name: name))
        .accessibilityAddTraits(.isHeader)
    }

    /// "Good morning, maya_f" on one line when it fits. Otherwise the name gets its own line,
    /// so a long name wraps by itself instead of cutting the greeting off.
    @ViewBuilder
    private var greeting: some View {
        let name = auth.currentUsername
        if name.isEmpty {
            ViewThatFits(in: .horizontal) {
                Text("Good morning")
                Text("Morning")
            }
            .font(greetingFont).foregroundColor(Theme.text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MorningDebriefView.greetingLabel(name: ""))
            .accessibilityAddTraits(.isHeader)
        } else {
            ViewThatFits(in: .horizontal) {
                Text("Good morning, \(name)")
                    .font(greetingFont).foregroundColor(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                twoLineGreeting(MorningDebriefView.greetingFirstLine, name: name)
                // At the largest sizes even "Good morning," is wider than the screen, which split
                // it one word per line; "Morning," keeps the greeting to two lines.
                twoLineGreeting(MorningDebriefView.greetingShortFirstLine, name: name)
            }
        }
    }

    @ViewBuilder
    private func recap(_ night: Evening) -> some View {
        let score = model.eveningScores[night.id]
        let showScore = model.nightScoresVisible
        let band = displayBand(bucket: model.db.eveningBucket[night.id], score: score, scoresVisible: showScore)
        let rank = model.db.eveningRank.firstIndex(of: night.id).map { $0 + 1 }
        Text("Here's last night.")
            .font(Theme.body).foregroundColor(Theme.textSecondary).padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(night.title).font(Theme.title).foregroundColor(Theme.text)
                Spacer()
                // Until night scores unlock, show the night's rank instead of its number.
                Text(showScore ? (score != nil ? String(format: "%.1f", score!) : "—")
                               : (rank != nil ? "#\(rank!)" : "—"))
                    .font(Theme.score).foregroundColor(Theme.text)
            }
            (withLine(night.person) == nil
                ? Text(band.label).foregroundColor(Theme.textSecondary)
                : Text("with ").foregroundColor(Theme.textSecondary) +
                  Text(night.person).foregroundColor(Theme.text).fontWeight(.semibold) +
                  Text(" · \(band.label)").foregroundColor(Theme.textSecondary))
                .font(Theme.caption)
            if !night.stopIds.isEmpty {
                Text(night.stopIds.compactMap { model.db.items[$0]?.name }.joined(separator: "  →  "))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    // Two lines at standard sizes; the whole route at accessibility sizes.
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .padding(18).background(Theme.surface).cornerRadius(Theme.radiusLG).padding(.top, Theme.spaceXL)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onEditNight(night.id) }) {
                Text("Add or edit details")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Theme.accent).cornerRadius(Theme.radiusLG)
            }
            Button(action: { isPresented = false }) {
                Text("Looks good")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(.top, Theme.spaceXL)
    }

    @ViewBuilder
    private var prompt: some View {
        Text(detectedPlace != nil ? "Looks like you were at \(detectedPlace!)." : "Did you go out last night?")
            .font(Theme.body).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Image(systemName: "moon.stars.fill").font(Theme.display).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            Text("Log it before the details fade.")
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceXL).background(Theme.surface).cornerRadius(Theme.radiusLG).padding(.top, Theme.spaceXL)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onStartNight() }) {
                Text("Log last night")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Theme.accent).cornerRadius(Theme.radiusLG)
            }
            Button(action: { isPresented = false }) {
                Text("Nothing to log")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(.top, Theme.spaceXL)
    }
}
