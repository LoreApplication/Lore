import SwiftUI
import LoreCore

/// The signed-in user's want-to-try list, presented as a sheet from Profile.
/// Open items first, done items in a second group; the sort applies inside each.
/// Each group is a photo grid: a place shows a photo taken there, a saved night its first one. A
/// place opens its page, a night opens that night.
struct WantToTryView: View {
    /// Your own nights: what's at each place, and the spots Maps import can match saved places to.
    @ObservedObject var library: AppModel
    @Binding var isPresented: Bool
    @StateObject private var model: WantToTryModel
    /// The Lists tab's own, so a place page opened from here saves to the same lists.
    private let lists: UserListsModel?
    @ObservedObject private var placeNights: PlaceNightsStore
    @ObservedObject private var blocks = BlockList.shared
    @StateObject private var searcher = VenueSearcher()
    @AppStorage("wantToTrySort") private var sort: WantToTrySort = .added
    @State private var query = ""
    @State private var adding = false
    @State private var notice: String? = nil
    @State private var addError: String? = nil
    @State private var openedPlace: PlaceRef? = nil
    @State private var openedNight: OpenedNight? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `saved` and `lists`: the screen's own, when it has them. `placeNights` is for tests and
    /// screenshots.
    @MainActor
    init(library: AppModel, isPresented: Binding<Bool>, saved: WantToTryModel? = nil,
         lists: UserListsModel? = nil, placeNights: PlaceNightsStore? = nil) {
        _library = ObservedObject(wrappedValue: library)
        _isPresented = isPresented
        _model = StateObject(wrappedValue: saved ?? WantToTryModel())
        self.lists = lists
        _placeNights = ObservedObject(wrappedValue: placeNights ?? PlaceNightsStore.shared)
    }

