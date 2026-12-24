import SwiftUI
import LoreCore

/// Where Edit night opens. The night page's ••• opens it on the part it named: "Add a stop" on
/// the add-a-stop search (focused), "Add photos" on the stops (each stop takes its photos). The
/// shared route's Edit opens it on that stop.
enum EditNightFocus: Equatable {
    case details, addStop, photos
    case stop(String)

    static let addStopAnchor = "edit-night-add-stop"
    static let stopsAnchor = "edit-night-stops"

    /// The section to scroll to, or nil to open at the top.
    var anchor: String? {
        switch self {
        case .details: return nil
        case .addStop: return Self.addStopAnchor
        case .photos: return Self.stopsAnchor
        // Each stop's card goes by the stop's id (`TimelineSection`).
        case .stop(let id): return id
        }
    }
}

struct EditNightView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    var focus: EditNightFocus = .details
    @FocusState private var searchFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var title: String = ""
    @State private var date: String = ""
    @State private var stops: [StopDraft] = []
    @State private var loading = false
    @State private var tagFetch: NightTagFetch = .idle
    /// The night's tags have been asked for (whatever came back).
    @State private var tagsChecked = false
    /// The night or stop being re-ranked (sheet). Re-rank saves on its own when it finishes.
    @State private var rerank: RerankTarget? = nil
    /// Set by Save when this sheet added stops. Each one is held here, unsaved, and gets the
    /// stop rank sheet in turn; once ranked it is saved with its rank in one call, and if the
    /// user removes it nothing is saved. Edit Night closes when none is left (`rankNextNewStop`).
    @State private var newStops: EditNightNewStops? = nil

    // Stop photos
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Stop ids when the sheet opened; a stop's offset here is its best guess at `sort_order`.
    @State private var openedStopIds: [String] = []
    /// The night has been read into the fields.
    @State private var populated = false
    @State private var photoIndex = NightPhotoIndex()
    /// A stop's picked photos are still loading. Save reads them once, then the sheet closes.
    @State private var photosLoading = false

    /// A seed night ("e1") or one whose insert never ran has no server row for photos to point at.
    private var nightIsOnServer: Bool { isServerUUID(eveningId) }

    /// The night as an invite shows it (`InviteNightPreview`). The drafts here don't keep map
    /// spots, so each stop's comes from the saved stop.
    private var invitePreview: InviteNightPreview {
        InviteNightPreview(title: title, date: date, isPrivate: nil, stops: stops.map { s in
            let saved = model.db.items[s.tmpId]
            return InviteNightPreview.Stop(name: s.name, subtype: s.subtype,
                                           latitude: s.latitude ?? saved?.latitude,
                                           longitude: s.longitude ?? saved?.longitude)
        })
    }

    /// Stops with no server row can't take photos (there's nothing for stop_id to reference), so
    /// they show this instead of a picker. A stop added in this sheet has no row until it is ranked
    /// after Save; for the rest it's only known once the stops fetch has worked. Without this, a new stop's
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
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "What was the night?")
                        AppTextField(placeholder: "e.g. WV Holiday Bar Crawl", text: $title)
                            // Simulator tests find the field by this, not its example (LoreAppUITests).
                            .accessibilityIdentifier("night.name")
                    }
                    EditNightPeople(model: model, nightId: eveningId,
                                    tagged: model.friendsOn(eveningId, fetch: tagFetch),
                                    tagsKnown: tagsChecked || !SupabaseAPI.isUUID(eveningId),
                                    nightTitle: title, preview: invitePreview)
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "When?")
                        // Like the logging screen's pill: no future days, and VoiceOver says "When".
                        DatePicker(NightDate.accessibilityLabel, selection: NightDate.selection($date),
                                   in: NightDate.pickable(), displayedComponents: .date)
                        .labelsHidden()
                    }
                    if model.db.evenings[eveningId] != nil { EditNightOnlyMe(model: model, nightId: eveningId) }

                    if model.rerankEnabled, model.db.evenings[eveningId] != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Ranking")
                            // At accessibility sizes the button goes under the rank, so neither is cut off.
                            let large = typeSize.isAccessibilitySize
                            let row = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                : AnyLayout(HStackLayout(spacing: 10))
                            row {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(nightRankLine)
                                        .font(Theme.title)
                                        .foregroundColor(Theme.text)
                                    ChoiceCardView.MetaLine(line: nightBandLine)
                                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                }
                                if !large { Spacer(minLength: 8) }
                                Button(action: { FaceliftHaptics.play(.open); rerank = .night(eveningId) }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.up.arrow.down").font(Theme.caption).fontWeight(.semibold)
                                        Text(model.db.eveningBucket[eveningId] == nil ? "Rank night" : "Re-rank night").font(Theme.caption).fontWeight(.semibold)
                                    }
                                    .foregroundColor(Theme.onAccent)
                                    .padding(.horizontal, 13).padding(.vertical, 8)
                                    .background(Theme.accent)
                                    .clipShape(large ? AnyShape(RoundedRectangle(cornerRadius: Theme.radiusMD)) : AnyShape(Capsule()))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                        }
                    }

                    StopPhotoRetryBanner(nightId: eveningId)

                    if let loose = photoIndex.unattached[eveningId], !loose.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            FieldLabel(label: "Night photos")
                            PhotoStrip(urls: loose, size: 72, cover: coverControl)
                        }
                    }

                    // Existing stops, on the timeline
                    if !stops.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.spaceSM) {
                            FieldLabel(label: "Stops")
                            Text(model.rerankEnabled
                                 ? "Set each stop's time with − / +, or drag the time to scrub. Re-rank a stop within its category."
                                 : "Set each stop's time with − / +, or drag the time to scrub.")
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
                                photoBlockers: photoBlockers,
                                cover: coverControl
                            )
                        }
                        .id(EditNightFocus.stopsAnchor)
                    }

                    // Add another stop
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        FieldLabel(label: "Add a stop")

                        // Category picker
                        WrapHStack(spacing: 6) {
                            ForEach(Category.allCases) { cm in
                                let on = newCat == cm
                                Button(action: { FaceliftHaptics.selection(); newCat = cm }) {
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
                                    .focused($searchFocused)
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
                    .id(EditNightFocus.addStopAnchor)

                    PrimaryButton(title: loading ? "Saving…" : "Save changes",
                                  disabled: loading || newStops != nil || photosLoading
                                    || stops.contains(where: { $0.pending })) {
                        save()
                    }
                    .padding(.top, Theme.spaceXS)
                }
                .padding(18)
            }
            .onAppear { openOnFocus(proxy) }
            // Nothing changes under a save that is waiting for its photos.
            .allowsHitTesting(!loading)
            }
            .onPreferenceChange(PhotosLoadingKey.self) { photosLoading = $0 }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Edit night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }
                        .foregroundColor(Theme.textSecondary)
                        .disabled(loading)
                }
            }
        }
        // Once: appearing again (a picker over the whole screen closing) mustn't undo what was edited.
        .onAppear {
            guard !populated else { return }
            populated = true
            populate()
        }
        .task {
            guard SupabaseAPI.isUUID(eveningId) else { return }
            tagFetch = await NightTagFetch.load(nightIds: [eveningId])
            tagsChecked = true
        }
        .signedPhotoReload(id: uploads.landed) { await loadPhotos() }
        // While new stops are being ranked, Edit Night can't be swiped away underneath.
        .interactiveDismissDisabled(newStops != nil || loading)
        .sheet(item: $rerank, onDismiss: rankNextNewStop) { target in
            RerankView(target: target, model: model,
                       isPresented: Binding(
                        get: { rerank != nil },
                        set: { if !$0 { rerank = nil } }
                       ),
                       newStop: newStopRanking(for: target))
        }
    }

    /// Opened from the night page's •••: scrolls to the part it named once the sheet is up.
    private func openOnFocus(_ proxy: ScrollViewProxy) {
        guard let anchor = focus.anchor else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation { proxy.scrollTo(anchor, anchor: .top) }
            if focus == .addStop { searchFocused = true }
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
        guard let b = model.db.eveningBucket[eveningId] else { return "See where it lands" }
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
        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true, covers: true)
        guard !Task.isCancelled else { return }
        // A failed reload (offline, or only the stops fetch failed) keeps the photos and stop ids
        // from the last good one.
        if index.shouldReplace(photoIndex) { photoIndex = index }
        await NightCoverStore.shared.load(nightIds: [eveningId])
    }

    /// "Set as cover" on a long press of a saved photo, or in its pager. Your own night only.
    private var coverControl: NightCoverControl? {
        guard nightIsOnServer, let photos = photoIndex.refsByNight[eveningId], !photos.isEmpty else { return nil }
        return NightCoverControl.own(nightId: eveningId, photos: photos,
                                     starredStopIds: photoIndex.starredStopIds[eveningId] ?? [])
    }

    private func populate() {
        guard let ev = model.db.evenings[eveningId] else { return }
        title = ev.title
        date = ev.date
        openedStopIds = ev.stopIds.filter { model.db.items[$0] != nil }
        stops = StopDraft.saved(ev.stopIds.compactMap { model.db.items[$0] }, highlights: model.db.highlights)
    }

    // MARK: Add stop

    private func addTypedStop() {
        let nm = newName.trimmingCharacters(in: .whitespaces)
        guard !nm.isEmpty else { return }
        LNHaptics.play(.soft)
        let tmpId = IDGen.next()
        let chosen = newCat
        stops.append(StopDraft(tmpId: tmpId, name: nm, category: newCat, highlight: false, pending: true,
                               timeMinutes: newStopTime(after: stops.map(\.timeMinutes))))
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
        LNHaptics.play(.soft)
        let tmpId = IDGen.next()
        let chosen = newCat
        stops.append(StopDraft(tmpId: tmpId, name: r.name, category: newCat, highlight: false,
                               pending: true, timeMinutes: newStopTime(after: stops.map(\.timeMinutes))))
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
        // The sheet stays open after Save while new stops are ranked. A second Save would
        // stage the same photos again and start the ranking over, so it only runs once.
        guard newStops == nil, !loading else { return }
        FaceliftHaptics.answer()
        loading = true
        // Photos not encoded yet are encoded off the main thread first, with the sheet held as it
        // is under "Saving…". Then everything saves in the same order as when none are waiting.
        let photos = stops.flatMap(\.photos)
        guard nightIsOnServer, !UploadJPEGs.missing(photos).isEmpty else { return finishSave() }
        let userId = SupabaseAPI.shared.userId
        Task { @MainActor in
            await UploadJPEGs.encode(photos)
            // Logged out meanwhile: nothing is saved or queued under the next account.
            guard isStillSignedIn(as: userId) else { return }
            finishSave()
        }
    }

    /// A night always has a name: with the field cleared it keeps the one it had, or gets the name
    /// Lore gives a night.
    static func titleToSave(_ typed: String, was: String?, date: String, username: String) -> String {
        let kept = singleLineText(typed)
        if !kept.isEmpty { return kept }
        let old = singleLineText(was ?? "")
        return old.isEmpty ? autoTitle(date: date, username: username) : old
    }

    @MainActor
    private func finishSave() {
        // Only stops that were on the night when the sheet opened can have a server row.
        let picked = stops.filter { !$0.photos.isEmpty && openedStopIds.contains($0.tmpId) }
        // Stops this sheet added. `updateNight` saves everything else and holds these back:
        // each is saved only once it is ranked, with its rank (below).
        let added = Set(newStopIds(current: stops.map { $0.tmpId }, opened: openedStopIds))
        // Who was there saves on its own (`EditNightPeople`): the night keeps the people it has now.
        let timeline = model.updateNight(eveningId: eveningId,
                                         title: Self.titleToSave(title, was: model.db.evenings[eveningId]?.title,
                                                                 date: date, username: SupabaseAPI.shared.storedUsername ?? ""),
                                         person: model.db.evenings[eveningId]?.person ?? "",
                                         date: date, stops: stops, opened: openedStopIds)
        model.hallOfFame.dateChanged(nightId: eveningId, day: date)
        // Photos go against stop rows that already existed when the sheet opened. A stop added
        // here has no row until it is ranked, so its photos wait until the next edit.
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
        let held = stops.filter { added.contains($0.tmpId) }.map { s in
            UnsavedStop(id: s.tmpId, name: s.name, category: s.category, subtype: s.subtype,
                        area: s.area, price: s.price, highlight: s.highlight,
                        timeMinutes: s.savedTime, latitude: s.latitude, longitude: s.longitude)
        }
        guard !held.isEmpty else {
            isPresented = false
            return
        }
        newStops = EditNightNewStops(nightId: eveningId, timeline: timeline, stops: held)
        rankNextNewStop()
    }

    // MARK: New stops: ranked, then saved with the rank

    /// After Save: opens the stop rank sheet for the next new stop still waiting, or closes
    /// Edit Night once every new stop is ranked or removed. Runs again each time that sheet
    /// closes. A stop whose sheet closed without being ranked or removed is still waiting, so
    /// it opens again rather than being skipped.
    /// Does nothing before Save, so a re-rank opened by hand doesn't close the sheet.
    private func rankNextNewStop() {
        guard var queue = newStops else { return }
        let next = queue.nextToRank(in: model.db)
        newStops = queue
        if let next = next {
            rerank = .stop(next.id)
        } else {
            isPresented = false
        }
    }

    /// The rank sheet's setup for a stop this sheet added; nil for anything else (a night, a
    /// stop that was already on the night, or any re-rank opened by hand before Save).
    private func newStopRanking(for target: RerankTarget) -> NewStopRanking? {
        guard let queue = newStops, case .stop(let sid) = target, queue.isNew(sid) else { return nil }
        return NewStopRanking(
            db: queue.rankingDatabase(for: sid, from: model.db) ?? model.db,
            onRanked: { ranked in finishNewStop(sid, ranked: ranked) },
            onRemove: { removeNewStop(sid) })
    }

    /// The new stop is ranked: add it, and save it with its rank in one call. If the sheet's
    /// copy somehow has no rank for it, nothing is saved and it stays waiting.
    private func finishNewStop(_ sid: String, ranked: AppDatabase) {
        guard var queue = newStops,
              let result = queue.finishRanking(sid, ranked: ranked, into: model.db) else { return }
        newStops = queue
        model.saveRankedNewStop(result.db, params: result.params)
    }

    /// "Remove this stop": the stop is dropped. It was never saved, so nothing is sent.
    private func removeNewStop(_ sid: String) {
        guard var queue = newStops, queue.waiting.contains(where: { $0.id == sid }) else { return }
        queue.remove(sid)
        newStops = queue
        stops.removeAll { $0.tmpId == sid }
    }
}
