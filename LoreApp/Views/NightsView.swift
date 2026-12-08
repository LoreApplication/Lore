import SwiftUI

struct NightsView: View {
    @ObservedObject var model: AppModel
    @State private var editingId: String? = nil
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false
    @State private var rerankId: String? = nil

    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    var body: some View {
        let showScores = model.nightScoresVisible
        let scores = model.eveningScores
        // A List (styled to look like the old stack of cards) so rows get swipe actions.
        List {
            VStack(spacing: 4) {
                SectionLabel(n: rows.count, unit: "nights")
                if !showScores {
                    ScoreUnlockHint(remaining: model.nightsToUnlockScores, unit: "nights")
                        .padding(.bottom, 4)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            ForEach(Array(rows.enumerated()), id: \.element.id) { i, ev in
                NightCard(ev: ev, rank: i + 1, score: scores[ev.id],
                          db: model.db, fresh: model.justAdded == ev.id,
                          bucket: model.db.eveningBucket[ev.id], showScore: showScores)
                    .contentShape(Rectangle())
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
                            .buttonStyle(.borderless)
                            Button(action: { editingId = ev.id }) {
                                Image(systemName: "pencil")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.muted)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.paper)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.borderless)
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
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if model.rerankEnabled {
                            Button { rerankId = ev.id } label: {
                                Label("Re-rank", systemImage: "arrow.up.arrow.down")
                            }
                            .tint(Theme.rose)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            // Room above the tab bar, as the old bottom padding gave.
            Color.clear.frame(height: 80)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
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
            get: { rerankId.map { IdentifiableString(value: $0) } },
            set: { rerankId = $0?.value }
        )) { item in
            RerankView(target: .night(item.value), model: model,
                       isPresented: Binding(
                        get: { rerankId != nil },
                        set: { if !$0 { rerankId = nil } }
                       ))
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

    var body: some View {
        let band = displayBand(bucket: bucket, score: score, scoresVisible: showScore)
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
            }
            Spacer(minLength: 0)
            // While hidden, a night with no bucket (old, unranked) shows "—", not a label.
            ScorePill(score: (showScore || bucket != nil) ? score : nil,
                      band: band, hidden: !showScore)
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
