import SwiftUI
import MapKit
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
    /// From "Rank a few": photos are on already, so it goes straight to the first night.
    var startsLooking = false
    @StateObject private var imports: NightImportModel
    /// The night's photos on the phone: shown on the card, and read at full size only after Keep.
    private let photoImages: ImportPhotoImages
    /// The kept night on its way through the add flow.
    @State private var ranking: RankingNight? = nil
    /// Keep was tapped and the checked photos are being read.
    @State private var preparing = false
    /// Photos of the night being ranked that couldn't be read from the library.
    @State private var missedPhotos = 0
    @State private var didLogNight = false
    /// Nights that hadn't saved before this screen opened, so it counts only its own.
    @State private var unsavedBefore: Set<String> = []
    /// "Your web, from 40 nights" was shown (or skipped past) on this screen.
    @State private var webMomentDone = false
    @State private var webMomentStarted = false
    @ObservedObject private var webTiers = WebTierStore.shared
    @Environment(\.scenePhase) private var scenePhase

    private struct RankingNight: Identifiable {
        let id = UUID()
        let flow: FlowState
    }

    /// `imports` is the phone's calendar and photos unless a test passes fakes.
    init(model: AppModel, auth: AuthModel, isPresented: Binding<Bool>, onKept: @escaping () -> Void = {},
         startsLooking: Bool = false, imports: NightImportModel? = nil, photoImages: ImportPhotoImages = PhotoLibraryImages()) {
        self.model = model
        self.photoImages = photoImages
        self.auth = auth
        _isPresented = isPresented
        self.onKept = onKept
        self.startsLooking = startsLooking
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
                .safeAreaInset(edge: .bottom, spacing: 0) { missedPhotosLine }
                // "Not a night out", tapped by mistake. At the top, so the buttons stay where they are
                // for someone tapping through a few.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let date = imports.undoableSkip, !preparing {
                        LNRemovedLine(name: ImportCardView.dateLine(date)) {
                            FaceliftHaptics.answer()
                            Task { await imports.undoSkip() }
                        }
                        .accessibilityIdentifier("import.undoSkip")
                    }
                }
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
            // Guesses prefer your own places, and remember the ones you pick instead.
            imports.loggedPlaces = { [weak model] in
                guard let db = model?.db else { return [] }
                return await PlaceHistory.loadLoggedPlaces(db)
            }
            if imports.corrections == nil { imports.corrections = PlaceCorrectionStore() }
            // The name on a sign in the photos settles which of two neighbors it was.
            if imports.photoText == nil { imports.photoText = PhotoTextReader() }
            // One photo at a bar or a restaurant is a night too. Only Apple Maps knows which spots are.
            if imports.venues == nil { imports.venues = { await NightVenueLookup.ask($0) } }
            // What the photos and clips show: plates or glasses, a hotel room, the inside of a cab.
            if imports.photoScenes == nil { imports.photoScenes = PhotoSceneReader() }
            // What the person says a stop was waits here until the night is kept, for Lore's crowd
            // data. Held and sent only while `LaunchFlags.deepvisionFeedback` is on (it is).
            if imports.feedback == nil { imports.feedback = DeepvisionFeedbackOutbox.shared }
            // A stop the guess can't call gets one closer look at its top places' listed hours.
            // Asking sends those places' names and pins to Lore's server, so it's behind
            // `LaunchFlags.deepvisionPlaces` (on). One provider for the whole app: it remembers
            // what it asked, so drawing this screen again never asks twice.
            if LaunchFlags.deepvisionPlaces, !(imports.enricher is SupabasePlaceEnrichmentProvider) {
                imports.enricher = DeepvisionPlaces.shared
            }
            // What Lore's crowd and your friends logged around a stop. Asking sends where the stop
            // was, before the night is kept, so it's behind `LaunchFlags.deepvisionCrowd` (on).
            if LaunchFlags.deepvisionCrowd, imports.crowd == nil {
                imports.crowd = { query in await SupabaseAPI.shared.fetchDeepvisionSignals(query) }
            }
            imports.opened()
        }
        .task {
            if startsLooking, imports.phase == .sources, imports.canScan {
                // Newest first: the last is as far back as it has to read for the first card.
                let store = FoundNightsStore()
                let waiting = store.waiting(logged: imports.loggedDates()).dates
                await imports.scan(since: waiting.last, known: waiting)
                // Found by an earlier version's looser rule, say: not counted as "to rank" any more.
                let gone = imports.notSuggested(of: waiting)
                if !gone.isEmpty { store.change { $0.forget(gone) } }
            }
        }
        // Closed, or signed out under it: the nights after the card aren't looked up any more.
        .onDisappear { imports.closed() }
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
            guard didLogNight else {
                missedPhotos = 0
                return
            }
            didLogNight = false
            onKept()
            Task { await imports.kept() }
        }) { night in
            AddFlowView(model: model, auth: auth,
                        isPresented: Binding(get: { ranking != nil }, set: { if !$0 { ranking = nil } }),
                        didLogNight: $didLogNight, prefill: night.flow)
        }
    }

    /// The nights first run found, while none is logged: how many are left to rank. Nil when that
    /// isn't what this was opened for, or your nights aren't known yet.
    private var toRank: Int? {
        guard startsLooking, model.rankGate == .rank, model.db.evenings.isEmpty else { return nil }
        let left = FoundNightsStore().waiting(logged: []).dates.count
        return left > 0 ? left : nil
    }

    /// Said once the night is kept: the card promised "9 photos will be added".
    @ViewBuilder private var missedPhotosLine: some View {
        if missedPhotos > 0 {
            Text(PickedPhotoCopy.missedInImport(missedPhotos))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Theme.spaceSM)
                .accessibilityIdentifier("import.missedPhotos")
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
                    StepHeader(title: toRank.map(FirstRunCopy.waitingTitle) ?? ImportSourcesView.title,
                               sub: "Looking for your nights…", onClose: close)
                    // The header above already says what's happening.
                    ScreenStateMark(screen: .nights).frame(maxWidth: .infinity).padding(.vertical, 50)
                    Spacer(minLength: 0)
                }
            case .card(let card):
                ImportCardView(card: card,
                               title: Binding(get: { card.title }, set: { imports.setTitle($0) }),
                               onChangeStop: { id, place in imports.change(id, to: place) },
                               onRemoveStop: { imports.removeStop($0) },
                               onTake: { imports.setTake($0, $1) },
                               onTime: { imports.setTime($0, $1) }, onLeft: { imports.setLeft($0, $1) },
                               onAddPlace: { imports.addPlace($0) },
                               onPutAwayGap: { imports.putAway($0) },
                               onlyMe: Binding(get: { card.onlyMe }, set: { imports.setOnlyMe($0) }),
                               onKeep: { FaceliftHaptics.answer(); rank(card) },
                               onSkip: { FaceliftHaptics.selection(); Task { await imports.skip() } },
                               onClose: close,
                               photos: photoImages,
                               onTogglePhoto: { FaceliftHaptics.selection(); imports.togglePhoto($0) },
                               preparing: preparing, toRank: toRank)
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
            case .done where showsWebMoment:
                importWebMoment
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

    /// Everyone on your nights, closest first, as this phone counts them.
    private var webPeople: [WebPerson] {
        WebMoment.ordered(WebTally.people(evenings: Array(model.db.evenings.values), nightTags: model.allTags))
    }

    /// Once, after at least one night came in with someone on your nights.
    private var showsWebMoment: Bool {
        !webMomentDone && model.savedTagsLoaded && (webMomentStarted || WebImportMoment.shows(keptNights: imports.keptCount, people: webPeople.count,
                                                alreadyShown: webTiers.importMomentShown(userId: SupabaseAPI.shared.userId)))
    }

    /// "Your web, from 40 nights": no unlocks, the tier set directly, every tier under it seen.
    private var importWebMoment: some View {
        let people = webPeople
        let tier = webTiers.thresholds.tier(count: people.count)
        let userId = SupabaseAPI.shared.userId
        let top = model.db.eveningRank.first.flatMap { model.db.evenings[$0] }
        let score = top.flatMap { t in model.nightScoresVisible ? eveningScoresFor(model.db)[t.id] : nil }
        let name = auth.currentUsername
        return ImportWebMomentView(nights: model.db.evenings.count, people: people, tier: tier,
                                   owner: CircleOwner(id: userId ?? "", firstName: name,
                                                      initial: name.first.map { String($0).uppercased() } ?? "Y",
                                                      avatarURL: nil),
                                   topTitle: top?.title, topScore: score.map { String(format: "%.1f", $0) },
                                   topPhotoURL: nil,
                                   onContinue: { webMomentDone = true })
            .padding(-AddFlowView.edgePadding)
            .onAppear {
                webMomentStarted = true
                webTiers.keep(tier, userId: userId)
                webTiers.markImportMomentShown(userId: userId)
            }
    }

    /// Nights kept here that didn't reach Lore.
    private var unsavedHere: Int { model.unsavedNights.subtracting(unsavedBefore).count }

    private func rank(_ card: ImportCard) {
        // A second tap before the sheet is up would start the night over.
        guard ranking == nil, !preparing else { return }
        preparing = true
        Task {
            // The checked photos, read now and uploaded with the night once it's ranked.
            var read = card
            var photos = await read.loadAddedPhotos(from: photoImages)
            // Photos checked or unchecked while they were read (iCloud): read what's checked now.
            while case .card(let now) = imports.phase, now.id == card.id,
                  now.allAddedPhotoIds != read.allAddedPhotoIds {
                read = now
                photos = await read.loadAddedPhotos(from: photoImages)
            }
            preparing = false
            // Still the same night: it wasn't put away while the photos were read.
            guard case .card(let shown) = imports.phase, shown.id == card.id, !shown.stops.isEmpty else { return }
            missedPhotos = shown.missedPhotoCount(in: photos)
            ranking = RankingNight(flow: FlowState(importing: shown, username: auth.currentUsername,
                                                   photos: photos))
        }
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

    /// `unsaved` of the `kept` nights haven't reached Lore. They're kept on the phone (`NightOutbox`)
    /// and sent on their own, so adding them here again would log them twice.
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
            lines.append("1 night hasn't saved yet. Lore keeps it on this phone and sends it when you're back online.")
        } else if unsaved > 1 {
            lines.append("\(unsaved) nights haven't saved yet. Lore keeps them on this phone and sends them when you're back online.")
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
    /// The card shows a night's photos and reads any signs in them, on the phone only. Photos leave
    /// the phone only with a night you keep ("9 photos will be added" on its card).
    static let photosDetail = "When and where you took photos from the afternoon on, and any signs in them. They stay on your phone until you keep a night."
    static let subtitle = "Lore can suggest nights out from \(lookbackLabel(months: NightImportConfig.standard.lookbackStepMonths)), and further back if it finds only a few. You pick which ones to keep."
    static let privacyNote = "Lore looks through these on your phone. It asks Apple Maps which evening spots were bars or restaurants, and to name the places on the night you're looking at and the next two. Nothing is saved to Lore until you keep a night and rank it. Then your followers can see it, unless you turn on Only me."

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
                    row("Calendar", icon: "calendar", detail: "Afternoon and evening plans at a bar, restaurant or show.",
                        access: calendar, ask: onCalendar)
                    row("Photos", icon: "photo",
                        detail: Self.photosDetail,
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
            PrimaryButton(title: "Find my nights →", disabled: !canFind) { FaceliftHaptics.answer(); onFind() }
        }
    }

    private var canFind: Bool { calendar.canRead || photos.canRead }

    /// Why the button is off, and that leaving is fine.
    static let eitherNote = "Turn on either one to start. You can also do this later from Settings in your profile."

    /// The button on a source that's off (denied or restricted): iOS won't ask again.
    static let deniedAction = "Open Settings"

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
                // Not "Allow", which is iOS's own word for the button that comes next (App Review 5.1.1(iv)).
                pill("Continue", label: "Continue with \(title)", action: ask)
            case .denied:
                pill(Self.deniedAction, label: "Open Settings to allow \(title)", action: openSettings)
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

