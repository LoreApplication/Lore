import SwiftUI
import LoreCore

/// A full-screen "memory" view of a single night: header + score, a photo
/// gallery, the night's timeline (read-only), and a share-card entry point.
/// Opened by tapping a night in Nights.
struct NightRecapView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var photoURLs: [String] = []
    @State private var loadingPhotos = true
    @State private var showShareCard = false
    @State private var showEdit = false
    @State private var showCompare = false
    /// Redraws "Compare with friends" when the copies cache changes (your nights finish loading).
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    /// The night's tags from the server. `model.db.nightTags` only has tags added on this
    /// phone since launch, so a tagged night loaded from the server needs these.
    @State private var tagFetch: NightTagFetch = .idle

    /// The original night to compare on: this one, or the friend's night it was ranked from.
    /// Only shown when someone else could have ranked it (it has tags, or it's a copy).
    private var compareSourceId: String? {
        compareSource(nightId: eveningId, rankedFrom: RankedCopies.source(of: eveningId),
                      tagFetch: tagFetch, localTags: model.db.nightTags[eveningId] ?? [])
    }

    private var ev: Evening? { model.db.evenings[eveningId] }

    private var orderedStops: [Venue] {
        let venues = (ev?.stopIds ?? []).compactMap { model.db.items[$0] }
        return venues.sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let ev = ev {
                    VStack(alignment: .leading, spacing: 20) {
                        header(ev)
                        if !photoURLs.isEmpty || loadingPhotos { gallery }
                        timeline
                        actions(ev)
                    }
                    .padding(18)
                    .padding(.bottom, 24)
                } else {
                    Text("This night is no longer available.")
                        .font(.system(size: 14)).foregroundColor(Theme.textSecondary)
                        .padding(40)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.textSecondary)
                }
            }
            .signedPhotoReload(id: eveningId) { await loadPhotos() }
            .task {
                guard SupabaseAPI.isUUID(eveningId) else { return }
                tagFetch = await NightTagFetch.load(nightIds: [eveningId])
            }
            .sheet(isPresented: $showShareCard) {
                ShareCardEditor(nightId: eveningId, data: shareData, isPresented: $showShareCard)
            }
            .sheet(isPresented: $showCompare) {
                if let source = compareSourceId {
                    CompareView(sourceNightId: source, title: ev?.title ?? "",
                                dateLabel: formatDateLabel(ev?.date ?? ""), isPresented: $showCompare)
                }
            }
            .sheet(isPresented: $showEdit) {
                EditNightView(eveningId: eveningId, model: model, isPresented: $showEdit)
            }
        }
    }

    // MARK: Header

    private func header(_ ev: Evening) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(formatDateLabel(ev.date).uppercased())
                    .font(.system(size: 11.5, weight: .bold)).tracking(1.4)
                    .foregroundColor(Theme.accent)
                Text(ev.title)
                    .font(.system(size: 26, weight: .bold, design: .serif))
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if withLine(ev.person) != nil {
                    (Text("with ").foregroundColor(Theme.textSecondary) +
                     Text(ev.person).foregroundColor(Theme.accent).fontWeight(.semibold))
                        .font(Theme.caption)
                }
            }
            Spacer(minLength: 8)
            ScorePill(score: model.eveningScores[ev.id], band: bandForScore(model.eveningScores[ev.id]))
        }
    }

    // MARK: Photo gallery

    private var gallery: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if loadingPhotos && photoURLs.isEmpty {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 14).fill(Theme.surface)
                            .frame(width: 190, height: 220)
                            .overlay(ProgressView())
                    }
                } else {
                    ForEach(photoURLs, id: \.self) { url in
                        AsyncImage(url: URL(string: url)) { phase in
                            if let img = phase.image { img.resizable().scaledToFill() }
                            else { Theme.surface }
                        }
                        .frame(width: 190, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
    }

    // MARK: Timeline (read-only)

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel(label: "The night")
                .padding(.bottom, 8)
            if orderedStops.isEmpty {
                Text("No stops on this night.")
                    .font(.system(size: 13)).foregroundColor(Theme.textSecondary)
            } else {
                ForEach(Array(orderedStops.enumerated()), id: \.element.id) { pos, v in
                    RecapStopRow(
                        venue: v,
                        isFirst: pos == 0,
                        isLast: pos == orderedStops.count - 1,
                        highlight: model.db.highlights.contains(v.id)
                    )
                }
            }
        }
    }

    // MARK: Actions

    private func actions(_ ev: Evening) -> some View {
        VStack(spacing: 10) {
            PrimaryButton(title: "Share this night") { showShareCard = true }
            if compareSourceId != nil {
                Button(action: { showCompare = true }) {
                    Text("Compare with friends")
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.accent)
                }
            }
            Button(action: { showEdit = true }) {
                Text("Edit night")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(Theme.accent)
            }
        }
        .padding(.top, 4)
    }

    // MARK: Share data

    private var shareData: ShareCardData {
        ShareCardData(
            title: ev?.title ?? "", person: ev?.person ?? "",
            score: model.eveningScores[eveningId],
            dateLabel: formatDateLabel(ev?.date ?? ""),
            venues: orderedStops.map { (name: $0.name, category: $0.category) },
            photoURLs: photoURLs
        )
    }

    private func loadPhotos() async {
        // `loadingPhotos` starts true and is only for the first load: setting it again on a reload
        // would flash the loading tiles on a night with no photos.
        let urls = try? await SupabaseAPI.shared.fetchNightPhotos(nightId: eveningId)
        // Cancelled partway, the rows can arrive but not their signed links, leaving public URLs.
        guard !Task.isCancelled else { return }
        // A failed reload (offline) keeps the photos already showing.
        if let urls { photoURLs = urls }
        loadingPhotos = false
    }
}

