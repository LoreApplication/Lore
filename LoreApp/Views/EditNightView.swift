import SwiftUI
import LoreCore

/// Where Edit night opens. The night page's ••• opens it at the top, its "Add a stop" on the
/// add-a-stop search (focused) and its "Add yours" on the stops (each stop takes its photos). The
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

/// The night's place in the list, with "Re-rank night" beside it. At accessibility text sizes the button
/// goes under the rank at full width and at least 44pt tall, so neither is cut off or hard to hit.
struct NightRankingCard: View {
    let rankLine: String
    let bandLine: String
    var isRanked = true
    let onRerank: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let row = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        row {
            VStack(alignment: .leading, spacing: 2) {
                Text(rankLine)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                ChoiceCardView.MetaLine(line: bandLine)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            if !large { Spacer(minLength: 8) }
            Button(action: onRerank) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down").font(Theme.caption).fontWeight(.semibold)
                    Text(isRanked ? "Re-rank night" : "Rank night").font(Theme.caption).fontWeight(.semibold)
                }
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .frame(maxWidth: large ? .infinity : nil, minHeight: large ? 44 : nil)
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

struct EditNightView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    var focus: EditNightFocus = .details
    /// Photos picked already, by stop, and what looks for faces in them: only tests and screenshots pass these.
    var pickedPhotos: [String: [UIImage]] = [:]
    var faceFinder = NightFaceFinder()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    /// The night as an invite shows it (`InviteNightPreview`).
    private var invitePreview: InviteNightPreview {
        InviteNightPreview(title: title, date: date, isPrivate: nil, stops: stops.map { s in
            InviteNightPreview.Stop(name: s.name, subtype: s.subtype, latitude: s.latitude, longitude: s.longitude)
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
                out[s.tmpId] = "This stop is only on this phone, so photos can't be added to it."
            }
        }
        return out
    }

    // Add-a-stop state
    @State private var focusesSearch = false
    /// What's typed in the search and not added.
    @State private var typedPlace = ""
    /// Save was tapped with a place still typed: the line that says so.
    @State private var notAddedYet: String? = nil
    /// Goes up each time Save says so, to scroll to the line.
    @State private var notAddedAsks = 0
    private static let notAddedAnchor = "edit-night-not-added"

    /// The night as it was read into the fields (`hasUnsavedChanges`).
    @State private var openedAs: LogDraftSignature? = nil
    /// The server can move a saved stop (`canChangeStopPlace`): false until it has said so, and then
    /// there is no "Change place".
    @State private var canChangePlace = false
    private struct ChangingStop: Identifiable { let id: String }
    @State private var changing: ChangingStop? = nil
    /// The stop whose people are being changed.
    @State private var choosing: ChangingStop? = nil
    /// Friends' nights linked to this one, for who they have at its stops.
    @StateObject private var shared = SharedNightModel()
    /// "Discard your changes?" is showing.
    @State private var confirmDiscard = false

    var body: some View {
        if model.isShowingSavedLibrary {
            NeedsConnection(title: "Edit night", onClose: { isPresented = false })
        } else {
            editor
        }
    }

    private var editor: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "What was the night?")
                        AppTextField(placeholder: NightName.placeholder, text: $title)
                            // Simulator tests find the field by this, not its example (LoreAppUITests).
                            .accessibilityIdentifier("night.name")
                        if !NightName.isNamed(title) {
                            Text(NightName.prompt)
                                .font(Theme.caption).foregroundColor(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("night.namePrompt")
                        }
                    }
                    EditNightPeople(model: model, nightId: eveningId,
                                    tagged: model.friendsOn(eveningId, fetch: tagFetch),
                                    tagsKnown: tagsChecked || !SupabaseAPI.isUUID(eveningId),
                                    nightTitle: title, preview: invitePreview, newPhotos: stops.flatMap(\.photos),
                                    faceFinder: faceFinder)
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "When?")
                        // Like the logging screen's pill: no future days, and VoiceOver says "When".
                        DatePicker(NightDate.accessibilityLabel, selection: NightDate.selection($date),
                                   in: NightDate.pickable(), displayedComponents: .date)
                        .labelsHidden()
                    }
                    if model.db.evenings[eveningId] != nil { 
                        EditNightOnlyMe(model: model, nightId: eveningId,
                                        tagged: tagFetch.savedFirstNames(on: eveningId, model: model))
                    }

                    if model.rerankEnabled, model.db.evenings[eveningId] != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Ranking")
                            NightRankingCard(rankLine: nightRankLine, bandLine: nightBandLine,
                                             isRanked: model.db.eveningBucket[eveningId] != nil) {
                                FaceliftHaptics.play(.open)
                                rerank = .night(eveningId)
                            }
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
                                 ? "Drag a stop's dot to change its time. Re-rank a stop within its category."
                                 : "Drag a stop's dot to change its time.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            if !nightIsOnServer {
                                Text("This night is only on this phone, so photos can't be added to it.")
                                    .font(Theme.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }
                            TimelineSection(
                                stops: $stops,
                                // Not while it has a new place of another category: its rank there
                                // comes with Save.
                                canRerank: { sid in
                                    guard model.rerankEnabled, let saved = model.db.items[sid] else { return false }
                                    return stops.first { $0.tmpId == sid }?.category == saved.category
                                },
                                rankLabel: { sid in stopRankLine(sid) },
                                onRerank: { sid in rerank = .stop(sid) },
                                onChangePlace: canChangePlace ? { changing = ChangingStop(id: $0) } : nil,
                                faces: faces,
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

                        // The same search as logging, "Someone's place" included.
                        StopSearchField(stops: $stops, city: searchCity, wantsFocus: focusesSearch,
                                        onTyped: { typedPlace = $0; notAddedYet = nil }, onSearchActive: {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                proxy.scrollTo(EditNightFocus.addStopAnchor, anchor: .top)
                            }
                        })
                    }
                    .id(EditNightFocus.addStopAnchor)

                    if let notAddedYet {
                        Text(notAddedYet)
                            .font(Theme.caption).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("editNight.notAdded")
                            .id(Self.notAddedAnchor)
                    }
                }
                .padding(18)
            }
            .onAppear { openOnFocus(proxy) }
            // Save is in the top bar, and the line can be a long way down the page.
            .onChange(of: notAddedAsks) { _, _ in
                // Once the line is on the page.
                DispatchQueue.main.async {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        proxy.scrollTo(Self.notAddedAnchor, anchor: .center)
                    }
                }
            }
            // Nothing changes under a save that is waiting for its photos.
            .allowsHitTesting(!loading)
            }
            .onPreferenceChange(PhotosLoadingKey.self) { photosLoading = $0 }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Edit night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel", action: close)
                        .foregroundColor(Theme.textSecondary)
                        .disabled(loading)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(loading ? "Saving…" : "Save") { save() }
                        .fontWeight(.semibold)
                        .foregroundColor(cantSave ? Theme.textSecondary : Theme.accent)
                        .disabled(cantSave)
                        .accessibilityLabel(loading ? "Saving…" : "Save changes")
                }
            }
        }
        // Once: appearing again (a picker over the whole screen closing) mustn't undo what was edited.
        .onAppear { populateOnce() }
        // Opened before the night was here: it comes in with your nights.
        .onChange(of: model.db.evenings[eveningId] != nil) { _, isHere in
            guard isHere, !populated else { return }
            populateOnce()
            Task { await loadPhotos() }
        }
        .task {
            guard SupabaseAPI.isUUID(eveningId) else { return }
            tagFetch = await NightTagFetch.load(nightIds: [eveningId])
            tagsChecked = true
        }
        .task {
            if LaunchFlags.peopleAtPlaces, nightIsOnServer { await shared.load(nightId: eveningId, meId: SupabaseAPI.shared.userId) }
        }
        .task { if nightIsOnServer { canChangePlace = await SupabaseAPI.shared.canChangeStopPlace() } }
        .sheet(item: $changing) { stop in
            AddStopSheet(stops: $stops, replacing: stop.id, onDone: { changing = nil })
        }
        .sheet(item: $choosing) { stop in
            if let places = placesNow {
                WhoAtPlaceSheet.saved(eveningId, model: model, fetch: tagFetch, places: places, only: stop.id)
            }
        }
        .signedPhotoReload(id: uploads.landed) { await loadPhotos() }
        // While new stops are being ranked, Edit Night can't be swiped away underneath. With changes,
        // the swipe asks, as Cancel does.
        .interactiveDismissDisabled(newStops != nil || loading || hasUnsavedChanges)
        .background(RefusedSwipe(isOn: hasUnsavedChanges, onSwipe: close))
        // The question logging asks (`LogNightView`), over the whole sheet.
        .overlay {
            if confirmDiscard {
                DiscardNightDialog(title: Self.discardTitle, message: Self.discardMessage,
                                   onDiscard: {
                                       FaceliftHaptics.answer(adds: false)
                                       confirmDiscard = false
                                       isPresented = false
                                   },
                                   onKeepEditing: { confirmDiscard = false })
                    .padding(AddFlowView.edgePadding)
                    .transition(.opacity)
            }
        }
        .animation(Facelift.Motion.quick, value: confirmDiscard)
        .sheet(item: $rerank, onDismiss: rankNextNewStop) { target in
            RerankView(target: target, model: model,
                       isPresented: Binding(
                        get: { rerank != nil },
                        set: { if !$0 { rerank = nil } }
                       ),
                       newStop: newStopRanking(for: target))
        }
    }

    /// Who was at a stop, which saves on its own like the people above. Not on one added here and not saved yet.
    private func faces(at stop: String) -> PlaceFaces? {
        placesNow?.faces(at: stop, person: model.db.evenings[eveningId]?.person ?? "") { choosing = ChangingStop(id: stop) }
    }

    private var placesNow: NightPlaces? {
        guard shared.isReady || !nightIsOnServer else { return nil }
        return model.nightPlaces(eveningId, fetch: tagFetch, linked: shared.display, said: shared.said)
    }

    /// Opened from the night page's •••: scrolls to the part it named once the sheet is up.
    private func openOnFocus(_ proxy: ScrollViewProxy) {
        guard let anchor = focus.anchor else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(anchor, anchor: .top) }
            if focus == .addStop { focusesSearch = true }
        }
    }

    /// "#3 of 12" for this night in the user's nights list.
    private var nightRankLine: String {
        let list = model.db.eveningRank
        guard model.db.eveningBucket[eveningId] != nil, let i = list.firstIndex(of: eveningId) else {
            return "Not ranked yet"
        }
        return nightPlaceLabel(position: i + 1, of: list.count)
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

    /// Only once the night is here: a blank form saved over it would take its name and every stop.
    private func populateOnce() {
        guard !populated, let ev = model.db.evenings[eveningId] else { return }
        populated = true
        title = ev.title
        date = ev.date
        openedStopIds = ev.stopIds.filter { model.db.items[$0] != nil }
        stops = StopDraft.saved(ev.stopIds.compactMap { model.db.items[$0] }, highlights: model.db.highlights)
        openedAs = Self.signature(title: title, date: date, stops: stops)
        for i in stops.indices { stops[i].photos += pickedPhotos[stops[i].tmpId] ?? [] }
    }

    // MARK: Closing without saving

    static let discardTitle = "Discard your changes?"
    static let discardMessage = "Anything unsaved will be lost."

    /// What Save would save, to tell whether anything changed since the sheet opened.
    static func signature(title: String, date: String, stops: [StopDraft]) -> LogDraftSignature {
        var flow = FlowState()
        flow.title = title
        flow.date = date
        flow.stops = stops
        return LogDraftSignature(flow)
    }

    /// Closing now would lose something: a change, photos still loading, or a place typed but not added.
    /// Not once it's saved and the new stops are being ranked.
    private var hasUnsavedChanges: Bool {
        guard let openedAs, newStops == nil, !loading else { return false }
        return Self.signature(title: title, date: date, stops: stops) != openedAs || photosLoading
            || Self.notAddedLine(typedPlace) != nil
    }

    private func close() {
        guard hasUnsavedChanges else { isPresented = false; return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        confirmDiscard = true
    }

    // MARK: Add stop

    /// The night's city, for the search.
    private var searchCity: PlaceSearchCity? { PlaceSearchCity.ofNight(stops.map(\.searchSpot)) }

    /// Under the search, when Save was tapped with a place typed but not added. Nil with nothing typed.
    static func notAddedLine(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : "Tap + to add “\(name)”, or clear it to save."
    }

    private var cantSave: Bool {
        !populated || loading || newStops != nil || photosLoading
            || stops.contains(where: { $0.pending }) || !NightName.isNamed(title)
    }

    @MainActor
    private func save() {
        // The sheet stays open after Save while new stops are ranked. A second Save would
        // stage the same photos again and start the ranking over, so it only runs once.
        guard populated, newStops == nil, !loading else { return }
        guard NightName.isNamed(title) else { return }
        // A place typed but not added isn't dropped: it's added or cleared first.
        if let line = Self.notAddedLine(typedPlace) {
            notAddedYet = line
            notAddedAsks += 1
            UIAccessibility.post(notification: .announcement, argument: line)
            return
        }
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

    /// The name Save writes. Blank or whitespace is not a name: the caller leaves the night unsaved.
    /// Existing stored names are left alone until the person types a new one.
    static func titleToSave(_ typed: String, was: String? = nil, date: String = "", username: String = "") -> String {
        _ = (was, date, username)
        return NightName.saved(typed)
    }

    @MainActor
    private func finishSave() {
        // Only stops that were on the night when the sheet opened can have a server row.
        let picked = stops.filter { !$0.photos.isEmpty && openedStopIds.contains($0.tmpId) }
        // Stops this sheet added. `updateNight` saves everything else and holds these back:
        // each is saved only once it is ranked, with its rank (below).
        let added = Set(newStopIds(current: stops.map { $0.tmpId }, opened: openedStopIds))
        // Who was there saves on its own (`EditNightPeople`): the night keeps the people it has now.
        let savedTitle = Self.titleToSave(title)
        guard NightName.isNamed(savedTitle) else {
            loading = false
            return
        }
        let was = model.whoWasAt(eveningId, fetch: tagFetch)
        let timeline = model.updateNight(eveningId: eveningId,
                                         title: savedTitle,
                                         person: model.db.evenings[eveningId]?.person ?? "",
                                         date: date, stops: stops, opened: openedStopIds)
        model.keepOnNight(eveningId, was: was, fetch: tagFetch)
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
                        timeMinutes: s.savedTime, latitude: s.latitude, longitude: s.longitude,
                        leftMinutes: stops.leftToSave(s.tmpId))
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

/// Hears a swipe down that `interactiveDismissDisabled` turned away, which SwiftUI has no callback for:
/// the sheet's delegate is told of it. SwiftUI's own delegate stays behind this one and hears
/// everything, and gets its place back when `isOn` goes false.
private struct RefusedSwipe: UIViewControllerRepresentable {
    let isOn: Bool
    let onSwipe: () -> Void

    func makeUIViewController(context: Context) -> Listener { Listener() }

    func updateUIViewController(_ listener: Listener, context: Context) {
        listener.isOn = isOn
        listener.onSwipe = onSwipe
        listener.settle()
    }

    final class Listener: UIViewController, UIAdaptivePresentationControllerDelegate {
        var isOn = false
        var onSwipe: () -> Void = {}
        /// UIKit asks about it only on the main thread, but through NSObject's own methods below, which
        /// aren't tied to it.
        private nonisolated(unsafe) weak var swiftUI: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            settle()
        }

        func settle() {
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            guard top.presentingViewController != nil, let sheet = top.presentationController else { return }
            if isOn, sheet.delegate !== self {
                swiftUI = sheet.delegate
                sheet.delegate = self
            } else if !isOn, sheet.delegate === self {
                sheet.delegate = swiftUI
            }
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            swiftUI?.presentationControllerDidAttemptToDismiss?(presentationController)
            onSwipe()
        }

        nonisolated override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || swiftUI?.responds(to: aSelector) == true
        }

        nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
            swiftUI?.responds(to: aSelector) == true ? swiftUI : super.forwardingTarget(for: aSelector)
        }
    }
}