    private var typedName: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Two tiles a row; one at the accessibility text sizes, so names have room.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Theme.spaceMD, alignment: .top),
              count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        let index = placeNights.index(for: library, blocked: blocks.ids)
        let places = model.items.filter { UserLists.nightId($0.sourceNightId) == nil }.map(\.placeRef)
        let nightIds = model.items.compactMap(\.sourceNightId)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Maps import: "Bring your saved spots", and Review while spots wait.
                    WantToTryMapsImportSection(knownSpots: Array(library.db.items.values)) {
                        Task { await model.refresh() }
                    }
                    addSection
                    sortRow
                    listSection(index)
                }
                .padding(18)
            }
            .loaderFades(!model.loaded)
            .background(Theme.background.ignoresSafeArea())
            .refreshable {
                await model.refresh()
                await placeNights.refresh(maxAge: 0)
                await placeNights.loadCovers(places: places, nightIds: nightIds, index: index)
            }
            .task { await model.refresh() }
            .task { await placeNights.refresh() }
            // Signed photo links: loads them, and reloads before they expire.
            .signedPhotoReload(id: PlaceCoversKey(places: places, nightIds: nightIds, index: index)) {
                await placeNights.loadCovers(places: places, nightIds: nightIds, index: index)
            }
            .navigationDestination(item: $openedPlace) {
                PlacePageView(place: $0, model: library, wantToTry: model, lists: lists, store: placeNights)
            }
            .nightSheet($openedNight, model: library)
            .navigationTitle("Want to try")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .failureHaptic(addError)
        .closesForRanking()
    }

    // MARK: Add

    @ViewBuilder
    private var addSection: some View {
        FieldLabel(label: "Add a place")
            .padding(.bottom, 6)
        ZStack(alignment: .trailing) {
            AppTextField(placeholder: "Search or type a name…", text: $query)
                .submitLabel(.done)
                .onSubmit { addTyped() }
                .onChange(of: query) { _, q in
                    searcher.update(query: q)
                    if !q.isEmpty { notice = nil; addError = nil }
                }
            if searcher.isSearching || adding {
                ProgressView().scaleEffect(0.7).padding(.trailing, 10)
            }
        }
        .padding(.bottom, 8)

        if !searcher.results.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                    Button(action: { addResult(r) }) {
                        HStack(spacing: 10) {
                            Image(systemName: r.category.icon).foregroundColor(Theme.accent)
                                .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).font(Theme.body.weight(.semibold))
                                    .foregroundColor(Theme.text).lineLimit(1)
                                if let tag = r.tag {
                                    Text(tag).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "bookmark").foregroundColor(Theme.textSecondary)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                    }
                    .disabled(adding)
                    .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                }
            }
            .background(Theme.surface).cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            .padding(.bottom, 8)
        } else if searcher.hasError {
            Text("Couldn't reach search. Type the name and tap Add.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .padding(.bottom, 8)
        }

        if let err = addError {
            Text(err).font(Theme.caption).foregroundColor(Theme.accent)
                .padding(.bottom, 8)
        } else if let info = notice {
            Text(info).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .padding(.bottom, 8)
        }

        // Only once there's something to add, so the places sit near the top.
        if adding || !typedName.isEmpty {
            PrimaryButton(title: adding ? "Adding…" : "Add to list", disabled: adding || typedName.isEmpty) {
                addTyped()
            }
            .padding(.bottom, 20)
        }
    }

    // MARK: Sort

    private var sortRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.arrow.down")
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
            ForEach(WantToTrySort.allCases) { option in
                let on = sort == option
                Button(action: { sort = option }) {
                    Text(option.label).font(Theme.caption.weight(.semibold))
                        .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(on ? Theme.accent : Theme.surface)
                        .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                        .clipShape(Capsule())
                        .minTapTarget()
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.bottom, 6)
    }

    // MARK: List

    @ViewBuilder
    private func listSection(_ index: PlaceIndex) -> some View {
        if let err = model.loadError {
            VStack(alignment: .leading, spacing: 6) {
                Text("Couldn't load your list. \(err)")
                    .font(Theme.caption).foregroundColor(Theme.accent)
                Button("Try again") { Task { await model.refresh() } }
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            }
            .padding(.vertical, 8)
        }

        if !model.loaded {
            ScreenLoading(screen: .saved, padding: 30)
        } else if model.items.isEmpty {
            if model.loadError == nil { emptyState }
        } else {
            let open = model.openItems(sortedBy: sort)
            let done = model.doneItems(sortedBy: sort)
            SectionLabel(n: open.count, unit: "to try")
            if open.isEmpty {
                Text("Everything here is done. Add a place again to want it again.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.vertical, 6)
            }
            grid(open, index)
            if !done.isEmpty {
                SectionLabel(n: done.count, unit: "done")
                    .padding(.top, 14)
                grid(done, index)
            }
        }
    }

    private func grid(_ items: [SBWantToTry], _ index: PlaceIndex) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.spaceLG) {
            ForEach(items) { item in
                WantToTryTile(item: item,
                              face: placeNights.face(of: item.placeRef, sourceNightId: item.sourceNightId,
                                                     index: index, blocked: blocks.ids),
                              model: model, onOpen: { open(item) })
            }
        }
    }

    private func open(_ item: SBWantToTry) {
        FaceliftHaptics.play(.open)
        if let nightId = UserLists.nightId(item.sourceNightId) {
            openedNight = OpenedNight(id: nightId)
        } else {
            openedPlace = item.placeRef
        }
    }

    private var emptyState: some View {
        ScreenEmpty(screen: .saved)
    }

    // MARK: Actions

    /// A typed name: try to resolve it for coordinates but keep the typed name.
    /// A name that never resolves keeps lat, lng, and place id nil.
    private func addTyped() {
        let name = typedName
        guard !name.isEmpty, !adding else { return }
        FaceliftHaptics.answer()
        adding = true; notice = nil; addError = nil
        let typed = query
        Task {
            let place = await classifyVenue(name)
            let result = await model.add(.place(place, name: name))
            finish(result, name: name, typed: typed)
        }
    }

    /// A search result: resolve it for coordinates, keep the name that was shown.
    private func addResult(_ r: PlaceResult) {
        guard !adding else { return }
        FaceliftHaptics.answer()
        adding = true; notice = nil; addError = nil
        let typed = query
        Task {
            let full = await searcher.resolve(r)
            let result = await model.add(.place(full, name: r.name))
            finish(result, name: r.name, typed: typed)
        }
    }

    /// `typed`: what was in the field when the add started. Anything typed since is the next
    /// place, and stays.
    private func finish(_ result: WantToTrySaveResult, name: String, typed: String) {
        adding = false
        switch result {
        case .added:
            if query == typed { query = "" }
        case .alreadyOpen:
            if query == typed { query = "" }
            notice = "\(name) is already on your list."
        case .failed(let message):
            addError = "\(name) wasn't saved. \(message)"
        }
    }
}