// MARK: - One read-only timeline row

private struct RecapStopRow: View {
    let venue: Venue
    let isFirst: Bool
    let isLast: Bool
    let highlight: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Vertical rail with a node
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.border)
                    .frame(width: 2, height: 14)
                Circle()
                    .fill(highlight ? Theme.fine.opacity(0.28) : Theme.accentWash)
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: venue.category.icon)
                            .font(.system(size: 12))
                            .foregroundColor(highlight ? Theme.fine : Theme.accent)
                    )
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.border)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 30)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Link(destination: mapsURL(venue.name)) {
                        HStack(spacing: 4) {
                            Text(venue.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Theme.text)
                                .lineLimit(1)
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 10.5))
                                .foregroundColor(Theme.accent)
                        }
                    }
                    if let st = venue.subtype {
                        Text("· \(st)").font(.system(size: 12)).foregroundColor(Theme.textSecondary).lineLimit(1)
                    }
                    if highlight {
                        Image(systemName: "star.fill").font(.system(size: 11)).foregroundColor(Theme.fine)
                    }
                    Spacer(minLength: 4)
                    if let t = venue.timeMinutes {
                        Text(timeLabel(t))
                            .font(.system(size: 12.5, weight: .semibold, design: .serif))
                            .foregroundColor(Theme.accent)
                            .monospacedDigit()
                    }
                }
                if venue.area != nil || venue.price != nil {
                    PlaceMeta(area: venue.area, price: venue.price, compact: true)
                }
            }
            .padding(12)
            .background(Theme.surface)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            .padding(.bottom, isLast ? 0 : 10)
        }
    }

    private func timeLabel(_ minutes: Int) -> String {
        let h24 = (minutes / 60) % 24
        let m = minutes % 60
        let ampm = h24 < 12 ? "AM" : "PM"
        var h12 = h24 % 12
        if h12 == 0 { h12 = 12 }
        return String(format: "%d:%02d %@", h12, m, ampm)
    }
}
