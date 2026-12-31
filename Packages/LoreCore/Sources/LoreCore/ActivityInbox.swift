import Foundation

// The Activity tab (Explore v1, mockups/people-search option B): a calm inbox of what people did
// with you and your nights, grouped Today / This week / Earlier. The rows come from the
// read-only `my_activity(p_limit, p_before)` RPC (supabase/migrations/20261214120000_my_activity.sql),
// one per event; this file folds them into the rows you see and writes their words.
//
// Guardrails (docs/emotion-guardrails.md, Activity / notifications): being seen, never guilt.
// No like counts on their own ("Nia and 3 others liked …", never "4 likes"), no "you missed",
// nudges invite ("Rank yours?"), and nothing says someone removed you.

/// One `my_activity` row.
public struct ActivityEvent: Decodable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Decodable, Equatable, Sendable {
        case like, comment, tag, photos, line, stop, nudge, follower
        case followRequest = "follow_request"
        /// Someone joined from your invite: your link or code, or a spot you saved for them on a night.
        /// And someone's take on your night, never which take it was. Both from
        /// 20261229140000_activity_invites.sql; a server without it sends neither.
        case joined, take
        /// Someone ranked a friend's night you were both on and had ranked too, never where it landed
        /// (20261229170000_activity_ranked.sql). A server without it doesn't send any.
        case ranked
    }

    public let id: String
    public let kind: Kind
    public let createdAt: Date
    public let actorId: String
    public let actorUsername: String
    public let actorDisplayName: String?
    public let actorAvatarURL: String?
    public let nightId: String?
    /// Who owns the night (#238's `night_owner_id`); nil from servers that don't send it.
    public let nightOwnerId: String?
    public let nightTitle: String?
    public let detail: String?

    public init(id: String, kind: Kind, createdAt: Date, actorId: String, actorUsername: String,
                actorDisplayName: String? = nil, actorAvatarURL: String? = nil, nightId: String? = nil,
                nightOwnerId: String? = nil, nightTitle: String? = nil, detail: String? = nil) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.actorId = actorId
        self.actorUsername = actorUsername
        self.actorDisplayName = actorDisplayName
        self.actorAvatarURL = actorAvatarURL
        self.nightId = nightId
        self.nightOwnerId = nightOwnerId
        self.nightTitle = nightTitle
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, detail
        case createdAt = "created_at"
        case actorId = "actor_id"
        case actorUsername = "actor_username"
        case actorDisplayName = "actor_display_name"
        case actorAvatarURL = "actor_avatar_url"
        case nightId = "night_id"
        case nightOwnerId = "night_owner_id"
        case nightTitle = "night_title"
    }

    /// Reads one row. A kind this build doesn't know throws, and `decodeList` skips that row.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        let raw = try c.decode(String.self, forKey: .createdAt)
        guard let date = ActivityEvent.parseTimestamp(raw) else {
            throw DecodingError.dataCorruptedError(forKey: .createdAt, in: c, debugDescription: "bad timestamp \(raw)")
        }
        createdAt = date
        actorId = try c.decode(String.self, forKey: .actorId)
        actorUsername = try c.decode(String.self, forKey: .actorUsername)
        actorDisplayName = try c.decodeIfPresent(String.self, forKey: .actorDisplayName)
        actorAvatarURL = try c.decodeIfPresent(String.self, forKey: .actorAvatarURL)
        nightId = try c.decodeIfPresent(String.self, forKey: .nightId)
        nightOwnerId = try c.decodeIfPresent(String.self, forKey: .nightOwnerId)
        nightTitle = try c.decodeIfPresent(String.self, forKey: .nightTitle)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
    }

    /// Postgres `timestamptz` as PostgREST sends it: "2026-12-13T21:04:05.123456+00:00", with or
    /// without fractional seconds.
    public static func parseTimestamp(_ raw: String) -> Date? {
        // Microseconds are cut to milliseconds, a space before the time reads as "T", and a
        // bare "+00" offset gets its minutes, so ISO8601DateFormatter reads every form.
        var s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        if let r = s.range(of: #"\.\d{4,}"#, options: .regularExpression) {
            s.replaceSubrange(r, with: String(s[r].prefix(4)))
        }
        if s.range(of: #"[+-]\d{2}$"#, options: .regularExpression) != nil { s += ":00" }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }

    /// The rows of a `my_activity` answer. Rows this build can't read are skipped, not fatal.
    public static func decodeList(_ data: Data) throws -> [ActivityEvent] {
        try ActivityPage.decode(data).events
    }

    /// The actor's first name, else their username.
    public var actorShortName: String {
        let display = actorDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let first = display.split(separator: " ").first, !first.isEmpty { return String(first) }
        return actorUsername
    }

    public var actorFullName: String {
        let display = actorDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return display.isEmpty ? actorUsername : display
    }
}

/// One row of the inbox: one event, or several folded together ("Nia and 3 others liked …").
public struct ActivityRow: Equatable, Identifiable {
    public enum Target: Equatable {
        /// A night: yours (likes, comments, contributions) or someone else's (tags, nudges, ranks).
        case night(id: String, isYours: Bool)
        /// The comments under a night.
        case comments(nightId: String)
        /// Someone's profile.
        case profile(userId: String)
        /// Follow requests waiting for you.
        case followRequests
    }

    public let id: String
    public let kind: ActivityEvent.Kind
    /// Newest first. The first is the face on the row.
    public let actors: [ActivityEvent]
    public let createdAt: Date
    public let nightId: String?
    public let nightTitle: String?
    public let detail: String?
    /// On "Sam joined from your invite": Sam follows you too, so the row stands for both and offers
    /// Follow back. The server still sends the follow as its own row, for 1.0 and 1.0.1.
    public var followsYou = false

    public var lead: ActivityEvent { actors[0] }

    /// Who owns the row's night, when the server says.
    public var nightOwnerId: String? { lead.nightOwnerId }

    /// Whether the row's night is `me`'s: by the server's owner id when it sends one, otherwise
    /// by the kind (likes, comments and contributions land on your nights).
    public func nightIsMine(me: String?) -> Bool {
        if let owner = nightOwnerId, let me { return owner.lowercased() == me.lowercased() }
        if case .night(_, let isYours) = target { return isYours }
        return kind == .comment
    }

    /// What a tap opens.
    public var target: Target {
        switch kind {
        case .follower, .joined: return .profile(userId: lead.actorId)
        case .followRequest: return .followRequests
        case .comment: return nightId.map { .comments(nightId: $0) } ?? .profile(userId: lead.actorId)
        case .tag, .nudge, .ranked: return nightId.map { .night(id: $0, isYours: false) } ?? .profile(userId: lead.actorId)
        case .like, .photos, .line, .stop, .take:
            return nightId.map { .night(id: $0, isYours: true) } ?? .profile(userId: lead.actorId)
        }
    }

    /// The night of a "Sam added you to a night" you can't open (Sam's account is private and you don't
    /// follow them), to take yourself off it. The server sends no night, only its id inside the row's own
    /// ("tag:<night>", 20261228201000_numbers_and_homes.sql). Nil on every other row.
    public var unseenNightId: String? {
        guard kind == .tag, nightId == nil, id.hasPrefix("tag:") else { return nil }
        let night = String(id.dropFirst(4))
        return UUID(uuidString: night) == nil ? nil : night
    }

    /// Whether the row ends with a Follow back pill.
    public var offersFollowBack: Bool { kind == .follower || (kind == .joined && followsYou) }
}

public enum ActivityInbox {
    /// The page size asked of `my_activity`.
    public static let pageSize = 50

    /// Folds events into rows, newest first:
    /// - likes on the same night within a day of the newest one → one row, newest liker first;
    /// - photos from the same person on the same night → one row with the total;
    /// - every follow request → one "Follow requests" row;
    /// - someone who joined from your invite and follows you → one row, the join, not two;
    /// - everything else stays one row per event.
    /// The same person is never listed twice in one row.
    public static func rows(_ events: [ActivityEvent]) -> [ActivityRow] {
        let sorted = events.enumerated().sorted { a, b in
            a.element.createdAt != b.element.createdAt ? a.element.createdAt > b.element.createdAt : a.offset < b.offset
        }.map(\.element)
        var seenIds = Set<String>()
        var rows: [ActivityRow] = []
        var likeRowIndex: [String: Int] = [:]
        var photoRowIndex: [String: Int] = [:]
        var requestRowIndex: Int? = nil
        let joined = Set(sorted.filter { $0.kind == .joined }.map { $0.actorId.lowercased() })
        let joinedFollowers = Set(sorted.filter { $0.kind == .follower }.map { $0.actorId.lowercased() })
            .intersection(joined)
        for e in sorted where seenIds.insert(e.id).inserted {
            switch e.kind {
            case .follower where joinedFollowers.contains(e.actorId.lowercased()):
                continue
            case .joined where joinedFollowers.contains(e.actorId.lowercased()):
                var row = ActivityRow(id: e.id, kind: e.kind, actors: [e], createdAt: e.createdAt,
                                      nightId: nil, nightTitle: nil, detail: nil)
                row.followsYou = true
                rows.append(row)
                continue
            case .like:
                let key = (e.nightId ?? "").lowercased()
                if let i = likeRowIndex[key], rows[i].createdAt.timeIntervalSince(e.createdAt) < 86_400 {
                    rows[i] = adding(e, to: rows[i])
                    continue
                }
                likeRowIndex[key] = rows.count
            case .photos:
                let key = (e.nightId ?? "").lowercased() + "|" + e.actorId.lowercased()
                if let i = photoRowIndex[key] {
                    let total = (Int(rows[i].detail ?? "") ?? 0) + (Int(e.detail ?? "") ?? 0)
                    let r = rows[i]
                    rows[i] = ActivityRow(id: r.id, kind: r.kind, actors: r.actors, createdAt: r.createdAt,
                                          nightId: r.nightId, nightTitle: r.nightTitle, detail: String(total))
                    continue
                }
                photoRowIndex[key] = rows.count
            case .followRequest:
                if let i = requestRowIndex {
                    rows[i] = adding(e, to: rows[i])
                    continue
                }
                requestRowIndex = rows.count
            default:
                break
            }
            rows.append(ActivityRow(id: e.id, kind: e.kind, actors: [e], createdAt: e.createdAt,
                                    nightId: e.nightId, nightTitle: e.nightTitle, detail: e.detail))
        }
        return rows
    }

    private static func adding(_ e: ActivityEvent, to row: ActivityRow) -> ActivityRow {
        let already = row.actors.contains { $0.actorId.lowercased() == e.actorId.lowercased() }
        return ActivityRow(id: row.id, kind: row.kind, actors: already ? row.actors : row.actors + [e],
                           createdAt: row.createdAt, nightId: row.nightId, nightTitle: row.nightTitle,
                           detail: row.detail)
    }

    /// "Sam", "Sam and Nia", "Sam and 3 others".
    public static func names(_ row: ActivityRow) -> String {
        let n = row.actors.map(\.actorShortName)
        switch n.count {
        case 0: return ""
        case 1: return n[0]
        case 2: return "\(n[0]) and \(n[1])"
        default: return "\(n[0]) and \(n.count - 1) others"
        }
    }

    /// The row's words, without the time. The night's title is set apart by the view.
    /// `me` only matters for a night with no name: whose it is.
    public static func text(_ row: ActivityRow, me: String? = nil) -> (lead: String, title: String?, tail: String) {
        let who = names(row)
        let title = row.nightTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let night = (title?.isEmpty == false) ? title : nil
        switch row.kind {
        case .like:
            return ("\(who) reacted to ", night ?? "your night", "")
        case .comment:
            let body = (row.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ("\(who) commented on ", night ?? (row.nightIsMine(me: me) ? "your night" : "a night"), body.isEmpty ? "" : ": \u{201C}\(body)\u{201D}")
        case .tag:
            if row.unseenNightId != nil { return ("\(who) added you to a night only their followers can open", nil, "") }
            return ("\(who) added you to ", night ?? "a night", "")
        case .photos:
            let count = Int(row.detail ?? "") ?? 0
            let photos = count == 1 ? "a photo" : count > 1 ? "\(count) photos" : "photos"
            return ("\(who) added \(photos) to ", night ?? "your night", "")
        case .line:
            return ("\(who) added a line to ", night ?? "your night", "")
        case .stop:
            let stop = (row.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ("\(who) added \(stop.isEmpty ? "a stop" : stop) to ", night ?? "your night", "")
        case .nudge:
            return ("\(who) ranked ", night ?? "your night together", " too. Rank yours?")
        case .follower:
            return ("\(who) started following you", nil, "")
        case .joined:
            return ("\(who) joined from your invite", nil, "")
        case .take:
            // Never which take: a Fine or Meh is its author's alone.
            return ("\(who) gave their take on ", night ?? "your night", "")
        case .ranked:
            // Only that they did: the night's page decides what you see of their rank.
            return ("\(who) ranked ", night ?? "a night you were on", " too")
        case .followRequest:
            return ("Follow requests", nil, "")
        }
    }

    /// The quiet line under "Follow requests": "Jordan Reyes-Castillo and 2 others".
    public static func requestsLine(_ row: ActivityRow) -> String {
        guard row.kind == .followRequest, let first = row.actors.first else { return "" }
        let others = row.actors.count - 1
        switch others {
        case 0: return first.actorFullName
        case 1: return "\(first.actorFullName) and 1 other"
        default: return "\(first.actorFullName) and \(others) others"
        }
    }

    /// The sections, in order.
    public enum Section: String, CaseIterable {
        case today = "Today"
        case thisWeek = "This week"
        case earlier = "Earlier"
    }

    /// How long something still counts as hours ago after midnight: "2h", under Today.
    private static let recentSeconds: TimeInterval = 6 * 3600

    /// Rows split into Today (since midnight, or under 6 hours old, so at 1 AM a row that says
    /// "2h" isn't under This week), This week (the 6 days before) and Earlier, keeping their
    /// order. Empty sections are left out.
    public static func grouped(_ rows: [ActivityRow], now: Date,
                               calendar: Calendar = .current) -> [(section: Section, rows: [ActivityRow])] {
        var buckets: [Section: [ActivityRow]] = [:]
        for r in rows { buckets[section(for: r.createdAt, now: now, calendar: calendar), default: []].append(r) }
        var out: [(section: Section, rows: [ActivityRow])] = []
        for s in Section.allCases {
            if let rows = buckets[s] { out.append((section: s, rows: rows)) }
        }
        return out
    }

    /// The section something from `date` goes in.
    static func section(for date: Date, now: Date, calendar: Calendar) -> Section {
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        if date >= today || now.timeIntervalSince(date) < recentSeconds { return .today }
        return date >= weekStart ? .thisWeek : .earlier
    }

    /// "now", "5m", "2h", "Tue", "Dec 6": short, after the row's words.
    public static func timeLabel(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if calendar.isDate(date, inSameDayAs: now) || seconds < recentSeconds { return "\(Int(seconds / 3600))h" }
        return DateLabelFormatters.shared.string(date, seconds < 6 * 86_400 ? "EEE" : "MMM d",
                                                 locale: Locale(identifier: "en_US_POSIX"), calendar: calendar)
    }

    /// Whether the bell shows its dot: something newer than when Activity was last opened.
    /// Never seen and nothing there: no dot.
    public static func hasUnread(newest: Date?, lastSeen: Date?) -> Bool {
        guard let newest else { return false }
        guard let lastSeen else { return true }
        return newest > lastSeen
    }

    /// `p_before` for the page after `page`, or nil when it was the last. Counted on what the server
    /// sent, not on what can be shown: one row of a kind this build doesn't know, or one from
    /// someone you've blocked, used to read as a short page and end the list for good.
    public static func nextCursor(after page: ActivityPage, pageSize: Int = pageSize) -> Date? {
        page.serverCount >= pageSize ? page.oldest : nil
    }

    /// `p_before` for the page after `events`: the oldest row's time. Nil when the page was short.
    public static func nextCursor(after events: [ActivityEvent], pageSize: Int = pageSize) -> Date? {
        guard events.count >= pageSize else { return nil }
        return events.map(\.createdAt).min()
    }
}

/// One answer from `my_activity`: the rows this build can show, and what it needs to ask for the
/// page after it.
public struct ActivityPage: Equatable, Sendable {
    public let events: [ActivityEvent]
    /// How many rows the server sent, the ones left out of `events` too.
    public let serverCount: Int
    /// The oldest row's time, whether or not it's in `events`.
    public let oldest: Date?

    public init(events: [ActivityEvent], serverCount: Int? = nil, oldest: Date? = nil) {
        self.events = events
        self.serverCount = serverCount ?? events.count
        self.oldest = oldest ?? events.map(\.createdAt).min()
    }

    /// Rows this build can't read are left out, but still counted.
    public static func decode(_ data: Data) throws -> ActivityPage {
        struct Row: Decodable {
            let event: ActivityEvent?
            let createdAt: Date?
            enum Key: String, CodingKey { case createdAt = "created_at" }
            init(from decoder: Decoder) throws {
                event = try? ActivityEvent(from: decoder)
                let text = try? decoder.container(keyedBy: Key.self).decode(String.self, forKey: .createdAt)
                createdAt = event?.createdAt ?? text.flatMap(ActivityEvent.parseTimestamp)
            }
        }
        let rows = try JSONDecoder().decode([Row].self, from: data)
        return ActivityPage(events: rows.compactMap(\.event), serverCount: rows.count,
                            oldest: rows.compactMap(\.createdAt).min())
    }

    /// Without the events `hidden` says to leave out. The page is as long as it was.
    public func leavingOut(_ hidden: (ActivityEvent) -> Bool) -> ActivityPage {
        ActivityPage(events: events.filter { !hidden($0) }, serverCount: serverCount, oldest: oldest)
    }
}
