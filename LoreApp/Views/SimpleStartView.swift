import SwiftUI
import UIKit
import LoreCore

// Sign-up ends on one night (LoreCore's `SimpleStart`; mockup simpler-start, Noah, Dec 30 2026), behind
// `LaunchFlags.simpleSignUp`: your photos, the one best night, how it was, its card. With no photo night,
// "Did you go out last night?", then one place or your friends. RootView shows it in place of
// `FirstRunFlowView`, and the feed opens when it's done with the new night on top (`FirstNightArrival`).

// MARK: - Kept on this phone

/// The page this account's sign-up is on. iOS can close Lore partway (a permission changed in Settings).
struct SimpleStartStore {
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }
    private var key: String? { userId().map { "lore.simpleStart.\($0.lowercased())" } }

    var saved: String? { key.flatMap { defaults.string(forKey: $0) } }
    func save(_ page: SimpleStart.Page) { if let key { defaults.set(page.rawValue, forKey: key) } }

    /// The step the sign-up before this one was on, for an account that was halfway through it.
    var oldStage: String? { userId().flatMap { defaults.string(forKey: "lore.firstRunStage.\($0)") } }

    var hasBegun: Bool { saved != nil || oldStage != nil }
    var start: SimpleStart.Page { SimpleStart.start(saved: saved, oldStage: oldStage) }
}

/// The night sign-up just ended on, until you leave the feed: it's at the top, and what the feed asks
/// waits under it.
@MainActor
final class FirstNightArrival: ObservableObject {
    static let shared = FirstNightArrival()
    @Published var nightId: String?

    /// The feed's nights with that one first.
    func onTop(_ posts: [FeedPost]) -> [FeedPost] {
        guard let i = posts.firstIndex(where: isIt) else { return posts }
        var next = posts
        next.insert(next.remove(at: i), at: 0)
        return next
    }

    func isIt(_ post: FeedPost) -> Bool {
        nightId != nil && post.nightId?.lowercased() == nightId?.lowercased()
    }
}

// MARK: - Saving a night on one tap

/// A night with one take for all of it. The same rank and save as a past night's (`FlowState.isImport`),
/// with nothing asked: against nights that are there already it's placed by estimate.
@MainActor
enum OneTapNight {
    /// Nil when it couldn't be ranked yet: your nights haven't loaded.
    static func save(_ flow: FlowState, take: Bucket, in model: AppModel, patience: TimeInterval = 8) async -> RevealResult? {
        model.loadLibraryForRanking()
        let end = Date().addingTimeInterval(patience)
        while model.rankGate == .loading, Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard model.rankGate == .rank else { return nil }
        // As the rank step does: a library load waits until the night is in.
        model.rankingSessionStarted()
        defer { model.rankingSessionEnded() }
        await UploadJPEGs.encode(flow.stops.flatMap(\.photos))
        guard let session = model.newNightRankSession(flow), let result = place(session, take: take) else { return nil }
        let groups = RankStepView.stopPhotoGroups(flow: flow, work: session.work, eveningId: session.eveningId)
        if !groups.isEmpty { StopPhotoUploads.shared.stage(groups, nightId: session.eveningId) }
        model.commit(session.work, addedId: session.eveningId)
        // The feed shows it, not the profile.
        _ = model.takeLoggedNightToShow()
        return result
    }

    static func place(_ session: RankSession, take: Bucket) -> RevealResult? {
        session.beginSearch(take)
        for _ in 0..<200 where !session.finished { session.tooTough() }
        return session.finished ? session.result : nil
    }
}

extension FlowState {
    /// "Yes" to last night: the places typed, one take for the whole night.
    init(night date: String, stops: [StopDraft]) {
        self.init()
        isImport = true
        phase = "rank"
        self.date = date
        title = FoundNightName(date: date).title
        self.stops = stops
    }
}

// MARK: - The model

@MainActor
final class SimpleStartModel: ObservableObject {
    @Published private(set) var page: SimpleStart.Page
    /// The places typed for last night.
    @Published var stops: [StopDraft] = []
    @Published private(set) var askingPhotos = false
    @Published private(set) var saving: Bucket?
    @Published private(set) var couldNotSave = false
    @Published private(set) var result: RevealResult?
    @Published private(set) var missedPhotos = 0
    /// The night being ranked, then the one saved: its date, name, places and first photo.
    @Published private(set) var night: Night?

    struct Night: Equatable {
        let date: String
        let title: String
        let places: [String]
        /// For the sky that stands in for a photo.
        let category: LoreCore.Category?
        let photoId: String?
    }

    let imports: NightImportModel
    let images: ImportPhotoImages
    let store: SimpleStartStore
    let lastNight: String
    private let found: FoundNightsStore
    private let now: () -> Date
    private let save: (FlowState, Bucket) async -> RevealResult?
    private var card: ImportCard?
    private var photos: Task<[String: [UIImage]], Never>?
    /// Nights offered so far.
    private var offered: Set<String> = []

    init(imports: NightImportModel? = nil, images: ImportPhotoImages = PhotoLibraryImages(),
         store: SimpleStartStore = SimpleStartStore(), found: FoundNightsStore = FoundNightsStore(),
         now: @escaping () -> Date = { NewYearsClock.now() },
         save: @escaping (FlowState, Bucket) async -> RevealResult?) {
        let imports = imports ?? NightImportModel()
        imports.bestFirst = SimpleStart.offers
        self.imports = imports
        self.images = images
        self.store = store
        self.found = found
        self.now = now
        self.save = save
        lastNight = SimpleStart.lastNight(now: now(), calendar: .current)
        page = store.start
    }

    func send(_ event: SimpleStart.Event) {
        let next = SimpleStart.next(after: page, event)
        guard next != page else { return }
        page = next
        store.save(next)
    }