/// A suggested night to keep, or to say wasn't a night out, and the one place it's edited. It asks for a
/// name first, its photos sit on a map of its stops and in a row under it, then the stops in order. A
/// swipe left takes a stop off. "Change" opens
/// a stop: another place, another time, its own take, or off the night. "Add a place" puts on a place
/// that has no photo. Someone who agrees with all of it taps the one button, which is always on screen.
struct ImportCardView: View {
    static let title = "Was this a night out?"
    static let keepAction = "Keep and rank →"
    /// Same as Skip was: the night isn't suggested again unless asked for.
    static let skipAction = "Not a night out"
    static let changeAction = "Change"
    static let doneAction = "Done"
    static let removeAction = "Remove"
    static let noStops = "No stops left. Add one, or it wasn't a night out."
    static let alternativesPrompt = "Was it one of these?"
    /// Over a stop's top choices, when Lore can't tell which place the photos were at.
    static let unsurePrompt = "A few places are close by. Which was it?"
    /// The same when it can: the guess first, with the next likeliest under it.
    static let surePrompt = "Our best guess. Tap another if it isn't right."
    static let elsewhere = "Somewhere else"
    static let elsewhereDetail = "Search, or someone's place"
    /// On a stop from the morning after the night (brunch the next day).
    static let nextDayLabel = "Next day"
    static let searchAction = "Search"
    /// The morning draft's search, beside its house party pill: the place isn't one of the choices.
    static let searchAnotherAction = "Search another place"
    static let photosHint = "Tap a photo to leave it out."
    static let photosHintFull = "Tap a photo to leave it out. Each place takes up to \(NightDraftRules.maxPhotosPerStop)."
    static let preparingAction = "Getting your photos…"
    static let sameTake = "Same take as the night"
    static let calendarNameNote = "This is the name in your calendar. It becomes the night's name, so change it if you like."
    /// The map's height, and at accessibility text sizes, where the list needs the room. Any
    /// shorter and the pins of stops a block apart cover each other.
    static let mapHeight: CGFloat = 236
    static let mapHeightXL: CGFloat = 200

