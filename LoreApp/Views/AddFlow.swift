import SwiftUI
import LoreCore

/// Logging a night: one screen (name + stops), ranking, the reveal, then "Who was there?".
/// Per Noah's Dec 9 call, who you were with is optional and asked after the reveal.
struct AddFlowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    @Binding var didLogNight: Bool
    @State private var flow: FlowState
    /// Lore accounts tagged on this night. Picked after the reveal, so the night is saved by then.
    @State private var tags = TagDraft()

    /// `prefill` starts somewhere other than the logging screen ("Rank it too" starts at ranking).
    init(model: AppModel, auth: AuthModel, isPresented: Binding<Bool>, didLogNight: Binding<Bool>,
         prefill: FlowState? = nil) {
        self.model = model
        self.auth = auth
        _isPresented = isPresented
        _didLogNight = didLogNight
        _flow = State(initialValue: prefill ?? FlowState())
    }

    var body: some View {
        VStack {
            switch flow.phase {
            case "log":
                LogNightView(flow: $flow, auth: auth,
                             note: flow.heldNightId == nil ? nil : heldDraftNote,
                             onClose: closeLog)
            case "rank":
                if model.historyState.isLoaded {
                    // "Rank it too" opens straight on ranking, so it needs its own way out.
                    RankStepView(flow: $flow, tags: tags, model: model,
                                 onClose: flow.taggedFromNightId == nil ? nil : closeRankItToo)
                } else {
                    // Ranking needs the user's other nights. Until they've loaded, the night is
                    // kept on the phone, and ranking starts here the moment they arrive.
                    HeldNightStepView(onBack: flow.taggedFromNightId == nil ? { flow.phase = "log" } : nil,
                                      onClose: closeFlow)
                        .onAppear { flow.heldNightId = model.holdNight(flow) }
                }
            case "reveal":
                if let result = flow.result {
                    // A friend's night you ranked already says who you were with.
                    RevealStepView(result: result, onDone: {
                        if flow.taggedFromNightId == nil { flow.phase = "who" } else { finish() }
                    })
                }
            case "who":
                WhoWasThereView(person: $flow.person, tagged: $tags.night,
                                onSave: { person, friends in
                                    if let id = flow.result?.nightId {
                                        model.addPeople(nightId: id, person: person, friends: friends)
                                    }
                                    finish()
                                },
                                onSkip: finish)
            default:
                EmptyView()
            }
        }
        .padding(18)
        .background(Theme.background)
        .interactiveDismissDisabled()
    }

    /// Leaves without saving (nothing is committed before ranking finishes). A night held on the
    /// phone stays held: the waiting screen promised it is kept.
    private func closeFlow() { isPresented = false }

    /// The log screen's X. A held night is this screen's draft, so closing keeps it, with any
    /// change made just now; emptied of stops, it is thrown away.
    private func closeLog() {
        if let id = flow.heldNightId {
            if flow.stops.isEmpty { model.discardHeld(id: id) } else { model.holdNight(flow) }
        }
        isPresented = false
    }

    /// Closing "Rank it too" at the ranking step (the history is in): nothing to keep, as before.
    private func closeRankItToo() {
        if let id = flow.heldNightId { model.discardHeld(id: id) }
        isPresented = false
    }

    /// Under "New night out" when the screen holds a night kept on the phone.
    private var heldDraftNote: String {
        model.historyState.isLoaded
            ? "Saved on this phone while your nights loaded."
            : "Saved on this phone. You'll rank it as soon as your nights load."
    }

    private func finish() {
        didLogNight = true
        isPresented = false
    }
}

/// The ranking step while the user's other nights haven't loaded (offline, or a slow load).
/// The night is already kept on the phone; closing keeps it, and Lore opens it again (as the
/// one-screen log's draft) once the nights are in. If this screen is still up then, ranking
/// starts right here.
struct HeldNightStepView: View {
    static let title = "How did it stack up?"
    static let sub = "Your other nights are still loading."
    static let message = "This night is saved on this phone. You'll rank it as soon as your nights load."

