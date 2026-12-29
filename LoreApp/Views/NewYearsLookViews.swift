import SwiftUI
import UIKit
import LoreCore

// The New Year's look in the app: the clock its rule reads, and the host that hands the look to
// every screen. When it's on, and every color, is `NewYearsLook` in LoreCore. The trails are drawn
// in OnboardingBackdrop.swift, the wordmark in Shared.swift, the sun in OrbitNavBar.swift.

/// The time for everything New Year's: the look, the feed's card, what Lore opens on, first run.
enum NewYearsClock {
    #if DEBUG
    /// Debug builds: `-LoreNewYearsNow 2026-12-31T23:59:40` starts this clock there, on the phone's
    /// own time zone, and it runs on from that. Unit tests, screenshots and the simulator journeys
    /// get an ordinary day unless they pass one, so a CI run over New Year's looks like any other.
    private static let start: Date? = {
        if let text = UserDefaults.standard.string(forKey: "LoreNewYearsNow"), let date = parse(text) { return date }
        return MotionEnv.still ? parse("2026-12-10T12:00:00") : nil
    }()
    private static let launched = Date()

    static func parse(_ text: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: text)
    }
    #endif

    /// This clock's time at `real`: the same, except in the debug cases above.
    static func now(at real: Date = Date()) -> Date {
        #if DEBUG
        if let start { return start.addingTimeInterval(real.timeIntervalSince(launched)) }
        #endif
        return real
    }
}

private struct NewYearsLookKey: EnvironmentKey {
    static let defaultValue: NewYearsLook? = nil
}

extension EnvironmentValues {
    /// The New Year's look, on December 31 and January 1 only (`NewYearsHost`). Nil: the everyday one.
    var newYears: NewYearsLook? {
        get { self[NewYearsLookKey.self] }
        set { self[NewYearsLookKey.self] = newValue }
    }
}

/// Keeps the look true to the clock. Nothing is saved: it's read from the date at launch, on every
/// return to Lore, when the day or the time zone changes, and at the next moment it changes by itself.
@MainActor
final class NewYearsModel: ObservableObject {
    @Published private(set) var look: NewYearsLook?
    private let now: () -> Date
    private let calendar: () -> Calendar
    private var next: Task<Void, Never>?

    init(now: @escaping () -> Date = { NewYearsClock.now() }, calendar: @escaping () -> Calendar = { Calendar.current }) {
        self.now = now
        self.calendar = calendar
        _look = Published(initialValue: NewYearsLook.at(now(), calendar: calendar()))
    }

    deinit { next?.cancel() }

    func refresh() {
        let time = now()
        let current = NewYearsLook.at(time, calendar: calendar())
        if current != look { look = current }
        next?.cancel()
        next = nil
        guard let change = NewYearsLook.nextChange(after: time, calendar: calendar()) else { return }
        // A touch late, never early.
        let wait = max(0, change.timeIntervalSince(time)) + 0.02
        next = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }
}

/// Around the whole app, sign-up included; sheets inherit it.
struct NewYearsHost: ViewModifier {
    @StateObject private var model = NewYearsModel()
    @Environment(\.scenePhase) private var scenePhase

    private var clockChanged: NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
    }
    private var zoneChanged: NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.newYears, model.look)
            .onAppear { model.refresh() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { model.refresh() } }
            .onReceive(clockChanged.receive(on: DispatchQueue.main)) { _ in model.refresh() }
            .onReceive(zoneChanged.receive(on: DispatchQueue.main)) { _ in model.refresh() }
    }
}

/// The look's fills.
enum NewYearsStyle {
    static let sun = LinearGradient(
        stops: NewYearsLook.sun.map { Gradient.Stop(color: PermStyle.hexColor($0.hex), location: CGFloat($0.location)) },
        startPoint: Facelift.Gradients.start, endPoint: Facelift.Gradients.end)
    static let sunGlow = PermStyle.hexColor(NewYearsLook.sunGlow)
    /// The Feed's wordmark: the text color warming to gold.
    static let wordmark = LinearGradient(
        colors: [Theme.text, PermStyle.pair(NewYearsLook.wordmarkEnd.light, NewYearsLook.wordmarkEnd.dark)],
        startPoint: .leading, endPoint: .trailing)
}