    let card: ImportCard
    @Binding var title: String
    /// To one of the stop's alternatives, or a place found with Search.
    let onChangeStop: (String, ImportPlace) -> Void
    let onRemoveStop: (String) -> Void
    /// A stop's own take, or nil to copy the night's.
    let onTake: (String, Bucket?) -> Void
    /// A stop's time, in minutes since midnight.
    let onTime: (String, Int) -> Void
    let onLeft: (String, Int?) -> Void
    /// A place with no photo, looked up, at its time in the night.
    let onAddPlace: (StopDraft) -> Void
    /// The x on "Anywhere in between?".
    let onPutAwayGap: (NightGap) -> Void
    @Binding var onlyMe: Bool
    let onKeep: () -> Void
    /// "Not a night out".
    let onSkip: () -> Void
    let onClose: () -> Void
    /// The night's photos, from the phone. Tests and screenshots pass made-up ones.
    var photos: ImportPhotoImages = PhotoLibraryImages()
    /// Checks or unchecks a photo to add with the night.
    var onTogglePhoto: (String) -> Void = { _ in }
    /// Keep was tapped and the photos are being read: the buttons wait.
    var preparing = false
    /// No night is logged yet: how many found ones wait, over the card's own question.
    var toRank: Int? = nil
    /// Screenshots: `ImportPlaceSearchSheet.searchField`.
    private let searchField: (@MainActor (Binding<[StopDraft]>) -> StopSearchField)?
    /// The stop opened with "Change", if any.
    @State private var expanded: String?
    @State private var searching: SearchingStop?
    @State private var pager: PagerPhotos?
    @State private var addingPlace: AddingPlace?
    @FocusState private var naming: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct SearchingStop: Identifiable {
        let stop: MatchedStop
        var id: String { stop.id }
    }
    /// "Add a place" (no gap), or "Anywhere in between?".
    private struct AddingPlace: Identifiable {
        let id = UUID()
        var gap: NightGap? = nil
    }
    private struct PagerPhotos: Identifiable {
        let id = UUID()
        let ids: [String]
    }

    init(card: ImportCard, title: Binding<String>,
         onChangeStop: @escaping (String, ImportPlace) -> Void, onRemoveStop: @escaping (String) -> Void,
         onTake: @escaping (String, Bucket?) -> Void, onTime: @escaping (String, Int) -> Void = { _, _ in },
         onLeft: @escaping (String, Int?) -> Void = { _, _ in },
         onAddPlace: @escaping (StopDraft) -> Void = { _ in },
         onPutAwayGap: @escaping (NightGap) -> Void = { _ in }, onlyMe: Binding<Bool> = .constant(false),
         onKeep: @escaping () -> Void,
         onSkip: @escaping () -> Void, onClose: @escaping () -> Void,
         photos: ImportPhotoImages = PhotoLibraryImages(), onTogglePhoto: @escaping (String) -> Void = { _ in },
         preparing: Bool = false, toRank: Int? = nil, expandedStop: String? = nil,
         photosOpenAt: String? = nil, searchingStop: String? = nil,
         searchField: (@MainActor (Binding<[StopDraft]>) -> StopSearchField)? = nil) {
        self.card = card
        self.searchField = searchField
        _title = title
        self.onChangeStop = onChangeStop
        self.onRemoveStop = onRemoveStop
        self.onTake = onTake
        self.onKeep = onKeep
        self.onTime = onTime
        self.onLeft = onLeft
        self.onAddPlace = onAddPlace
        self.onPutAwayGap = onPutAwayGap
        _onlyMe = onlyMe
        self.onSkip = onSkip
        self.onClose = onClose
        self.photos = photos
        self.onTogglePhoto = onTogglePhoto
        self.preparing = preparing
        self.toRank = toRank
        _expanded = State(initialValue: expandedStop)
        // Screenshots: the pager or the place search already open.
        let pagerIds = photosOpenAt.map { importPagerPhotoIds(card.stops, startingAt: $0) } ?? []
        _pager = State(initialValue: pagerIds.isEmpty ? nil : PagerPhotos(ids: pagerIds))
        _searching = State(initialValue: card.stops.first { $0.id == searchingStop }.map { SearchingStop(stop: $0) })
    }

    var body: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                if let toRank {
                    StepHeader(title: FirstRunCopy.waitingTitle(toRank), sub: FirstRunCopy.waitingLine, onClose: onClose)
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        Text(Self.title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(Self.headerLine(card)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    StepHeader(title: Self.title, sub: Self.headerLine(card), onClose: onClose)
                }
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    NightNameField(title: $title, focused: $naming)
                    if card.namedFromCalendar {
                        Text(Self.calendarNameNote)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if Self.showsMap(card) {
                    ImportPhotoMap(stops: card.stops, selected: expanded, photos: photos,
                                   height: typeSize.isAccessibilitySize ? Self.mapHeightXL : Self.mapHeight,
                                   onOpen: openPhotos)
                }
                if card.photoCount > 0, !card.stops.allSatisfy({ $0.photoIds.isEmpty }) {
                    addedPhotosRow
                }
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    if card.stops.isEmpty {
                        Text(Self.noStops)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let gaps = card.gaps
                    ForEach(Array(card.stops.enumerated()), id: \.element.id) { i, stop in
                        stopCard(stop, number: i + 1)
                        if let gap = gaps.first(where: { $0.from.id == stop.id }) {
                            ImportGapRow(gap: gap, onAdd: { addingPlace = AddingPlace(gap: gap) }) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { onPutAwayGap(gap) }
                            }
                            .transition(.opacity)
                        }
                    }
                    LNAddStopButton(title: AddPlaceSheet.action) { addingPlace = AddingPlace() }
                }
                OnlyMeRow(isOn: $onlyMe)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.spaceLG)
        } actions: {
            VStack(spacing: Theme.spaceXS) {
                PrimaryButton(title: preparing ? Self.preparingAction : Self.keepAction,
                              disabled: card.stops.isEmpty || preparing, action: keep)
                link(Self.skipAction, color: Theme.textSecondary, action: onSkip)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $searching) { s in
            ImportPlaceSearchSheet(stop: s.stop, night: card.stops, searchField: searchField,
                                   onPick: { place in pick(place, for: s.stop) })
        }
        .sheet(item: $addingPlace) { adding in
            AddPlaceSheet(night: card.placesSoFar, between: adding.gap) { place in
                onAddPlace(place)
                // Open, with its time: when it was is the one thing Lore can only guess at.
                expanded = ImportCard.addedId(place)
            }
        }
        .fullScreenCover(item: $pager) { shown in
            PhotoPagerView(count: shown.ids.count, startIndex: 0) { i in
                AnyView(ImportPhotoPage(id: shown.ids[i], photos: photos,
                                        checked: card.isAdded(shown.ids[i]),
                                        onToggle: { onTogglePhoto(shown.ids[i]) }))
            }
        }
    }

