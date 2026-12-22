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

    /// Your library's words, lowercased once per change to it, and the answer to what's typed now.
    @State private var index = LastAnswer<Int, NightSearchIndex>()
    @State private var answer = LastAnswer<Asked, NightSearchIndex.Results>()

    private struct Asked: Equatable {
        let dbRevision: Int
        let query: String
    }

    /// Worked out once per letter typed, however often the screen redraws.
    private var results: NightSearchIndex.Results {
        let revision = model.dbRevision
        let asked = Asked(dbRevision: revision, query: NightSearchIndex.query(query))
        return answer.value(for: asked) {
            index.value(for: revision) { NightSearchIndex(model.db) }.results(for: asked.query)
        }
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

    var body: some View {
        let found = results
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                ScrollView {
                    if NightSearchIndex.query(query).isEmpty {
                        hint
                    } else if found.isEmpty {
                        emptyState
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
                            if !found.nights.isEmpty { nightSection(found.nights) }
                            if !found.spots.isEmpty { spotSection(found.spots) }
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
        SearchField(query: $query)
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
    }

    // MARK: Sections

    // Lazy: one letter can match every night you have, and only the cards on screen are built.
    private func nightSection(_ hits: [NightSearchIndex.NightHit]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("NIGHTS · \(hits.count)")
                .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            ForEach(hits) { hit in
                let ev = hit.night
                let pill = Self.nightPill(ev, model: model)
                NightCard(ev: ev, rank: hit.rank, score: pill.score,
                          db: model.db, fresh: false, bucket: pill.bucket, showScore: pill.showScore)
                    .contentShape(Rectangle())
                    .onTapGesture { recapId = ev.id }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func spotSection(_ spots: [Venue]) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            Text("PLACES · \(spots.count)")
                .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            ForEach(Array(spots.enumerated()), id: \.element.id) { i, v in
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
                        .foregroundColor(Theme.textSecondary)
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
                        .minTapTarget()
                }
                .accessibilityLabel("Clear search")
                // The box stays the size it is: the target reaches into its own padding.
                .padding(-12)
            }
        }
        .padding(12)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .cornerRadius(12)
    }
}
