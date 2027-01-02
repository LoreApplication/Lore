import SwiftUI
import LoreCore

/// Where the night itself goes on a crawl's page: the status card, "I'm here", "Time to move",
/// "Running late", and the host's own controls. Part 2's page places this; Part 4 filled it in.
///
/// With the live switch off it draws nothing. With it on it still draws nothing for anyone who
/// isn't going (or hosting), and nothing until an hour before the crawl starts or once it's over:
/// what it says is LoreCore's `CrawlLiveContent`, made from what this viewer may see.
///
/// Every tap is one `CrawlLiveAction` through `CrawlCenter.live`: shown at once, and put back with
/// a line if the store didn't take it. Where the crawl is depends on the time, so it's drawn
/// inside `TimelineView(.everyMinute)` and takes its clock.
struct CrawlLiveMount: View {
    let snapshot: CrawlSnapshot
    @ObservedObject var center: CrawlCenter
    var liveOn: Bool
    var now: () -> Date
    var me: () -> CrawlPerson?
    var store: () -> any CrawlLiveStoring
    /// Where a "Time to move" goes. Nil: the banner on the crawl's page (`CrawlServices.moves`).
    var moves: (any CrawlMoveDelivering)?
    /// "Running late" starts with its two choices showing (a screenshot's).
    var lateOpen: Bool
    /// The crawl as it reads after a tap here, for the page around this to follow.
    var onChange: (CrawlSnapshot) -> Void

    /// The crawl after a tap made here, until the page hands down one that's newer.
    @State private var fresh: CrawlSnapshot?
    @State private var working = false
    @State private var problem: String?
    /// The host just said "That's the night".
    @State private var ended = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(snapshot: CrawlSnapshot, center: CrawlCenter, liveOn: Bool = CrawlSwitch.isOn(.live),
         now: @escaping () -> Date = { CrawlServices.now() }, me: @escaping () -> CrawlPerson? = { CrawlServices.me() },
         store: @escaping () -> any CrawlLiveStoring = { CrawlServices.live },
         moves: (any CrawlMoveDelivering)? = nil, lateOpen: Bool = false,
         onChange: @escaping (CrawlSnapshot) -> Void = { _ in }) {
        self.snapshot = snapshot
        self.center = center
        self.liveOn = liveOn
        self.now = now
        self.me = me
        self.store = store
        self.moves = moves
        self.lateOpen = lateOpen
        self.onChange = onChange
    }

    private var current: CrawlSnapshot { fresh ?? snapshot }

    /// What the night's part of the page says. Empty with the switch off, for anyone not going,
    /// and when there's no night to show.
    static func content(_ snapshot: CrawlSnapshot, now: Date, live: Bool) -> CrawlLiveContent {
        CrawlLiveContent(snapshot, now: now, live: live)
    }

    var body: some View {
        if liveOn {
            TimelineView(.everyMinute) { _ in
                let content = Self.content(current, now: now(), live: liveOn)
                if !content.isEmpty {
                    CrawlLiveView(content: content, working: working, problem: problem, lateOpen: lateOpen,
                                  onCheckIn: checkIn, onLate: late, onHost: host)
                        .padding(.top, 22)
                } else if ended {
                    Text(CrawlLiveCopy.nightOver).scaledFont(size: 15.5, weight: .semibold).foregroundColor(WeekDark.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                } else if let problem {
                    Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
            }
            .onAppear(perform: look)
            .onChange(of: snapshot) { _, _ in
                fresh = nil
                look()
            }
        }
    }

    // MARK: What's been read

    /// A phone that reads the crawl rather than being told: a "Time to move" that's still up goes
    /// to the banner. The same one is only ever shown once (`InAppCrawlMoves`).
    private func look() {
        guard let note = CrawlMoveRules.current(current.live, plan: current.plan, going: current.people, now: now()) else { return }
        let moves = self.moves
        Task { @MainActor in await (moves ?? CrawlServices.moves).deliver(note) }
    }

    // MARK: Taps

    private func checkIn(_ stopId: String) {
        guard let me = me() else { return }
        run(.checkIn(personId: me.id, stopId: stopId), says: CrawlLiveCopy.youreHere)
    }

    private func late(_ choice: CrawlLiveContent.Choice) {
        guard let me = me() else { return }
        run(.runningLate(personId: me.id, meetsAtStopId: choice.meetsAtStopId), says: choice.title)
    }

    private func host(_ tap: CrawlHostControls.Tap) {
        guard let me = me() else { return }
        switch tap {
        case .start: run(.start(by: me.id), says: nil)
        case .arrive(let index): run(.arrive(stopIndex: index, by: me.id), says: nil)
        case .move: run(.move(by: me.id), says: CrawlLiveCopy.moveSent)
        case .finish: run(.finish(by: me.id), says: CrawlLiveCopy.nightOver)
        }
    }

    private func show(_ next: CrawlSnapshot) {
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { fresh = next }
        onChange(next)
    }

    private func run(_ action: CrawlLiveAction, says line: String?) {
        guard !working else { return }
        let before = current
        working = true
        problem = nil
        FaceliftHaptics.answer()
        // At once, by the same rules the store will use. The store's answer replaces it.
        show(CrawlLiveEngine.preview(action, on: before, now: now()))
        Task { @MainActor in
            defer { working = false }
            do {
                let result = try await center.live(action, on: before, through: store(), moves: moves, now: now())
                show(result)
                if case .finish = action, result.live == nil { ended = true }
                if let line { UIAccessibility.post(notification: .announcement, argument: line) }
            } catch {
                // The store didn't take it: back to how it was, with a line.
                show(before)
                FaceliftHaptics.error()
                problem = CrawlLiveCopy.failed
                UIAccessibility.post(notification: .announcement, argument: CrawlLiveCopy.failed)
            }
        }
    }
}

extension CrawlLiveMount {
    /// What sits over the tab bar while a crawl you're going on is under way: the small pill
    /// (`CrawlLivePill`). `CrawlLinkHost` (CrawlHooks.swift) draws it at the app's root when the
    /// live flag is on. Nothing with it off.
    @ViewBuilder
    static func overTabBar() -> some View {
        CrawlLivePillHost()
    }

    /// What sits across the top of a crawl's page, under its two buttons: the host's "Time to
    /// move", for two minutes or until it's tapped (`CrawlMoveBanner`). Nothing with the flag off.
    @ViewBuilder
    static func overPage(_ snapshot: CrawlSnapshot, now: @escaping () -> Date = { CrawlServices.now() }) -> some View {
        CrawlMoveBannerHost(crawlId: snapshot.id, now: now, top: 66)
    }
}