    /// A night is ranked by name, so it needs one first.
    private func keep() {
        guard NightNameField.isNamed(title) else {
            FaceliftHaptics.selection()
            naming = true
            return
        }
        onKeep()
    }

    // MARK: Lines

    /// "Saturday, Dec 5, 2026 · Mara's birthday · 9 photos": the date, then why it's suggested.
    static func headerLine(_ card: ImportCard) -> String {
        card.reason.isEmpty ? dateLine(card.date) : "\(dateLine(card.date)) · \(card.reason)"
    }

    /// "Saturday, Dec 5, 2026"
    static func dateLine(_ date: String) -> String {
        let long = formatDateLabelLong(date)
        let day = WeekRhythm.weekday(ofNightDate: date)
        return day.isEmpty ? long : "\(day), \(long)"
    }

    /// "9:30 PM · 4 photos", or "Next day · 12:15 PM · 1 photo" for a stop from the morning
    /// after. The time is the stop's own clock (`clockMinutes`), not its slot in the night.
    /// `ends`: the night's last stop, with when the person left ("11:15 PM to 1:30 AM").
    static func stopLine(_ stop: MatchedStop, ends: Bool = false) -> String {
        let left = ends ? stop.leftMinutes().map { " to \(shortTime($0))" } ?? "" : ""
        let clock = shortTime(stop.clockMinutes()) + left
        let time = stop.isNextDay ? "\(nextDayLabel) · \(clock)" : clock
        return stop.photoCount > 0 ? "\(time) · \(photoCountLabel(stop.photoCount))" : time
    }

    /// The stop's line, with its own take when it has one ("10:40 PM · 4 photos · Not great"),
    /// so a closed card still says so.
    static func stopLine(_ stop: MatchedStop, take: Bucket?, ends: Bool = false) -> String {
        let line = stopLine(stop, ends: ends)
        return take.map { "\(line) · \(band(for: $0).label)" } ?? line
    }

    /// The map shows when a stop has a place on it. With no photos and no locations there's nothing
    /// to draw.
    static func showsMap(_ card: ImportCard) -> Bool { !importMapPins(card.stops).isEmpty }

    // MARK: Photos

    private func openPhotos(from stopId: String) {
        let ids = importPagerPhotoIds(card.stops, startingAt: stopId)
        guard !ids.isEmpty else { return }
        FaceliftHaptics.play(.open)
        pager = PagerPhotos(ids: ids)
    }

