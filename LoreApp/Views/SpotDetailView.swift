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
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The category icon's circle grows with the text beside it.
    @ScaledMetric(relativeTo: .title2) private var iconCircle: CGFloat = 40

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

    /// At accessibility sizes the category icon (which grows with the text) sits above the name,
    /// so the name has the whole width. Beside it, "Bar Pisellino" wrapped a word per line.
    static func iconAboveName(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private var header: some View {
        let nameRow = Self.iconAboveName(at: typeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 8) {
            nameRow {
                Image(systemName: spot.category.icon)
                    .scaledFont(size: 16)
                    .foregroundColor(Theme.accent)
                    .frame(width: iconCircle, height: iconCircle)
                    .background(Theme.accentWash)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(spot.name)
                        .scaledFont(size: 24, weight: .bold, design: .serif)
                        .foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(spot.category.label + (spot.subtype != nil ? " · \(spot.subtype!)" : ""))
                        .scaledFont(size: 12.5)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if spot.area != nil || spot.price != nil {
                PlaceMeta(area: spot.area, price: spot.price)
            }
            Link(destination: mapsURL(spot.name, area: spot.area)) {
                HStack(spacing: 5) {
                    Image(systemName: "mappin.and.ellipse")
                    Text("Open in Maps")
                }
                .scaledFont(size: 13, weight: .semibold)
                .foregroundColor(Theme.accent)
                .minTapTarget(alignment: .leading)
            }
        }
    }

    // MARK: Stats

    /// Three tiles side by side, or one under the other at accessibility sizes, where a
    /// third of the width can't hold "average" at that size.
    static func statsStack(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private var stats: some View {
        let layout = Self.statsStack(at: typeSize)
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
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
            Text(value).scaledFont(size: 22, weight: .bold, design: .serif).foregroundColor(Theme.accent)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(label).scaledFont(size: 11).foregroundColor(Theme.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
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
                                    .scaledFont(size: 14.5, weight: .semibold)
                                    .foregroundColor(Theme.text).lineLimit(Self.rowLineLimit(at: typeSize))
                                Text(revealSubtitle(dateLabel: formatNightDate(ev.date), person: ev.person))
                                    .scaledFont(size: 12).foregroundColor(Theme.textSecondary)
                                    .lineLimit(Self.rowLineLimit(at: typeSize))
                            }
                            Spacer(minLength: 0)
                            ScorePill(Self.visitPill(v, model: model), small: true)
                            Image(systemName: "chevron.right")
                                .scaledFont(size: 11).foregroundColor(Theme.textSecondary)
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

    /// A night row's title and date stay on one line up to the largest standard size; at the
    /// accessibility sizes one line holds a word or two, so they wrap instead of cutting off.
    static func rowLineLimit(at size: DynamicTypeSize) -> Int? { size.isAccessibilitySize ? nil : 1 }
}

private struct IdStr: Identifiable { let value: String; var id: String { value } }
