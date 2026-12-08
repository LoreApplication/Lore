import SwiftUI

struct EditNightView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var title: String = ""
    @State private var person: String = ""
    @State private var date: String = ""
    @State private var stops: [StopDraft] = []
    @State private var loading = false
    /// The night or stop being re-ranked (sheet). Re-rank saves on its own when it finishes.
    @State private var rerank: RerankTarget? = nil

    // Add-a-stop state
    @State private var newName = ""
    @State private var newCat: Category = .dinner
    @StateObject private var searcher = VenueSearcher()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "What was the night?")
                        AppTextField(placeholder: "e.g. Tacos and a long walk", text: $title)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Who with?")
                        AppTextField(placeholder: "A name or nickname", text: $person)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "When?")
                        DatePicker("", selection: Binding(
                            get: { isoDate(date) ?? Date() },
                            set: { date = isoString($0) }
                        ), displayedComponents: .date)
                        .labelsHidden()
                    }

                    // Where the night ranks, with Re-rank for the whole night
                    if model.rerankEnabled, model.db.evenings[eveningId] != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Ranking")
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(nightRankLine)
                                        .font(.system(size: 16, weight: .semibold, design: .serif))
                                        .foregroundColor(Theme.ink)
                                    Text(nightBandLine)
                                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                                }
                                Spacer(minLength: 8)
                                Button(action: { rerank = .night(eveningId) }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .semibold))
                                        Text("Re-rank night").font(.system(size: 13, weight: .semibold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 13).padding(.vertical, 8)
                                    .background(Theme.rose)
                                    .clipShape(Capsule())
                                }
                            }
                            .padding(12)
                            .background(Color.white).cornerRadius(12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                        }
                    }

                    // Existing stops, on the timeline
                    if !stops.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            FieldLabel(label: "Stops")
                            Text(model.rerankEnabled
                                 ? "Set each stop's time with − / +, or drag the time to scrub. Star the highlight. Re-rank a stop within its category."
                                 : "Set each stop's time with − / +, or drag the time to scrub. Star the highlight.")
                                .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                            TimelineSection(
                                stops: $stops,
                                canRerank: { sid in model.rerankEnabled && model.db.items[sid] != nil },
                                rankLabel: { sid in stopRankLine(sid) },
                                onRerank: { sid in rerank = .stop(sid) }
                            )
                        }
                    }

                    // Add another stop
                    VStack(alignment: .leading, spacing: 8) {
                        FieldLabel(label: "Add a stop")

                        // Category picker
                        WrapHStack(spacing: 6) {
                            ForEach(Category.allCases) { cm in
                                let on = newCat == cm
                                Button(action: { newCat = cm }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: cm.icon).font(.system(size: 12))
                                        Text(cm.label).font(.system(size: 12.5, weight: .semibold))
                                    }
                                    .foregroundColor(on ? .white : Theme.muted)
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .background(on ? Theme.rose : Color.white)
                                    .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                            }
                        }

                        // Search field
                        HStack(spacing: 8) {
                            ZStack(alignment: .trailing) {
                                TextField("Search a place…", text: $newName)
                                    .font(.system(size: 15))
                                    .padding(12).padding(.trailing, searcher.isSearching ? 24 : 0)
                                    .background(Color.white).cornerRadius(12)
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                                    .onChange(of: newName) { _, q in searcher.update(query: q) }
                                if searcher.isSearching {
                                    ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                                }
                            }
                            Button(action: addTypedStop) {
                                Image(systemName: "plus").foregroundColor(.white)
                                    .frame(width: 46, height: 46).background(Theme.ink).cornerRadius(12)
                            }
                        }

                        // Search results
                        if !searcher.results.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                                    Button(action: { pickSuggestion(r) }) {
                                        HStack(spacing: 10) {
                                            Image(systemName: r.category.icon).foregroundColor(Theme.rose)
                                                .frame(width: 28, height: 28).background(Theme.blush).cornerRadius(8)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(r.name).font(.system(size: 14, weight: .semibold))
                                                        .foregroundColor(Theme.ink).lineLimit(1)
                                                    if let tag = r.tag {
                                                        Text(tag).font(.system(size: 11, weight: .semibold))
                                                            .foregroundColor(Theme.rose)
                                                    }
                                                }
                                                PlaceMeta(area: r.area, price: r.price)
                                            }
                                            Spacer()
                                            Image(systemName: "plus").foregroundColor(Theme.muted)
                                        }
                                        .padding(.horizontal, 12).padding(.vertical, 10)
                                    }
                                    .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
                                }
                            }
                            .background(Color.white).cornerRadius(12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                        }
                    }

                    PrimaryButton(title: loading ? "Saving…" : "Save changes",
                                  disabled: loading || stops.contains(where: { $0.pending })) {
                        save()
                    }
                    .padding(.top, 4)
                }
                .padding(18)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Edit night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }
                        .foregroundColor(Theme.muted)
                }
            }
        }
        .onAppear { populate() }
        .sheet(item: $rerank) { target in
            RerankView(target: target, model: model,
                       isPresented: Binding(
                        get: { rerank != nil },
                        set: { if !$0 { rerank = nil } }
                       ))
        }
    }

    // MARK: Rank lines

    /// "#3 of 12" for this night in the user's nights list.
    private var nightRankLine: String {
        let list = model.db.eveningRank
        guard model.db.eveningBucket[eveningId] != nil, let i = list.firstIndex(of: eveningId) else {
            return "Not ranked yet"
        }
        return "#\(i + 1) of \(list.count) nights"
    }

    /// The night's bucket, plus its score once night scores are unlocked.
    private var nightBandLine: String {
        guard let b = model.db.eveningBucket[eveningId] else { return "Re-rank to place it" }
        let label = band(for: b).label
        if model.nightScoresVisible, let s = model.eveningScores[eveningId] {
            return "\(label) · \(String(format: "%.1f", s))"
        }
        return label
    }

    /// "#2 in Dinner · Loved it" for a stop, within its category list.
    private func stopRankLine(_ sid: String) -> String? {
        guard let v = model.db.items[sid], let b = v.bucket,
              let i = (model.db.catRanks[v.category] ?? []).firstIndex(of: sid) else { return nil }
        return "#\(i + 1) in \(v.category.label) · \(band(for: b).label)"
    }

    private func populate() {
        guard let ev = model.db.evenings[eveningId] else { return }
        title = ev.title
        person = ev.person
        date = ev.date
        stops = ev.stopIds.compactMap { sid -> StopDraft? in
            guard let v = model.db.items[sid] else { return nil }
            return StopDraft(tmpId: sid, name: v.name, category: v.category,
                             highlight: model.db.highlights.contains(sid),
                             subtype: v.subtype, area: v.area, price: v.price,
                             timeMinutes: v.timeMinutes ?? 20 * 60)
        }
    }

    // MARK: Add stop

    private func addTypedStop() {
        let nm = newName.trimmingCharacters(in: .whitespaces)
        guard !nm.isEmpty else { return }
        let tmpId = IDGen.next()
        stops.append(StopDraft(tmpId: tmpId, name: nm, category: newCat, highlight: false, pending: true))
        newName = ""; searcher.update(query: "")
        Task {
            let r = await classifyVenue(nm)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].category = r.category
                stops[idx].subtype = r.tag
                stops[idx].area = r.area
                stops[idx].price = r.price
                stops[idx].pending = false
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let tmpId = IDGen.next()
        stops.append(StopDraft(tmpId: tmpId, name: r.name, category: r.category, highlight: false,
                               subtype: r.tag, area: r.area, price: r.price, pending: true))
        newName = ""; searcher.update(query: "")
        Task {
            let full = await searcher.resolve(r)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].category = full.category
                stops[idx].subtype = full.tag
                stops[idx].area = full.area
                stops[idx].price = full.price
                stops[idx].pending = false
            }
        }
    }

    private func save() {
        loading = true
        model.updateNight(eveningId: eveningId, title: title, person: person,
                          date: date, stops: stops)
        loading = false
        isPresented = false
    }
}
