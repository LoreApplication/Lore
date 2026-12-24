import Foundation

// Nights you've seen (Noah, Dec 23 2026): the feed used to leave out friends' older nights once
// you'd scrolled past them, so a new account with a friend or two ran out in a minute. Now, once
// everything new has been shown, the nights you've seen come back under their own label, in a mix
// that changes each day. New nights always come first and nothing above the label changes.
//
// The order is points, highest first, then never two in a row by one person while there's anyone
// else's to show (`FeedSpread`). The points, and why:
//
//   +5      something new since you saw it: a comment, a reaction or photos. The only nights here
//           that aren't quite repeats, so they lead.
//   +3      you were on it. Your own memories are the ones worth going back to.
//   +3      a night from this week last year.
//   +2      from someone you've been out with on two or more nights.
//   +1, +2  it has photos; three or more.
//   +0 to 5 the day's shuffle, seeded by the day and the night. As big as the biggest single
//           reason above, so a small feed gets a different order tomorrow, and a night with two
//           good reasons still tends to come early.
//   -7 to -1  you saw it in the last week: -7 for earlier today, -6 for yesterday, and so on. It
//           rests, and the ones you haven't seen for longest come round. Not when something's new.
//
// No scores, ranks or like totals: a friend's night never comes lower for being rated low.
//
// Pure logic only. What the phone keeps, and the views, are in LoreApp/Views/SeenAgainStore.swift.

/// What's new on a night since you last saw it. The number only picks "comment" or "comments":
/// it never shows.
public enum SeenAgainNews: Equatable, Sendable {
    case comments(Int)
    case reactions(Int)
    case photos(Int)
}

public enum SeenAgainCopy {
    /// The divider: everything below it, you've seen.
    public static let label = "nights you've seen"
    public static let lastYear = "this week last year"

    public static func line(_ news: SeenAgainNews) -> String {
        switch news {
        case .comments(let n): return n == 1 ? "new comment since you saw it" : "new comments since you saw it"
        case .reactions(let n): return n == 1 ? "new reaction since you saw it" : "new reactions since you saw it"
        case .photos(let n): return n == 1 ? "new photo since you saw it" : "new photos since you saw it"
        }
    }
}

/// What a night has on it now. Comments and reactions are nil until the server has said.
public struct SeenAgainCounts: Equatable, Sendable {
    public var comments: Int?
    /// Other people's: your own reaction is never news to you.
    public var reactions: Int?
    public var photos: Int

    public init(comments: Int? = nil, reactions: Int? = nil, photos: Int) {
        self.comments = comments
        self.reactions = reactions
        self.photos = photos
    }
}

/// What the phone remembers of a night you've seen: the last day, the last day before that, and
/// what it had on it. Days are the feed's own (`WeekRhythm.dayString`: they change at 5 AM).
public struct SeenAgainMark: Codable, Equatable, Sendable {
    public private(set) var day: String
    /// The last day you saw it before `day`.
    public private(set) var before: String?
    private var comments: Int?
    private var reactions: Int?
    private var photos: Int?

    public init(day: String) { self.day = day }

    /// You saw it on `today`.
    public mutating func saw(on today: String) {
        guard today != day else { return }
        before = day
        day = today
    }

    /// What it had on it when you saw it. A count the server hasn't given stays as it was.
    public mutating func remember(_ counts: SeenAgainCounts) {
        if let c = counts.comments { comments = c }
        if let r = counts.reactions { reactions = r }
        photos = counts.photos
    }

    /// What's new, the best reason first. Nil when nothing is, or when there's nothing to compare.
    public func news(_ now: SeenAgainCounts) -> SeenAgainNews? {
        if let c = now.comments, let had = comments, c > had { return .comments(c - had) }
        if let r = now.reactions, let had = reactions, r > had { return .reactions(r - had) }
        if let had = photos, now.photos > had { return .photos(now.photos - had) }
        return nil
    }

    /// Days since you saw it, for resting it. Today doesn't count when you'd seen it on an earlier
    /// day too, so opening Lore again today gives today's order again. 0 when today was the first.
    public func daysSince(_ today: String) -> Int? {
        guard day == today else { return SeenAgain.days(from: day, to: today) }
        guard let before else { return 0 }
        return SeenAgain.days(from: before, to: today)
    }
}

/// A night you've seen, as the order reads it.
public struct SeenAgainNight: Equatable, Sendable {
    public let id: String
    public let ownerId: String
    /// "yyyy-MM-dd".
    public let nightDate: String
    public var isMine: Bool
    /// You're tagged on it.
    public var wasThere: Bool
    /// On how many different dates you and its owner have been out together.
    public var nightsTogether: Int
    public var photos: Int
    public var news: SeenAgainNews?
    /// `SeenAgainMark.daysSince`. Nil when the phone never noted the day.
    public var daysSinceSeen: Int?