    /// Every photo of the night in a row that scrolls: a tap leaves one out (a dashed outline stays
    /// in its place), and a tap puts it back.
    private var addedPhotosRow: some View {
        let ids = card.stops.flatMap(\.photoIds)
        return VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(card.addedPhotosLine)
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Theme.spaceSM) {
                    ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                        ImportPhotoTile(id: id, photos: photos, added: card.isAdded(id),
                                        label: "Photo \(i + 1) of \(ids.count)") { onTogglePhoto(id) }
                    }
                }
                .frame(height: ImportPhotoTile.side)
                // Room for the scroll bar under the photos.
                .padding(.bottom, Theme.spaceSM)
            }
            .scrollIndicatorsFlash(onAppear: true)
            Text(card.hasSpareRoomLimit ? Self.photosHintFull : Self.photosHint)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Stops

    private func stopCard(_ stop: MatchedStop, number: Int) -> some View {
        // Open, it has its own Remove, and its time is a dot dragged sideways.
        SwipeToRemove(name: stop.place.name, enabled: expanded != stop.id, onRemove: { remove(stop) }) {
            stopFace(stop, number: number)
        }
    }

    private func stopFace(_ stop: MatchedStop, number: Int) -> some View {
        let open = expanded == stop.id
        return VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .center, spacing: Theme.spaceMD) {
                ImportStopNumber(number: number, highlighted: open)
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.place.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    ChoiceCardView.MetaLine(line: Self.stopLine(stop, take: card.takes[stop.id], ends: endsNight(stop)))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .modifier(SeePhotosAction(show: stop.photoCount > 0 && !stop.photoIds.isEmpty) {
                    openPhotos(from: stop.id)
                })
                if !typeSize.isAccessibilitySize { changeButton(stop, open: open) }
            }
            if typeSize.isAccessibilitySize { changeButton(stop, open: open) }
            if open {
                changeStop(stop, number: number)
            } else {
                quickFixes(stop, number: number)
            }
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD)
            .stroke(open ? Theme.accent : Theme.border, lineWidth: 1))
    }

    /// "Change" opens the stop, and "Done" closes it again.
    private func changeButton(_ stop: MatchedStop, open: Bool) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded = open ? nil : stop.id }
        } label: {
            Text(open ? Self.doneAction : Self.changeAction)
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                .minTapTarget(alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
        }
        .accessibilityLabel(open ? "Done with \(stop.place.name)" : "Change \(stop.place.name)")
        .accessibilityHint(open ? "" : "Its place, its time or your take, or take it off the night")
    }

    /// The next likeliest places for a stop Lore isn't sure of, as pills on the closed card, when it
    /// has no `unsureChoices` to show: one tap fixes a wrong guess. A sure stop has none: the rest of
    /// its places, a house party and Search are under "Change".
    static let quickAlternativeCount = 2

    static func quickAlternatives(_ stop: MatchedStop) -> [ImportPlace] {
        stop.isUnsure && stop.photoCount > 0 ? Array(listedAlternatives(stop).prefix(quickAlternativeCount)) : []
    }

    /// The stop's other places as pills show them: by name, so each name once and never the place
    /// it has now.
    static func listedAlternatives(_ stop: MatchedStop) -> [ImportPlace] {
        PlaceChoices.distinct(stop.alternatives, besides: stop.place)
    }

    /// The stop's top places, sure or not (Noah, Dec 28 2026): the guess first, then the next
    /// likeliest, three at most. One tap picks one; tapping the guess confirms it. Empty once it's
    /// picked, and with nothing to choose between.
    static func topChoices(_ stop: MatchedStop) -> [DeepvisionOption<ImportPlace>] {
        guard !stop.pickedByHand, stop.photoCount > 0, stop.topOptions.count > 1 else { return [] }
        return Array(stop.topOptions.prefix(Deepvision.optionCount))
    }

    /// What VoiceOver says for a choice: "Choose Dante, Drinks, 150 ft away", and for the guess
    /// itself "Keep Dante, Drinks, 150 ft away".
    static func choiceLabel(_ option: DeepvisionOption<ImportPlace>, for stop: MatchedStop) -> String {
        "\(option.place == stop.place ? "Keep" : "Choose") \(option.spokenLabel())"
    }

    /// The open card's house party pill: unless the stop is someone's place, or "Someone's place" is on
    /// its list already (it was picked, then changed).
    static func listsHouseParty(_ stop: MatchedStop) -> Bool {
        let party = DeepvisionHouseParty.place()
        return !PrivatePlace.isPrivate(subtype: stop.place.subtype)
            && !stop.alternatives.contains { PlaceChoices.isSame($0, party) }
    }

    /// What VoiceOver says for the morning draft's two ways out while it asks "Were you here?".
    static func housePartyLabel(for name: String) -> String { "\(PrivatePlace.defaultName) instead of \(name)" }
    static func searchLabel(for name: String) -> String { "\(searchAnotherAction) instead of \(name)" }

    /// Identifiers for UI tests, with the stop's number on the card since every stop has the same
    /// buttons: "stop.2.choice.1" is the second stop's first choice (its guess).
    static func choiceId(stop number: Int, rank: Int) -> String { "stop.\(number).choice.\(rank)" }
    static func housePartyId(stop number: Int) -> String { "stop.\(number).houseParty" }
    static func searchId(stop number: Int) -> String { "stop.\(number).search" }

    /// The closed card's one-tap answers: its likeliest places, and the way to any other.
    @ViewBuilder
    private func quickFixes(_ stop: MatchedStop, number: Int) -> some View {
        let choices = Self.topChoices(stop)
        let quick = choices.isEmpty ? Self.quickAlternatives(stop) : []
        if !choices.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text(stop.isUnsure ? Self.unsurePrompt : Self.surePrompt)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(choices.enumerated()), id: \.offset) { i, option in
                    ImportChoiceRow(name: option.place.name, detail: option.detail(),
                                    isGuess: option.place == stop.place,
                                    label: Self.choiceLabel(option, for: stop)) { pick(option.place, for: stop) }
                        .accessibilityIdentifier(Self.choiceId(stop: number, rank: i + 1))
                }
                // Opens the stop: more places nearby, Search and "Someone's place".
                ImportChoiceRow(name: Self.elsewhere, detail: Self.elsewhereDetail, icon: "magnifyingglass",
                                label: "\(Self.elsewhere), not \(stop.place.name)") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded = stop.id }
                }
                .accessibilityIdentifier("stop.\(number).elsewhere")
            }
        }
        if !quick.isEmpty {
            ChipFlow(spacing: Theme.spaceSM) {
                ForEach(Array(quick.enumerated()), id: \.offset) { i, place in
                    ImportPill(title: place.name, icon: Self.icon(for: place), label: "Change to \(place.name)") { pick(place, for: stop) }
                        // The guess, on the card already, is the first choice.
                        .accessibilityIdentifier(Self.choiceId(stop: number, rank: i + 2))
                }
            }
        }
    }

    /// A friend's home or a house party: kept with its photos, never with a map spot.
    /// It's where the photos were, not at the place it replaces: that may be one searched for
    /// across town.
    static func houseParty(for stop: MatchedStop) -> ImportPlace {
        DeepvisionHouseParty.place(latitude: stop.photoSpot?.latitude ?? stop.place.latitude,
                                   longitude: stop.photoSpot?.longitude ?? stop.place.longitude)
    }

    private func pickHouseParty(for stop: MatchedStop) { pick(Self.houseParty(for: stop), for: stop) }

    /// Someone's place keeps its icon when it's back on the list. Other places have none.
    private static func icon(for place: ImportPlace) -> String? {
        PrivatePlace.isPrivate(subtype: place.subtype) ? PrivatePlace.icon : nil
    }

    /// A pill or a search result: the stop takes the place, and its card closes.
    private func pick(_ place: ImportPlace, for stop: MatchedStop) {
        if expanded == stop.id { expanded = nil }
        onChangeStop(stop.id, place)
    }

    private func remove(_ stop: MatchedStop) {
        FaceliftHaptics.answer(adds: false)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            if expanded == stop.id { expanded = nil }
            onRemoveStop(stop.id)
        }
    }

    /// Over an open stop's places. Nothing over a place the person added: there's no guess to fix.
    static func changePrompt(_ stop: MatchedStop) -> String? {
        if !listedAlternatives(stop).isEmpty { return alternativesPrompt }
        return stop.pickedByHand && stop.photoCount == 0 ? nil : "Search for the place you were at."
    }

    /// The night's last stop also says when the person left. Not one from the morning after.
    private func endsNight(_ stop: MatchedStop) -> Bool {
        stop.id == card.stops.last?.id && !stop.isNextDay && SupabaseAPI.shared.stopEndsLive != false
    }

    /// The open card: the other places it could have been and Search, its time, its take, and Remove.
    private func changeStop(_ stop: MatchedStop, number: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if let prompt = Self.changePrompt(stop) {
                Text(prompt)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ChipFlow(spacing: Theme.spaceSM) {
                ForEach(Array(Self.listedAlternatives(stop).enumerated()), id: \.offset) { i, place in
                    ImportPill(title: place.name, icon: Self.icon(for: place), label: "Change to \(place.name)") { pick(place, for: stop) }
                        .accessibilityIdentifier(Self.choiceId(stop: number, rank: i + 2))
                }
                ImportPill(title: Self.searchAction, icon: "magnifyingglass", accent: true,
                           label: "Search for another place") {
                    searching = SearchingStop(stop: stop)
                }
                .accessibilityIdentifier(Self.searchId(stop: number))
                if Self.listsHouseParty(stop) {
                    ImportPill(title: PrivatePlace.defaultName, icon: PrivatePlace.icon, accent: true,
                               label: "Change to \(PrivatePlace.defaultName)") { pickHouseParty(for: stop) }
                        .accessibilityIdentifier(Self.housePartyId(stop: number))
                }
            }
            TimeStepper(minutes: Binding(get: { stop.clockMinutes() }, set: { onTime(stop.id, $0) }),
                        stopName: stop.place.name,
                        others: card.stops.filter { $0.id != stop.id && !$0.isNextDay }.map { $0.clockMinutes() },
                        morningAfter: stop.isNextDay)
            if endsNight(stop) {
                StopLeftRow(left: Binding(get: { stop.leftMinutes() }, set: { onLeft(stop.id, $0) }),
                            start: stop.clockMinutes(), stopName: stop.place.name)
            }
            // One under the other at accessibility sizes, where both wrap.
            let row = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
                : AnyLayout(HStackLayout(spacing: Theme.spaceMD))
            row {
                takeMenu(stop)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button { remove(stop) } label: {
                    Text(Self.removeAction)
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                        .minTapTarget(alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
                }
                .accessibilityLabel("Remove \(stop.place.name)")
            }
        }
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
                // The arrow is part of the text, so it follows the last word when the label wraps.
                (Text(label) + Text("\u{00A0}") + Text(Image(systemName: "chevron.down")))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
            .minTapTarget(alignment: .leading)
        }
        .accessibilityLabel("Your take on \(stop.place.name)")
        .accessibilityValue(label)
    }

    private func link(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
    }
}

