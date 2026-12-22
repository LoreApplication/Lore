import SwiftUI
import LoreCore

/// The signed-in user's want-to-try list, presented as a sheet from Profile.
/// Open items first, done items in a second group; the sort applies inside each.
struct WantToTryView: View {
    @Binding var isPresented: Bool
    /// Your own spots, so Maps import can match saved places to them.
    var knownSpots: [Venue] = []
    @StateObject private var model = WantToTryModel()
    @StateObject private var searcher = VenueSearcher()
    @AppStorage("wantToTrySort") private var sort: WantToTrySort = .added
    @State private var query = ""
    @State private var adding = false
    @State private var notice: String? = nil
    @State private var addError: String? = nil

    private var typedName: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Maps import: "Bring your saved spots", and Review while spots wait.
                    WantToTryMapsImportSection(knownSpots: knownSpots) {
                        Task { await model.refresh() }
                    }
                    addSection
                    sortRow
                    listSection
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .refreshable { await model.refresh() }
            .task { await model.refresh() }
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

        PrimaryButton(title: adding ? "Adding…" : "Add to list", disabled: adding || typedName.isEmpty) {
            addTyped()
        }
        .padding(.bottom, 20)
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
    private var listSection: some View {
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
            // Lazy: an import can bring hundreds, and only the rows on screen are built.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(open) { item in
                    WantToTryRow(item: item, model: model)
                }
            }
            if !done.isEmpty {
                SectionLabel(n: done.count, unit: "done")
                    .padding(.top, 14)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(done) { item in
                        WantToTryRow(item: item, model: model)
                    }
                }
            }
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

// MARK: - Row

/// One saved place or night: the name, when it was added (or done), the user's
/// note, and a menu to edit the note or remove the row.
private struct WantToTryRow: View {
    let item: SBWantToTry
    @ObservedObject var model: WantToTryModel
    @State private var editing = false
    @State private var draft = ""
    @State private var busy = false
    @State private var error: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(Theme.caption.weight(.semibold))
                    // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundColor(item.isDone ? Theme.textSecondary : Theme.accent)
                    .frame(width: 28, height: 28)
                    .background(item.isDone ? Theme.border.opacity(0.5) : Theme.accentWash)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.placeName)
                        .font(Theme.body.weight(.semibold))
                        .foregroundColor(item.isDone ? Theme.textSecondary : Theme.text)
                        .strikethrough(item.isDone, color: Theme.textSecondary)
                    Text(meta).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                if busy {
                    ProgressView().scaleEffect(0.7).frame(width: Theme.minTarget, height: Theme.minTarget)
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
                            .foregroundColor(Theme.textSecondary)
                            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Options for \(item.placeName)")
                }
            }

            if editing {
                TextField("What do you want to try there?", text: $draft, axis: .vertical)
                    .font(Theme.body)
                    .lineLimit(1...4)
                    .padding(10)
                    .background(Theme.surface).cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.fieldBorder, lineWidth: 1))
                    .padding(.leading, 38)
                HStack(spacing: 16) {
                    Spacer()
                    Button("Cancel") { editing = false; error = nil }
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    Button("Save note") { saveNote() }
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                        .disabled(busy)
                }
            } else if let note = item.note, !note.isEmpty {
                Text(note)
                    .font(Theme.caption).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 38)
            }

            if let error = error {
                Text(error).font(Theme.caption).foregroundColor(Theme.accent)
                    .padding(.leading, 38)
            }
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
        .failureHaptic(error)
    }

    private var hasNote: Bool { !(item.note ?? "").isEmpty }

    private var icon: String {
        if item.isDone { return "checkmark" }
        return item.sourceNightId == nil ? "mappin" : "moon.stars"
    }

    /// "Place · added 2h ago", "Night · done yesterday".
    private var meta: String {
        let kind = item.sourceNightId == nil ? "Place" : "Night"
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
            // On success the row leaves the list, so only a failure needs handling.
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
                    ProgressView().scaleEffect(0.6).tint(foreground)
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
                    ProgressView().scaleEffect(0.6).tint(foreground)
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
