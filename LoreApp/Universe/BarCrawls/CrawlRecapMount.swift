import SwiftUI
import PhotosUI
import LoreCore

/// Where the morning after goes on a crawl's page: everyone's take, the photo roll, the recap card.
/// Part 2's page places this; Part 5 filled it in.
///
/// With the recap switch off it draws nothing, and reads nothing. With it on it still draws
/// nothing until the night is over, once the crawl is gone, and for anyone who wasn't going: the
/// store answers with no recap (`CrawlRecap.make`), so there's nothing to draw. What it says is
/// LoreCore's `CrawlRecapContent`, made from what this viewer may see.
///
/// Every tap is one `CrawlRecapAction` through `CrawlRecapModel`: shown at once, and put back with
/// a line if the store didn't take it.
struct CrawlRecapMount: View {
    let snapshot: CrawlSnapshot
    @ObservedObject var center: CrawlCenter
    var recapOn: Bool
    var now: () -> Date
    var parts: Set<CrawlRecapView.Part>
    var takeOpen: Bool
    /// Whether the log would open filled in from this crawl right now. Nil: ask what's held ready.
    var logIsFilled: ((CrawlRecap) -> Bool)?

    @StateObject private var model: CrawlRecapModel
    /// The photo the pager is open on.
    @State private var photo: Shown?
    @State private var card: SharedImage?

    private struct Shown: Identifiable { let id: String }

    /// `recap`: what to draw before the store has been read (a screenshot's, a test's).
    init(snapshot: CrawlSnapshot, center: CrawlCenter, recapOn: Bool = CrawlSwitch.isOn(.recap),
         now: @escaping () -> Date = { CrawlServices.now() }, me: @escaping () -> CrawlPerson? = { CrawlServices.me() },
         store: @escaping () -> any CrawlRecapStoring = { CrawlServices.recaps },
         files: CrawlPhotoFiles = CrawlServices.photoFiles, recap: CrawlRecap? = nil,
         parts: Set<CrawlRecapView.Part> = Set(CrawlRecapView.Part.allCases), takeOpen: Bool = false,
         logIsFilled: ((CrawlRecap) -> Bool)? = nil) {
        self.snapshot = snapshot
        self.center = center
        self.recapOn = recapOn
        self.now = now
        self.parts = parts
        self.takeOpen = takeOpen
        self.logIsFilled = logIsFilled
        _model = StateObject(wrappedValue: CrawlRecapModel(crawlId: snapshot.id, center: center, recap: recap, store: store,
                                                           me: me, now: now, files: files))
    }

    /// What the morning after's part of the page says, for a recap.
    static func content(_ recap: CrawlRecap, logIsFilled: Bool = false) -> CrawlRecapContent {
        CrawlRecapContent(recap, logIsFilled: logIsFilled)
    }

    /// Whether the log would open filled in from this crawl right now: its seed is the one held
    /// ready for its evening, and that evening is behind us by the phone's own clock.
    static func logIsFilled(_ recap: CrawlRecap, seeds: CrawlMorningSeeds = CrawlServices.mornings, now: Date,
                            calendar: Calendar = .current) -> Bool {
        seeds.seed(for: CrawlConversion.nightDate(of: recap.plan), now: now, calendar: calendar)?.crawlId == recap.crawlId
    }

    var body: some View {
        if recapOn {
            // A column of its own, so there's something to read from even while there's nothing to draw.
            VStack(alignment: .leading, spacing: 0) {
                if let recap = model.recap {
                    let content = Self.content(recap, logIsFilled: logIsFilled?(recap) ?? Self.logIsFilled(recap, now: now()))
                    CrawlRecapView(content: content, files: model.files, working: model.working, problem: model.problem,
                                   parts: parts, takeOpen: takeOpen, onGive: give, onAdd: add,
                                   onOpenPhoto: { photo = Shown(id: $0) }, onShare: { share(recap) })
                        .padding(.top, 22)
                        .fullScreenCover(item: $photo) { shown in
                            CrawlPhotoPager(tiles: content.tiles, files: model.files, start: shown.id, working: model.working,
                                            onTakeBack: { id in close { await model.takeBack(id) } },
                                            onHide: { id in close { await model.hide(id) } },
                                            onClose: { photo = nil })
                        }
                        .shareSheet($card)
                }
            }
            .task(id: snapshot) { await model.load() }
        }
    }