/// The night's name on the page it's edited on. It asks "What do you want to call this night?" and the
/// night isn't ranked without an answer: a name somebody typed is one they know when two nights are
/// side by side (Noah, Dec 28 2026).
struct NightNameField: View {
    static let label = "Name the night"
    static let question = "What do you want to call this night?"
    static let prompt = "Type a name"
    @Binding var title: String
    /// The name it has with nothing typed (its calendar event's). Nil asks for one.
    var givenName: String? = nil
    @FocusState.Binding var focused: Bool

    static func isNamed(_ title: String) -> Bool { !singleLineText(title).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(Self.question)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                TextField("", text: $title,
                          prompt: Text(givenName ?? Self.prompt)
                              .foregroundColor(givenName == nil ? Theme.textSecondary : Theme.text),
                          axis: .vertical)
                    .font(Theme.title).foregroundColor(Theme.text)
                    .lineLimit(1...3)
                    .focused($focused)
                    .submitLabel(.done)
                    .onChange(of: title) { _, typed in
                        // A name is one line: Return puts the keyboard away instead.
                        if typed.contains("\n") { title = singleLineText(typed); focused = false }
                    }
                    .accessibilityLabel(Self.label)
                    .accessibilityIdentifier("night.name")
                Image(systemName: "pencil").font(Theme.body).foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
            .frame(minHeight: Theme.minTarget)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD)
                .stroke(focused ? Theme.accent : Theme.fieldBorder, lineWidth: 1))
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// A row that slides left to a Remove button, on a page that isn't a List. A sideways scroll view, not
/// a drag of its own, so it never fights the page's scrolling. VoiceOver has Remove as an action.
struct SwipeToRemove<Content: View>: View {
    let name: String
    var enabled = true
    let onRemove: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static var buttonWidth: CGFloat { 88 }

    /// Rests closed or all the way open, whichever is nearer.
    private struct Rest: ScrollTargetBehavior {
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            let open = max(0, context.contentSize.width - context.containerSize.width)
            target.rect.origin.x = target.rect.minX > open / 2 ? open : 0
        }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                content
                    .containerRelativeFrame(.horizontal)
                    .id("row")
                    .accessibilityAction(named: "Remove \(name)", onRemove)
                    .padding(.trailing, Self.buttonWidth + Theme.spaceSM)
                    .overlay(alignment: .trailing) { button }
            }
            .scrollTargetBehavior(Rest())
            .scrollDisabled(!enabled)
            .onChange(of: enabled) { _, on in
                guard !on else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo("row", anchor: .leading) }
            }
        }
    }

    private var button: some View {
        Button(action: onRemove) {
            Image(systemName: "trash")
                .font(Theme.title).foregroundColor(.white)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: Self.buttonWidth)
                .frame(maxHeight: .infinity)
                .background(Color.red, in: RoundedRectangle(cornerRadius: Theme.radiusMD))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }
}

/// One of the night's photos on its card: in, or left out as a faint photo in a dashed outline with a
/// plus. A tap switches it.
struct ImportPhotoTile: View {
    static let side: CGFloat = 64
    let id: String
    let photos: ImportPhotoImages
    let added: Bool
    let label: String
    let action: () -> Void
    @State private var image: UIImage?

    private static let shape = RoundedRectangle(cornerRadius: 12)

    var body: some View {
        Button(action: action) {
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().opacity(added ? 1 : 0.25)
                } else {
                    Theme.surface
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(Self.shape)
            .overlay {
                if !added {
                    Self.shape.strokeBorder(Theme.textSecondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }
            .overlay(alignment: added ? .topTrailing : .center) {
                Image(systemName: added ? "xmark" : "plus")
                    .font(.system(size: added ? 9 : 18, weight: .bold))
                    .foregroundColor(added ? Theme.onScrim : Theme.text)
                    .frame(width: 20, height: 20)
                    .background { if added { Circle().fill(Theme.scrim) } }
                    .padding(added ? 4 : 0)
            }
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(added ? ImportPhotoPage.checkedLabel : ImportPhotoPage.uncheckedLabel)
        .accessibilityHint(added ? "Leaves it out" : "Puts it back")
        .task(id: id) { image = await photos.thumbnail(id) }
    }
}

/// Between two stops a long while apart: one quiet, dashed row that adds a place there, and an x that
/// puts it away.
struct ImportGapRow: View {
    static let title = "Anywhere in between?"
    let gap: NightGap
    let onAdd: () -> Void
    let onPutAway: () -> Void

    static func addLabel(_ gap: NightGap) -> String { "Anywhere between \(gap.from.place.name) and \(gap.to.place.name)?" }
    static func putAwayLabel(_ gap: NightGap) -> String { "Nowhere between \(gap.from.place.name) and \(gap.to.place.name)" }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: { FaceliftHaptics.play(.open); onAdd() }) {
                HStack(spacing: Theme.spaceSM) {
                    Image(systemName: "plus").fontWeight(.semibold).foregroundColor(Theme.accent)
                        .accessibilityHidden(true)
                    Text(Self.title).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(Theme.caption)
                .padding(.leading, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.addLabel(gap))
            .accessibilityInputLabels([Self.title])
            .accessibilityHint("Adds a place around \(shortTime(gap.minutes))")
            .accessibilityIdentifier("import.gap")
            Button(action: { FaceliftHaptics.selection(); onPutAway() }) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.putAwayLabel(gap))
            .accessibilityIdentifier("import.gap.close")
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD)
            .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}

/// "Add a place" on a night Lore suggests: Log a night's own sheet (`AddStopSheet`: the search, and
/// places near the first and last stops), over a night that isn't being logged yet. It closes once the
/// place has been looked up, and hands it over at its time in the night. From "Anywhere in between?" the
/// places are near those two stops instead, and it goes in at the middle of the gap.
struct AddPlaceSheet: View {
    static let action = "Add a place"
    var between: NightGap? = nil
    let onAdd: (StopDraft) -> Void
    /// The night's own stops, which the sheet starts with.
    private let known: Set<String>
    @State private var stops: [StopDraft]
    @State private var added = false
    @Environment(\.dismiss) private var dismiss

    init(night: [StopDraft], between: NightGap? = nil, onAdd: @escaping (StopDraft) -> Void) {
        self.between = between
        self.onAdd = onAdd
        known = Set(night.map(\.tmpId))
        _stops = State(initialValue: night)
    }

    /// The place that was picked, once search is done with it.
    static func picked(from stops: [StopDraft], besides known: Set<String>, between: NightGap? = nil) -> StopDraft? {
        guard var place = stops.first(where: { !known.contains($0.tmpId) }), !place.pending else { return nil }
        if let between { place.timeMinutes = between.minutes }
        return place
    }

    private var lookingUp: Bool { stops.contains(where: \.pending) }

    var body: some View {
        AddStopSheet(stops: $stops, between: between, onDone: {})
            .disabled(lookingUp)
            .overlay {
                if lookingUp { LineLoader().accessibilityLabel("Looking up the place") }
            }
            .onChange(of: stops.map { "\($0.tmpId)|\($0.pending)" }) { _, _ in
                guard !added, let place = Self.picked(from: stops, besides: known, between: between) else { return }
                added = true
                onAdd(place)
                dismiss()
            }
    }
}

/// "See photos" for VoiceOver on a stop with photos: the map is hidden from it.
private struct SeePhotosAction: ViewModifier {
    let show: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if show {
            content.accessibilityAction(named: "See photos", action)
        } else {
            content
        }
    }
}

/// A stop's number, as on its map pin.
struct ImportStopNumber: View {
    let number: Int
    var highlighted = false
    /// Grows with the text, so the number never spills out.
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 24

