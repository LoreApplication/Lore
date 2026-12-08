import SwiftUI

struct NightsView: View {
    @ObservedObject var model: AppModel
    @State private var editingId: String? = nil
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Every saved photo of each night (night-level and stop photos), by night id.
    @State private var photosByNight: [String: [String]] = [:]
    @State private var recapId: String? = nil
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false
    @State private var tagFetch: NightTagFetch = .idle
    @State private var rerankId: String? = nil
    @State private var showSearch = false

    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    /// Only nights with uuid ids can have tags in `night_tags`.
    private var serverNightIds: [String] { rows.map(\.id).filter(SupabaseAPI.isUUID) }

    private func taggedFriends(_ ev: Evening) -> [SBFriend] {
        tagFetch.friends(on: ev.id, local: model.db.nightTags[ev.id] ?? [])
    }

    /// Reload photos when a night is added or removed, or an upload lands.
    private var photoReloadKey: String {
        "\(uploads.landed)|" + rows.map { $0.id }.joined(separator: ",")
    }

    var body: some View {
        let showScores = model.nightScoresVisible
        let scores = model.eveningScores
        VStack(spacing: 10) {
            SectionLabel(n: rows.count, unit: "nights")
            if !showScores {
                ScoreUnlockHint(remaining: model.nightsToUnlockScores, unit: "nights")
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, ev in
                NightCard(ev: ev, rank: i + 1, score: scores[ev.id],
                          db: model.db, fresh: model.justAdded == ev.id,
                          bucket: model.db.eveningBucket[ev.id], showScore: showScores,
                          photoURLs: photosByNight[ev.id] ?? [],
                          tagged: taggedFriends(ev))
                    .contentShape(Rectangle())
                    .onTapGesture { recapId = ev.id }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 6) {
                            Button(action: { prepareShare(ev) }) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(Theme.caption).fontWeight(.semibold)
                                    .foregroundColor(Theme.accent)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.accentWash)
                                    .clipShape(Circle())
                            }
                            Button(action: { editingId = ev.id }) {
                                Image(systemName: "pencil")
                                    .font(Theme.caption).fontWeight(.semibold)
                                    .foregroundColor(Theme.textSecondary)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.background)
                                    .clipShape(Circle())
                            }
                        }
                        .padding(10)
                    }
                    .contextMenu {
                        if model.rerankEnabled {
                            Button { rerankId = ev.id } label: {
                                Label("Re-rank", systemImage: "arrow.up.arrow.down")
                            }
                        }
                        Button { editingId = ev.id } label: { Label("Edit", systemImage: "pencil") }
                        Button { prepareShare(ev) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    }
                StopPhotoRetryBanner(nightId: ev.id)
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        .task(id: photoReloadKey) { await loadPhotos() }
        .task(id: serverNightIds) {
            guard !serverNightIds.isEmpty else { return }
            tagFetch = await NightTagFetch.load(nightIds: serverNightIds)
        }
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
        .sheet(item: Binding(
            get: { recapId.map { IdentifiableString(value: $0) } },
            set: { recapId = $0?.value }
        )) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(
                             get: { recapId != nil },
                             set: { if !$0 { recapId = nil } }
                           ))
        }
        .sheet(item: Binding(
            get: { rerankId.map { IdentifiableString(value: $0) } },
            set: { rerankId = $0?.value }
        )) { item in
            RerankView(target: .night(item.value), model: model,
                       isPresented: Binding(
                        get: { rerankId != nil },
                        set: { if !$0 { rerankId = nil } }
                       ))
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: { showSearch = true }) {
                    Image(systemName: "magnifyingglass").foregroundColor(Theme.accent)
                }
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchView(model: model, isPresented: $showSearch)
        }
    }

    @State private var shareNightId: String? = nil

    private func prepareShare(_ ev: Evening) {
        preparingShare = true
        shareNightId = ev.id
        let venues = ev.stopIds.compactMap { sid -> (name: String, category: Category)? in
            guard let v = model.db.items[sid] else { return nil }
            return (v.name, v.category)
        }
        Task {
            let urls = (try? await SupabaseAPI.shared.fetchNightPhotos(nightId: ev.id)) ?? []
            shareData = ShareCardData(
                title: ev.title, person: ev.person,
                // Hidden until night scores unlock; a nil score hides the number on the card.
                score: model.nightScoresVisible ? model.eveningScores[ev.id] : nil,
                dateLabel: formatDateLabel(ev.date),
                venues: venues, photoURLs: urls,
                bandLabel: model.db.eveningBucket[ev.id].map { band(for: $0).label }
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
    var bucket: Bucket? = nil
    /// False until night scores unlock: the pill shows Loved / Fine / Meh instead of a number.
    var showScore: Bool = true
    var photoURLs: [String] = []
    /// Lore accounts tagged on this night or one of its stops.
    var tagged: [SBFriend] = []

    var body: some View {
        let band = displayBand(bucket: bucket, score: score, scoresVisible: showScore)
        HStack(alignment: .top, spacing: 10) {
            VStack {
                if rank <= 3 {
                    Image(systemName: "trophy.fill")
                        .foregroundColor([Theme.accent, Theme.textSecondary, Theme.border][rank - 1])
                        .font(Theme.body)
                } else {
                    Text("#\(rank)")
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary)
                }
            }
            .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(ev.title)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                (Text("with ").foregroundColor(Theme.textSecondary) +
                 Text(ev.person).foregroundColor(Theme.accent).fontWeight(.semibold) +
                 Text(" · \(formatDateLabel(ev.date))").foregroundColor(Theme.textSecondary))
                    .font(Theme.caption)
                if !tagged.isEmpty {
                    TaggedFriendsRow(friends: tagged).padding(.top, 4)
                }
                FlowChips(stopIds: ev.stopIds, db: db).padding(.top, 6)
                if !photoURLs.isEmpty {
                    PhotoStrip(urls: photoURLs, size: 56).padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
            // While hidden, a night with no bucket (old, unranked) shows "—", not a label.
            ScorePill(score: (showScore || bucket != nil) ? score : nil,
                      band: band, hidden: !showScore)
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(fresh ? Theme.accent : Theme.border, lineWidth: fresh ? 2 : 1))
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