    public init(id: String, ownerId: String, nightDate: String, isMine: Bool = false, wasThere: Bool = false,
                nightsTogether: Int = 0, photos: Int = 0, news: SeenAgainNews? = nil, daysSinceSeen: Int? = nil) {
        self.id = id
        self.ownerId = ownerId
        self.nightDate = nightDate
        self.isMine = isMine
        self.wasThere = wasThere
        self.nightsTogether = nightsTogether
        self.photos = photos
        self.news = news
        self.daysSinceSeen = daysSinceSeen
    }
}

public enum SeenAgain {
    /// The most nights shown again in a day. Resting brings the others round on later days, and
    /// the way into Explore is never hundreds of cards down.
    public static let limit = 40
    /// Your own nights from this many days back always join: you want to see what you just posted
    /// (Noah, Dec 23). Older ones join only to bring a small feed up to `smallFeed`.
    static let ownDays = 30
    public static let smallFeed = 6
    /// A night you saw this many days ago has rested.
    static let restDays = 7
    static let shufflePoints = 5.0

    // MARK: The order

    /// The day's order. `current` is the order already on screen today: those nights keep their
    /// places, whatever has changed since, and nights that joined later go after them. A night
    /// that's gone (deleted, private, blocked, unfollowed) just leaves.
    public static func lineup(_ nights: [SeenAgainNight], keeping current: [String] = [], day: String) -> [String] {
        var ids = Set<String>()
        let all = nights.filter { ids.insert($0.id).inserted }
        let placed = Set(current)
        // Friends' nights and your recent ones, then your older ones only to fill a small feed.
        func joins(_ n: SeenAgainNight) -> Bool { !n.isMine || placed.contains(n.id) || isRecent(n.nightDate, day: day) }
        var chosen = all.filter(joins)
        let room = max(0, smallFeed - chosen.count)
        chosen += sorted(all.filter { !joins($0) }, day: day).prefix(room)

        let here = Set(chosen.map(\.id))
        let kept = current.filter { here.contains($0) }
        var spread = FeedSpread<SeenAgainNight>(maxRun: 1, author: { $0.ownerId.lowercased() })
        let added = spread.take(sorted(chosen.filter { !placed.contains($0.id) }, day: day), ended: true)
        return Array((kept + added.map(\.id)).prefix(limit))
    }

    private static func sorted(_ nights: [SeenAgainNight], day: String) -> [SeenAgainNight] {
        // In steps: as one chain the compiler gives up on it.
        let scores: [Double] = nights.map { points($0, day: day) }
        let order: [Int] = nights.indices.sorted { (a: Int, b: Int) -> Bool in
            if scores[a] != scores[b] { return scores[a] > scores[b] }
            return nights[a].id < nights[b].id
        }
        return order.map { nights[$0] }
    }

    /// The points, as the top of this file sets them out.
    static func points(_ night: SeenAgainNight, day: String) -> Double {
        var p = shuffle(night.id, day: day) * shufflePoints
        if night.news != nil {
            p += 5
        } else if let days = night.daysSinceSeen, days < restDays {
            p -= Double(restDays - max(0, days))
        }
        if night.wasThere && !night.isMine { p += 3 }
        if isThisWeekLastYear(night.nightDate, day: day) { p += 3 }
        if night.nightsTogether >= 2 && !night.isMine { p += 2 }
        if night.photos >= 3 { p += 2 } else if night.photos > 0 { p += 1 }
        return p
    }

    /// The quiet line over a night's card: what's new, or that it's from this week last year.
    public static func line(_ night: SeenAgainNight, day: String) -> String? {
        if let news = night.news { return SeenAgainCopy.line(news) }
        return isThisWeekLastYear(night.nightDate, day: day) ? SeenAgainCopy.lastYear : nil
    }

    // MARK: Dates and the shuffle

    private static func isRecent(_ nightDate: String, day: String) -> Bool {
        guard let ago = days(from: String(nightDate.prefix(10)), to: day) else { return false }
        return ago <= ownDays
    }

    /// Within three days of the same date a year before `day`.
    static func isThisWeekLastYear(_ nightDate: String, day: String) -> Bool {
        guard let year = Int(day.prefix(4)) else { return false }
        let monthDay = String(day.dropFirst(5).prefix(5))
        let then = "\(year - 1)-" + (monthDay == "02-29" ? "02-28" : monthDay)
        guard let apart = days(from: then, to: nightDate) else { return false }
        return abs(apart) <= 3
    }

    /// Whole days from one stored day to another. Nil when either can't be read.
    static func days(from: String, to: String) -> Int? {
        guard let a = WeekRhythm.parse(from), let b = WeekRhythm.parse(to) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    /// 0..<1, the same for a night all day and on every launch, and different tomorrow. (Swift's own
    /// `hashValue` changes on every launch.) FNV-1a, then SplitMix64's mix.
    static func shuffle(_ id: String, day: String) -> Double {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in (day + "|" + id.lowercased()).utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01B3
        }
        h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
        h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
        h ^= h >> 31
        return Double(h % 10_000) / 10_000
    }
}