    var body: some View {
        Text("\(number)")
            .font(Theme.caption).fontWeight(.bold)
            .foregroundColor(highlighted ? Theme.onAccent : Theme.text)
            .frame(minWidth: side, minHeight: side)
            .background(highlighted ? Theme.accent : Theme.border, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A place to change a stop to, or Search. At least 44pt each way; a long name wraps. Its corners
/// are a capsule's on one line and stay that round on more: a real capsule's grow with the height
/// and cut into the first and last lines.
struct ImportPill: View {
    let title: String
    var icon: String? = nil
    var accent = false
    let label: String
    let action: () -> Void
    private static let shape = RoundedRectangle(cornerRadius: 22)

    var body: some View {
        Button(action: { FaceliftHaptics.selection(); action() }) {
            HStack(spacing: Theme.spaceXS) {
                if let icon { Image(systemName: icon).accessibilityHidden(true) }
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(accent ? Theme.accent : Theme.text)
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
            .frame(minWidth: 44, minHeight: 44)
            .background(Theme.background)
            .overlay(Self.shape.stroke(Theme.border, lineWidth: 1))
            .clipShape(Self.shape)
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        // Voice Control: "Tap Dante", what the pill shows.
        .accessibilityInputLabels([title])
    }
}

/// One of a stop's top places, as a row to tap: its name, and under it what kind of place it is
/// and how far from the photos. The current guess is marked and outlined, so it's plain which one
/// stands if nothing is tapped.
struct ImportChoiceRow: View {
    let name: String
    let detail: String
    /// The place the stop has now.
    var isGuess = false
    /// Instead of the circle: a row that opens something.
    var icon: String? = nil
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: { FaceliftHaptics.selection(); action() }) {
            HStack(alignment: .center, spacing: Theme.spaceMD) {
                Image(systemName: icon ?? (isGuess ? "largecircle.fill.circle" : "circle"))
                    .font(Theme.body).foregroundColor(isGuess || icon != nil ? Theme.accent : Theme.textSecondary)
                    // Any bigger and it takes the width the name needs at the largest sizes.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Theme.background)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(isGuess ? Theme.accent : Theme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityInputLabels([name])
        .accessibilityAddTraits(isGuess ? .isSelected : [])
    }
}

// MARK: - The photo map

/// The night on a map: a pin per stop, in list order, joined by a dashed line in the order they
/// happened. A pin is one of the stop's photos from the phone (never uploaded), or the place's
/// category when it has none. Tapping a photo opens all the night's photos, that stop's first.
/// Hidden from VoiceOver: the list below says the same, and its stops have "See photos".
struct ImportPhotoMap: View {
    let stops: [MatchedStop]
    /// The stop open in the list, whose pin is outlined.
    var selected: String? = nil
    let photos: ImportPhotoImages
    var height: CGFloat = ImportCardView.mapHeight
    let onOpen: (String) -> Void

    var body: some View {
        let pins = importMapPins(stops)
        map(pins)
            .accessibilityHidden(true)
    }

    private func map(_ pins: [ImportMapPin]) -> some View {
        let coordinates = pins.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        return Map(initialPosition: .region(Self.region(pins, height: height)), interactionModes: []) {
            if coordinates.count > 1 {
                MapPolyline(coordinates: coordinates)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 7]))
            }
            ForEach(pins, id: \.stopId) { pin in
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude),
                           anchor: .center) {
                    ImportMapPinView(pin: pin, category: category(of: pin), selected: pin.stopId == selected,
                                     photos: photos) { onOpen(pin.stopId) }
                }
                .annotationTitles(.hidden)
            }
        }
        // A place added or changed can be outside what the map started on, so it starts again there.
        .id(Self.regionId(pins))
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    /// The spots the map has to hold, whatever order they're in.
    static func regionId(_ pins: [ImportMapPin]) -> Set<String> {
        Set(pins.map { "\($0.latitude),\($0.longitude)" })
    }

    private func category(of pin: ImportMapPin) -> Category {
        stops.first { $0.id == pin.stopId }?.place.category ?? .other
    }

    /// How much wider than the pins' spread the map is. A pin at the edge of the spread needs half
    /// a photo and its badge (about 42 pt) inside the map; past that, closer in is better, since
    /// stops a block apart overlap less.
    static func spread(height: CGFloat) -> Double {
        let room = Double(ImportMapPinView.side / 2 + 12) * 2
        return min(2.2, Double(height) / max(Double(height) - room, 1))
    }

    /// Every pin in view, with room around them for the photos.
    static func region(_ pins: [ImportMapPin], height: CGFloat = ImportCardView.mapHeight) -> MKCoordinateRegion {
        guard let first = pins.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                                      span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1))
        }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for p in pins {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        // About 650 m across at the least, so one stop isn't a close-up of a roof.
        let least = 0.006
        let spread = Self.spread(height: height)
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * spread, least),
                                   longitudeDelta: max((maxLon - minLon) * spread, least)))
    }
}

