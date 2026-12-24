import SwiftUI
import UniformTypeIdentifiers
import LoreCore

// Maps import's screens (Dec 19 Growth bits mockup, "Share to Lore"):
// - the "Bring your saved spots" card on Want to try (`WantToTryMapsImportSection`)
// - "Bring your Google Maps saves": the three steps, then "Matching your spots", then the result
//   (`MapsImportSheet`), also opened from Settings → Import from Maps
// - Review: spots with no match, to find or skip (`MapsReviewView`)
// - "Save to Want to try" for one place shared from Maps (`SaveToWantToTrySheet`)
// The rules and every line of copy are in LoreCore (MapsImport.swift, MapsLink.swift).

// MARK: - On Want to try

/// The card (until it's closed or an import is done), and a quiet Review row while spots wait.
struct WantToTryMapsImportSection: View {
    var knownSpots: [Venue] = []
    /// After an import or a review: Want to try reloads.
    var onChange: () -> Void = {}

    @State private var showsCard = MapsImportStore().showsCard
    @State private var justDismissed = false
    @State private var waiting = MapsImportStore().reviewCount
    @State private var sheet: Sheet? = nil

    private enum Sheet: String, Identifiable {
        case importSaves, review
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if showsCard {
                MapsImportCardView(onImport: { sheet = .importSaves }, onDismiss: dismissCard)
            } else if justDismissed {
                Text(MapsImportCopy.cardDismissed)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if waiting > 0 {
                reviewRow
            }
        }
        .padding(.bottom, (showsCard || justDismissed || waiting > 0) ? 20 : 0)
        .sheet(item: $sheet, onDismiss: refresh) { shown in
            switch shown {
            case .importSaves:
                MapsImportSheet(knownSpots: knownSpots, isPresented: sheetBinding)
            case .review:
                MapsReviewSheet(isPresented: sheetBinding)
            }
        }
    }

    private var sheetBinding: Binding<Bool> {
        Binding(get: { sheet != nil }, set: { if !$0 { sheet = nil } })
    }

    private var reviewRow: some View {
        Button(action: { sheet = .review }) {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: "mappin.and.ellipse")
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                    .accessibilityHidden(true)
                Text(MapsImportCopy.reviewRow(waiting))
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.spaceSM)
                Image(systemName: "chevron.right")
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
            .frame(minHeight: 44)
            .background(Theme.surface).cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        }
    }

    private func dismissCard() {
        MapsImportStore().cardDismissed = true
        showsCard = false
        justDismissed = true
    }

    private func refresh() {
        let store = MapsImportStore()
        showsCard = store.showsCard
        waiting = store.reviewCount
        onChange()
    }
}

/// "Bring your saved spots": Import from Google Maps, and the Apple Maps line.
struct MapsImportCardView: View {
    let onImport: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            header
            Text(MapsImportCopy.cardText)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            MapsOutlineButton(title: MapsImportCopy.cardAction, icon: "square.and.arrow.down", action: onImport)
                .padding(.top, Theme.spaceXS)
            Text(MapsImportCopy.cardAppleLine)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.spaceLG).padding(.bottom, Theme.spaceLG).padding(.top, Theme.spaceXS)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            Text(MapsImportCopy.cardTitle)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.spaceSM)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 44, height: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
    }
}

/// A second button beside the screen's one `PrimaryButton`: accent text in an outlined capsule.
struct MapsOutlineButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                if let icon {
                    Image(systemName: icon).accessibilityHidden(true)
                }
                Text(title).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.body).fontWeight(.semibold)
            .foregroundColor(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, Theme.spaceSM)
            .overlay(Capsule().stroke(Theme.accent, lineWidth: 1))
            .contentShape(Capsule())
        }
    }
}

// MARK: - "Bring your Google Maps saves"

struct MapsImportSheet: View {
    var knownSpots: [Venue] = []
    @Binding var isPresented: Bool
    @StateObject private var model: MapsImportModel
    @Environment(\.openURL) private var openURL
    @State private var choosingFile = false
    @State private var showsReview = false
    @State private var pasted: MapsSaveRequest? = nil
    @State private var pasteError: String? = nil

    init(knownSpots: [Venue] = [], isPresented: Binding<Bool>) {
        self.knownSpots = knownSpots
        self._isPresented = isPresented
        self._model = StateObject(wrappedValue: MapsImportModel(knownSpots: knownSpots))
    }

