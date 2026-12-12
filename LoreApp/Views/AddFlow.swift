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
    @State private var tagged: [SBFriend] = []
    /// The rank step's session. Made only once your nights have loaded (see `startRankingIfReady`).
    @State private var rankSession: RankSession? = nil
    /// New night out's draft on this phone. A new night only: "Rank it too" keeps none.
    @StateObject private var draft: LogDraftSession

    /// The space around every step of the flow.
    static let edgePadding: CGFloat = 18

    /// `prefill` starts somewhere other than the logging screen ("Rank it too" starts at ranking).
    /// `draftStore` is the phone's own store unless a test passes one.
    init(model: AppModel, auth: AuthModel, isPresented: Binding<Bool>, didLogNight: Binding<Bool>,
         prefill: FlowState? = nil, draftStore: LogDraftStore? = nil) {
        self.model = model
        self.auth = auth
        _isPresented = isPresented
        _didLogNight = didLogNight
        let start = prefill ?? FlowState()
        _flow = State(initialValue: start)
        let keepsDraft = LogDraftSession.keepsDraft(start)
        _draft = StateObject(wrappedValue: LogDraftSession(store: keepsDraft ? draftStore ?? .shared : nil))
    }

    var body: some View {
        VStack {
            switch flow.phase {
            case "log":
                LogNightView(flow: $flow, auth: auth, draft: draft, held: heldDraft, onClose: closeFlow)
            case "rank":
                if let session = rankSession {
                    // "Rank it too" opens straight on ranking, so it needs its own way out.
                    RankStepView(flow: $flow, session: session, model: model,
                                 onClose: flow.taggedFromNightId == nil ? nil : closeRankItToo)
                } else {
                    // Your nights haven't loaded yet: ranking now would rank against an empty list.
                    // The night is kept on the phone (`arriveAtRanking`), and ranking starts here
                    // the moment they arrive.
                    HeldNightStepView(gate: model.rankGate,
                                      onRetry: { model.loadLibraryForRanking() },
                                      onBack: flow.taggedFromNightId == nil ? backToDetails : nil,
                                      onClose: closeFlow)
                }
            case "reveal":
                if let result = flow.result {
                    // A friend's night you ranked already says who you were with.
                    RevealStepView(result: result, onDone: {
                        if flow.taggedFromNightId == nil { flow.phase = "who" } else { finish() }
                    })
                }
            case "who":
                WhoWasThereView(person: $flow.person, tagged: $tagged,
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
        .padding(Self.edgePadding)
        .background(Theme.background)
        .interactiveDismissDisabled()
        // Ranking commits the night just before the reveal, so the draft has done its job.
        .onChange(of: flow.phase) { _, phase in
            if phase == "reveal" { draft.nightSaved() }
        }
        // Starts loading your nights now if the launch load failed, so they are usually in by
        // the time the details are done. Logging the details doesn't need them; ranking does.
        .onAppear {
            model.loadLibraryForRanking()
            arriveAtRanking()
        }
        .onChange(of: flow.phase) { _, _ in arriveAtRanking() }
        .onChange(of: model.rankGate) { _, _ in startRankingIfReady() }
        // A held night's copy on the phone follows every edit, as a new night's draft does.
        .onChange(of: LogDraftSignature(flow)) { _, _ in model.saveHeldEdits(flow) }
    }

    /// On the rank step: starts ranking, or, while your nights haven't loaded, keeps this night on
    /// the phone and tries loading them once more. Only on arriving here and from Try again, never
    /// on a failed load itself (`AppModel` retries those with growing waits).
    private func arriveAtRanking() {
        guard flow.phase == "rank" else { return }
        startRankingIfReady()
        guard rankSession == nil else { return }
        flow.heldNightId = model.holdNight(flow)
        // The held copy is this night's only copy from here: a draft left behind too would come
        // back as a second night.
        draft.nightHeld()
        model.loadLibraryForRanking()
    }

    /// Makes the rank step's session once the flow is on ranking and your nights have loaded.
    /// Until then the rank step waits (`HeldNightStepView`); a session is never made from the empty
    /// list, which would put the night at "#1 of 1".
    private func startRankingIfReady() {
        guard flow.phase == "rank", rankSession == nil else { return }
        rankSession = model.newNightRankSession(flow)
    }

    /// From the rank step's wait, back to the night's details, kept as they were.
    private func backToDetails() { flow.phase = "log" }

    /// Leaves without saving (nothing is committed before ranking finishes). A night held on the
    /// phone stays held: the waiting screen promised it is kept.
    private func closeFlow() { isPresented = false }

    /// Closing "Rank it too" at the ranking step (your nights are in): nothing to keep, as before.
    private func closeRankItToo() {
        discardHeldNight()
        isPresented = false
    }

    private func discardHeldNight() {
        if let id = flow.heldNightId { model.discardHeld(id: id) }
    }

    /// What the log screen needs to know when the night on it is one kept on the phone.
    private var heldDraft: HeldDraft? {
        guard flow.heldNightId != nil else { return nil }
        return HeldDraft(note: model.historyState.isLoaded
                            ? "Saved on this phone while your nights loaded."
                            : "Saved on this phone. You'll rank it as soon as your nights load.",
                         onDiscard: discardHeldNight)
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
/// After a failed load it says so and offers Try again; Lore also keeps trying by itself.
/// Same header as the rank step, so the screen settles into ranking without a jump.
struct HeldNightStepView: View {
    static let title = "How did it stack up?"
    static let sub = "Your other nights are still loading."
    static let message = "This night is saved on this phone. You'll rank it as soon as your nights load."
    static let failedMessage = "Couldn't load your nights. A new night is ranked against them, so check your connection and try again."

    let gate: RankStepGate
    let onRetry: () -> Void
    /// Back to the night's details (kept as they were).
    var onBack: (() -> Void)? = nil
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: Self.title, sub: gate == .loading ? Self.sub : nil, onBack: onBack, onClose: onClose)
            // Scrolls, so the largest text sizes never cut the message off.
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    switch gate {
                    case .loading:
                        HStack(alignment: .top, spacing: Theme.spaceSM) {
                            ProgressView().accessibilityLabel("Loading your nights")
                            kept
                        }
                    case .failed:
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Self.failedMessage)
                                .font(Theme.caption).foregroundColor(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                            TextLinkButton(title: "Try again", action: onRetry)
                        }
                        kept
                    case .rank:
                        // Only for the moment before the session is made: the header alone.
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var kept: some View {
        Text(Self.message)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A night kept on the phone (`AppModel.holdNight`) while it is open on the log screen. The screen
/// is its draft then, not `LogDraftSession`'s.
struct HeldDraft {
    /// Under "New night out".
    let note: String
    /// Deletes the copy on the phone.
    let onDiscard: () -> Void
}

// MARK: - One screen: name and stops

struct LogNightView: View {
    @Binding var flow: FlowState
    @ObservedObject var auth: AuthModel
    /// Saves what's entered as a draft on this phone and decides what the X does. The default
    /// keeps no draft (layout tests).
    @ObservedObject var draft = LogDraftSession(store: nil)
    /// Set when the night on screen is one kept on the phone until your nights load. Nil for a
    /// new night.
    var held: HeldDraft? = nil
    var onClose: () -> Void
    /// A stop's picked photos are still loading. Ranking reads them once, at the end.
    @State private var photosLoading = false
    /// "Discard this night?" is showing.
    @State private var confirmDiscard = false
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
                StepHeader(title: "New night out",
                           sub: held?.note ?? (draft.restored ? LogDraftSession.restoredNote : nil),
                           onClose: closeTapped)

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
            PrimaryButton(title: "Rank this night →", disabled: !ready, action: rankTapped)
        }
        .scrollDismissesKeyboard(.interactively)
        // Not the system dialog: iOS 26 draws that as a see-through glass popover, and the form's
        // title and date showed through its text. This card is solid, at every text size.
        .overlay {
            if confirmDiscard {
                DiscardNightDialog(onDiscard: discardAndClose,
                                   // Nothing to save here: every edit is already on the phone.
                                   onKeepForLater: held == nil ? nil : onClose,
                                   onKeepEditing: { confirmDiscard = false })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: confirmDiscard)
        .onPreferenceChange(PhotosLoadingKey.self) { photosLoading = $0 }
        .onAppear {
            // Morning debrief's date, then a saved draft (which wins) on an empty new night.
            draft.begin(&flow, prefillDate: auth.prefillNightDate)
            // Only when set: writing nil again still publishes, re-rendering the whole app.
            if auth.prefillNightDate != nil { auth.prefillNightDate = nil }
        }
        // Every change (name, date, a stop, its time, star or photos) updates the draft.
        .onChange(of: LogDraftSignature(flow)) { _, _ in draft.flowChanged(flow) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapCloseNotification)) { _ in
            closeTapped()
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapKeepEditingNotification)) { _ in
            confirmDiscard = false
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapDiscardNotification)) { _ in
            if confirmDiscard { discardAndClose() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapKeepForLaterNotification)) { _ in
            if confirmDiscard, held != nil { onClose() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapRankNotification)) { _ in
            if ready { rankTapped() }
        }
        #endif
    }

    private func rankTapped() {
        // A night name is one line: no newline is ever saved (see `singleLineText`).
        flow.title = singleLineText(flow.title)
        if flow.title.isEmpty {
            flow.title = autoTitle(date: flow.date, username: auth.currentUsername)
        }
        flow.phase = "rank"
    }

    private func discardAndClose() {
        confirmDiscard = false
        draft.discard()
        held?.onDiscard()
        onClose()
    }

    /// The X: an empty form closes straight away; anything entered asks first. A held night with
    /// its stops taken out has nothing left to rank, so it counts as empty.
    private func closeTapped() {
        let action = held != nil && flow.stops.isEmpty ? .closeNow : draft.closeAction(for: flow)
        switch action {
        case .closeNow:
            discardAndClose()
        case .confirmDiscard:
            // `DiscardNightDialog` is part of this screen, so a keyboard left up would cover its
            // buttons and keep typing into the form behind it.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
            confirmDiscard = true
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
                    TextLinkButton(title: friends.count > quickCount ? "Search everyone you follow"
                                                                     : "Find a friend") { picking = true }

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

/// Stored night dates are Gregorian on every phone (see `storedDayFormatter` in LoreCore).
func isoDate(_ s: String) -> Date? { storedDayDate(s) }
func isoString(_ d: Date) -> String { storedDayString(d) }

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

// MARK: - "Discard this night?"

/// "Discard this night?" as a solid card over a dimmed screen, at every text size. iOS 26's own
/// dialog is see-through glass, so the form behind it showed through the text.
/// Tapping the dimmed area keeps editing.
struct DiscardNightDialog: View {
    static let title = "Discard this night?"
    static let message = "What you've entered for this night will be deleted."
    static let keepForLaterMessage = "It's saved on this phone. Discard deletes it. Keep for later lets you rank it another time."

    let onDiscard: () -> Void
    /// Only for a night already kept on the phone until your nights load: closes and keeps it.
    var onKeepForLater: (() -> Void)? = nil
    let onKeepEditing: () -> Void

    var body: some View {
        ZStack {
            // Well out past the flow's padding and the home indicator's strip, so the whole sheet
            // dims, not just its content. The sheet clips whatever reaches past its edges.
            Color.black.opacity(0.45)
                .padding(-AddFlowView.edgePadding - 80)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onKeepEditing)
                .accessibilityHidden(true)
            // At the largest sizes the card is taller than the screen, so it scrolls.
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .padding(Theme.spaceLG)
        }
        // One container, so VoiceOver stays inside the whole dialog: on its own `.isModal` would go
        // to each text and button separately. The two-finger scrub keeps editing.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onKeepEditing)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text(Self.title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(onKeepForLater == nil ? Self.message : Self.keepForLaterMessage)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Theme.spaceSM) {
                outlined("Discard", Theme.destructive, action: onDiscard)
                if let onKeepForLater { outlined("Keep for later", Theme.text, action: onKeepForLater) }
                PrimaryButton(title: "Keep editing", action: onKeepEditing)
            }
        }
        .padding(Theme.spaceXL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border))
    }

    private func outlined(_ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(color)
                .multilineTextAlignment(.center)
                // The same height as Keep editing (`PrimaryButton`), and at least 44pt.
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.background)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.fieldBorder))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Draft of a new night