    // MARK: Your photos

    /// Continue: iOS's prompt if it hasn't answered, then the look.
    func find() async {
        guard page == .photos, !askingPhotos else { return }
        askingPhotos = true
        await imports.askForPhotos()
        askingPhotos = false
        guard imports.photoAccess.canRead else { return skipPhotos() }
        send(.looks)
        let from = Calendar.current.date(byAdding: .month, value: -FirstRunCopy.monthsBack, to: now()) ?? now()
        await imports.scan(since: storedDayString(from))
        settle()
    }

    /// Not now, or a no: the look waits on the profile (`PastNightsRow`).
    func skipPhotos() {
        found.change { $0.startFresh() }
        send(.noPhotos)
    }

    func pass() async {
        await imports.pass()
        settle()
    }

    func tryAgain() async {
        await imports.retry()
        settle()
    }

    /// Goes on when there's no night (left) to offer.
    private func settle() {
        switch imports.phase {
        case .card(let card): offered.insert(card.date)
        case .done: leaveFound(adding: nil)
        case .sources, .working, .lookupFailed: break
        }
    }

    /// Past the lookup that failed.
    func goOnWithoutNight() { leaveFound(adding: nil) }

    /// The nights that weren't added wait on the profile.
    private func leaveFound(adding date: String?) {
        imports.closed()
        let rest = FoundNights(dates: Array(imports.suggested)).dates.filter { $0 != date }
        found.change { $0.setAside(FoundNightsList(found: rest)) }
        guard date == nil else { return }
        send(.noNight(askedLastNight: offered.contains(lastNight)))
    }

    // MARK: Adding one

    func add() {
        guard page == .found, case .card(var card) = imports.phase else { return }
        let shown = Self.shownPhotos(card)
        // Only the photos they saw on the card go up. The rest can be added from the night.
        for id in card.stops.flatMap(\.photoIds) where card.isChecked(id) && !shown.contains(id) { card.togglePhoto(id) }
        self.card = card
        let adding = card
        let images = images
        // Read while they say how it was.
        photos = Task { await adding.loadAddedPhotos(from: images, within: 15) }
        let named = singleLineText(card.title)
        night = Night(date: card.date, title: named.isEmpty ? FoundNightName(date: card.date).title : named,
                      places: card.stops.map(\.place.name), category: card.stops.first?.place.category,
                      photoId: shown.first)
        send(.add)
    }

    /// Yes, or no. A no is an answer: nothing asks about that night again.
    func wentOut(_ yes: Bool) {
        guard page == .last else { return }
        if !yes {
            LogNightCardStore(defaults: store.defaults, userId: store.userId()).skip(lastNight)
            LastNightReminderScheduler.debriefAsked(nightDate: lastNight, defaults: store.defaults)
            if isNewYearsEve(lastNight) {
                NewYearsEvePromptStore(defaults: store.defaults).dismiss(night: lastNight, userId: store.userId())
            }
        }
        send(.wentOut(yes))
    }

    var canAddPlaces: Bool { !stops.isEmpty && !stops.contains(where: \.pending) }

    func addPlaces() {
        guard page == .place, canAddPlaces else { return }
        card = nil
        let flow = FlowState(night: lastNight, stops: stops)
        night = Night(date: flow.date, title: flow.title, places: stops.map(\.name), category: stops.first?.category,
                      photoId: nil)
        send(.add)
    }

    /// The one tap. The night is saved with it.
    func rank(_ take: Bucket) async {
        guard page == .rank, saving == nil, let night else { return }
        saving = take
        couldNotSave = false
        defer { saving = nil }
        var flow: FlowState
        if let card {
            let loaded = await photos?.value ?? [:]
            missedPhotos = card.missedPhotoCount(in: loaded)
            flow = FlowState(importing: card, username: "", photos: loaded)
            flow.title = night.title
        } else {
            flow = FlowState(night: night.date, stops: stops)
        }
        guard let result = await save(flow, take) else {
            couldNotSave = true
            return
        }
        self.result = result
        if let card { leaveFound(adding: card.date) }
        send(.ranked)
    }

    /// The photos on a night's card. Not a clip's frame: nobody chose that as a photo.
    static func shownPhotos(_ card: ImportCard) -> [String] {
        SimpleStart.cardPhotos(card.stops.map { card.addedPhotoIds($0) })
    }

    func cardPhotos(_ card: ImportCard) async -> [UIImage] {
        var out: [UIImage] = []
        for id in Self.shownPhotos(card) {
            if let image = await images.tile(id) { out.append(image) }
        }
        return out
    }
}

// MARK: - The flow

struct SimpleStartView: View {
    @StateObject private var model: SimpleStartModel
    @StateObject private var follow: FirstRunFollowModel
    @ObservedObject var app: AppModel
    let handle: String
    /// The new night's id, or nil.
    let onFinish: (String?) -> Void
    @State private var closing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(app: AppModel, handle: String, loggedDates: @escaping () -> Set<String>, onFinish: @escaping (String?) -> Void) {
        self.app = app
        self.handle = handle
        self.onFinish = onFinish
        _follow = StateObject(wrappedValue: FirstRunFollowModel(isNewAccount: !FirstRunName.kept.isEmpty))
        _model = StateObject(wrappedValue: {
            let imports = NightImportModel()
            imports.loggedDates = loggedDates
            imports.loggedPlaces = { [weak app] in
                guard let db = app?.db else { return [] }
                return await PlaceHistory.loadLoggedPlaces(db)
            }
            // The words and pictures in the photos are read on the phone. Only spots go out, to Apple
            // Maps, as sign-up's look always did: Lore's crowd and closer look (`ImportNightsView`)
            // aren't asked here.
            imports.corrections = PlaceCorrectionStore()
            imports.photoText = PhotoTextReader()
            imports.photoScenes = PhotoSceneReader()
            imports.venues = { await NightVenueLookup.ask($0) }
            return SimpleStartModel(imports: imports) { [weak app] flow, take in
                guard let app else { return nil }
                return await OneTapNight.save(flow, take: take, in: app)
            }
        }())
    }