    var body: some View {
        NavigationStack {
            content
                .background(Theme.background.ignoresSafeArea())
                // The screen's own headline says it; the bar keeps only Done.
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { closeButton }
                .navigationDestination(isPresented: $showsReview) { MapsReviewView(model: model) }
        }
        .interactiveDismissDisabled(isMatching)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: Self.fileTypes) { result in
            switch result {
            case .success(let url): model.start(fileAt: url)
            // The picker couldn't hand the file over (one only in iCloud, with no signal).
            case .failure: model.errorText = MapsImportCopy.readError(.unreadable)
            }
        }
        .sheet(item: $pasted) { request in
            SaveToWantToTrySheet(place: request.place)
        }
    }

    static let fileTypes: [UTType] = [.zip, .json, .commaSeparatedText]

    private var isMatching: Bool {
        if case .matching = model.phase { return true }
        return false
    }

    @ToolbarContentBuilder private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            if !isMatching {
                Button(MapsImportCopy.done) { isPresented = false }
                    .foregroundColor(Theme.accent)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .steps:
            stepsScreen
        case .matching(let done, let total):
            MapsMatchingView(done: done, total: total, stopping: model.stopping, onStop: { model.stop() })
        case .result(let added, let unmatched):
            resultScreen(added: added,
                         detail: MapsImportCopy.resultDetail(added: added, unmatched: unmatched))
        case .stopped(let added, let waiting):
            resultScreen(added: added,
                         detail: MapsImportCopy.stoppedDetail(added: added, waiting: waiting))
        }
    }

    // MARK: Steps

    private var stepsScreen: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                Text(MapsImportCopy.sheetTitle)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ForEach(MapsImportCopy.steps, id: \.number) { step in
                    MapsStepRow(step: step)
                }
                appleNote
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.spaceMD)
        } actions: {
            stepActions
        }
        .padding(.horizontal, 18)
        .padding(.bottom, Theme.spaceMD)
    }

    private var appleNote: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(MapsImportCopy.appleNote)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(MapsImportCopy.pasteHint)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PasteButton(payloadType: String.self) { strings in
                Task { @MainActor in pastedText(strings.first ?? "") }
            }
            .buttonBorderShape(.capsule)
            .tint(Theme.accent)
            .accessibilityLabel(MapsImportCopy.pasteAction)
            if let pasteError {
                Text(pasteError).font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface).cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private var stepActions: some View {
        VStack(spacing: Theme.spaceSM) {
            if let error = model.errorText {
                Text(error).font(Theme.caption).foregroundColor(Theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MapsOutlineButton(title: MapsImportCopy.openTakeout, icon: "arrow.up.right") {
                openURL(GoogleTakeout.takeoutURL)
            }
            PrimaryButton(title: MapsImportCopy.chooseDownload) { choosingFile = true }
        }
    }

    private func pastedText(_ text: String) {
        guard let place = MapsLink.find(inText: text) else {
            pasteError = MapsImportCopy.pasteNotALink
            return
        }
        pasteError = nil
        pasted = MapsSaveRequest(place: place)
    }

    // MARK: Result

    private func resultScreen(added: Int, detail: String) -> some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Image(systemName: "bookmark.fill")
                    .font(Theme.display).foregroundColor(Theme.accent)
                    .accessibilityHidden(true)
                Text(MapsImportCopy.resultTitle(added: added))
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.spaceXL)
        } actions: {
            VStack(spacing: Theme.spaceSM) {
                // What is in Review now: fewer once some have been found or skipped there.
                if !model.review.isEmpty {
                    MapsOutlineButton(title: MapsImportCopy.reviewAction(model.review.count)) { showsReview = true }
                }
                PrimaryButton(title: MapsImportCopy.done) { isPresented = false }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, Theme.spaceMD)
    }
}

/// One numbered step.
private struct MapsStepRow: View {
    let step: MapsImportCopy.Step

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            Text("\(step.number)")
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.onAccent)
                // Fixed-size circle: cap the numeral so it stays inside at large sizes.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Theme.accent))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(step.detail)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Matching your spots", with how far it's got, and Stop: a long list takes many minutes.
private struct MapsMatchingView: View {
    let done: Int
    let total: Int
    let stopping: Bool
    let onStop: () -> Void

