import SwiftUI
import LoreCore

/// Search across your nights and places. Night matches scan title, person, and
/// each stop's name/area; place matches scan name/area/subtype/category. Results
/// tap through to the night recap or the spot detail.
/// The search screen's copy. The field's placeholder and the empty-state title are one string, so
/// they can never drift apart: search matches night titles, who you went with, and places.
enum SearchCopy {
    static let prompt = "Search nights, people and places"
    static let placeholder = prompt
    static let hintTitle = prompt
}

struct SearchView: View {
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var recapId: String? = nil
    @State private var detailSpot: Venue? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private var q: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    private var nightResults: [Evening] {
        guard !q.isEmpty else { return [] }
        return model.db.eveningRank.compactMap { model.db.evenings[$0] }.filter { ev in
            if ev.title.lowercased().contains(q) || ev.person.lowercased().contains(q) { return true }
            return ev.stopIds.contains { sid in
                guard let v = model.db.items[sid] else { return false }
                return v.name.lowercased().contains(q) || (v.area?.lowercased().contains(q) ?? false)
            }
        }
    }

    /// Unique places (deduped by name) matching the query, in category-rank order.
    private var spotResults: [Venue] {
        guard !q.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [Venue] = []
        for cat in Category.allCases {
            for id in (model.db.catRanks[cat] ?? []) {
                guard let v = model.db.items[id] else { continue }
                let key = v.name.lowercased()
                if seen.contains(key) { continue }
                let hit = key.contains(q)
                    || (v.area?.lowercased().contains(q) ?? false)
                    || (v.subtype?.lowercased().contains(q) ?? false)
                    || v.category.label.lowercased().contains(q)
                if hit { seen.insert(key); out.append(v) }
            }
        }
        return out
    }

    private func rank(of eveningId: String) -> Int {
        (model.db.eveningRank.firstIndex(of: eveningId) ?? 0) + 1
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                ScrollView {
                    if q.isEmpty {
                        hint
                    } else if nightResults.isEmpty && spotResults.isEmpty {
                        emptyState
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
                            if !nightResults.isEmpty { nightSection }
                            if !spotResults.isEmpty { spotSection }
                        }
                        .padding(16)
                    }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.textSecondary)
                }
            }
            .sheet(item: Binding(
                get: { recapId.map { IdS(value: $0) } },
                set: { recapId = $0?.value }
            )) { item in
                NightRecapView(eveningId: item.value, model: model,
                               isPresented: Binding(
                                 get: { recapId != nil },
                                 set: { if !$0 { recapId = nil } }))
            }
            .sheet(item: $detailSpot) { v in
                SpotDetailView(spot: v, model: model,
                               isPresented: Binding(
                                 get: { detailSpot != nil },
                                 set: { if !$0 { detailSpot = nil } }))
            }
        }
    }

    // MARK: Search field

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(Theme.textSecondary)
            TextField(SearchCopy.placeholder, text: $query)
                // Theme.body at this view's text size: a plain `.font(Theme.body)` reaches the
                // UIKit field at the standard size, so the placeholder didn't grow at XL.
                .font(Theme.fieldBody(at: typeSize))
                .foregroundColor(Theme.text)
                .tint(Theme.accent)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button(action: { query = "" }) {
                    Image(systemName: "xmark.circle.fill").foregroundColor(Theme.textSecondary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(12)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .cornerRadius(12)
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
    }

    // MARK: Sections

    private var nightSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NIGHTS · \(nightResults.count)")
                .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            ForEach(nightResults) { ev in
                NightCard(ev: ev, rank: rank(of: ev.id), score: model.eveningScores[ev.id],
                          db: model.db, fresh: false)
                    .contentShape(Rectangle())
                    .onTapGesture { recapId = ev.id }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    private var spotSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PLACES · \(spotResults.count)")
                .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            ForEach(Array(spotResults.enumerated()), id: \.element.id) { i, v in
                SpotRow(index: i + 1, v: v, ev: model.db.evenings[v.eveningId],
                        score: model.venueScores[v.id])
                    .contentShape(Rectangle())
                    .onTapGesture { detailSpot = v }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    // MARK: Empty / hint

    private var hint: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(Theme.display).foregroundColor(Theme.border)
            Text(SearchCopy.hintTitle)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
            Text("Try a name, a person, or a neighborhood.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 70)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No matches for “\(query)”.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 70)
    }
}

private struct IdS: Identifiable { let value: String; var id: String { value } }