    var body: some View {
        ZStack {
            switch model.page {
            case .photos: SimplePhotosPage(model: model)
            case .found: SimpleFoundPage(model: model, imports: model.imports, follow: follow)
            case .last: SimpleLastNightPage(model: model)
            case .place: SimplePlacePage(model: model)
            case .rank: SimpleRankPage(model: model)
            case .card: SimpleCardPage(model: model, closing: closing, onDone: done)
            case .friends: SimpleFriendsPage(myName: FirstRunName.kept.isEmpty ? handle : FirstRunName.kept,
                                             onDone: { model.send(.finish) })
            case .done: PermStyle.bg.ignoresSafeArea()
            }
        }
        .transition(.opacity)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.35), value: model.page)
        .interactiveDismissDisabled()
        .task { await follow.page.load() }
        .onChange(of: model.page, initial: true) { _, page in
            sendWaiting()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            if page == .done { onFinish(model.result?.nightId) }
        }
    }

    /// The feed opens with the night on it when it's there within a few seconds.
    private func done() {
        guard !closing else { return }
        closing = true
        Task {
            let end = Date().addingTimeInterval(3)
            while let id = model.result?.nightId, !app.isOnServer(id), Date() < end {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            model.send(.finish)
        }
    }

    /// What was typed or picked and hasn't reached Lore yet, on every step.
    private func sendWaiting() {
        Task {
            await FirstRunName.send()
            await FollowRuleSaver.shared.retry()
            await OwnPhoto.shared.send()
        }
    }
}

// MARK: - 2 · Your photos

struct SimplePhotosPage: View {
    @ObservedObject var model: SimpleStartModel

    var body: some View {
        FirstRunPage(step: 2, steps: SimpleStart.steps) {
            VStack(alignment: .leading, spacing: 10) {
                FirstRunHeader(title: SimpleStartCopy.photosTitle)
                Text(SimpleStartCopy.photosLine).font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                ForEach(0..<9, id: \.self) { i in
                    IntroNightLights(index: i)
                        .aspectRatio(1.08, contentMode: .fit)
                        .opacity(i == 4 ? 1 : 0.5)
                        .overlay { if i == 4 { Rectangle().strokeBorder(PermStyle.g1, lineWidth: 3) } }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityHidden(true)
        } actions: {
            // The only button: iOS's prompt is next, and a no there goes on without photos. A page before
            // a prompt never has a way past it (App Review 5.1.1(iv)).
            FirstRunButton(title: SimpleStartCopy.photosAction, identifier: "start.findNight") {
                Task { await model.find() }
            }
            .disabled(model.askingPhotos)
        }
    }
}

// MARK: - 3 · One night

struct SimpleFoundPage: View {
    @ObservedObject var model: SimpleStartModel
    @ObservedObject var imports: NightImportModel
    @ObservedObject var follow: FirstRunFollowModel

    var body: some View {
        switch imports.phase {
        case .card(let card):
            SimpleFoundNight(model: model, imports: imports, follow: follow, card: card).id(card.date)
        case .lookupFailed:
            FirstRunPage(step: 3, steps: SimpleStart.steps) {
                FirstRunHeader(title: SimpleStartCopy.photosTitle, line: SimpleStartCopy.placesFailed)
            } actions: {
                FirstRunButton(title: FollowRuleCopy.tryAgain, identifier: "start.tryAgain") { Task { await model.tryAgain() } }
                FirstRunQuietButton(title: SimpleStartCopy.notNow, identifier: "start.notNow", action: model.goOnWithoutNight)
            }
        case .sources, .working, .done:
            FirstRunPage(step: 3, steps: SimpleStart.steps) {
                ScreenLoading(screen: .nights, padding: 140, line: SimpleStartCopy.looking).frame(maxWidth: .infinity)
            } actions: { EmptyView() }
        }
    }
}

private struct SimpleFoundNight: View {
    @ObservedObject var model: SimpleStartModel
    @ObservedObject var imports: NightImportModel
    @ObservedObject var follow: FirstRunFollowModel
    let card: ImportCard
    @State private var photos: [UIImage] = []
    @State private var changing: MatchedStop?
    @State private var passing = false

    private var title: String {
        let named = singleLineText(card.title)
        return named.isEmpty ? FoundNightName(date: card.date).title : named
    }

    var body: some View {
        FirstRunPage(step: 3, steps: SimpleStart.steps) {
            VStack(alignment: .leading, spacing: 18) {
                FirstRunHeader(title: SimpleStartCopy.foundTitle)
                VStack(alignment: .leading, spacing: 0) {
                    SimpleCollage(photos: photos, seed: card.date, stops: card.stops.count).frame(height: 250)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SimpleStartCopy.day(card.date)).font(Facelift.Fonts.mono(12, relativeTo: .caption))
                            .foregroundColor(PermStyle.text2)
                        Text(title).font(Facelift.Fonts.serif(25, relativeTo: .title2)).foregroundColor(PermStyle.text)
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: 0) {
                            ForEach(Array(card.stops.enumerated()), id: \.element.id) { i, stop in
                                // A guess can be wrong, and followers will see it: a tap changes it.
                                Button { FaceliftHaptics.play(.open); changing = stop } label: {
                                    SimplePlaceRow(number: i + 1, name: stop.isUnsure ? "\(stop.place.name)?" : stop.place.name)
                                }
                                .buttonStyle(PermPress(scale: 0.99))
                                .accessibilityHint("Changes the place")
                            }
                        }
                    }
                    .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 8)
                }
                .background(PermStyle.card)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(PermStyle.glassline))
            }
        } actions: {
            SimpleWhoSees(follow: follow)
            FirstRunButton(title: SimpleStartCopy.add, identifier: "start.add", action: model.add)
            FirstRunQuietButton(title: SimpleStartCopy.pass, identifier: "start.pass") {
                guard !passing else { return }
                passing = true
                Task { await model.pass() }
            }
        }
        .task { photos = await model.cardPhotos(card) }
        .sheet(item: $changing) { stop in
            ImportPlaceSearchSheet(stop: stop, night: card.stops) { imports.change(stop.id, to: $0) }
        }
    }
}