    var body: some View {
        ScreenWithActions {
            progress
        } actions: {
            MapsOutlineButton(title: stopping ? MapsImportCopy.stopping : MapsImportCopy.stop, action: onStop)
                .disabled(stopping)
                .accessibilityIdentifier("mapsImport.stop")
        }
        .padding(.horizontal, 18)
        .padding(.bottom, Theme.spaceMD)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text(MapsImportCopy.matching)
                .font(Theme.display).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(Theme.accent)
            Text(MapsImportCopy.progress(done: done, total: total))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            Text(MapsImportCopy.matchingNote)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Theme.spaceXL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Review

/// Review on its own (from the Want to try row), with its own close.
struct MapsReviewSheet: View {
    @Binding var isPresented: Bool
    @StateObject private var model = MapsImportModel()

    var body: some View {
        NavigationStack {
            MapsReviewView(model: model)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(MapsImportCopy.done) { isPresented = false }
                            .foregroundColor(Theme.accent)
                    }
                }
        }
    }
}

/// Spots with no match: Find it (search for the right place) or Skip.
struct MapsReviewView: View {
    @ObservedObject var model: MapsImportModel
    @State private var finding: SavedSpot? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text(model.review.isEmpty ? MapsImportCopy.reviewEmpty : MapsImportCopy.reviewIntro)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, Theme.spaceXS)
                ForEach(model.review) { spot in
                    MapsReviewRow(spot: spot, onFind: { finding = spot }, onSkip: { model.skip(spot) })
                }
            }
            .padding(18)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(MapsImportCopy.reviewTitle)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $finding) { spot in
            MapsReviewFindSheet(spot: spot) {
                model.resolved(spot)
                finding = nil
            } onCancel: {
                finding = nil
            }
        }
    }
}

private struct MapsReviewRow: View {
    let spot: SavedSpot
    let onFind: () -> Void
    let onSkip: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            VStack(alignment: .leading, spacing: 2) {
                Text(spot.name)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let meta = meta {
                    Text(meta).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            buttons
        }
        .padding(Theme.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface).cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private var meta: String? {
        let parts = [spot.address, spot.list].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var buttons: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: Theme.spaceLG))
        return layout {
            TextLinkButton(title: MapsImportCopy.findAction, action: { FaceliftHaptics.play(.open); onFind() })
            Button(action: { FaceliftHaptics.selection(); onSkip() }) {
                Text(MapsImportCopy.skipAction)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .minTapTarget()
            }
        }
    }
}

/// Search for the place a saved spot is, then save it to Want to try.
private struct MapsReviewFindSheet: View {
    let spot: SavedSpot
    let onSaved: () -> Void
    let onCancel: () -> Void
    @StateObject private var searcher = VenueSearcher()
    @State private var query: String
    @State private var saving = false
    @State private var errorText: String? = nil

    init(spot: SavedSpot, onSaved: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.spot = spot
        self.onSaved = onSaved
        self.onCancel = onCancel
        self._query = State(initialValue: spot.name)
    }

    private var typedName: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    AppTextField(placeholder: "Search a place…", text: $query)
                        .onChange(of: query) { _, q in searcher.update(query: q) }
                    results
                    status
                    PrimaryButton(title: saving ? "Adding…" : "Add to list", disabled: saving || typedName.isEmpty,
                                  busy: saving) { addTyped() }
                        .padding(.top, Theme.spaceSM)
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(MapsImportCopy.findAction)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel", action: onCancel).foregroundColor(Theme.textSecondary)
                }
            }
            .onAppear { searcher.update(query: query) }
        }
        .failureHaptic(errorText)
    }

    @ViewBuilder private var results: some View {
        if !searcher.results.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                    MapsPlaceResultRow(result: r) { save(r) }
                        .disabled(saving)
                }
            }
            .background(Theme.surface).cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        } else if searcher.hasError {
            Text("Couldn't reach search. Type the name and tap Add.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
    }

    @ViewBuilder private var status: some View {
        if let errorText {
            Text(errorText).font(Theme.caption).foregroundColor(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save(_ r: PlaceResult) {
        guard !saving else { return }
        saving = true
        Task {
            let full = await searcher.resolve(r)
            finish(await WantToTryDraft.place(full, name: r.name).save(), name: r.name)
        }
    }

    private func addTyped() {
        let name = typedName
        guard !name.isEmpty, !saving else { return }
        saving = true
        Task {
            let place = await classifyVenue(name)
            finish(await WantToTryDraft.place(place, name: name).save(), name: name)
        }
    }

    private func finish(_ result: WantToTrySaveResult, name: String) {
        saving = false
        switch result {
        case .added, .alreadyOpen: onSaved()
        case .failed(let message): errorText = "\(name) wasn't saved. \(message)"
        }
    }
}

/// A place search result: the category icon, the name and its tag.
private struct MapsPlaceResultRow: View {
    let result: PlaceResult
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: result.category.icon).foregroundColor(Theme.accent)
                    .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.name).font(Theme.body.weight(.semibold))
                        .foregroundColor(Theme.text).lineLimit(2)
                    if let tag = result.tag {
                        Text(tag).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "bookmark").foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, 10)
        }
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}

