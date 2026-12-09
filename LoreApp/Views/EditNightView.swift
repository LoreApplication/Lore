import SwiftUI
import LoreCore

struct EditNightView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var title: String = ""
    @State private var person: String = ""
    @State private var date: String = ""
    @State private var stops: [StopDraft] = []
    @State private var loading = false
    @State private var tagFetch: NightTagFetch = .idle
    /// The night or stop being re-ranked (sheet). Re-rank saves on its own when it finishes.
    @State private var rerank: RerankTarget? = nil
    /// True once Save has run. From then on, every stop this sheet added gets the stop rank
    /// sheet, one after another, and the sheet closes when none is left (`rankNextAddedStop`).
    @State private var rankingAdded = false

    // Stop photos
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Stop ids when the sheet opened; a stop's offset here is its best guess at `sort_order`.
    @State private var openedStopIds: [String] = []
    @State private var photoIndex = NightPhotoIndex()
    /// A stop's picked photos are still loading. Save reads them once, then the sheet closes.
    @State private var photosLoading = false

    /// A seed night ("e1") or one whose insert never ran has no server row for photos to point at.
    private var nightIsOnServer: Bool { isServerUUID(eveningId) }

    /// Stops with no server row can't take photos (there's nothing for stop_id to reference), so
    /// they show this instead of a picker. A stop added in this sheet has no row until Save inserts
    /// it; for the rest it's only known once the stops fetch has worked. Without this, a new stop's
    /// photos could be matched by name to a different stop.
    private var photoBlockers: [String: String] {
        guard nightIsOnServer else { return [:] }
        var out: [String: String] = [:]
        for s in stops {
            if !openedStopIds.contains(s.tmpId) {
                out[s.tmpId] = "Save the night first. Then you can add photos to this stop."
            } else if photoIndex.stopsLoaded && photoIndex.serverStopIds[s.tmpId] == nil {
                out[s.tmpId] = "This stop isn't on the server, so photos can't attach to it."
            }
        }
        return out
    }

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
                        taggedRow
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "When?")
                        DatePicker("", selection: Binding(
                            get: { isoDate(date) ?? Date() },
                            set: { date = isoString($0) }
                        ), displayedComponents: .date)
                        .labelsHidden()
                    }

                    if model.rerankEnabled, model.db.evenings[eveningId] != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Ranking")
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(nightRankLine)
                                        .font(Theme.title)
                                        .foregroundColor(Theme.text)
                                    Text(nightBandLine)
                                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                }
                                Spacer(minLength: 8)
                                Button(action: { rerank = .night(eveningId) }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.up.arrow.down").font(Theme.caption).fontWeight(.semibold)
                                        Text("Re-rank night").font(Theme.caption).fontWeight(.semibold)
                                    }
                                    .foregroundColor(Theme.onAccent)
                                    .padding(.horizontal, 13).padding(.vertical, 8)
                                    .background(Theme.accent)
                                    .clipShape(Capsule())
                                }
                            }
                            .padding(12)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                        }
                    }

                    StopPhotoRetryBanner(nightId: eveningId)

                    if let loose = photoIndex.unattached[eveningId], !loose.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            FieldLabel(label: "Night photos")
                            PhotoStrip(urls: loose, size: 72)
                        }
                    }

                    // Existing stops, on the timeline
                    if !stops.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.spaceSM) {
                            FieldLabel(label: "Stops")
                            Text(model.rerankEnabled
                                 ? "Set each stop's time with − / +, or drag the time to scrub. Star the highlight. Re-rank a stop within its category."
                                 : "Set each stop's time with − / +, or drag the time to scrub. Star the highlight.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            if !nightIsOnServer {
                                Text("Photos can't attach to this night. It only exists on this phone, so there's no server row to link them to.")
                                    .font(Theme.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }
                            TimelineSection(
                                stops: $stops,
                                canRerank: { sid in model.rerankEnabled && model.db.items[sid] != nil },
                                rankLabel: { sid in stopRankLine(sid) },
                                onRerank: { sid in rerank = .stop(sid) },
                                savedPhotos: photoIndex.byStop,
                                photosEnabled: nightIsOnServer,
                                photoBlockers: photoBlockers
                            )
                        }
                    }

                    // Add another stop
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        FieldLabel(label: "Add a stop")

                        // Category picker
                        WrapHStack(spacing: 6) {
                            ForEach(Category.allCases) { cm in
                                let on = newCat == cm
                                Button(action: { newCat = cm }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: cm.icon).font(Theme.caption)
                                        Text(cm.label).font(Theme.caption).fontWeight(.semibold)
                                    }
                                    .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .background(on ? Theme.accent : Theme.surface)
                                    .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                            }
                        }

                        // Search field
                        HStack(spacing: Theme.spaceSM) {
                            ZStack(alignment: .trailing) {
                                TextField("Search a place…", text: $newName)
                                    .font(Theme.body)
                                    .padding(Theme.spaceMD).padding(.trailing, searcher.isSearching ? 24 : 0)
                                    .background(Theme.surface).cornerRadius(Theme.radiusMD)
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                                    .onChange(of: newName) { _, q in searcher.update(query: q) }
                                if searcher.isSearching {
                                    ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                                }
                            }
                            Button(action: addTypedStop) {
                                Image(systemName: "plus").foregroundColor(Theme.background)
                                    .frame(width: 46, height: 46).background(Theme.text).cornerRadius(Theme.radiusMD)
                            }
                            .accessibilityLabel("Add stop")
                        }

                        // Search results
                        if !searcher.results.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                                    Button(action: { pickSuggestion(r) }) {
                                        HStack(spacing: 10) {
                                            Image(systemName: r.category.icon).foregroundColor(Theme.accent)
                                                .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(r.name).font(Theme.body).fontWeight(.semibold)
                                                        .foregroundColor(Theme.text).lineLimit(1)
                                                    if let tag = r.tag {
                                                        Text(tag).font(Theme.caption).fontWeight(.semibold)
                                                            .foregroundColor(Theme.accent)
                                                    }
                                                }
                                                PlaceMeta(area: r.area, price: r.price)
                                            }
                                            Spacer()
                                            Image(systemName: "plus").foregroundColor(Theme.textSecondary)
                                        }
                                        .padding(.horizontal, Theme.spaceMD).padding(.vertical, 10)
                                    }
                                    .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                                }
                            }
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                        } else if searcher.hasError {
                            Text("Couldn't reach search. Type the name and hit +.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                    }

                    PrimaryButton(title: loading ? "Saving…" : "Save changes",
                                  disabled: loading || rankingAdded || photosLoading
                                    || stops.contains(where: { $0.pending })) {
                        save()
                    }
                    .padding(.top, Theme.spaceXS)
                }
                .padding(18)
            }
            .onPreferenceChange(PhotosLoadingKey.self) { photosLoading = $0 }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Edit night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }
                        .foregroundColor(Theme.textSecondary)
                }
            }
        }
        .onAppear { populate() }
        .task {
            guard SupabaseAPI.isUUID(eveningId) else { return }
            tagFetch = await NightTagFetch.load(nightIds: [eveningId])
        }
        .task(id: uploads.landed) { await loadPhotos() }
        // While added stops are being ranked, Edit Night can't be swiped away underneath.
        .interactiveDismissDisabled(rankingAdded)
        .sheet(item: $rerank, onDismiss: rankNextAddedStop) { target in
            RerankView(target: target, model: model,
                       isPresented: Binding(
                        get: { rerank != nil },
                        set: { if !$0 { rerank = nil } }
                       ),
                       onRemove: removeAction(for: target))
        }
    }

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

    /// Saved photos for this night and its stops, plus the server id of each stop.
    @MainActor
    private func loadPhotos() async {
        guard nightIsOnServer, let ev = model.db.evenings[eveningId] else { return }
        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true)
        guard !Task.isCancelled else { return }
        photoIndex = index
    }

    /// Lore accounts tagged on this night, under the typed name. Read-only here.
    @ViewBuilder private var taggedRow: some View {
        let tagged = tagFetch.friends(on: eveningId, local: model.db.nightTags[eveningId] ?? [])
        if !tagged.isEmpty {
            TaggedFriendsRow(friends: tagged, caption: "Tagged on Lore")
                .padding(.top, 2)
        }
    }

    private func populate() {
        guard let ev = model.db.evenings[eveningId] else { return }
        title = ev.title
        person = ev.person
        date = ev.date
        openedStopIds = ev.stopIds.filter { model.db.items[$0] != nil }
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
        let chosen = newCat
        stops.append(StopDraft(tmpId: tmpId, name: nm, category: newCat, highlight: false, pending: true))
        newName = ""; searcher.update(query: "")
        Task {
            // The stop is already on the night. Search only fills in the details, and the
            // picked category stays when it can't.
            let r = await classifyVenue(nm)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].apply(r, chosen: chosen, typed: true)
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let tmpId = IDGen.next()
        let chosen = newCat
        stops.append(StopDraft(tmpId: tmpId, name: r.name, category: newCat, highlight: false,
                               pending: true))
        newName = ""; searcher.update(query: "")
        Task {
            let full = await searcher.resolve(r)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].apply(full, chosen: chosen, typed: false)
            }
        }
    }

    @MainActor
    private func save() {
        // The sheet stays open after Save while added stops are ranked. A second Save would
        // stage the same photos again and restart the ranking, so it only runs once.
        guard !rankingAdded else { return }
        loading = true
        // Only stops that were on the night when the sheet opened can have a server row.
        let picked = stops.filter { !$0.photos.isEmpty && openedStopIds.contains($0.tmpId) }
        model.updateNight(eveningId: eveningId, title: title, person: person,
                          date: date, stops: stops)
        // Photos go against stop rows that already existed when the sheet opened. A stop added
        // here is inserted on save, so its photos wait until the next edit, when that row exists.
        // The night itself is never inserted from here.
        if nightIsOnServer && !picked.isEmpty {
            let groups = picked.map { s in
                StopPhotoGroup(localStopId: s.tmpId, stopName: s.name,
                               sortOrder: openedStopIds.firstIndex(of: s.tmpId) ?? -1,
                               stopId: photoIndex.serverStopIds[s.tmpId],
                               jpegs: s.photos.compactMap { $0.uploadJPEG() })
            }
            uploads.stage(groups, nightId: eveningId)
            uploads.retry(nightId: eveningId)
        }
        loading = false
        // A stop added here saves with no bucket. Each one must be ranked (or removed) before
        // the sheet closes; stops that were already on the night are left as they are.
        rankingAdded = true
        rankNextAddedStop()
    }

    /// After Save: opens the rank sheet for the first added stop that still has no bucket, or
    /// closes Edit Night once every added stop is ranked or removed. Runs again each time that
    /// sheet closes. It asks the database each time instead of working down a list, so a stop
    /// whose sheet closed without ranking opens again rather than being skipped.
    /// Does nothing before Save, so a re-rank opened by hand doesn't close the sheet.
    private func rankNextAddedStop() {
        guard rankingAdded else { return }
        if let next = addedStopsToRank(eveningId: eveningId, opened: openedStopIds, db: model.db).first {
            rerank = .stop(next)
        } else {
            isPresented = false
        }
    }

    /// The rank sheet for a stop added in this sheet gets "Remove this stop" (and no close
    /// button). Nil for everything else: a night, a stop that was already on the night, or any
    /// re-rank opened by hand before Save.
    private func removeAction(for target: RerankTarget) -> (() -> Void)? {
        guard rankingAdded, case .stop(let sid) = target, !openedStopIds.contains(sid) else { return nil }
        return { removeAddedStop(sid) }
    }

    /// Takes an added stop back off the night: the same as removing it on the timeline and
    /// saving again. Save already inserted its row; `updateNight` deletes rows for stops no
    /// longer on the night, and its server writes run in order, so the delete follows that insert.
    /// Photos aren't staged again: a stop added here can't have any yet.
    private func removeAddedStop(_ sid: String) {
        stops.removeAll { $0.tmpId == sid }
        model.updateNight(eveningId: eveningId, title: title, person: person, date: date, stops: stops)
    }
}
