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
    /// Preview only (#165 screenshots): opens with this typed.
    var previewQuery: String? = nil

    @State private var query = ""
    @State private var recapId: String? = nil
    @State private var detailSpot: Venue? = nil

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

    /// What a night result's card is given for its pill. Locked scores stay locked here as on
    /// the Nights tab: the card shows Loved / Fine / Meh until night scores unlock.
    static func nightPill(_ ev: Evening, model: AppModel)
        -> (score: Double?, bucket: Bucket?, showScore: Bool) {
        (model.eveningScores[ev.id], model.db.eveningBucket[ev.id], model.nightScoresVisible)
    }

    /// What a place result's row is given for its pill, the way the Spots tab gives it.
    static func spotPill(_ v: Venue, model: AppModel) -> (score: Double?, showScore: Bool) {
        (model.venueScores[v.id], model.stopScoresVisible)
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
            .onAppear { if let previewQuery { query = previewQuery } }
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
        SearchField(query: $query)
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
    }

    // MARK: Sections

    private var nightSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NIGHTS · \(nightResults.count)")
                .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            ForEach(nightResults) { ev in
                let pill = Self.nightPill(ev, model: model)
                NightCard(ev: ev, rank: rank(of: ev.id), score: pill.score,
                          db: model.db, fresh: false, bucket: pill.bucket, showScore: pill.showScore)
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
                let pill = Self.spotPill(v, model: model)
                SpotRow(index: i + 1, v: v, ev: model.db.evenings[v.eveningId],
                        score: pill.score, showScore: pill.showScore)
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

/// The search bar: magnifying glass, the field, and a clear button once something is typed.
///
/// The placeholder is SwiftUI Text drawn behind the field, not UIKit's own placeholder. UIKit drew
/// its placeholder at the standard text size whatever font the field had, so at accessibility
/// sizes it stayed tiny beside a large icon. As Text it follows the screen's text size and wraps,
/// and the bar grows to fit it.
struct SearchField: View {
    @Binding var query: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(Theme.textSecondary)
            ZStack(alignment: .topLeading) {
                if query.isEmpty {
                    Text(SearchCopy.placeholder)
                        .font(Theme.body)
                        .foregroundColor(Color(uiColor: .placeholderText))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                }
                // The title stays the field's VoiceOver label; the visible placeholder is the Text.
                TextField(SearchCopy.placeholder, text: $query, prompt: Text(""))
                    // Typed text at this view's text size: a plain `.font(Theme.body)` reaches
                    // the UIKit field at the standard size.
                    .font(Theme.fieldBody(at: typeSize))
                    .foregroundColor(Theme.text)
                    .tint(Theme.accent)
                    .autocorrectionDisabled()
                    .focused($focused)
            }
            // A tap on the placeholder's second line (below the field's own line) still focuses.
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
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
    }
}