// MARK: - One shared place

/// "Save to Want to try": the place's name (editable) and Save.
struct SaveToWantToTrySheet: View {
    let place: SharedMapsPlace
    @Environment(\.dismiss) private var dismiss
    @State private var resolved: SharedMapsPlace? = nil
    @State private var name = ""
    @State private var resolving = false
    @State private var saving = false
    @State private var notice: String? = nil
    @State private var errorText: String? = nil

    private var current: SharedMapsPlace { resolved ?? place }
    private var typedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScreenWithActions {
                form
            } actions: {
                saveButton
            }
            .padding(.horizontal, 18)
            .padding(.bottom, Theme.spaceMD)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(MapsImportCopy.saveTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }.foregroundColor(Theme.textSecondary)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await resolve() }
        .failureHaptic(errorText)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: MapsImportCopy.saveNameLabel)
            AppTextField(placeholder: resolving ? MapsImportCopy.saveFindingName : "A place name", text: $name)
            if let address = current.address {
                Text(address).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let errorText {
                Text(errorText).font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice {
                Text(notice).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Theme.spaceLG)
    }

    @ViewBuilder private var saveButton: some View {
        if notice != nil {
            PrimaryButton(title: MapsImportCopy.done) { dismiss() }
        } else {
            PrimaryButton(title: saving ? "Saving…" : MapsImportCopy.saveAction,
                          disabled: saving || resolving || typedName.isEmpty, busy: saving) { save() }
        }
    }

    private func resolve() async {
        name = place.displayName ?? ""
        guard place.needsResolving else { return }
        resolving = true
        let full = await MapsLinkResolver.resolve(place)
        resolved = full
        if name.isEmpty { name = full.displayName ?? "" }
        resolving = false
    }

    private func save() {
        let placeName = typedName
        guard !placeName.isEmpty, !saving else { return }
        FaceliftHaptics.answer()
        saving = true
        errorText = nil
        let draft = WantToTryDraft(placeName: placeName, lat: current.latitude, lng: current.longitude)
        Task {
            let result = await draft.save()
            saving = false
            switch result {
            case .added: notice = MapsImportCopy.saved(placeName)
            case .alreadyOpen: notice = MapsImportCopy.alreadySaved(placeName)
            case .failed(let message): errorText = "\(placeName) wasn't saved. \(message)"
            }
        }
    }
}

/// RootView: shows "Save to Want to try" for a lore://save link (`MapsSaveRouter`). SwiftUI can't
/// present it over another sheet, so it waits, as a night link does, until nothing else is on
/// screen. A second shared place replaces the one that's open.
struct MapsSaveSheetModifier: ViewModifier {
    @ObservedObject var router: MapsSaveRouter
    let isBusy: () -> Bool
    @State private var shown: MapsSaveRequest?

    func body(content: Content) -> some View {
        content
            .task(id: router.request?.id) { await showWaiting() }
            .sheet(item: $shown) { request in
                SaveToWantToTrySheet(place: request.place)
            }
    }

    @MainActor
    private func showWaiting() async {
        guard let request = router.request else { return }
        repeat {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
        } while shown == nil && (isBusy() || UIApplication.shared.applicationState != .active)
        shown = request
        // Last: clearing it restarts (cancels) this task.
        router.request = nil
    }
}

extension View {
    /// "Save to Want to try" for a place shared into Lore (lore://save).
    func mapsSaveSheet(isBusy: @escaping () -> Bool) -> some View {
        modifier(MapsSaveSheetModifier(router: .shared, isBusy: isBusy))
    }
}
