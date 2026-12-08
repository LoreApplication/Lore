import SwiftUI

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
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Theme.textSecondary)
                            .frame(width: 36, height: 36)
                            .background(Theme.surface)
                            .clipShape(Circle())
                    }
                }
                .padding(.top, Theme.spaceSM)

                Text("Good morning\(auth.currentUsername.isEmpty ? "" : ", \(auth.currentUsername)")")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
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
        let band = bandForScore(score)
        Text("Here's last night.")
            .font(.system(size: 15)).foregroundColor(Theme.textSecondary).padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(night.title).font(.system(size: 24, weight: .semibold, design: .serif)).foregroundColor(Theme.text)
                Spacer()
                Text(score != nil ? String(format: "%.1f", score!) : "—")
                    .font(.system(size: 34, weight: .semibold, design: .serif)).foregroundColor(Theme.text)
            }
            (Text("with ").foregroundColor(Theme.textSecondary) +
             Text(night.person).foregroundColor(Theme.text).fontWeight(.semibold) +
             Text(" · \(band.label)").foregroundColor(Theme.textSecondary))
                .font(.system(size: 13))
            if !night.stopIds.isEmpty {
                Text(night.stopIds.compactMap { model.db.items[$0]?.name }.joined(separator: "  →  "))
                    .font(.system(size: 12.5)).foregroundColor(Theme.textSecondary).lineLimit(2)
            }
        }
        .padding(18).background(Theme.surface).cornerRadius(Theme.radiusLG).padding(.top, Theme.spaceXL)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onEditNight(night.id) }) {
                Text("Add or edit details")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Theme.accent).cornerRadius(Theme.radiusLG)
            }
            Button(action: { isPresented = false }) {
                Text("Looks good")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(.top, Theme.spaceXL)
    }

    @ViewBuilder
    private var prompt: some View {
        Text(detectedPlace != nil ? "Looks like you were at \(detectedPlace!)." : "Did you go out last night?")
            .font(.system(size: 15)).foregroundColor(Theme.textSecondary).padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Image(systemName: "moon.stars.fill").font(.system(size: 34)).foregroundColor(Theme.textSecondary)
            Text("Log it before the details fade.")
                .font(.system(size: 17, weight: .medium, design: .serif)).foregroundColor(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceXL).background(Theme.surface).cornerRadius(Theme.radiusLG).padding(.top, Theme.spaceXL)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onStartNight() }) {
                Text("Log last night")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Theme.accent).cornerRadius(Theme.radiusLG)
            }
            Button(action: { isPresented = false }) {
                Text("Nothing to log")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(.top, Theme.spaceXL)
    }
}