/// "People who follow you will see it. Change": Settings' Private account, on one line. It says "people
/// you approve" only once the server does; until then, that anyone may still be able to follow.
struct SimpleWhoSees: View {
    @ObservedObject private var follow: FirstRunFollowModel
    @ObservedObject private var saver: FollowRuleSaver
    @Environment(\.dynamicTypeSize) private var typeSize

    init(follow: FirstRunFollowModel, saver: FollowRuleSaver? = nil) {
        _follow = ObservedObject(wrappedValue: follow)
        _saver = ObservedObject(wrappedValue: saver ?? .shared)
    }

    var line: String {
        switch follow.page.phase {
        case .saving: return FollowRuleCopy.saving
        case .notSaved(.approved): return FollowRuleCopy.notPrivateYet
        case .notSaved(.anyone): return FollowRuleCopy.notOpenYet
        case .picking:
            if saver.isWaiting { return FollowRuleCopy.notPrivateYet }
            return SimpleStartCopy.whoSees(follow.page.picked ?? .anyone)
        }
    }

    /// Not saved: the same choice again. Otherwise the other one.
    var retries: Bool {
        if case .notSaved = follow.page.phase { return true }
        return saver.isWaiting
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize || retries ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            Text(line).font(.system(.footnote)).foregroundColor(PermStyle.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("start.whoSees")
            Button(action: change) {
                Text(retries ? FollowRuleCopy.tryAgain : SimpleStartCopy.change)
                    .font(.system(.footnote, weight: .semibold)).foregroundColor(PermStyle.text)
                    .frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PermPress(scale: 0.96))
            .disabled(follow.page.phase == .saving)
            .accessibilityLabel(retries ? FollowRuleCopy.tryAgain : "Change who will see it")
            .accessibilityIdentifier("start.changeWhoSees")
        }
        .frame(maxWidth: .infinity)
        .onChange(of: saver.isWaiting, initial: true) { _, waiting in follow.page.saverChanged(isWaiting: waiting) }
        .onChange(of: line) { _, line in UIAccessibility.post(notification: .announcement, argument: line) }
    }

    private func change() {
        OnboardingHaptics.play(.chip)
        if !retries { follow.page.pick(follow.page.picked == .approved ? .anyone : .approved) }
        Task { _ = await follow.page.goOn() }
    }
}

/// One to three photos, the first one big. None: the night's sky.
struct SimpleCollage: View {
    let photos: [UIImage]
    let seed: String
    let stops: Int

    var body: some View {
        GeometryReader { geo in
            let big = photos.count < 2 ? geo.size.width : (geo.size.width - 3) * 0.618
            HStack(spacing: 3) {
                if let first = photos.first {
                    picture(first, width: big, height: geo.size.height)
                } else {
                    LNSkyArt(seed: seed, category: nil, stopCount: stops)
                }
                if photos.count > 1 {
                    let rest = Array(photos.dropFirst().prefix(2))
                    VStack(spacing: 3) {
                        ForEach(rest.indices, id: \.self) { i in
                            picture(rest[i], width: geo.size.width - big - 3,
                                    height: (geo.size.height - CGFloat(rest.count - 1) * 3) / CGFloat(rest.count))
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func picture(_ image: UIImage, width: CGFloat, height: CGFloat) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: max(0, width), height: max(0, height)).clipped()
    }
}

/// "1 Dante", with a line above every one but the first.
struct SimplePlaceRow: View {
    let number: Int
    let name: String

    var body: some View {
        HStack(spacing: 12) {
            Text("\(number)").font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text)
                .frame(minWidth: 26, minHeight: 26).background(Circle().fill(PermStyle.fill))
            Text(name).font(.system(.callout, weight: .semibold)).foregroundColor(PermStyle.text)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { if number > 1 { Rectangle().fill(PermStyle.line).frame(height: 1) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }
}

// MARK: - No photo night

struct SimpleLastNightPage: View {
    @ObservedObject var model: SimpleStartModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        FirstRunPage(step: nil, backdrop: sky) {
            VStack(alignment: .leading, spacing: 6) {
                if !typeSize.isAccessibilitySize { Color.clear.frame(height: 270).accessibilityHidden(true) }
                Text(SimpleStartCopy.day(model.lastNight)).font(Facelift.Fonts.mono(13, relativeTo: .footnote))
                    .foregroundColor(PermStyle.text2)
                Text(SimpleStartCopy.lastTitle).font(Facelift.Fonts.serif(38, relativeTo: .largeTitle)).tracking(-0.6)
                    .foregroundColor(PermStyle.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        } actions: {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                FirstRunButton(title: SimpleStartCopy.yes, identifier: "start.yes") { model.wentOut(true) }
                Button { model.wentOut(false) } label: {
                    Text(SimpleStartCopy.no).font(.system(.body, weight: .bold)).foregroundColor(PermStyle.text)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(Capsule().fill(PermStyle.fill)).contentShape(Capsule())
                }
                .buttonStyle(PermPress(scale: 0.97))
                .accessibilityIdentifier("start.no")
            }
            .padding(.bottom, 14)
        }
    }

    private var sky: AnyView? {
        guard !typeSize.isAccessibilitySize else { return nil }
        return AnyView(LNSkyArt(seed: model.lastNight, category: nil, showsIcon: false)
            .frame(height: 400)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom)))
    }
}

struct SimplePlacePage: View {
    @ObservedObject var model: SimpleStartModel

    private var city: PlaceSearchCity? { PlaceSearchCity.ofNight(model.stops.map(\.searchSpot), replacing: nil) }

    var body: some View {
        FirstRunPage(step: nil, onBack: { model.send(.back) }) {
            FirstRunHeader(title: model.stops.isEmpty ? SimpleStartCopy.placeTitle : SimpleStartCopy.anywhereElse)
            StopSearchField(stops: $model.stops, city: city, wantsFocus: true)
            if !model.stops.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(model.stops.enumerated()), id: \.element.id) { i, stop in
                        HStack(spacing: 0) {
                            SimplePlaceRow(number: i + 1, name: stop.name)
                            Button { model.stops.removeAll { $0.id == stop.id } } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(PermStyle.text2)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(PermPress(scale: 0.92))
                            .accessibilityLabel("Remove \(stop.name)")
                        }
                    }
                }
                .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(PermStyle.card))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(PermStyle.glassline))
            }
        } actions: {
            FirstRunButton(title: SimpleStartCopy.add, disabled: !model.canAddPlaces, identifier: "start.add",
                           action: model.addPlaces)
        }
    }
}

