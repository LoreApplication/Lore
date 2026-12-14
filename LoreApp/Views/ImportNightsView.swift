import SwiftUI
import LoreCore

/// "Add past nights": suggests nights out from the calendar and photo locations, one card at a
/// time, starting with the past few months. Keep ranks the night through the usual add flow. Opened
/// after Find friends in onboarding, from an empty Nights, and from Settings.
/// Plan: docs/onboarding-imports-plan.md.
struct ImportNightsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    /// Called each time a night is kept and ranked.
    var onKept: () -> Void = {}
    @StateObject private var imports: NightImportModel
    /// The kept night on its way through the add flow.
    @State private var ranking: RankingNight? = nil
    @State private var didLogNight = false
    /// Nights that hadn't saved before this screen opened, so it counts only its own.
    @State private var unsavedBefore: Set<String> = []
    @Environment(\.scenePhase) private var scenePhase

    private struct RankingNight: Identifiable {
        let id = UUID()
        let flow: FlowState
    }

    /// `imports` is the phone's calendar and photos unless a test passes fakes.
    init(model: AppModel, auth: AuthModel, isPresented: Binding<Bool>, onKept: @escaping () -> Void = {},
         imports: NightImportModel? = nil) {
        self.model = model
        self.auth = auth
        _isPresented = isPresented
        self.onKept = onKept
        _imports = StateObject(wrappedValue: imports ?? NightImportModel())
    }

    var body: some View {
        VStack(spacing: 0) {
            // A kept night that didn't save says so here: this screen covers the main one's banner.
            if let message = model.syncMessage {
                SyncBanner(message: message,
                           onRetry: model.bannerRetriesNights ? { model.retryUnsavedNights() } : nil) {
                    model.syncMessage = nil
                }
            }
            screen
                .padding(AddFlowView.edgePadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.background.ignoresSafeArea())
        .onAppear {
            unsavedBefore = model.unsavedNights
            imports.loggedDates = { [weak model] in
                LastNightReminderScheduler.loggedNightDates(model?.db.evenings.values.map { $0 } ?? [],
                                                            calendar: .current)
            }
        }
        // Back from iOS Settings, where access may have been turned on.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            ImportResumeStore().clear()
            imports.refreshAccess()
        }
        // VoiceOver starts at the top of the new screen, not on a button that has gone.
        .onChange(of: imports.phase.screenId) { _, _ in
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        .onChange(of: model.serverLibraryApplied) { _, applied in
            // Not once this night has been ranked here: then it's logged because of that.
            guard applied, !didLogNight, imports.cardIsLogged else { return }
            ranking = nil
            Task { await imports.passOverLogged() }
        }
        .sheet(item: $ranking, onDismiss: {
            // Closed before ranking finished: nothing was saved, and the card is still here.
            guard didLogNight else { return }
            didLogNight = false
            onKept()
            Task { await imports.kept() }
        }) { night in
            AddFlowView(model: model, auth: auth,
                        isPresented: Binding(get: { ranking != nil }, set: { if !$0 { ranking = nil } }),
                        didLogNight: $didLogNight, prefill: night.flow)
        }
    }

    private var screen: some View {
        Group {
            switch imports.phase {
            case .sources:
                ImportSourcesView(calendar: imports.calendarAccess, photos: imports.photoAccess,
                                  onCalendar: { Task { await imports.askForCalendar() } },
                                  onPhotos: { Task { await imports.askForPhotos() } },
                                  onSettings: { ImportResumeStore().leftForSettings() },
                                  onFind: { Task { await imports.scan() } },
                                  onClose: close)
            case .working:
                VStack(alignment: .leading, spacing: 0) {
                    StepHeader(title: ImportSourcesView.title, sub: "Looking for your nights…", onClose: close)
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 50)
                        .accessibilityLabel("Looking for your nights")
                    Spacer(minLength: 0)
                }
            case .card(let card):
                ImportCardView(card: card,
                               defaultTitle: autoTitle(date: card.date, username: auth.currentUsername),
                               title: Binding(get: { card.title }, set: { imports.setTitle($0) }),
                               onChangeStop: { id, place in imports.change(id, to: place) },
                               onRemoveStop: { imports.removeStop($0) },
                               onTake: { imports.setTake($0, $1) },
                               onKeep: { rank(card, editFirst: false) },
                               onEdit: { rank(card, editFirst: true) },
                               onSkip: { Task { await imports.skip() } },
                               onClose: close)
                    // A new card starts at its top, with its own menus and text field.
                    .id(card.id)
            case .lookupFailed:
                message(title: "Couldn't look up places",
                        detail: "Check your connection and try again. This night will still be here.") {
                    VStack(spacing: Theme.spaceSM) {
                        PrimaryButton(title: "Try again") { Task { await imports.retry() } }
                        if imports.canTryAnother {
                            TextLinkButton(title: "Try a different night") {
                                Task { await imports.tryAnother() }
                            }
                        }
                    }
                }
            case .done:
                message(title: Self.doneTitle(kept: imports.keptCount, hasSkipped: imports.hasSkipped,
                                              hasOlder: imports.hasOlder),
                        detail: Self.doneDetail(kept: imports.keptCount, unsaved: unsavedHere,
                                                hasSkipped: imports.hasSkipped, hasOlder: imports.hasOlder),
                        note: imports.showedCard ? Self.rerankNote : nil) {
                    VStack(spacing: Theme.spaceSM) {
                        // The main button answers the title: "Want to look further back?"
                        if imports.hasOlder {
                            PrimaryButton(title: Self.olderAction) {
                                Task { await imports.lookFurtherBack() }
                            }
                            TextLinkButton(title: "Done", action: close)
                        } else {
                            PrimaryButton(title: "Done", action: close)
                        }
                        if let more = Self.moreSources(calendar: imports.calendarAccess,
                                                       photos: imports.photoAccess) {
                            TextLinkButton(title: more) { imports.showSources() }
                        }
                        if imports.hasSkipped {
                            TextLinkButton(title: "Show skipped nights again") {
                                Task { await imports.showSkippedAgain() }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Nights kept here that didn't reach Lore.
    private var unsavedHere: Int { model.unsavedNights.subtracting(unsavedBefore).count }

    private func rank(_ card: ImportCard, editFirst: Bool) {
        // A second tap before the sheet is up would start the night over.
        guard ranking == nil else { return }
        ranking = RankingNight(flow: FlowState(importing: card, username: auth.currentUsername,
                                               editFirst: editFirst))
    }

    private func close() {
        ImportResumeStore().clear()
        isPresented = false
    }

    private func message<Actions: View>(title: String, detail: String, note: String? = nil,
                                        @ViewBuilder actions: () -> Actions) -> some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: 0) {
                StepHeader(title: title, onClose: close)
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text(detail)
                    if let note { Text(note) }
                }
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            actions()
        }
    }

    static let olderAction = "Look further back"
    /// After the last card. A past night's place is rough, and this is where to fix it.
    static let rerankNote = "You can re-rank any night from Nights."

    /// `hasOlder`: Lore stopped with older nights left, so this isn't the end of them.
    static func doneTitle(kept: Int, hasSkipped: Bool = false, hasOlder: Bool = false) -> String {
        if hasOlder { return "Want to look further back?" }
        return kept == 0 && !hasSkipped ? "Nothing to suggest" : "All caught up"
    }

    /// `unsaved` of the `kept` nights didn't reach Lore. They're gone when the app closes, and
    /// then they can be suggested again.
    static func doneDetail(kept: Int, unsaved: Int = 0, hasSkipped: Bool = false, hasOlder: Bool = false) -> String {
        let saved = max(0, kept - unsaved)
        var lines: [String] = []
        switch saved {
        case 0 where unsaved > 0: break
        case 0 where hasOlder: break
        case 0:
            lines.append(hasSkipped ? "No more past nights to suggest."
                : "Lore looked through \(lookbackLabel(months: NightImportConfig.standard.maxLookbackMonths)) and didn't find any nights out.")
            lines.append("You can log any night yourself with the + button.")
        case 1: lines.append("You added 1 night. It's in your rankings.")
        default: lines.append("You added \(saved) nights. They're in your rankings.")
        }
        if unsaved == 1 {
            lines.append("1 night didn't save. Close and reopen Lore, then add it here again.")
        } else if unsaved > 1 {
            lines.append("\(unsaved) nights didn't save. Close and reopen Lore, then add them here again.")
        }
        if hasOlder { lines.append("Lore has older nights to suggest too.") }
        return lines.joined(separator: " ")
    }

    /// The link on the last screen when a source is off or only partly shared. Nil when Lore
    /// already looked at everything.
    static func moreSources(calendar: ImportAccess, photos: ImportAccess) -> String? {
        if !calendar.canRead { return "Add your calendar" }
        if !photos.canRead { return "Add your photos" }
        return photos == .limited ? "Share more photos" : nil
    }
}

// MARK: - Sources

/// What Lore reads and why, with a button for each permission. iOS's prompt comes up only from
/// its own button.
struct ImportSourcesView: View {
    static let title = "Add past nights"
    static let subtitle = "Lore can suggest nights out from \(lookbackLabel(months: NightImportConfig.standard.lookbackStepMonths)), and further back if it finds only a few. You pick which ones to keep."
    static let privacyNote = "Lore looks through these on your phone. To name a place, it asks Apple Maps about that spot or the place in your calendar, one night at a time. Nothing is saved to Lore until you keep a night and rank it. Then your followers can see it, like any night you log."

    let calendar: ImportAccess
    let photos: ImportAccess
    let onCalendar: () -> Void
    let onPhotos: () -> Void
    /// Called as a Settings button opens iOS Settings.
    var onSettings: () -> Void = {}
    let onFind: () -> Void
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                StepHeader(title: Self.title, sub: Self.subtitle, onClose: onClose)
                VStack(spacing: Theme.spaceMD) {
                    row("Calendar", icon: "calendar", detail: "Evening plans at a bar, restaurant or show.",
                        access: calendar, ask: onCalendar)
                    row("Photos", icon: "photo",
                        detail: "When and where you took photos at night. Lore doesn't open the pictures.",
                        access: photos, ask: onPhotos)
                }
                if !canFind {
                    Text(Self.eitherNote)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(Self.privacyNote)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.spaceLG)
        } actions: {
            PrimaryButton(title: "Find my nights →", disabled: !canFind, action: onFind)
        }
    }

    private var canFind: Bool { calendar.canRead || photos.canRead }

    /// Why the button is off, and that leaving is fine.
    static let eitherNote = "Turn on either one to start. You can also do this later from Settings in your profile."

    /// A source's line, by what Lore can read of it.
    static func sourceLine(_ detail: String, access: ImportAccess) -> String {
        switch access {
        case .denied: return "Off for Lore. Turn it on in the Settings app."
        case .limited: return "On for the photos you picked. Share more in the Settings app to find more nights."
        case .notAsked, .allowed: return detail
        }
    }

    private func row(_ title: String, icon: String, detail: String, access: ImportAccess,
                     ask: @escaping () -> Void) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
        return layout {
            ImportSourceIcon(name: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                Text(Self.sourceLine(detail, access: access))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch access {
            case .allowed:
                Label("On", systemImage: "checkmark")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .accessibilityLabel("\(title) is on")
            case .notAsked:
                pill("Allow", label: "Allow \(title)", action: ask)
            case .denied:
                pill("Settings", label: "Open Settings to allow \(title)", action: openSettings)
            case .limited:
                pill("Settings", label: "Open Settings to share more photos", action: openSettings)
            }
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        onSettings()
        openURL(url)
    }

    private func pill(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .fixedSize()
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
                .background(Theme.accentWash).clipShape(Capsule())
                .minTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A source's icon, in a column as wide for the calendar as for the photo, so the titles beside
/// them line up. At accessibility sizes it has its own line and starts at the card's edge.
struct ImportSourceIcon: View {
    let name: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 24

    var body: some View {
        Image(systemName: name).font(Theme.body).foregroundColor(Theme.accent)
            .frame(width: typeSize.isAccessibilitySize ? nil : column)
            .accessibilityHidden(true)
    }
}

// MARK: - One suggested night

/// A suggested night to keep or skip. Places are Lore's best guess, so each can be changed or
/// removed here first.
struct ImportCardView: View {
    static let keepAction = "Keep and rank →"
    static let editAction = "Edit first"
    static let skipAction = "Skip"
    static let stopsNote = "These are best guesses. Use the dots to change or remove one. Every stop gets the take you give the night, unless you pick another here."
    static let sameTake = "Same take as the night"
    static let calendarNameNote = "This is the name in your calendar. Your followers will see it, so change it if you like."

    let card: ImportCard
    /// The name the night gets if the field is empty.
    let defaultTitle: String
    @Binding var title: String
    let onChangeStop: (String, ImportPlace) -> Void
    let onRemoveStop: (String) -> Void
    /// A stop's own take, or nil to copy the night's.
    let onTake: (String, Bucket?) -> Void
    let onKeep: () -> Void
    let onEdit: () -> Void
    let onSkip: () -> Void
    let onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                StepHeader(title: "Was this a night out?", sub: Self.dateLine(card.date), onClose: onClose)
                if !card.reason.isEmpty {
                    ChoiceCardView.MetaLine(line: "From \(card.reason)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    FieldLabel(label: "Stops")
                    if card.stops.isEmpty {
                        Text("No stops left. Tap \(Self.editAction) to add your own.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(Self.stopsNote)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(card.stops) { stopRow($0) }
                    }
                }
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    FieldLabel(label: "Name the night (optional)")
                    AppTextField(placeholder: defaultTitle, text: $title, wraps: true, label: "Name the night")
                    if card.namedFromCalendar {
                        Text(Self.calendarNameNote)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.spaceLG)
        } actions: {
            VStack(spacing: Theme.spaceXS) {
                PrimaryButton(title: Self.keepAction, disabled: card.stops.isEmpty, action: onKeep)
                HStack(spacing: Theme.spaceXL) {
                    link(Self.editAction, action: onEdit)
                    link(Self.skipAction, action: onSkip)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// "Saturday, Dec 5, 2026"
    static func dateLine(_ date: String) -> String {
        let long = formatDateLabelLong(date)
        guard let day = isoDate(date) else { return long }
        let f = DateFormatter()
        f.dateFormat = "EEEE"
        return "\(f.string(from: day)), \(long)"
    }

    /// "9:30 PM · 4 photos"
    static func stopLine(_ stop: MatchedStop) -> String {
        let time = shortTime(stop.timeMinutes())
        return stop.photoCount > 0 ? "\(time) · \(photoCountLabel(stop.photoCount))" : time
    }

    private func stopRow(_ stop: MatchedStop) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Image(systemName: stop.place.category.icon).font(Theme.body).foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.place.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                ChoiceCardView.MetaLine(line: Self.stopLine(stop))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                takeMenu(stop)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                if !stop.alternatives.isEmpty {
                    Section("Change place") {
                        ForEach(Array(stop.alternatives.enumerated()), id: \.offset) { _, place in
                            Button { onChangeStop(stop.id, place) } label: {
                                Label(place.name, systemImage: place.category.icon)
                            }
                        }
                    }
                }
                Button(role: .destructive) { onRemoveStop(stop.id) } label: {
                    Label("Remove stop", systemImage: "xmark")
                }
            } label: {
                Image(systemName: "ellipsis").font(Theme.body).foregroundColor(Theme.textSecondary)
                    .minTapTarget()
            }
            .accessibilityLabel("Change or remove \(stop.place.name)")
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
    }

    /// The stop's take, and the menu that changes it.
    private func takeMenu(_ stop: MatchedStop) -> some View {
        let take = card.takes[stop.id]
        let label = take.map { band(for: $0).label } ?? Self.sameTake
        return Menu {
            Picker("Your take", selection: Binding(get: { take }, set: { onTake(stop.id, $0) })) {
                Text(Self.sameTake).tag(Bucket?.none)
                ForEach([Bucket.loved, .fine, .meh], id: \.self) { b in
                    Text(band(for: b).label).tag(Bucket?.some(b))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: typeSize.isAccessibilitySize ? Theme.spaceSM : Theme.spaceXS) {
                if let take { Circle().fill(band(for: take).color).frame(width: 9, height: 9) }
                Text(label)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
            }
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
            .minTapTarget(alignment: .leading)
        }
        .accessibilityLabel("Your take on \(stop.place.name)")
        .accessibilityValue(label)
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
    }
}