/// New night out's draft on this phone: `draft.json` (a `LogDraft`) plus one JPEG per stop photo,
/// in Application Support/LogDraft, laid out like `StopPhotoUploads`. There is one draft at most.
/// Nothing here goes to the server.
@MainActor
final class LogDraftStore {
    static let shared = LogDraftStore(
        folder: (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                 ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("LogDraft", isDirectory: true),
        ownerId: { SupabaseAPI.shared.userId })

    let folder: URL
    /// The signed-in account. A draft is saved with it and only restored for the same one.
    private let ownerId: () -> String?
    /// The clock: stamps each save and decides whether a draft is too old to restore (tests set it).
    private let now: () -> Date
    /// Photos already on disk, by identity: each is written once, not on every keystroke.
    private var written: [(image: UIImage, file: String)] = []

    init(folder: URL, ownerId: @escaping () -> String?, now: @escaping () -> Date = Date.init) {
        self.folder = folder
        self.ownerId = ownerId
        self.now = now
    }

    private var draftURL: URL { folder.appendingPathComponent("draft.json") }

    var hasDraft: Bool { FileManager.default.fileExists(atPath: draftURL.path) }

    /// The draft as it is on disk.
    func savedDraft() -> LogDraft? {
        (try? Data(contentsOf: draftURL)).flatMap { try? JSONDecoder().decode(LogDraft.self, from: $0) }
    }

    /// The photo files in the draft's folder (for tests and the leftover sweep).
    func photoFiles() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".jpg") }.sorted()
    }

    /// Writes the flow as the draft. New photos are written first, then the JSON, and only then
    /// are photos that left the draft deleted, so a crash part way never leaves the JSON naming a
    /// missing file. False when the draft couldn't be written.
    @discardableResult
    func save(_ flow: FlowState) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            ErrorReporter.shared.report(error, source: "LogDraftStore.save folder")
            return false
        }
        var keep: [(image: UIImage, file: String)] = []
        let stops = flow.stops.map { s in
            LogDraftStop(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                         subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                         latitude: s.latitude, longitude: s.longitude,
                         photoFiles: s.photos.compactMap { file(for: $0, keep: &keep) })
        }
        let draft = LogDraft(ownerId: ownerId(), title: flow.title, date: flow.date, stops: stops,
                             savedAt: now())
        do {
            try JSONEncoder().encode(draft).write(to: draftURL, options: .atomic)
        } catch {
            ErrorReporter.shared.report(error, source: "LogDraftStore.save draft")
            // The JSON on disk is still the last one, which may name photos that just left the
            // draft: keep those files, and remember the new ones so a later save can tidy up.
            let known = Set(written.map(\.file))
            written += keep.filter { !known.contains($0.file) }
            return false
        }
        let kept = Set(keep.map(\.file))
        for old in written where !kept.contains(old.file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(old.file))
        }
        written = keep
        return true
    }

    /// The saved draft as a new night's flow on New night out, or nil when there is none. A draft
    /// that can't be used (another account's, unreadable, another version, or last saved more than
    /// 7 days ago) is deleted with its photos. A stop that was still looking up its place comes
    /// back as typed; a photo whose file is gone is left out.
    func load() -> FlowState? {
        guard let data = try? Data(contentsOf: draftURL) else {
            // Photos left by a save that never got to its JSON.
            clear()
            return nil
        }
        guard let draft = try? JSONDecoder().decode(LogDraft.self, from: data),
              LogDraftRules.canRestore(draft, ownerId: ownerId(), now: now()) else {
            clear()
            return nil
        }
        var loaded: [(image: UIImage, file: String)] = []
        var flow = FlowState()
        flow.title = draft.title
        flow.date = draft.date
        flow.stops = draft.stops.map { s in
            var stop = StopDraft(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                                 subtype: s.subtype, area: s.area, price: s.price, pending: false,
                                 timeMinutes: s.timeMinutes, latitude: s.latitude, longitude: s.longitude)
            for name in s.photoFiles {
                let file = (name as NSString).lastPathComponent
                if let image = UIImage(contentsOfFile: folder.appendingPathComponent(file).path) {
                    stop.photos.append(image)
                    loaded.append((image, file))
                }
            }
            return stop
        }
        written = loaded
        // Any other photo in the folder belongs to no draft.
        let named = Set(loaded.map(\.file))
        for file in photoFiles() where !named.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
        return flow
    }

    /// Deletes the draft and its photos.
    func clear() {
        written = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// The photo's file in the draft, writing it the first time it is seen.
    private func file(for image: UIImage, keep: inout [(image: UIImage, file: String)]) -> String? {
        if let known = written.first(where: { $0.image === image }) ?? keep.first(where: { $0.image === image }) {
            if !keep.contains(where: { $0.file == known.file }) { keep.append(known) }
            return known.file
        }
        guard let jpeg = image.uploadJPEG() else { return nil }
        let file = "\(UUID().uuidString.lowercased()).jpg"
        do {
            try jpeg.write(to: folder.appendingPathComponent(file), options: .atomic)
        } catch {
            ErrorReporter.shared.report(error, source: "LogDraftStore.save photo")
            return nil
        }
        keep.append((image, file))
        return file
    }
}

