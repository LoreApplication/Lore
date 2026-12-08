import SwiftUI

struct NightsView: View {
    @ObservedObject var model: AppModel
    @State private var editingId: String? = nil
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Every saved photo of each night (night-level and stop photos), by night id.
    @State private var photosByNight: [String: [String]] = [:]
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false

    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    /// Reload photos when a night is added or removed, or an upload lands.
    private var photoReloadKey: String {
        "\(uploads.landed)|" + rows.map { $0.id }.joined(separator: ",")
    }

    var body: some View {
        VStack(spacing: 10) {
            SectionLabel(n: rows.count, unit: "nights")
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, ev in
                NightCard(ev: ev, rank: i + 1, score: model.eveningScores[ev.id],
                          db: model.db, fresh: model.justAdded == ev.id,
                          photoURLs: photosByNight[ev.id] ?? [])
                    .onTapGesture { editingId = ev.id }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 6) {
                            Button(action: { prepareShare(ev) }) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.rose)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.blush)
                                    .clipShape(Circle())
                            }
                            Button(action: { editingId = ev.id }) {
                                Image(systemName: "pencil")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.muted)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.paper)
                                    .clipShape(Circle())
                            }
                        }
                        .padding(10)
                    }
                // Uploading / failed stop photos for this night, with Retry.
                StopPhotoRetryBanner(nightId: ev.id)
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 90)
        .task(id: photoReloadKey) { await loadPhotos() }
        .overlay {
            if preparingShare {
                ProgressView().padding(20).background(.ultraThinMaterial).cornerRadius(14)
            }
        }
        .sheet(item: Binding(
            get: { editingId.map { IdentifiableString(value: $0) } },
            set: { editingId = $0?.value }
        )) { item in
            EditNightView(eveningId: item.value, model: model,
                          isPresented: Binding(
                            get: { editingId != nil },
                            set: { if !$0 { editingId = nil } }
                          ))
        }
        .sheet(isPresented: $showShareCard) {
            if let data = shareData {
                ShareCardEditor(nightId: shareNightId, data: data, isPresented: $showShareCard)
            }
        }
    }

    @State private var shareNightId: String? = nil

    private func prepareShare(_ ev: Evening) {
        preparingShare = true
        shareNightId = ev.id
        // The card's stops, in order. A photo's stop is its index in this list.
        let stops = ev.stopIds.compactMap { sid -> (id: String, venue: Venue)? in
            guard let v = model.db.items[sid] else { return nil }
            return (sid, v)
        }
        let venues = stops.map { (name: $0.venue.name, category: $0.venue.category) }
        Task {
            // Asks for night_photos(url,stop_id) and falls back to night_photos(url) while stop_id
            // is missing; then every photo comes back as a night photo with no stop.
            let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true)
            // Each stop's photos in stop order, then the night's other photos.
            var urls: [String] = []
            var photoStops: [String: Int] = [:]
            for (i, stop) in stops.enumerated() {
                for url in index.byStop[stop.id] ?? [] where photoStops[url] == nil {
                    urls.append(url)
                    photoStops[url] = i
                }
            }
            urls += (index.unattached[ev.id] ?? []).filter { photoStops[$0] == nil }
            shareData = ShareCardData(
                title: ev.title, person: ev.person,
                score: model.eveningScores[ev.id],
                dateLabel: formatDateLabel(ev.date),
                venues: venues, photoURLs: urls, photoStops: photoStops
            )
            preparingShare = false
            showShareCard = true
        }
    }

    @MainActor
    private func loadPhotos() async {
        let index = await SupabaseAPI.shared.photoIndex(for: rows, db: model.db, perStop: false)
        // A newer load replaced this one; its half-finished index would blank the strips.
        guard !Task.isCancelled else { return }
        photosByNight = index.byNight
    }
}

private struct IdentifiableString: Identifiable {
    let value: String
    var id: String { value }
}

struct NightCard: View {
    let ev: Evening
    let rank: Int
    let score: Double?
    let db: AppDatabase
    let fresh: Bool
    var photoURLs: [String] = []

    var body: some View {
        let band = bandForScore(score)
        HStack(alignment: .top, spacing: 10) {
            VStack {
                if rank <= 3 {
                    Image(systemName: "trophy.fill")
                        .foregroundColor([Theme.amber, Color(hex: "B0A8A0"),
                                         Color(hex: "C8956A")][rank - 1])
                        .font(.system(size: 15))
                } else {
                    Text("#\(rank)")
                        .font(.system(size: 15, weight: .semibold, design: .serif))
                        .foregroundColor(Theme.muted)
                }
            }
            .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(ev.title)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundColor(Theme.ink)
                (Text("with ").foregroundColor(Theme.muted) +
                 Text(ev.person).foregroundColor(Theme.wine).fontWeight(.semibold) +
                 Text(" · \(formatDateLabel(ev.date))").foregroundColor(Theme.muted))
                    .font(.system(size: 12))
                FlowChips(stopIds: ev.stopIds, db: db).padding(.top, 6)
                if !photoURLs.isEmpty {
                    PhotoStrip(urls: photoURLs, size: 56).padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
            ScorePill(score: score, band: band)
        }
        .padding(12)
        .background(Theme.cream)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(fresh ? Theme.rose : Theme.line, lineWidth: fresh ? 2 : 1))
    }
}

struct FlowChips: View {
    let stopIds: [String]
    let db: AppDatabase
    var body: some View {
        WrapHStack(spacing: 5) {
            ForEach(stopIds, id: \.self) { sid in
                if let v = db.items[sid] {
                    Chip(name: v.name, icon: v.category.icon, highlight: db.highlights.contains(sid))
                }
            }
        }
    }
}
