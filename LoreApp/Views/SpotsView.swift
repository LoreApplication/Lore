import SwiftUI
import LoreCore

struct SpotsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Saved photos of each stop, by local venue id. Empty until night_photos.stop_id exists.
    @State private var photosByStop: [String: [String]] = [:]
    @State private var detailSpot: Venue? = nil
    var body: some View {
        let showScores = model.stopScoresVisible
        let scores = model.venueScores
        VStack(alignment: .leading, spacing: 22) {
            if !showScores {
                ScoreUnlockHint(remaining: model.stopsToUnlockScores, unit: "spots")
            }
            ForEach(Category.allCases) { cat in
                let ids = model.db.catRanks[cat] ?? []
                if !ids.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: cat.icon).font(Theme.body).foregroundColor(Theme.accent)
                            Text(cat.label.uppercased())
                                .font(Theme.caption).bold()
                                .foregroundColor(Theme.text)
                            Text("· \(ids.count)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                        ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                            if let v = model.db.items[id] {
                                SpotRow(index: i + 1, v: v, ev: model.db.evenings[v.eveningId],
                                        score: scores[id], showScore: showScores,
                                        photoURLs: photosByStop[id] ?? [])
                                    .contentShape(Rectangle())
                                    .onTapGesture { detailSpot = v }
                                    .accessibilityAddTraits(.isButton)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        .signedPhotoReload(id: "\(uploads.landed)|\(model.db.items.count)") { await loadPhotos() }
        .sheet(item: $detailSpot) { v in
            SpotDetailView(spot: v, model: model,
                           isPresented: Binding(
                             get: { detailSpot != nil },
                             set: { if !$0 { detailSpot = nil } }
                           ))
        }
    }

    @MainActor
    private func loadPhotos() async {
        let nights = Array(model.db.evenings.values)
        let index = await SupabaseAPI.shared.photoIndex(for: nights, db: model.db, perStop: true)
        // A newer load replaced this one; its half-finished index would blank the strips. A failed
        // reload (offline, or only the stops fetch failed, which empties `byStop`) keeps the
        // strips already showing.
        guard !Task.isCancelled, index.photosLoaded, index.stopsLoaded else { return }
        photosByStop = index.byStop
    }
}

struct SpotRow: View {
    let index: Int
    let v: Venue
    let ev: Evening?
    let score: Double?
    /// False until stop scores unlock: the pill shows Loved / Fine / Meh instead of a number.
    var showScore: Bool = true
    var photoURLs: [String] = []
    var body: some View {
        HStack(spacing: 10) {
            Text("\(index)").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                (Text(v.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text) +
                 Text(v.subtype != nil ? " · \(v.subtype!)" : "").font(Theme.caption).foregroundColor(Theme.textSecondary))
                if v.area != nil || v.price != nil {
                    PlaceMeta(area: v.area, price: v.price, compact: true)
                }
                if let ev = ev {
                    Text([ev.title, ev.person.trimmingCharacters(in: .whitespacesAndNewlines)]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
                }
                if !photoURLs.isEmpty {
                    PhotoStrip(urls: photoURLs, size: 44).padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
            SaveToListButton(draft: WantToTryDraft(placeName: v.name))
            ScorePill(score: score,
                      band: displayBand(bucket: v.bucket, score: score, scoresVisible: showScore),
                      small: true, hidden: !showScore)
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}
