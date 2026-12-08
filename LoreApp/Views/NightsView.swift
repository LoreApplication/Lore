import SwiftUI

struct NightsView: View {
    @ObservedObject var model: AppModel
    @State private var editingId: String? = nil
    @State private var recapId: String? = nil
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false
    @State private var showSearch = false

    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    var body: some View {
        VStack(spacing: 10) {
            SectionLabel(n: rows.count, unit: "nights")
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, ev in
                NightCard(ev: ev, rank: i + 1, score: model.eveningScores[ev.id],
                          db: model.db, fresh: model.justAdded == ev.id)
                    .onTapGesture { recapId = ev.id }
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
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 90)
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
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: { showSearch = true }) {
                    Image(systemName: "magnifyingglass").foregroundColor(Theme.rose)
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
                score: model.eveningScores[ev.id],
                dateLabel: formatDateLabel(ev.date),
                venues: venues, photoURLs: urls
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