    var onBack: (() -> Void)? = nil
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: Self.title, sub: Self.sub, onBack: onBack, onClose: onClose)
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                ProgressView()
                Text(Self.message)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }
}

// MARK: - One screen: name and stops

struct LogNightView: View {
    @Binding var flow: FlowState
    @ObservedObject var auth: AuthModel
    /// A line under the title: says the night on screen is one kept on the phone (held while the
    /// history loaded). Nil for a new night.
    var note: String? = nil
    var onClose: () -> Void
    /// A stop's picked photos are still loading. Ranking reads them once, at the end.
    @State private var photosLoading = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var ready: Bool {
        !flow.stops.isEmpty && !flow.stops.contains(where: { $0.pending }) && !photosLoading
    }

    var body: some View {
        // Standard text: the form scrolls above "Rank this night", which sits in a bar with a
        // hairline, so it never covers a stop or a photo. Accessibility text: the button follows
        // the form inside the scroll view, so the helper text is never cut by a pinned bar.
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                StepHeader(title: "New night out", sub: note, onClose: onClose)

                dateRow

                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    FieldLabel(label: "Name the night (optional)")
                    AppTextField(placeholder: "e.g. Tacos and a long walk", text: $flow.title, wraps: true)
                }

                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    FieldLabel(label: "Stops")
                    StopSearchField(stops: $flow.stops)
                    if flow.stops.isEmpty {
                        Text("Search each place the night took you.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Star the stop that made the night. Times reorder the list.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        TimelineSection(stops: $flow.stops)
                    }
                }
            }
            .padding(.bottom, Theme.spaceLG)
        } actions: {
            PrimaryButton(title: "Rank this night →", disabled: !ready) {
                // A night name is one line: no newline is ever saved (see `singleLineText`).
                flow.title = singleLineText(flow.title)
                if flow.title.isEmpty {
                    flow.title = autoTitle(date: flow.date, username: auth.currentUsername)
                }
                flow.phase = "rank"
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onPreferenceChange(PhotosLoadingKey.self) { photosLoading = $0 }
        .onAppear {
            if let prefill = auth.prefillNightDate {
                flow.date = prefill
                auth.prefillNightDate = nil
            }
        }
    }

    /// "When" and the date pill on one row; at accessibility text sizes the pill gets a full-width
    /// row under the label, so it stays one line instead of wrapping into a tall oval.
    private var dateRow: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
        return layout {
            FieldLabel(label: "When")
            if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.spaceSM) }
            // One fixed format ("Dec 6, 2026"); the real picker sits invisibly on top.
            DatePillLabel(text: formatDateLabelLong(flow.date), fullWidth: typeSize.isAccessibilitySize)
                // VoiceOver reads the picker ("When, Dec 6, 2026"), not the date twice.
                .accessibilityHidden(true)
                .overlay(
                    DatePicker("When", selection: Binding(
                        get: { isoDate(flow.date) ?? Date() },
                        set: { flow.date = isoString($0) }
                    ), in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .modifier(InvisibleButTappable())
                )
        }
    }
}

/// Hides a control that sits on top of its own visible label (the date pill's picker) while it
/// still takes taps and VoiceOver focus. A low opacity alone left a faint second copy of the date
/// showing (at XL text the picker's text is bigger and sits off the pill's label), so its colors
/// are multiplied to clear. The opacity stays above UIKit's 0.01 hit-test cutoff.
struct InvisibleButTappable: ViewModifier {
    func body(content: Content) -> some View {
        content.colorMultiply(.clear).opacity(0.011)
    }
}

/// The date pill's label ("Dec 6, 2026"): one line at any text size, scaling down a little
/// before it would wrap. `fullWidth` stretches it across its row.
struct DatePillLabel: View {
    let text: String
    var fullWidth: Bool = false

    var body: some View {
        Text(text)
            .font(Theme.body).foregroundColor(Theme.text)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
            .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
            .background(Theme.surface)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }
}