/// A stop's pin: a 60pt photo (or the category's icon) with its number in the corner.
struct ImportMapPinView: View {
    let pin: ImportMapPin
    let category: Category
    var selected = false
    let photos: ImportPhotoImages
    let onTap: () -> Void
    @State private var image: UIImage?

    static let side: CGFloat = 60

    var body: some View {
        Group {
            if pin.photoId != nil {
                Button(action: onTap) { face }.buttonStyle(.plain)
            } else {
                face
            }
        }
        .task(id: pin.photoId) {
            guard let id = pin.photoId else { return }
            image = await photos.thumbnail(id)
        }
    }

    private var face: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.surface
                Image(systemName: category.icon).font(Theme.title).foregroundColor(Theme.accent)
                    .dynamicTypeSize(...DynamicTypeSize.large)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(selected ? Theme.accent : Theme.onScrim, lineWidth: 3))
        .shadow(color: Theme.scrim, radius: 6, y: 3)
        .overlay(alignment: .topTrailing) {
            Text("\(pin.number)")
                .font(Theme.caption).fontWeight(.bold).foregroundColor(Theme.onAccent)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .frame(width: 22, height: 22)
                .background(Theme.accent, in: Circle())
                .offset(x: 9, y: -9)
        }
        .padding(10)
        .contentShape(Rectangle())
    }
}

/// One photo from the phone, full screen in the pager, with its check: checked photos are added
/// to the night when it's kept.
struct ImportPhotoPage: View {
    static let checkedLabel = "Added to the night"
    static let uncheckedLabel = "Not added"

    let id: String
    let photos: ImportPhotoImages
    let checked: Bool
    let onToggle: () -> Void
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if failed {
                    PhotoPagerView.couldNotLoad
                } else {
                    LineLoader()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button(action: onToggle) {
                Label(checked ? Self.checkedLabel : Self.uncheckedLabel,
                      systemImage: checked ? "checkmark.circle.fill" : "circle")
                    .font(Theme.body).fontWeight(.semibold)
                    .foregroundColor(Theme.onScrim)
                    .padding(.horizontal, Theme.spaceLG).padding(.vertical, Theme.spaceSM)
                    .frame(minHeight: 44)
                    .background(Theme.scrim, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add this photo to the night")
            .accessibilityValue(checked ? "On" : "Off")
            .accessibilityAddTraits(checked ? [.isSelected] : [])
            // Clear of the page dots.
            .padding(.bottom, 56)
        }
        .task(id: id) {
            image = await photos.image(id)
            failed = image == nil
        }
    }
}

/// "Search" on a stop: the logging screen's place search (`StopSearchField`), for a place that
/// isn't among the guesses. The first place picked or typed replaces the stop's.
struct ImportPlaceSearchSheet: View {
    static let title = "Where were you?"
    /// The stop's place now, the time shown for it, and where it is.
    let placeName: String
    let time: String
    let latitude: Double
    let longitude: Double
    /// The stop is someone's place now: a typed name search can't place gets no spot from it.
    let isPrivate: Bool
    /// The city the stop was in: the search stays there.
    let city: PlaceSearchCity?
    /// Screenshots: the search with text typed and made-up results. Nil is the real one.
    let searchField: (@MainActor (Binding<[StopDraft]>) -> StopSearchField)?
    let onPick: (ImportPlace) -> Void
    @State private var found: [StopDraft] = []
    @Environment(\.dismiss) private var dismiss

    init(placeName: String, time: String, latitude: Double, longitude: Double, isPrivate: Bool,
         city: PlaceSearchCity?,
         searchField: (@MainActor (Binding<[StopDraft]>) -> StopSearchField)? = nil,
         onPick: @escaping (ImportPlace) -> Void) {
        self.placeName = placeName
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.isPrivate = isPrivate
        self.city = city
        self.searchField = searchField
        self.onPick = onPick
    }

    /// `night`: all the night's stops, for the city when this one has no spot (someone's place).
    init(stop: MatchedStop, night: [MatchedStop], searchField: (@MainActor (Binding<[StopDraft]>) -> StopSearchField)? = nil,
         onPick: @escaping (ImportPlace) -> Void) {
        self.init(placeName: stop.place.name, time: shortTime(stop.clockMinutes()), latitude: stop.place.latitude,
                  longitude: stop.place.longitude, isPrivate: PrivatePlace.isPrivate(subtype: stop.place.subtype),
                  city: PlaceSearchCity.ofNight(night.map(Self.searchSpot), replacing: Self.searchSpot(stop)),
                  searchField: searchField, onPick: onPick)
    }

    /// Where a stop is. Its photos' own spot stands in when the place has none.
    private static func searchSpot(_ stop: MatchedStop) -> StopSearchMapModel.Spot {
        let place = StopSearchMapModel.Spot(name: stop.place.name, area: stop.place.area,
                                            latitude: stop.place.latitude, longitude: stop.place.longitude)
        guard !place.isPinned, let photos = stop.photoSpot else { return place }
        return StopSearchMapModel.Spot(name: stop.place.name, area: stop.place.area,
                                       latitude: photos.latitude, longitude: photos.longitude)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text(time.isEmpty ? "Instead of \(placeName)." : "Instead of \(placeName), at \(time).")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let searchField { searchField($found) } else { StopSearchField(stops: $found, city: city) }
                    if found.contains(where: \.pending) {
                        LineLoader().frame(maxWidth: .infinity)
                            .accessibilityLabel("Looking up the place")
                    }
                }
                .padding(AddFlowView.edgePadding)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onChange(of: found.map { "\($0.tmpId)|\($0.pending)" }) { _, _ in
            guard let draft = found.first, let place = Self.place(from: draft, latitude: latitude, longitude: longitude,
                                                                          isPrivate: isPrivate) else { return }
            onPick(place)
            dismiss()
        }
    }

    /// The stop's new place once search has looked it up. A name that never resolved to a spot
    /// stays where the stop was: that's where the photos were taken. At someone's place it gets no
    /// spot at all, so a home never ends up on a map under a typed name
    /// (`PlaceChoices.spotForTypedName`).
    static func place(from draft: StopDraft, near stop: MatchedStop) -> ImportPlace? {
        place(from: draft, latitude: stop.place.latitude, longitude: stop.place.longitude,
              isPrivate: PrivatePlace.isPrivate(subtype: stop.place.subtype))
    }

    static func place(from draft: StopDraft, latitude: Double, longitude: Double, isPrivate: Bool) -> ImportPlace? {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.pending, !name.isEmpty else { return nil }
        let typed = PlaceChoices.spotForTypedName(latitude: latitude, longitude: longitude, isPrivate: isPrivate)
        return ImportPlace(name: name, category: draft.category, subtype: draft.subtype, area: draft.area,
                           latitude: draft.latitude ?? typed.latitude, longitude: draft.longitude ?? typed.longitude)
    }
}
