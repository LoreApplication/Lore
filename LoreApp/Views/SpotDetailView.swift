import SwiftUI
import LoreCore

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
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Spot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.textSecondary)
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
                    .foregroundColor(Theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.accentWash)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(spot.name)
                        .font(.system(size: 24, weight: .bold, design: .serif))
                        .foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(spot.category.label + (spot.subtype != nil ? " · \(spot.subtype!)" : ""))
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.textSecondary)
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
                .foregroundColor(Theme.accent)
            }
            .padding(.top, 2)
        }
    }

    // MARK: Stats

    private var stats: some View {
        HStack(spacing: 10) {
            ForEach(Self.statTiles(visits: visits.count, best: bestScore, average: avgScore,
                                   scoresVisible: model.stopScoresVisible), id: \.label) { tile in
                statTile(value: tile.value, label: tile.label)
            }
        }
    }

    struct StatTile: Equatable {
        let value: String
        let label: String
    }

    /// The visit count, then best and average once stop scores unlock. Until then the numbers
    /// stay hidden here as on the Spots tab.
    static func statTiles(visits: Int, best: Double?, average: Double?, scoresVisible: Bool) -> [StatTile] {
        var tiles = [StatTile(value: "\(visits)", label: visits == 1 ? "visit" : "visits")]
        guard scoresVisible else { return tiles }
        if let best { tiles.append(StatTile(value: String(format: "%.1f", best), label: "best")) }
        if let average, visits > 1 {
            tiles.append(StatTile(value: String(format: "%.1f", average), label: "average"))
        }
        return tiles
    }

    /// One visit's pill: Loved / Fine / Meh from its bucket until stop scores unlock.
    static func visitPill(_ v: Venue, model: AppModel) -> ScorePillContent {
        .stop(score: model.venueScores[v.id], bucket: v.bucket, scoresVisible: model.stopScoresVisible)
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 22, weight: .bold, design: .serif)).foregroundColor(Theme.accent)
            Text(label).font(.system(size: 11)).foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.surface)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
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
                                    .foregroundColor(Theme.text).lineLimit(1)
                                Text(revealSubtitle(dateLabel: formatDateLabel(ev.date), person: ev.person))
                                    .font(.system(size: 12)).foregroundColor(Theme.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            ScorePill(Self.visitPill(v, model: model), small: true)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11)).foregroundColor(Theme.textSecondary)
                        }
                        .padding(12)
                        .background(Theme.surface)
                        .cornerRadius(12)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct IdStr: Identifiable { let value: String; var id: String { value } }