// MARK: - After the reveal: who was there

struct WhoWasThereView: View {
    @Binding var person: String
    @Binding var tagged: [SBFriend]
    let onSave: (String, [SBFriend]) -> Void
    let onSkip: () -> Void

    @State private var friends: [SBFriend] = []
    @State private var picking = false
    /// Quick picks shown as chips; everyone else is one tap away in the picker.
    private let quickCount = 8

    private var resolved: String {
        resolvedPerson(typed: person, taggedNames: tagged.map(\.shownName))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    StepHeader(title: "Who was there?", sub: "Tag friends on Lore or type a name. Optional.")

                    if !friends.isEmpty || !tagged.isEmpty {
                        WrapHStack(spacing: Theme.spaceSM) {
                            ForEach(chipFriends) { friend in
                                let on = tagged.contains { $0.id == friend.id }
                                Button { toggle(friend) } label: {
                                    HStack(spacing: Theme.spaceXS) {
                                        FriendAvatar(friend: friend, size: 20)
                                        // Wraps at large text sizes instead of cutting a long name off.
                                        Text(friend.shownName).font(Theme.caption).fontWeight(.semibold)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .foregroundColor(on ? Theme.onAccent : Theme.text)
                                    .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
                                    .background(on ? Theme.accent : Theme.surface)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                                }
                                .accessibilityLabel(friend.shownName)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                    Button { picking = true } label: {
                        Text(friends.count > quickCount ? "Search everyone you follow" : "Find a friend")
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                    }

                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        FieldLabel(label: "Or type a name")
                        AppTextField(placeholder: "A name or nickname", text: $person)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            PrimaryButton(title: "Save", disabled: resolved.isEmpty && tagged.isEmpty) {
                onSave(resolved, tagged)
            }
            Button(action: onSkip) {
                Text("Skip").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.vertical, 10).frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $picking) {
            FriendPicker(title: "Who was there?", selection: $tagged)
        }
        .task {
            friends = (try? await SupabaseAPI.shared.fetchTaggableFriends()) ?? []
        }
    }

    /// Tagged friends first (so a pick from the full list shows up here), then the rest.
    private var chipFriends: [SBFriend] {
        let rest = friends.filter { f in !tagged.contains { $0.id == f.id } }
        return tagged + rest.prefix(max(0, quickCount - tagged.count))
    }

    private func toggle(_ friend: SBFriend) {
        if let i = tagged.firstIndex(where: { $0.id == friend.id }) { tagged.remove(at: i) }
        else { tagged.append(friend) }
    }
}

/// e.g. "Noah's Friday night"
func autoTitle(date: String, username: String) -> String {
    let weekday = isoDate(date).map { d -> String in
        let f = DateFormatter(); f.dateFormat = "EEEE"; return f.string(from: d)
    } ?? "night"
    let name = username.trimmingCharacters(in: .whitespaces)
    let possessive = name.isEmpty ? "Your" : (name.hasSuffix("s") ? "\(name)'" : "\(name)'s")
    return "\(possessive) \(weekday) night"
}

/// Staggers new stops across a typical evening: 7pm, 8:30, 10, 11:30, 1am…
func defaultStopTime(_ existingCount: Int) -> Int {
    let base = 19 * 60            // 7:00 PM
    let step = 90                 // 90 min apart
    let total = base + existingCount * step
    return total >= 24 * 60 ? total - 24 * 60 : total
}

func isoDate(_ s: String) -> Date? {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.date(from: s)
}
func isoString(_ d: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
}

// MARK: - Stop search

/// The search box on the logging screen. A picked result or a typed name becomes a stop
/// right away; search fills in the details. The category menu is for typed names only.
struct StopSearchField: View {
    @Binding var stops: [StopDraft]
    @State private var name = ""
    @State private var cat: Category = .dinner
    @StateObject private var searcher = VenueSearcher()
    /// A failed bookmark save from a suggestion row. Shown here because the row
    /// is gone once the suggestions clear (picking one, tapping +).
    @State private var bookmarkError: String? = nil
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(spacing: Theme.spaceSM) {
                ZStack(alignment: .trailing) {
                    TextField("Search a place", text: $name, prompt: Text(""))
                        .focused($searchFocused)
                        .modifier(WrappingPlaceholder(text: "Search a place", isShown: name.isEmpty) {
                            searchFocused = true
                        })
                        .font(Theme.body)
                        .submitLabel(.done)
                        .onSubmit(addStop)
                        .padding(Theme.spaceMD).padding(.trailing, searcher.isSearching ? 24 : 0)
                        .background(Theme.surface).cornerRadius(Theme.radiusMD)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
                        .onChange(of: name) { _, newVal in searcher.update(query: newVal) }
                    if searcher.isSearching {
                        ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                    }
                }
                if !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Menu {
                        Picker("Category", selection: $cat) {
                            ForEach(Category.allCases) { c in Label(c.label, systemImage: c.icon).tag(c) }
                        }
                    } label: {
                        Image(systemName: cat.icon).foregroundColor(Theme.accent)
                            .frame(width: 46, height: 46).background(Theme.accentWash).cornerRadius(Theme.radiusMD)
                    }
                    .accessibilityLabel("Category: \(cat.label)")
                    Button(action: addStop) {
                        Image(systemName: "plus").foregroundColor(Theme.onAccent)
                            .frame(width: 46, height: 46).background(Theme.accent).cornerRadius(Theme.radiusMD)
                    }
                    .accessibilityLabel("Add \(name) as a stop")
                }
            }

            if !searcher.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                        HStack(spacing: 0) {
                            Button(action: { pickSuggestion(r) }) {
                                HStack(spacing: Theme.spaceMD) {
                                    Image(systemName: r.category.icon).foregroundColor(Theme.accent)
                                        .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        PlaceMeta(area: r.area, price: r.price)
                                    }
                                    Spacer()
                                    Image(systemName: "plus").foregroundColor(Theme.textSecondary).accessibilityHidden(true)
                                }
                                .padding(.leading, Theme.spaceMD).padding(.trailing, Theme.spaceXS).padding(.vertical, 10)
                            }
                            // Save for later: adds the venue to the want-to-try list,
                            // not to tonight's stops. Resolves it first for coordinates.
                            SaveToListButton(key: r.name, onFailure: { bookmarkError = $0 }) {
                                let full = await searcher.resolve(r)
                                return .place(full, name: r.name)
                            }
                            .padding(.trailing, Theme.spaceSM)
                        }
                        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                    }
                }
                .background(Theme.surface).cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
            } else if searcher.hasError {
                Text("Couldn't reach search. Type the name and tap +.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { bookmarkError != nil },
            set: { if !$0 { bookmarkError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bookmarkError ?? "")
        }
    }

    private func addStop() {
        let nm = name.trimmingCharacters(in: .whitespaces)
        guard !nm.isEmpty else { return }
        let tmpId = IDGen.next()
        let chosen = cat
        stops.append(StopDraft(tmpId: tmpId, name: nm, category: cat, highlight: false, pending: true,
                               timeMinutes: defaultStopTime(stops.count)))
        name = ""; searcher.update(query: "")
        Task {
            // The stop is already on the night. Search only fills in the details, and the
            // picked category stays when it can't.
            let r = await classifyVenue(nm)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].apply(r, chosen: chosen, chosenSubtype: nil, typed: true)
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let tmpId = IDGen.next()
        let chosen = r.category
        stops.append(StopDraft(tmpId: tmpId, name: r.name, category: r.category, highlight: false,
                               pending: true, timeMinutes: defaultStopTime(stops.count)))
        name = ""; searcher.update(query: "")
        Task {
            let full = await searcher.resolve(r)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].apply(full, chosen: chosen, chosenSubtype: nil, typed: false)
            }
        }
    }
}
