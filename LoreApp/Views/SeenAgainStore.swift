import SwiftUI
import LoreCore

/// The nights you've seen, shown again once the feed's new ones run out (LoreCore `SeenAgain`):
/// today's order, the line over a night with something new, and what each night had on it when you
/// last saw it. All of it stays on this phone; which nights you've seen is `WeekSeenStore`'s.
///
/// The order is set once a day, when the friends' pages have ended, and only grows after that: it
/// never moves under your thumb, on a refresh or as counts arrive.
@MainActor
final class SeenAgainStore: ObservableObject {
    static let shared = SeenAgainStore(defaults: .standard)
    nonisolated static let key = "week.seenAgain"
    /// As many as `WeekSeenStore` keeps.
    nonisolated static let limit = WeekSeenStore.limit

    /// Today's order, by night id.
    @Published private(set) var lineup: [String] = []
    /// The quiet line over a night's card, by night id.
    @Published private(set) var lines: [String: String] = [:]

    private let defaults: UserDefaults
    /// By lowercased night id, as every collection below.
    private var marks: [String: SeenAgainMark]
    private var day = ""
    /// What was new when the counts came in today. Seeing the night doesn't take its line away.
    private var news: [String: SeenAgainNews] = [:]
    /// Nights the server has given counts for since launch: a card's 0 before that isn't a count.
    private var counted: Set<String> = []
    /// Seen before their counts came in.
    private var waiting: Set<String> = []
    private var saveTask: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let kept = try? JSONDecoder().decode([String: SeenAgainMark].self, from: data) {
            marks = kept
        } else {
            marks = [:]
        }
    }

    // MARK: Seeing

    /// A night's card came on screen, or its comments changed while it was there (your own comment
    /// is never news to you).
    func saw(_ post: FeedPost, now: Date = Date(), calendar: Calendar = .current) {
        let id = post.id.lowercased()
        let today = WeekRhythm.dayString(now, calendar: calendar)
        var mark = marks[id] ?? SeenAgainMark(day: today)
        mark.saw(on: today)
        mark.remember(counts(post))
        if !counted.contains(id) { waiting.insert(id) }
        guard mark != marks[id] else { return }
        marks[id] = mark
        if marks.count > Self.limit, let oldest = marks.min(by: { $0.value.day < $1.value.day })?.key {
            marks[oldest] = nil
        }
        saveSoon()
    }

    /// The server's counts are on these cards (`ids`, lowercased). What's new is worked out first;
    /// then a night you saw before its counts came is remembered with them.
    func received(_ posts: [FeedPost], ids: Set<String>, now: Date = Date(), calendar: Calendar = .current) {
        startDay(now, calendar)
        for post in posts {
            let id = post.id.lowercased()
            guard ids.contains(id) else { continue }
            counted.insert(id)
            noteNews(post)
            if waiting.remove(id) != nil {
                marks[id]?.remember(counts(post))
                saveSoon()
            }
        }
    }

    // MARK: The day's order

    /// Whether today's order is under way, so nights can join its end.
    func hasStarted(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        day == WeekRhythm.dayString(now, calendar: calendar)
    }

    /// Sets the day's order, or adds to it. `seen`: the nights the feed would otherwise leave out
    /// (`WeekFeedPlan.seenBefore`). `mine`: your own nights, for who you go out with.
    func build(seen: [WeekNight], posts: [FeedPost], mine: [FeedPost], me: String?,
               now: Date = Date(), calendar: Calendar = .current) {
        startDay(now, calendar)
        let byId = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let together = Self.nightsTogether(posts + mine, me: me)
        var nights: [SeenAgainNight] = []
        var nextLines: [String: String] = [:]
        for night in seen {
            guard let post = byId[night.id] else { continue }
            noteNews(post)
            let id = night.id.lowercased()
            let entry = SeenAgainNight(id: night.id, ownerId: night.ownerId, nightDate: night.nightDate,
                                       isMine: night.isMine, wasThere: Self.tags(post, me),
                                       nightsTogether: together[night.ownerId.lowercased()] ?? 0,
                                       photos: post.ownPhotosCoverFirst.count, news: news[id],
                                       daysSinceSeen: marks[id]?.daysSince(day))
            nights.append(entry)
            nextLines[night.id] = SeenAgain.line(entry, day: day)
        }
        let next = SeenAgain.lineup(nights, keeping: lineup, day: day)
        if next != lineup { lineup = next }
        if nextLines != lines { lines = nextLines }
    }

    /// On how many different dates you've been out with each friend, from the nights loaded: theirs
    /// with you tagged, and yours with them. By date, so your copy of a night isn't a second one.
    static func nightsTogether(_ posts: [FeedPost], me: String?) -> [String: Int] {
        guard let me = me?.lowercased() else { return [:] }
        var dates: [String: Set<String>] = [:]
        for post in posts {
            guard let owner = post.ownerId?.lowercased(), let nightDate = post.nightDate else { continue }
            let date = String(nightDate.prefix(10))
            if owner == me {
                for friend in post.tagged { dates[friend.id.lowercased(), default: []].insert(date) }
            } else if tags(post, me) {
                dates[owner, default: []].insert(date)
            }
        }
        return dates.mapValues { $0.count }
    }

    private static func tags(_ post: FeedPost, _ me: String?) -> Bool {
        guard let me = me?.lowercased() else { return false }
        return post.tagged.contains { $0.id.lowercased() == me }
    }

    // MARK: Keeping

    /// Signing out: this was the last account's.
    func clear() {
        saveTask?.cancel()
        saveTask = nil
        marks = [:]
        day = ""
        news = [:]
        counted = []
        waiting = []
        lineup = []
        lines = [:]
        defaults.removeObject(forKey: Self.key)
    }

    /// Writes what's remembered now. `saw` waits a moment first, so a fast scroll writes once.
    func save() {
        saveTask?.cancel()
        saveTask = nil
        if let data = try? JSONEncoder().encode(marks) { defaults.set(data, forKey: Self.key) }
    }

    private func saveSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// A new day starts a new order.
    private func startDay(_ now: Date, _ calendar: Calendar) {
        let today = WeekRhythm.dayString(now, calendar: calendar)
        guard today != day else { return }
        day = today
        news = [:]
        if !lineup.isEmpty { lineup = [] }
        if !lines.isEmpty { lines = [:] }
    }

    private func noteNews(_ post: FeedPost) {
        let id = post.id.lowercased()
        if let new = marks[id]?.news(counts(post)) { news[id] = new }
    }

    private func counts(_ post: FeedPost) -> SeenAgainCounts {
        let known = counted.contains(post.id.lowercased())
        return SeenAgainCounts(comments: known ? post.comments : nil,
                               reactions: known ? max(0, post.likes - (post.likedByMe ? 1 : 0)) : nil,
                               photos: post.ownPhotosCoverFirst.count)
    }
}