#if DEBUG
// MARK: - Screenshots (`nye-…`, each with `-dark`)

/// New Year's held at a moment, for PR screenshots:
/// - `nye-feed`: Feed on December 31. `nye-midnight`: the first minute of the new year.
///   `nye-day`: January 1, with the card.
/// - `nye-later`: the card on January 4, the everyday look back.
/// - `nye-photos-eve`, `nye-photos-after`: first run's photos step on December 31 and January 2.
/// - `nye-pack-card`: the feed with the group pack's card. `nye-pack`: the pack, sealed.
///   `nye-pack-open`: open, with three photos. `nye-pack-open-plain`: open, with none and six people.
struct NewYearsShot: View {
    static let bases = ["nye-feed", "nye-midnight", "nye-day", "nye-later", "nye-photos-eve", "nye-photos-after",
                        "nye-pack-card", "nye-pack", "nye-pack-open", "nye-pack-open-plain"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String

    private var base: String { name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name }

    private var now: Date {
        let text: String
        switch base {
        case "nye-midnight": text = "2027-01-01T00:00:20"
        case "nye-day": text = "2027-01-01T11:00:00"
        case "nye-later": text = "2027-01-04T11:00:00"
        case "nye-photos-after", "nye-pack-card": text = "2027-01-02T11:00:00"
        default: text = "2026-12-31T21:00:00"
        }
        return NewYearsClock.parse(text) ?? Date()
    }

    private var showsCard: Bool { base == "nye-day" || base == "nye-later" }

    var body: some View {
        screen
            .environment(\.newYears, NewYearsLook.at(now, calendar: .current))
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    @ViewBuilder private var screen: some View {
        if base.hasPrefix("nye-photos") {
            FirstRunNightsView(model: FirstRunNightsModel(photos: ShotPhotos()), now: now, onBack: {}, onDone: {})
        } else if base == "nye-pack" || base == "nye-pack-open" {
            NYEPackView(data: NYEPackDemo.data, fixedImages: NYEPackDemo.images, startsOpen: base == "nye-pack-open")
        } else if base == "nye-pack-open-plain" {
            NYEPackView(data: NYEPackDemo.make(["Sam": 1, "Ava": 3, "Jo": 5, "Lee": 1, "Mia": 14],
                                               order: ["Sam", "Ava", "Jo", "Lee", "Mia"], everyone: false),
                        fixedImages: NYEPackImages(), startsOpen: true)
        } else {
            feed
        }
    }

    /// The feed as RootView stacks it: header, card, nights, the nav.
    private var feed: some View {
        VStack(spacing: 0) {
            HeaderView(tab: .feed, activityBell: MainNav().hasActivityBell, kickerNow: now)
            ScrollView {
                VStack(spacing: Theme.spaceMD) {
                    if showsCard {
                        NewYearsEvePromptCard(now: now, onLog: {}, onRegularNight: {}, onDismiss: {})
                            .padding(.horizontal, Theme.spaceLG)
                    }
                    if base == "nye-pack-card" {
                        NYEPackFeedCard(data: NYEPackDemo.data, onOpen: {}, onDismiss: {})
                            .padding(.horizontal, Theme.spaceLG)
                    }
                    ForEach(Binding.constant(ScreenshotHarness.demoFeedWithCovers)) { $post in
                        FeedPostCard(post: $post, showScore: true).spruceCardBleed()
                    }
                    .padding(.horizontal, Theme.pageEdge)
                }
                .padding(.top, Theme.spaceSM).padding(.bottom, 90)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TabBarView(tab: .feed, onTab: { _ in }, onAdd: {}, initial: "N")
        }
        .background { TabSkyGround(tab: .feed) }
        .modifier(TabSkyHost(following: 5))
    }

    private struct ShotPhotos: ImportPhotoReading {
        var access: ImportAccess { .notAsked }
        func requestAccess() async -> ImportAccess { .notAsked }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] { [] }
    }
}
#endif