// MARK: - 4 · How it was

struct SimpleRankPage: View {
    @ObservedObject var model: SimpleStartModel
    @State private var photo: UIImage?
    @State private var entered = false
    @State private var tapGate = AnswerTapGate()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FirstRunPage(step: nil) {
            if let night = model.night {
                VStack(spacing: 0) {
                    if !typeSize.isAccessibilitySize { picture(night) }
                    Text(SimpleStartCopy.rankTitle).font(Facelift.Fonts.serif(31, relativeTo: .title)).tracking(-0.6)
                        .foregroundColor(PermStyle.text).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityLabel("\(SimpleStartCopy.rankTitle) \(night.title), \(SimpleStartCopy.day(night.date))")
                        .padding(.top, 34)
                    Text(status).font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .accessibilityIdentifier("start.rankStatus")
                }
                .frame(maxWidth: .infinity)
            }
        } actions: {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach([Bucket.loved, .fine, .meh], id: \.self) { take($0) }
            }
            .padding(.horizontal, -8).padding(.bottom, 14)
        }
        .onAppear {
            tapGate.shown(at: ProcessInfo.processInfo.systemUptime)
            if reduceMotion || MotionEnv.still { entered = true } else {
                withAnimation(.timingCurve(0.2, 0.9, 0.3, 1, duration: 0.56)) { entered = true }
            }
        }
        .task { if let id = model.night?.photoId { photo = await model.images.tile(id) } }
        .onChange(of: status) { _, line in UIAccessibility.post(notification: .announcement, argument: line) }
    }

    private var status: String {
        if model.saving != nil { return SimpleStartCopy.saving }
        return model.couldNotSave ? SimpleStartCopy.notSaved : SimpleStartCopy.rankHint
    }

    private func picture(_ night: SimpleStartModel.Night) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SimplePhotoOrSky(photo: photo, night: night).frame(width: 282, height: 290).clipped()
            Text(SimpleStartCopy.day(night.date)).font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .foregroundColor(PermStyle.text2).padding(.horizontal, 18).padding(.vertical, 14)
        }
        .frame(width: 282, alignment: .leading)
        .background(PermStyle.card)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(PermStyle.glassline))
        .shadow(color: .black.opacity(0.42), radius: 23, y: 22)
        .rotationEffect(.degrees(-2.5))
        .offset(y: entered || reduceMotion ? 0 : 14)
        .opacity(entered ? 1 : 0)
        .accessibilityHidden(true)
    }

    private func take(_ bucket: Bucket) -> some View {
        let on = model.saving == bucket
        return Button {
            guard model.saving == nil, tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
            FaceliftHaptics.answer()
            Task { await model.rank(bucket) }
        } label: {
            VStack(spacing: 11) {
                ReactionFaceView(kind: bucket, size: 44, color: on ? PermStyle.ink : nil)
                Text(RankFunCopy.spotBand(bucket)).font(.system(.subheadline, weight: .bold))
                    .foregroundColor(on ? PermStyle.ink : PermStyle.text)
            }
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 88 : 132)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(on ? AnyShapeStyle(PermStyle.gradient) : AnyShapeStyle(PermStyle.card)))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(PermStyle.glassline))
            .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.95))
        .accessibilityLabel(RankFunCopy.spotBand(bucket))
        .accessibilityIdentifier("start.take.\(bucket.rawValue)")
    }
}

/// The night's first photo, or the sky over its first place.
private struct SimplePhotoOrSky: View {
    let photo: UIImage?
    let night: SimpleStartModel.Night

    var body: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFill()
        } else {
            LNSkyArt(seed: night.places.first ?? night.date, category: night.category, showsIcon: night.photoId == nil)
        }
    }
}

// MARK: - 5 · The card

struct SimpleCardPage: View {
    @ObservedObject var model: SimpleStartModel
    /// Done was tapped, and the night is on its way.
    let closing: Bool
    let onDone: () -> Void
    @State private var photo: UIImage?