// MARK: - Tile

/// One saved place or night: its picture, the name, when it was added (or done), the user's note,
/// and a menu to edit the note or remove it. The picture and the words open it.
private struct WantToTryTile: View {
    let item: SBWantToTry
    let face: PlaceFace
    @ObservedObject var model: WantToTryModel
    let onOpen: () -> Void
    @State private var editing = false
    @State private var draft = ""
    @State private var busy = false
    @State private var error: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Button(action: onOpen) { picture }
                .buttonStyle(.pressResponse)
                .accessibilityHidden(true)
                .overlay(alignment: .topTrailing) { options }

            Button(action: onOpen) { words }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(WantToTryPhotos.accessibilityLabel(
                    name: item.placeName, meta: meta, note: editing ? nil : item.note))
                .accessibilityHint(isNight ? "Opens the night" : "Opens the place")
                .accessibilityAddTraits(.isButton)

            if editing {
                TextField("What do you want to try there?", text: $draft, axis: .vertical)
                    .font(Theme.body)
                    .lineLimit(1...4)
                    .padding(10)
                    .background(Theme.surface).cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.fieldBorder, lineWidth: 1))
                // Stacked when the two don't fit side by side in a half-width tile.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        cancelButton
                        saveButton
                    }
                    VStack(alignment: .trailing, spacing: Theme.spaceMD) {
                        saveButton
                        cancelButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if let error = error {
                Text(error).font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isNight: Bool { UserLists.nightId(item.sourceNightId) != nil }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.placeName)
                .font(Theme.body.weight(.semibold))
                .foregroundColor(item.isDone ? Theme.textSecondary : Theme.text)
                .strikethrough(item.isDone, color: Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(meta).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !editing, hasNote {
                Text(item.note ?? "")
                    .font(Theme.caption).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceXS)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// A square: a photo taken there (or the saved night's), else the shared fallback.
    private var picture: some View {
        PlaceThumb(face: face, isNight: isNight, looksAround: true)
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) { if item.isDone { doneBadge } }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
    }

    /// Marks a done item.
    private var doneBadge: some View {
        Image(systemName: "checkmark")
            .font(Theme.caption.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundColor(Theme.textSecondary)
            .frame(width: 28, height: 28)
            .background(Theme.surface)
            .clipShape(Circle())
            .padding(Theme.spaceSM)
    }

    /// The options menu, in the picture's corner so the name gets the tile's full width.
    @ViewBuilder
    private var options: some View {
        if busy {
            ProgressView().scaleEffect(0.7)
                .frame(width: 30, height: 30)
                .background(Theme.surface)
                .clipShape(Circle())
                .frame(width: Theme.minTarget, height: Theme.minTarget)
        } else {
            Menu {
                Button(action: startEditing) {
                    Label(hasNote ? "Edit note" : "Add note", systemImage: "pencil")
                }
                Button(role: .destructive, action: remove) {
                    Label("Remove", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(Theme.body.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Theme.surface)
                    .clipShape(Circle())
                    .frame(width: Theme.minTarget, height: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(item.placeName)")
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { editing = false; error = nil }
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
    }

    private var saveButton: some View {
        Button("Save note") { saveNote() }
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            .disabled(busy)
    }

    private var hasNote: Bool { !(item.note ?? "").isEmpty }

    /// "Place · added 2h ago", "Night · done yesterday".
    private var meta: String {
        let kind = isNight ? "Night" : "Place"
        let when: String
        if let done = item.doneAt {
            when = agoPhrase(done).map { "done \($0)" } ?? "done"
        } else {
            when = agoPhrase(item.createdAt).map { "added \($0)" } ?? ""
        }
        return when.isEmpty ? kind : "\(kind) · \(when)"
    }

    private func startEditing() {
        draft = item.note ?? ""
        error = nil
        editing = true
    }

    private func saveNote() {
        busy = true; error = nil
        Task {
            let err = await model.updateNote(item, to: draft)
            busy = false
            if let err = err {
                error = "Note wasn't saved. \(err)"
            } else {
                editing = false
            }
        }
    }

    private func remove() {
        busy = true; error = nil
        Task {
            // On success the tile leaves the list, so only a failure needs handling.
            if let err = await model.delete(item) {
                busy = false
                error = "Couldn't remove it. \(err)"
            }
        }
    }
}

/// "2h ago", "yesterday", "3d ago" from a Supabase timestamp; nil if it won't parse.
private func agoPhrase(_ iso: String) -> String? {
    let t = timeAgo(iso)
    if t.isEmpty { return nil }
    return t == "Yesterday" ? "yesterday" : "\(t) ago"
}

// MARK: - Save bookmarks

/// A small Save control that puts one place, or one whole night, on the signed-in
/// user's want-to-try list. Separate from the "Need to try this" reaction.
/// A failed save shows an alert (or goes to `onFailure`) and the bookmark stays empty.
struct SaveToListButton: View {
    /// Identifies what this control saves. Search rows get reused for other
    /// places, so saved and saving state is kept per key, not per control.
    let key: String
    let makeDraft: () async -> WantToTryDraft
    var title: String? = nil
    var onDark = false
    /// When set, a failed save is reported here instead of this control's own
    /// alert. Use it where the row can disappear before the save finishes
    /// (search suggestions), so a view that stays on screen shows the error.
    var onFailure: ((String) -> Void)? = nil

    @State private var pendingKeys: Set<String> = []
    @State private var savedKeys: Set<String> = []
    @State private var errorText: String? = nil

    init(draft: WantToTryDraft, title: String? = nil, onDark: Bool = false) {
        self.key = normalizedPlaceName(draft.placeName) + "|" + (draft.sourceNightId ?? "")
        self.makeDraft = { draft }
        self.title = title
        self.onDark = onDark
    }

    /// For rows that resolve the place (for coordinates) only once Save is tapped.
    init(key: String, title: String? = nil, onDark: Bool = false,
         onFailure: ((String) -> Void)? = nil,
         makeDraft: @escaping () async -> WantToTryDraft) {
        self.key = key
        self.makeDraft = makeDraft
        self.title = title
        self.onDark = onDark
        self.onFailure = onFailure
    }

    private var saving: Bool { pendingKeys.contains(key) }
    private var saved: Bool { savedKeys.contains(key) }

    /// Want to try has no way in at launch ("Try this night" replaced it): the control draws
    /// nothing while `WantToTryFlags.showsEntryPoints` is off. Its code stays for later.
    var body: some View {
        if WantToTryFlags.showsEntryPoints { control.failureHaptic(errorText) }
    }

    @ViewBuilder
    private var control: some View {
        Button(action: save) {
            HStack(spacing: 4) {
                if saving {
                    ProgressView().progressViewStyle(RouteProgressStyle(inTint: true)).scaleEffect(0.6).tint(foreground)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .font(Theme.caption.weight(.semibold))
                }
                if let title = title {
                    Text(saved ? "Saved" : title).font(Theme.caption.weight(.semibold))
                }
            }
            .foregroundColor(foreground)
            .padding(.horizontal, title == nil ? 0 : 10)
            .frame(minWidth: 30, minHeight: 28)
            .background(capsuleFill)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(capsuleStroke, lineWidth: 1))
            // The capsule is drawn as before; the target around it is 44 × 44 pt.
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved ? "Saved to Want to try" : "Save to Want to try")
        .alert("Couldn't save", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var foreground: Color {
        if onDark { return Theme.onAccent }
        return saved ? Theme.accent : Theme.textSecondary
    }

    private var capsuleFill: Color {
        guard title != nil else { return .clear }
        if onDark { return Theme.onAccent.opacity(0.18) }
        return saved ? Theme.accentWash : Theme.surface
    }

    private var capsuleStroke: Color {
        guard title != nil, !onDark else { return .clear }
        return saved ? Theme.accent : Theme.border
    }

    private func save() {
        guard !saving, !saved else { return }
        let target = key
        let report = onFailure
        pendingKeys.insert(target)
        Task {
            let draft = await makeDraft()
            let result = await draft.save()
            pendingKeys.remove(target)
            switch result {
            case .added, .alreadyOpen:
                FaceliftHaptics.success()
                savedKeys.insert(target)
            case .failed(let message):
                let text = "\(draft.placeName) wasn't saved. \(message)"
                if let report = report { report(text) } else { errorText = text }
            }
        }
    }
}

/// The Save control on a feed card's stop line. Pick one stop to save it as a
/// place (venue name, no night id). This never saves the whole night.
struct SaveStopsMenu: View {
    let names: [String]
    var onDark = false

    @State private var saving: Set<String> = []
    @State private var saved: Set<String> = []
    @State private var errorText: String? = nil

    init(stops: [FeedStop], onDark: Bool = false) {
        var seen = Set<String>()
        var unique: [String] = []
        for s in stops {
            let key = normalizedPlaceName(s.name)
            if !key.isEmpty && seen.insert(key).inserted { unique.append(s.name) }
        }
        self.names = unique
        self.onDark = onDark
    }

    /// Want to try has no way in at launch ("Try this night" replaced it): the control draws
    /// nothing while `WantToTryFlags.showsEntryPoints` is off. Its code stays for later.
    var body: some View {
        if WantToTryFlags.showsEntryPoints { control.failureHaptic(errorText) }
    }

    @ViewBuilder
    private var control: some View {
        Menu {
            Section("Save a stop to Want to try") {
                ForEach(names, id: \.self) { name in
                    let key = normalizedPlaceName(name)
                    Button(action: { save(name) }) {
                        Label(name, systemImage: saved.contains(key) ? "bookmark.fill" : "bookmark")
                    }
                    .disabled(saving.contains(key) || saved.contains(key))
                }
            }
        } label: {
            Group {
                if !saving.isEmpty {
                    ProgressView().progressViewStyle(RouteProgressStyle(inTint: true)).scaleEffect(0.6).tint(foreground)
                } else {
                    Image(systemName: saved.isEmpty ? "bookmark" : "bookmark.fill")
                        .font(Theme.caption.weight(.semibold))
                }
            }
            .foregroundColor(foreground)
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Save a stop to Want to try")
        .alert("Couldn't save", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var foreground: Color {
        if onDark { return Theme.onAccent }
        return saved.isEmpty ? Theme.textSecondary : Theme.accent
    }

    private func save(_ name: String) {
        let key = normalizedPlaceName(name)
        guard !saving.contains(key), !saved.contains(key) else { return }
        saving.insert(key)
        Task {
            let result = await WantToTryDraft(placeName: name).save()
            saving.remove(key)
            switch result {
            case .added, .alreadyOpen:
                saved.insert(key)
            case .failed(let message):
                errorText = "\(name) wasn't saved. \(message)"
            }
        }
    }
}
