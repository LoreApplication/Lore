import SwiftUI

struct SpotsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Saved photos of each stop, by local venue id. Empty until night_photos.stop_id exists.
    @State private var photosByStop: [String: [String]] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(Category.allCases) { cat in
                let ids = model.db.catRanks[cat] ?? []
                if !ids.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: cat.icon).font(.system(size: 15)).foregroundColor(Theme.rose)
                            Text(cat.label.uppercased())
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(Theme.ink)
                            Text("· \(ids.count)").font(.system(size: 11)).foregroundColor(Theme.muted)
                        }
                        ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                            if let v = model.db.items[id] {
                                SpotRow(index: i + 1, v: v, ev: model.db.evenings[v.eveningId],
                                        score: model.venueScores[id],
                                        photoURLs: photosByStop[id] ?? [])
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 90)
        .task(id: "\(uploads.landed)|\(model.db.items.count)") { await loadPhotos() }
    }

    @MainActor
    private func loadPhotos() async {
        let nights = Array(model.db.evenings.values)
        let index = await SupabaseAPI.shared.photoIndex(for: nights, db: model.db, perStop: true)
        // A newer load replaced this one; its half-finished index would blank the strips.
        guard !Task.isCancelled else { return }
        photosByStop = index.byStop
    }
}

struct SpotRow: View {
    let index: Int
    let v: Venue
    let ev: Evening?
    let score: Double?
    var photoURLs: [String] = []
    var body: some View {
        HStack(spacing: 10) {
            Text("\(index)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.muted)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                (Text(v.name).font(.system(size: 14.5, weight: .semibold)).foregroundColor(Theme.ink) +
                 Text(v.subtype != nil ? " · \(v.subtype!)" : "").font(.system(size: 12.5)).foregroundColor(Theme.muted))
                if v.area != nil || v.price != nil {
                    PlaceMeta(area: v.area, price: v.price, compact: true)
                }
                if let ev = ev {
                    Text("\(ev.title) · \(ev.person)")
                        .font(.system(size: 11.5)).foregroundColor(Theme.muted).lineLimit(1)
                }
                if !photoURLs.isEmpty {
                    PhotoStrip(urls: photoURLs, size: 44).padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
            ScorePill(score: score, band: bandForScore(score), small: true)
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }
}