    private var headline: ShareEnding.Headline {
        guard let r = model.result else { return ShareEnding.headline(position: 1, total: 1, bucket: nil) }
        return ShareEnding.headline(position: r.position, total: r.total, bucket: r.bucket, passed: r.climb?.title,
                                    estimated: r.positionEstimated)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if let night = model.night { content(night) }
            }
            .scrollBounceBehavior(.basedOnSize)
            FirstRunButton(title: SimpleStartCopy.done, identifier: "start.done", action: onDone)
                .overlay(alignment: .top) { if closing { LineLoader().offset(y: -26) } }
                .disabled(closing)
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 12)
        }
        .background(PermStyle.bg.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .onAppear {
            OnboardingHaptics.play(.saved)
        }
        .task { if let id = model.night?.photoId { photo = await model.images.image(id) } }
    }

    private func content(_ night: SimpleStartModel.Night) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 400)
                .overlay { SimplePhotoOrSky(photo: photo, night: night) }
                .clipped()
                .overlay {
                    LinearGradient(stops: [.init(color: PermStyle.bg.opacity(0), location: 0.45),
                                           .init(color: PermStyle.bg.opacity(0.86), location: 0.78),
                                           .init(color: PermStyle.bg, location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(SimpleStartCopy.saved(night.date)).font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(PermStyle.text2)
                Text(night.title).font(Facelift.Fonts.serif(34, relativeTo: .largeTitle)).tracking(-0.5)
                    .foregroundColor(PermStyle.text).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 3) {
                    (Text(headline.rank.map { $0 + " " } ?? "").foregroundColor(PermStyle.check).bold()
                        + Text(headline.words).foregroundColor(PermStyle.text))
                        .font(.system(.title3, weight: .medium))
                    ForEach(headline.lines, id: \.self) {
                        Text($0).font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                    }
                    if model.missedPhotos > 0 {
                        Text(PickedPhotoCopy.missedInImport(model.missedPhotos))
                            .font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
                ForEach(Array(night.places.enumerated()), id: \.offset) { i, place in
                    SimplePlaceRow(number: i + 1, name: place)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, -92)
        }
        .padding(.bottom, 24)
    }
}

// MARK: - Your people

/// "Lore's better with your people.": contacts are asked for here, by the same code as before
/// (`PermissionStepsModel`), then who's on Lore already, or an invite.
struct SimpleFriendsPage: View {
    let myName: String
    let onDone: () -> Void
    @StateObject private var steps: PermissionStepsModel
    @State private var inviteShare: InviteText?
    private struct InviteText: Identifiable {
        let text: String
        var id: String { text }
    }
    @State private var preparingInvite = false
    @State private var inviteProblem: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    init(myName: String, services: PermissionStepsServices = PermissionStepsServices(), onDone: @escaping () -> Void) {
        self.myName = myName
        self.onDone = onDone
        // Only the people part: the other two are asked for later.
        _steps = StateObject(wrappedValue: PermissionStepsModel(
            flow: PermissionStepsFlow(contacts: .notAsked, location: .allowed, notifications: .allowed), services: services))
    }

    private var isLooking: Bool { steps.screen == .peoplePrime }

    var body: some View {
        FirstRunPage(step: nil) {
            if isLooking { ask } else if steps.foundPeople.isEmpty { nobody } else { found }
        } actions: {
            if isLooking {
                FirstRunButton(title: steps.checkingContacts ? PermissionStepsCopy.peopleChecking : SimpleStartCopy.friendsAction,
                               disabled: steps.busy, identifier: "start.friends") { Task { await steps.findMyPeople() } }
                // No way past iOS's prompt here either: a no opens Lore.
            } else if steps.foundPeople.isEmpty {
                FirstRunButton(title: SimpleStartCopy.invite, disabled: preparingInvite, identifier: "start.invite") {
                    Task { await invite() }
                }
                FirstRunQuietButton(title: SimpleStartCopy.openLore, identifier: "start.openLore", action: onDone)
            } else {
                FirstRunButton(title: SimpleStartCopy.openLore, identifier: "start.openLore", action: onDone)
            }
        }
        // A no is fine: the feed still has a way to find them.
        .onChange(of: steps.screen) { _, screen in if screen == .peopleLater { onDone() } }
        .sheet(item: $inviteShare) { ShareSheet(items: [$0.text]) }
    }

    @ViewBuilder private var ask: some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text(PermissionStepsCopy.peopleTitle + " ").foregroundColor(PermStyle.text)
                + Text(PermissionStepsCopy.peopleTitleEmphasis).italic().foregroundStyle(PermStyle.gradient))
                .font(Facelift.Fonts.card(33, relativeTo: .largeTitle)).tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Text(PermissionStepsCopy.peopleSubtitle + " " + SimpleStartCopy.noIsFine)
                .font(.system(.subheadline)).foregroundColor(PermStyle.text2)
            if let line = steps.toast ?? (steps.matchFailed ? "Couldn't check your contacts. Try again." : nil) {
                Text(line).font(.system(.subheadline)).foregroundColor(PermStyle.text)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        if !typeSize.isAccessibilitySize {
            PermOrbit(height: 340, cx: 196, cy: 170,
                      rings: [60, 100, 140].map { CGSize(width: $0, height: $0) }, me: myName, centerSize: 64, glow: 110,
                      faces: Self.places, arrived: Set(Self.places.map(\.id)),
                      label: "You in the middle, with places for the people Lore finds.")
                // Drawn wider than the page on a small phone: the page keeps its own width.
                .frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    private static let places: [PermOrbitFace] = [(1, 225.0), (1, 330.0), (1, 115.0)].enumerated().map { i, p in
        PermOrbitFace(id: "place-\(i)", initial: "", color: .clear, ring: p.0, angle: p.1, size: 42, look: .ghost)
    }

    @ViewBuilder private var found: some View {
        FirstRunHeader(title: PermissionStepsCopy.foundTitle,
                       line: steps.limited ? PermissionStepsCopy.foundSubtitleLimited : PermissionStepsCopy.foundSubtitle)
        LazyVStack(spacing: 0) {
            ForEach(Array(steps.foundPeople.enumerated()), id: \.element.id) { i, person in
                let on = steps.found.isFollowed(person.key)
                HStack(spacing: 12) {
                    PermFace(initial: person.initial, color: person.color, size: 46)
                    Text(person.name).font(.system(.body, weight: .semibold)).foregroundColor(PermStyle.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    PermPill(title: !on ? PermissionStepsCopy.follow : steps.requested.contains(person.key)
                                ? PermissionStepsCopy.requested : PermissionStepsCopy.following,
                             look: on ? .on : .gradient, minWidth: 86) { Task { await steps.toggleFollow(person) } }
                        .accessibilityLabel((on ? "Following " : "Follow ") + person.name)
                }
                .frame(minHeight: 76)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(PermStyle.line).frame(height: 1) } }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(PermStyle.glassline))
        if let toast = steps.toast { Text(toast).font(.system(.subheadline)).foregroundColor(PermStyle.text) }
    }

    @ViewBuilder private var nobody: some View {
        FirstRunHeader(title: steps.limited ? PermissionStepsCopy.foundNone : SimpleStartCopy.nobodyTitle,
                       line: SimpleStartCopy.nobodyLine)
        if let inviteProblem { Text(inviteProblem).font(.system(.subheadline)).foregroundColor(PermStyle.text) }
    }

    private func invite() async {
        guard !preparingInvite else { return }
        FaceliftHaptics.play(.open)
        preparingInvite = true
        inviteProblem = nil
        let code = await SupabaseAPI.shared.fetchMyInviteCode() ?? SupabaseAPI.shared.myInviteCode
        preparingInvite = false
        switch inviteShareAction(code: code, username: SupabaseAPI.shared.storedUsername) {
        case .share(let message): inviteShare = InviteText(text: message)
        case .failed(let text): inviteProblem = text
        }
    }
}

// MARK: - Notifications, the first time Lore is opened on a night out

/// Once per account: the page about the morning after, then iOS's prompt (LoreCore's `NightOutAsk`).
struct NightOutAskHost: ViewModifier {
    /// Signed in, past sign-up, and nothing else up.
    let isCalm: () -> Bool
    @State private var isShown = false
    /// Sign-up isn't an opening of its own: it waits for the next one.
    @State private var wasAway = false
    @Environment(\.scenePhase) private var scenePhase

    static func key(_ userId: String) -> String { "lore.nightOutAsk.\(userId.lowercased())" }

    /// The simulator journeys run at any hour, so there it's asked only when a test wants it.
    static var isOn: Bool {
        #if DEBUG
        if FakeServer.isActive, !ProcessInfo.processInfo.arguments.contains("-LoreAsksWhenUseful") { return false }
        #endif
        return LaunchFlags.simpleSignUp
    }

    func body(content: Content) -> some View {
        content
            .task { if Onboarding.isDone { await askIfDue() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { wasAway = true }
                if phase == .active, wasAway {
                    wasAway = false
                    Task { await askIfDue() }
                }
            }
            .fullScreenCover(isPresented: $isShown) {
                NightOutAskPage {
                    await PushManager.shared.requestPermission()
                    isShown = false
                }
            }
    }

    @MainActor private func askIfDue() async {
        guard Self.isOn, let me = SupabaseAPI.shared.userId else { return }
        // What opens with the app goes first.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await PushManager.shared.refresh()
        let key = Self.key(me)
        guard !isShown, SupabaseAPI.shared.userId == me, scenePhase == .active, isCalm(),
              NightOutAsk.asks(notAsked: PushManager.shared.status == .notDetermined,
                               askedBefore: UserDefaults.standard.bool(forKey: key), now: Date(), calendar: .current) else { return }
        UserDefaults.standard.set(true, forKey: key)
        isShown = true
    }
}

/// Its one button goes to iOS's prompt, where no is fine, and it says so (App Review 5.1.1(iv)).
struct NightOutAskPage: View {
    let onContinue: () async -> Void
    @State private var asking = false
    @State private var pushShown = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FirstRunPage(step: nil) {
            FirstRunHeader(title: PermissionStepsCopy.notifyTitle + " " + PermissionStepsCopy.notifyTitleEmphasis,
                           line: PermissionStepsCopy.notifySubtitle)
            if !typeSize.isAccessibilitySize {
                PermLockPreview(pushShown: pushShown, alsoShown: pushShown).frame(minWidth: 0, maxWidth: .infinity)
            }
        } actions: {
            Text(PermissionStepsCopy.asksNext).font(.system(.footnote)).foregroundColor(PermStyle.text2)
                .multilineTextAlignment(.center).padding(.bottom, 8)
            FirstRunButton(title: PermissionStepsCopy.notifyAction, disabled: asking, identifier: "nightOut.continue") {
                asking = true
                Task { await onContinue() }
            }
        }
        .onAppear {
            if reduceMotion || MotionEnv.still { pushShown = true } else {
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.76).delay(0.5)) { pushShown = true }
            }
        }
    }
}

#if DEBUG
// MARK: - Screenshots and tests

/// Made-up photos and places: Saturday Dec 19 at three places, Thursday Dec 10 at two, Tuesday Dec 1 at one. No
/// photo library, Apple Maps or network.
enum SimpleStartShots {
    static let noon = Date(timeIntervalSince1970: 1_797_786_000)   // 2026-12-20, 12:00 in New York

    struct Photos: ImportPhotoReading {
        var access = ImportAccess.notAsked
        var answer = ImportAccess.allowed
        /// Nights, by how many days before the 20th, and each one's places.
        var nights: [(daysBack: Int, places: [Int])] = [(1, [0, 1, 2]), (10, [0, 3]), (19, [1])]

        func requestAccess() async -> ImportAccess { answer }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
            nights.flatMap { night in
                night.places.enumerated().flatMap { i, place in
                    (0..<3).map { n in
                        // From 8 PM, an hour and a half at each.
                        let hours = 8 + Double(i) * 1.5 + Double(n) * 0.3
                        let spot = Places.all[place]
                        return ImportPhoto(id: "shot-\(night.daysBack)-\(i)-\(n)",
                                           takenAt: noon.addingTimeInterval(TimeInterval(-night.daysBack * 86_400) + hours * 3600),
                                           latitude: spot.latitude, longitude: spot.longitude, accuracy: 8)
                    }
                }
            }
        }
    }

    struct Places: ImportPlaceSearching {
        static let all = [
            ImportPlace(name: "Dante", category: .drinks, subtype: "Bar", area: nil, latitude: 40.7288, longitude: -74.0016),
            ImportPlace(name: "Bar Pisellino", category: .drinks, subtype: "Bar", area: nil, latitude: 40.7352, longitude: -74.0036),
            ImportPlace(name: "Employees Only", category: .drinks, subtype: "Bar", area: nil, latitude: 40.7334, longitude: -74.0101),
            ImportPlace(name: "Smalls", category: .activity, subtype: "Jazz club", area: nil, latitude: 40.7390, longitude: -73.9960),
        ]
        var fails = false
        func places(nearLatitude latitude: Double, longitude: Double) async throws -> [ImportPlace] {
            if fails { throw URLError(.notConnectedToInternet) }
            return Self.all.filter { abs($0.latitude - latitude) < 0.0008 && abs($0.longitude - longitude) < 0.0008 }
        }
        func places(named name: String, city: String?, near: ImportSpot?) async throws -> [ImportPlace] { [] }
    }

    struct NoCalendar: ImportEventReading {
        var access: ImportAccess { .denied }
        func requestAccess() async -> ImportAccess { .denied }
        func events(from start: Date, to end: Date) async -> [ImportEvent] { [] }
    }

    struct Images: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? {
            UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60)).image { context in
                UIColor(hue: CGFloat(id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 100) / 100, saturation: 0.45,
                        brightness: 0.55, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
            }
        }
        func image(_ id: String) async -> UIImage? { await thumbnail(id) }
    }

    static let first = RevealResult(nightScore: 0, position: 1, total: 1, aggregate: 0, stops: [], person: "", title: "",
                                    bucket: .loved, showNightScore: false, showStopScores: false, nightId: "shot-night")

    @MainActor
    static func model(photos: Photos = Photos(), places: Places? = nil, defaults: UserDefaults, userId: String = "shot",
                      now: Date = noon, save: @escaping (FlowState, Bucket) async -> RevealResult? = { _, _ in first }) -> SimpleStartModel {
        let user: () -> String? = { userId }
        let imports = NightImportModel(calendar: NoCalendar(), photos: photos, places: places ?? Places(),
                                       skipped: SkippedNightStore(defaults: defaults, userId: user), now: { now },
                                       timeZone: TimeZone(identifier: "America/New_York")!)
        // As in the app: a photo at a bar from 6 PM on makes a night, and these are all bars.
        imports.venues = { _ in true }
        return SimpleStartModel(
            imports: imports,
            images: Images(), store: SimpleStartStore(defaults: defaults, userId: user),
            found: FoundNightsStore(defaults: defaults, userId: user), now: { now }, save: save)
    }
}