/// One opening of New night out and its draft: puts a saved draft back when the screen opens,
/// saves on every change, decides what the X does, and deletes the draft on Discard or once the
/// night is ranked and saved. With no store (Rank it too, layout tests) nothing is kept.
@MainActor
final class LogDraftSession: ObservableObject {
    /// Shown under "New night out" when the screen opened on a saved draft.
    static let restoredNote = "Picked up where you left off."

    let store: LogDraftStore?
    /// The screen opened on a saved draft.
    @Published private(set) var restored = false
    /// The date the empty form opened with (today, or Morning debrief's day). Set by `begin`.
    private(set) var startDate: String? = nil
    /// Discarded, closed or saved: nothing after this writes the draft again (a photo that
    /// finishes loading as the sheet slides away, say).
    private(set) var ended = false
    /// The form as it is in the draft on disk, or nil when there is none. Putting a draft back
    /// changes the form, so the screen reports a change nobody made; this is how it's told apart
    /// from an edit.
    private var onDisk: LogDraftSignature? = nil

    init(store: LogDraftStore?) {
        self.store = store
    }

    /// Only a new night keeps a draft: not "Rank it too", nothing that starts past logging, and not
    /// a held night, which has its own copy on the phone (`AppModel.holdNight`).
    static func keepsDraft(_ flow: FlowState) -> Bool {
        flow.taggedFromNightId == nil && flow.phase == "log" && flow.heldNightId == nil
    }

