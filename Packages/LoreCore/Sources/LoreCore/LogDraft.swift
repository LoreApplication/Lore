import Foundation

/// What the New night out screen had on it, kept on the phone so closing the app (or the screen)
/// never loses a half-logged night. The app writes it as JSON in Application Support, with each
/// stop's photos as JPEG files beside it (`photoFiles` are those files' names).
///
/// Only a new night is ever kept as a draft: never Edit Night, never "Rank it too".
public struct LogDraft: Codable, Equatable {
    /// Bumped if the shape changes in a way an older draft can't be read as.
    public static let currentVersion = 1

    public var version: Int
    /// The account that typed it (`sb.uid`). A draft from another account is never restored.
    public var ownerId: String?
    public var title: String
    /// "yyyy-MM-dd", as `FlowState.date`.
    public var date: String
    public var stops: [LogDraftStop]
    public var savedAt: Date
    /// The lore line as typed ("What's the story?"), and when it last changed. Absent from
    /// drafts saved before the field existed, which still restore.
    public var loreLine: String? = nil
    public var loreLineAt: Date? = nil

    public init(version: Int = LogDraft.currentVersion, ownerId: String?, title: String, date: String,
                stops: [LogDraftStop], savedAt: Date = Date(),
                loreLine: String? = nil, loreLineAt: Date? = nil) {
        self.version = version
        self.ownerId = ownerId
        self.title = title
        self.date = date
        self.stops = stops
        self.savedAt = savedAt
        self.loreLine = loreLine
        self.loreLineAt = loreLineAt
    }
}

/// One stop on a draft: everything the log screen lets you set on it.
public struct LogDraftStop: Codable, Equatable {
    public var tmpId: String
    public var name: String
    public var category: Category
    /// The star ("the stop that made the night").
    public var highlight: Bool
    public var subtype: String?
    public var area: String?
    public var price: Int?
    public var timeMinutes: Int
    public var latitude: Double?
    public var longitude: Double?
    /// File names of the stop's photos, in order, inside the draft's folder.
    public var photoFiles: [String]

    public init(tmpId: String, name: String, category: Category, highlight: Bool = false,
                subtype: String? = nil, area: String? = nil, price: Int? = nil, timeMinutes: Int,
                latitude: Double? = nil, longitude: Double? = nil, photoFiles: [String] = []) {
        self.tmpId = tmpId
        self.name = name
        self.category = category
        self.highlight = highlight
        self.subtype = subtype
        self.area = area
        self.price = price
        self.timeMinutes = timeMinutes
        self.latitude = latitude
        self.longitude = longitude
        self.photoFiles = photoFiles
    }
}

/// What tapping the X on New night out does.
public enum LogCloseAction: Equatable {
    /// Nothing was entered: close straight away.
    case closeNow
    /// Something was entered: ask "Discard this night?" first.
    case confirmDiscard
}

public enum LogDraftRules {
    /// Whether anything has been entered on New night out: a name, a stop (and so any time, star
    /// or photo, which all live on stops), a lore line, or a date other than the one the screen
    /// opened with. A name or line of only spaces or newlines doesn't count.
    public static func hasContent(title: String, stopCount: Int, date: String, startDate: String,
                                  loreLine: String = "") -> Bool {
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if !loreLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if stopCount > 0 { return true }
        return date != startDate
    }

    /// Empty form: close. Anything entered: confirm first.
    public static func closeAction(hasContent: Bool) -> LogCloseAction {
        hasContent ? .confirmDiscard : .closeNow
    }

    /// A draft last saved longer ago than this is deleted instead of restored (Ben, Dec 10: 7 days).
    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    /// Whether the draft was last saved more than `maxAge` before `now`.
    public static func isExpired(_ draft: LogDraft, now: Date) -> Bool {
        now.timeIntervalSince(draft.savedAt) > maxAge
    }

    /// Whether a saved draft may be put back on the screen for `ownerId`: only a draft this
    /// version of the app can read, typed by the same account, and saved within the last 7 days.
    public static func canRestore(_ draft: LogDraft, ownerId: String?, now: Date = Date()) -> Bool {
        draft.version == LogDraft.currentVersion && draft.ownerId == ownerId
            && !isExpired(draft, now: now)
    }
}