/// `simple-start-photos`, `-found`, `-last`, `-place`, `-rank`, `-card`, `-friends` and `-notify`; `-dark` for dark.
struct SimpleStartShot: View {
    static let bases = ["photos", "found", "last", "place", "rank", "card", "friends", "notify"].map { "simple-start-" + $0 }
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String
    @StateObject private var model: SimpleStartModel
    @StateObject private var follow: FirstRunFollowModel

    private var page: String {
        name.replacingOccurrences(of: "simple-start-", with: "").replacingOccurrences(of: "-dark", with: "")
    }

    init(name: String) {
        self.name = name
        let suite = "simple-start-shot"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        _model = StateObject(wrappedValue: SimpleStartShots.model(defaults: defaults))
        let saver = FollowRuleSaver(core: FollowRuleSaving(save: { $0 }, read: { false }, userId: { "shot" },
                                                           unsaved: UnsavedPrivateChoice(defaults: defaults)))
        _follow = StateObject(wrappedValue: FirstRunFollowModel(saver: saver, isNewAccount: true))
    }

    var body: some View {
        Group {
            switch page {
            case "friends": SimpleFriendsPage(myName: "Jo", onDone: {})
            case "notify": NightOutAskPage {}
            default:
                switch model.page {
                case .photos: SimplePhotosPage(model: model)
                case .found: SimpleFoundPage(model: model, imports: model.imports, follow: follow)
                case .last: SimpleLastNightPage(model: model)
                case .place: SimplePlacePage(model: model)
                case .rank: SimpleRankPage(model: model)
                case .card: SimpleCardPage(model: model, closing: false, onDone: {})
                case .friends, .done: EmptyView()
                }
            }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        .task {
            switch page {
            case "found", "rank", "card":
                await model.find()
                guard page != "found" else { return }
                model.add()
                if page == "card" { await model.rank(.loved) }
            case "last": model.skipPhotos()
            case "place":
                model.skipPhotos()
                model.wentOut(true)
                model.stops = [StopDraft(tmpId: "shot", name: "Dante", category: .drinks)]
            default: break
            }
        }
    }
}
#endif