    /// Called once, when New night out first appears. Applies Morning debrief's date, then puts
    /// back a saved draft if the form is empty (the draft's own date wins). A form that opens
    /// already filled in is saved as the draft straight away. A held night keeps its own date.
    func begin(_ flow: inout FlowState, prefillDate: String?) {
        guard startDate == nil else { return }
        if let prefillDate, flow.heldNightId == nil { flow.date = prefillDate }
        startDate = flow.date
        guard let store, Self.keepsDraft(flow) else { return }
        if !hasContent(flow), let saved = store.load() {
            flow.title = saved.title
            flow.date = saved.date
            flow.stops = saved.stops
            restored = hasContent(flow)
            // Already on disk as it is: saving it again would restart its 7 days without an edit.
            if restored {
                onDisk = LogDraftSignature(flow)
                return
            }
        }
        flowChanged(flow)
    }

    /// Whether anything has been entered (see `LogDraftRules.hasContent`).
    func hasContent(_ flow: FlowState) -> Bool {
        LogDraftRules.hasContent(title: flow.title, stopCount: flow.stops.count, date: flow.date,
                                 startDate: startDate ?? flow.date)
    }

    /// Saves the draft if it differs from the one on disk, or deletes it once the form is empty
    /// again (and drops the "picked up" note, which no longer describes anything on screen).
    func flowChanged(_ flow: FlowState) {
        guard let store, startDate != nil, !ended, Self.keepsDraft(flow) else { return }
        if hasContent(flow) {
            let signature = LogDraftSignature(flow)
            guard signature != onDisk else { return }
            // After a failed save, the next change is written whatever it is.
            onDisk = store.save(flow) ? signature : nil
        } else {
            store.clear()
            onDisk = nil
            if restored { restored = false }
        }
    }

