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
            LinearGradient(colors: [Theme.ink, Theme.wine], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Button(action: { isPresented = false }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.12))
                            .clipShape(Circle())
                    }
                }
                .padding(.top, 8)

                Text("Good morning\(auth.currentUsername.isEmpty ? "" : ", \(auth.currentUsername)")")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .foregroundColor(.white)
                    .padding(.top, 20)

                if let night = recentNight { recap(night) } else { prompt }
                Spacer()
            }
            .padding(24)
        }
    }

    @ViewBuilder
    private func recap(_ night: Evening) -> some View {
        let score = model.eveningScores[night.id]
        let showScore = model.nightScoresVisible
        let band = displayBand(bucket: model.db.eveningBucket[night.id], score: score, scoresVisible: showScore)
        let rank = model.db.eveningRank.firstIndex(of: night.id).map { $0 + 1 }
        Text("Here's last night.")
            .font(.system(size: 15)).foregroundColor(.white.opacity(0.7)).padding(.top, 4)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(night.title).font(.system(size: 24, weight: .semibold, design: .serif)).foregroundColor(.white)
                Spacer()
                // Until night scores unlock, show the night's rank instead of its number.
                Text(showScore ? (score != nil ? String(format: "%.1f", score!) : "—")
                               : (rank != nil ? "#\(rank!)" : "—"))
                    .font(.system(size: 34, weight: .semibold, design: .serif)).foregroundColor(.white)
            }
            (Text("with ").foregroundColor(.white.opacity(0.7)) +
             Text(night.person).foregroundColor(.white).fontWeight(.semibold) +
             Text(" · \(band.label)").foregroundColor(.white.opacity(0.7)))
                .font(.system(size: 13))
            if !night.stopIds.isEmpty {
                Text(night.stopIds.compactMap { model.db.items[$0]?.name }.joined(separator: "  →  "))
                    .font(.system(size: 12.5)).foregroundColor(.white.opacity(0.85)).lineLimit(2)
            }
        }
        .padding(18).background(.white.opacity(0.10)).cornerRadius(18).padding(.top, 24)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onEditNight(night.id) }) {
                Text("Add or edit details")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(Theme.ink)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Color.white).cornerRadius(14)
            }
            Button(action: { isPresented = false }) {
                Text("Looks good")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.4), lineWidth: 1))
            }
        }
        .padding(.top, 24)
    }

    @ViewBuilder
    private var prompt: some View {
        Text(detectedPlace != nil ? "Looks like you were at \(detectedPlace!)." : "Did you go out last night?")
            .font(.system(size: 15)).foregroundColor(.white.opacity(0.7)).padding(.top, 4)
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "moon.stars.fill").font(.system(size: 34)).foregroundColor(.white.opacity(0.5))
            Text("Log it before the details fade.")
                .font(.system(size: 17, weight: .medium, design: .serif)).foregroundColor(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24).background(.white.opacity(0.10)).cornerRadius(18).padding(.top, 24)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onStartNight() }) {
                Text("Log last night")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(Theme.ink)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Color.white).cornerRadius(14)
            }
            Button(action: { isPresented = false }) {
                Text("Nothing to log")
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.4), lineWidth: 1))
            }
        }
        .padding(.top, 24)
    }
}
