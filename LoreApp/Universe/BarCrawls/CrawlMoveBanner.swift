import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): "Time to move", as everyone going reads it. The
// host's tap, once per walk, shown as a banner across the top of the crawl's page for two minutes
// or until it's tapped. That is all it ever is on this branch: there's no notification, and no
// crawl file may schedule one (G3, `CrawlCopyGuardTests`).

/// The only real way a move reaches anyone here: it's kept for the crawl's page to draw.
/// (`RecordingCrawlMoves` in LoreCore is the test fake.)
@MainActor
final class InAppCrawlMoves: ObservableObject, CrawlMoveDelivering {
    static let shared = InAppCrawlMoves()

    /// The note on show for each crawl, by crawl id.
    @Published private(set) var notes: [String: CrawlMoveNote] = [:]
    /// Notes that were tapped away, or have had their two minutes: never shown again.
    private var spent: Set<String> = []

    private let me: () -> CrawlPerson?
    private let now: () -> Date

    init(me: @escaping () -> CrawlPerson? = { CrawlServices.me() }, now: @escaping () -> Date = { CrawlServices.now() }) {
        self.me = me
        self.now = now
    }

    /// Keeps a move for the crawl's page, when it's for whoever holds this phone and still fresh.
    /// The same move handed over twice is shown once.
    func deliver(_ note: CrawlMoveNote) async {
        // Only ever for someone going (`CrawlMoveRules.recipients`).
        guard let person = me(), note.isFor(person.id) else { return }
        let time = now()
        guard !spent.contains(note.id), note.isUp(now: time) else { return }
        guard notes[Self.key(note.crawlId)] != note else { return }
        notes[Self.key(note.crawlId)] = note
        // Down by itself when its two minutes are up.
        let wait = note.move.at.addingTimeInterval(CrawlMoveRules.bannerFor).timeIntervalSince(time)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, wait) * 1_000_000_000))
            self?.sweep()
        }
    }

    /// The banner to draw on a crawl's page now, if there is one.
    func banner(for crawlId: String, now: Date) -> CrawlMoveNote? {
        notes[Self.key(crawlId)].flatMap { $0.isUp(now: now) ? $0 : nil }
    }

    /// Tapped away.
    func hide(_ note: CrawlMoveNote) {
        spent.insert(note.id)
        if notes[Self.key(note.crawlId)]?.id == note.id { notes[Self.key(note.crawlId)] = nil }
    }

    /// Takes down every banner whose two minutes are up.
    func sweep(now time: Date? = nil) {
        let time = time ?? now()
        for (key, note) in notes where !note.isUp(now: time) {
            spent.insert(note.id)
            notes[key] = nil
        }
    }

    /// Nobody's signed in any more.
    func clear() {
        notes = [:]
        spent = []
    }

    private static func key(_ crawlId: String) -> String { crawlId.lowercased() }
}

/// "Heading to Employees Only. 6 min walk." A tap hides it.
struct CrawlMoveBanner: View {
    let note: CrawlMoveNote
    var onHide: () -> Void = {}

    var body: some View {
        Button(action: onHide) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "figure.walk").font(.system(size: 15, weight: .bold)).accessibilityHidden(true)
                Text(CrawlLiveCopy.moveBanner(note)).scaledFont(size: 15.5, weight: .semibold)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundColor(CrawlHostBadge.ink)
            .padding(.horizontal, 16).padding(.vertical, 13)
            .frame(minHeight: 48)
            .background(CrawlHostBadge.peach, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.98))
        .accessibilityHint(CrawlLiveCopy.bannerHint)
        .accessibilityIdentifier("crawl.live.banner")
    }
}

/// The banner's place on a crawl's page: across the top, under the two buttons. It draws nothing
/// unless the live switch is on and a move for this crawl is up.
struct CrawlMoveBannerHost: View {
    let crawlId: String
    var liveOn = CrawlSwitch.isOn(.live)
    var now: () -> Date = { CrawlServices.now() }
    @ObservedObject var moves: InAppCrawlMoves = .shared
    /// The room over it: the page's two buttons.
    var top: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if liveOn {
            let note = moves.banner(for: crawlId, now: now())
            ZStack {
                if let note {
                    CrawlMoveBanner(note: note) {
                        withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { moves.hide(note) }
                    }
                    .padding(.horizontal, 16).padding(.top, top)
                    .transition(.opacity)
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: CrawlLiveCopy.moveBanner(note)) }
                }
            }
            .animation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion), value: note?.id)
        }
    }
}
