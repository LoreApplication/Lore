import SwiftUI

/// Everything about one place across all your nights: header + Maps link,
/// visit/best/average stats, and the list of nights you went there (each taps
/// through to that night's recap). Opened by tapping a row in Spots.
struct SpotDetailView: View {
    let spot: Venue            // the tapped instance — supplies name/category/meta
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var recapId: String? = nil

    /// All venue instances that share this place's name (one per night visited).
    private var visits: [Venue] {
        model.db.items.values
            .filter { $0.name.caseInsensitiveCompare(spot.name) == .orderedSame }
            .sorted { dateOf($0) > dateOf($1) }   // newest first
    }
    private func dateOf(_ v: Venue) -> String { model.db.evenings[v.eveningId]?.date ?? "" }

    private var scores: [Double] { visits.compactMap { model.venueScores[$0.id] } }
    private var bestScore: Double? { scores.max() }
    private var avgScore: Double? {
        scores.isEmpty ? nil : ((scores.reduce(0, +) / Double(scores.count)) * 10).rounded() / 10
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    stats
                    visitsList
                }
                .padding(18).padding(.bottom, 24)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Spot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.muted)
                }
            }
            .sheet(item: Binding(
                get: { recapId.map { IdStr(value: $0) } },
                set: { recapId = $0?.value }
            )) { item in
                NightRecapView(eveningId: item.value, model: model,
                               isPresented: Binding(
                                 get: { recapId != nil },
                                 set: { if !$0 { recapId = nil } }
                               ))
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: spot.category.icon)
                    .font(.system(size: 16))
                    .foregroundColor(Theme.rose)
                    .frame(width: 40, height: 40)
                    .background(Theme.blush)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(spot.name)
                        .font(.system(size: 24, weight: .bold, design: .serif))
                        .foregroundColor(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(spot.category.label + (spot.subtype != nil ? " · \(spot.subtype!)" : ""))
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.muted)
                }
            }
            if spot.area != nil || spot.price != nil {
                PlaceMeta(area: spot.area, price: spot.price)
            }
            Link(destination: mapsURL(spot.name)) {
                HStack(spacing: 5) {
                    Image(systemName: "mappin.and.ellipse")
                    Text("Open in Maps")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.rose)
            }
            .padding(.top, 2)
        }
    }

    // MARK: Stats

    private var stats: some View {
        HStack(spacing: 10) {
            statTile(value: "\(visits.count)", label: visits.count == 1 ? "visit" : "visits")
            if let b = bestScore { statTile(value: String(format: "%.1f", b), label: "best") }
            if let a = avgScore, visits.count > 1 { statTile(value: String(format: "%.1f", a), label: "average") }
        }
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 22, weight: .bold, design: .serif)).foregroundColor(Theme.rose)
            Text(label).font(.system(size: 11)).foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.cream)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
    }

    // MARK: Visits

    private var visitsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(label: visits.count == 1 ? "The night" : "Your nights here")
            ForEach(visits) { v in
                if let ev = model.db.evenings[v.eveningId] {
                    Button(action: { recapId = ev.id }) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ev.title)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(Theme.ink).lineLimit(1)
                                Text("with \(ev.person) · \(formatDateLabel(ev.date))")
                                    .font(.system(size: 12)).foregroundColor(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            ScorePill(score: model.venueScores[v.id],
                                      band: bandForScore(model.venueScores[v.id]), small: true)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11)).foregroundColor(Theme.muted)
                        }
                        .padding(12)
                        .background(Color.white)
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct IdStr: Identifiable { let value: String; var id: String { value } }