    func closeAction(for flow: FlowState) -> LogCloseAction {
        LogDraftRules.closeAction(hasContent: hasContent(flow))
    }

    /// The X closed the screen (empty form, or Discard): the draft goes for good.
    func discard() {
        ended = true
        store?.clear()
    }

    /// Ranking finished and the night is committed: the draft has done its job.
    func nightSaved() {
        ended = true
        store?.clear()
    }

    /// The night is now kept as a held night, until your nights load and it can be ranked. From
    /// here that copy follows the edits, and the draft would only bring the same night back twice.
    func nightHeld() {
        ended = true
        store?.clear()
        if restored { restored = false }
    }
}

/// What a draft keeps from the flow, cheap to compare on every change: photos by identity.
struct LogDraftSignature: Equatable {
    struct Stop: Equatable {
        let tmpId: String
        let name: String
        let category: LoreCore.Category
        let highlight: Bool
        let subtype: String?
        let area: String?
        let price: Int?
        let timeMinutes: Int
        let latitude: Double?
        let longitude: Double?
        let photos: [ObjectIdentifier]
    }
    let title: String
    let date: String
    let stops: [Stop]

    init(_ flow: FlowState) {
        title = flow.title
        date = flow.date
        stops = flow.stops.map { s in
            Stop(tmpId: s.tmpId, name: s.name, category: s.category, highlight: s.highlight,
                 subtype: s.subtype, area: s.area, price: s.price, timeMinutes: s.timeMinutes,
                 latitude: s.latitude, longitude: s.longitude, photos: s.photos.map(ObjectIdentifier.init))
        }
    }
}
