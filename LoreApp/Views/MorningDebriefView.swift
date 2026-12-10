import SwiftUI
import LoreCore

struct MorningDebriefView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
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

                Text("Good morning\(auth.currentUsername.isEmpty ? "" : ", \(auth.currentUsername)")")
                    .font(Theme.display)
                    .foregroundColor(Theme.text)
                    .padding(.top, 20)

                if let night = recentNight { recap(night) } else { prompt }
                Spacer()
            }
            .padding(Theme.spaceXL)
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
                    .font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(2)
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
            .font(Theme.body).foregroundColor(Theme.textSecondary).padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Image(systemName: "moon.stars.fill").font(Theme.display).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            Text("Log it before the details fade.")
                .font(Theme.title).foregroundColor(Theme.text)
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
