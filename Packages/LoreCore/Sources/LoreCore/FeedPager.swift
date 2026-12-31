import Foundation

// The feed is newest saved first, and past nights are saved many at once ("Add past nights"), so
// one person could fill it. Here they are spread out: never more than 2 nights in a row by one
// person while there's anyone else's to show. `ranked_feed` on the server has the same rule
// (`lore_private.feed_author_spread`, `algo_params.feed_max_run`).

/// Never more than this many nights in a row by one person.
public let feedMaxRun = 2

/// Puts the feed in spread order as its pages arrive. A night that would make too long a run waits
/// for the next one by someone else. Everything else keeps its order, and nothing is dropped.
public struct FeedSpread<Night> {
    private var waiting: [Night] = []
    private var runBy: String? = nil
    private var runLength = 0
    private let maxRun: Int
    private let author: (Night) -> String

    public init(maxRun: Int = feedMaxRun, author: @escaping (Night) -> String) {
        self.maxRun = maxRun
        self.author = author
    }

    /// The nights that can be shown now, in order, `page` included. `ended`: no more are coming, so
    /// the ones still waiting are shown too, however long the run.
    public mutating func take(_ page: [Night], ended: Bool) -> [Night] {
        waiting += page
        var out: [Night] = []
        while let next = waiting.firstIndex(where: { runLength < maxRun || author($0) != runBy })
                ?? (ended ? waiting.indices.first : nil) {
            let night = waiting.remove(at: next)
            let by = author(night)
            runLength = by == runBy ? runLength + 1 : 1
            runBy = by
            out.append(night)
        }
        return out
    }
}

/// Loads the feed a page at a time and spreads it. When one person's nights fill a page, it reads
/// on for other people's to put between them.
public struct FeedPager<Night> {
    /// Pages read in one go, at most. Three hold two full passes of "Add past nights".
    static var maxPages: Int { 3 }
    /// Enough nights to show without reading another page.
    static var enoughNights: Int { 5 }

    /// There are nights the server hasn't sent.
    public private(set) var hasMore = true
    /// Rows the server has sent so far, which is the next page's offset.
    private var offset = 0
    /// A night saved since the last page pushes every later row down one, so a page can repeat
    /// rows. Those are dropped.
    private var seen: Set<String> = []
    private var spread: FeedSpread<Night>
    private let pageSize: Int
    private let id: (Night) -> String

    public init(pageSize: Int, id: @escaping (Night) -> String, author: @escaping (Night) -> String) {
        self.pageSize = pageSize
        self.id = id
        spread = FeedSpread(author: author)
    }

    /// The next nights to show. `fetch` gets an offset and returns that page. Throws only when there
    /// is nothing to show for it: if a later page fails, the nights so far are returned.
    public mutating func load(_ fetch: (Int) async throws -> [Night]) async throws -> [Night] {
        var shown: [Night] = []
        var pages = 0
        while hasMore, shown.count < Self.enoughNights {
            let page: [Night]
            do {
                page = try await fetch(offset)
            } catch where !shown.isEmpty {
                return shown
            }
            pages += 1
            offset += page.count
            hasMore = page.count == pageSize
            let fresh = page.filter { seen.insert(id($0)).inserted }
            shown += spread.take(fresh, ended: !hasMore || pages >= Self.maxPages)
        }
        return shown
    }
}

/// The feed's bottom row, which asks for the next page while it's on screen.
///
/// Only the last card used to ask, once, as it appeared. Appearing while a page or a refresh was
/// still out, it was turned away and nothing asked again, so the feed just ended.
public enum FeedPaging {
    /// The row is there whenever another page could be asked for right now. It leaves while a load
    /// is out and comes back after it, and coming back on screen is what asks again. Never after a
    /// failure: Try again does that, so a dead connection isn't asked over and over.
    public static func showsNextPageRow(hasMore: Bool, isLoading: Bool, isRefreshing: Bool,
                                        isLoadingMore: Bool, failed: Bool) -> Bool {
        hasMore && !isLoading && !isRefreshing && !isLoadingMore && !failed
    }

    /// How long a loaded feed is good for when you come back to its tab.
    public static let freshFor: TimeInterval = 2 * 60

    /// Whether coming back to the feed's tab loads it again. It used to every time, which put you back
    /// on the first page and looked like it never stopped loading (Noah, Dec 29 2026). Now only when it
    /// has never loaded or didn't last time, it's a while old, Lore was closed or in the background
    /// since, or your own nights are different ones. Pull to refresh always does.
    public static func reloadsOnReturn(loadedAt: Date?, now: Date, wasAway: Bool, failed: Bool,
                                       ownNightsThen: Set<String>, ownNightsNow: Set<String>) -> Bool {
        guard let loadedAt, !wasAway, !failed else { return true }
        let age = now.timeIntervalSince(loadedAt)
        return age < 0 || age >= freshFor || ownNightsThen != ownNightsNow
    }

    /// The most pages one refresh reads.
    public static let refreshPages = 6

    /// Whether a refresh reads another page before it changes the screen: until it has as many nights
    /// as were shown, or the end again if the feed had been read to it. A first load shows page one.
    public static func refreshGoesOn(shown: Int, loaded: Int, hadEnded: Bool, hasMore: Bool, pages: Int) -> Bool {
        guard shown > 0, hasMore, pages < refreshPages else { return false }
        return hadEnded || loaded < shown
    }
}
