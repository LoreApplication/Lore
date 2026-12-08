import SwiftUI

struct SpotsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(Category.allCases) { cat in
                let ids = model.db.catRanks[cat] ?? []
                if !ids.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: cat.icon).font(.system(size: 15)).foregroundColor(Theme.accent)
                            Text(cat.label.uppercased())
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(Theme.text)
                            Text("· \(ids.count)").font(.system(size: 11)).foregroundColor(Theme.textSecondary)
                        }
                        ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                            if let v = model.db.items[id] {
                                SpotRow(index: i + 1, v: v, ev: model.db.evenings[v.eveningId],
                                        score: model.venueScores[id])
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
    }
}

struct SpotRow: View {
    let index: Int
    let v: Venue
    let ev: Evening?
    let score: Double?
    var body: some View {
        HStack(spacing: 10) {
            Text("\(index)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                (Text(v.name).font(.system(size: 14.5, weight: .semibold)).foregroundColor(Theme.text) +
                 Text(v.subtype != nil ? " · \(v.subtype!)" : "").font(.system(size: 12.5)).foregroundColor(Theme.textSecondary))
                if v.area != nil || v.price != nil {
                    PlaceMeta(area: v.area, price: v.price, compact: true)
                }
                if let ev = ev {
                    Text("\(ev.title) · \(ev.person)")
                        .font(.system(size: 11.5)).foregroundColor(Theme.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            ScorePill(score: score, band: bandForScore(score), small: true)
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}