    // MARK: Taps

    private func give(_ gut: ClipGut, _ favoriteStopId: String?) {
        Task { @MainActor in
            if await model.give(gut, favoriteStopId: favoriteStopId) == nil { FaceliftHaptics.error() }
            announce()
        }
    }

    /// The picked photos, read as the picker hands them over. Lore gets these and no others.
    private func add(_ items: [PhotosPickerItem]) {
        Task { @MainActor in
            var pictures: [Data] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) { pictures.append(data) }
            }
            if pictures.count < items.count { model.problem = CrawlRecapCopy.photoFailed }
            await model.add(pictures)
            announce()
        }
    }

    /// The pager closes, then the photo leaves the roll.
    private func close(then work: @escaping () async -> Void) {
        photo = nil
        Task { @MainActor in
            await work()
            announce()
        }
    }

    private func share(_ recap: CrawlRecap) {
        FaceliftHaptics.play(.open)
        card = SharedImage(CrawlRecapCardView.render(CrawlRecapCardContent(recap), look: recap.plan.look))
        if card == nil { model.problem = CrawlRecapCopy.shareFailed }
    }

    private func announce() {
        if let problem = model.problem { UIAccessibility.post(notification: .announcement, argument: problem) }
    }
}

extension CrawlRecapMount {
    /// The crawl that last night's log opens filled in from, for `CrawlMorning.seed(for:)`
    /// (CrawlHooks.swift), which the log's hook calls. Nil with the recap switch off: the log
    /// opens as it does today.
    static func morningSeed(for nightDate: String) -> CrawlNightSeed? {
        morningSeed(for: nightDate, recapOn: CrawlSwitch.isOn(.recap), seeds: CrawlServices.mornings.seeds,
                    now: CrawlServices.now(), calendar: .current, clockIsStopped: clockIsStopped)
    }

    /// The same, with its doors passed in. The crawl you were going on whose evening was
    /// `nightDate`, once it's over and that evening is behind us: never tonight's, the same rule
    /// as a plan of your own (`PlanMorning`). With two, the one you tapped in at.
    ///
    /// `clockIsStopped`: the Debug walk through has stopped the clock at one of the seed's
    /// moments. The log still asks about the real last night, which is no night of the made-up
    /// world's, so the answer is for the evening before the stopped clock instead.
    static func morningSeed(for nightDate: String, recapOn: Bool, seeds: [CrawlNightSeed], now: Date, calendar: Calendar,
                            clockIsStopped: Bool = false) -> CrawlNightSeed? {
        guard recapOn else { return nil }
        let night = clockIsStopped ? WeekRhythm.dayString(now, offset: -1, calendar: calendar) : nightDate
        return CrawlConversion.morning(for: night, from: seeds, today: WeekRhythm.dayString(now, calendar: calendar))
    }

    private static var clockIsStopped: Bool {
        #if DEBUG
        return CrawlSwitch.debugMoment != nil
        #else
        return false
        #endif
    }

    /// As the app opens: reads the seeds the log opens with, so the log never waits for them, and
    /// clears the roll of any crawl that's gone. `CrawlLinkHost` (CrawlHooks.swift) calls it at
    /// the app's root. Nothing with the recap switch off.
    static func atLaunch(recapOn: Bool = CrawlSwitch.isOn(.recap), store: LocalCrawlStore = CrawlServices.local,
                         recaps: any CrawlRecapStoring = CrawlServices.recaps, files: CrawlPhotoFiles = CrawlServices.photoFiles,
                         mornings: CrawlMorningSeeds = CrawlServices.mornings, viewer: CrawlViewer = CrawlServices.viewer) async {
        guard recapOn else { return }
        // A recap never outlives its crawl, and neither do its photos.
        files.sweep(keeping: await store.forgetGoneRecaps())
        await mornings.refresh(from: recaps, viewer: viewer)
    }
}
