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
    /// "Only me" was chosen. Nil when it wasn't, and in drafts saved before it was kept.
    public var onlyMe: Bool?
    /// The name and Only me, when Lore set them. Nil when it didn't, and in drafts saved before it was kept.
    public var filled: LogNightFill?
    /// Who was there so far: the names, and the accounts. Nil with nobody, and in drafts saved before it was kept.
    public var person: String?
    public var tagged: [SBFriend]?

    public init(version: Int = LogDraft.currentVersion, ownerId: String?, title: String, date: String,
                stops: [LogDraftStop], savedAt: Date = Date(), onlyMe: Bool? = nil, filled: LogNightFill? = nil,
                person: String? = nil, tagged: [SBFriend]? = nil) {
        self.version = version
        self.ownerId = ownerId
        self.title = title
        self.date = date
        self.stops = stops
        self.savedAt = savedAt
        self.onlyMe = onlyMe
        self.filled = filled
        self.person = person
        self.tagged = tagged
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
    /// The photos' best guess at the place, not checked yet ("Smalls?"). Nil on a sure stop, and in
    /// drafts saved before it was kept.
    public var bestGuess: Bool?
    /// The stop's photos that stayed in the library ("+2 more in your library"). Nil when none did.
    public var photosInLibrary: Int?
    /// Lore filled it in, and for which night. Nil on a stop the person added, and in drafts saved
    /// before it was kept: those stops are treated as the person's.
    public var fill: LogStopFill?
    /// When the person left. Nil when it isn't known, and in drafts saved before it was kept.
    public var leftMinutes: Int?
    /// The accounts on the night who weren't at this stop. Nil with everyone there, and in drafts saved before it was kept.
    public var notHere: [String]?

    public init(tmpId: String, name: String, category: Category, highlight: Bool = false,
                subtype: String? = nil, area: String? = nil, price: Int? = nil, timeMinutes: Int,
                latitude: Double? = nil, longitude: Double? = nil, photoFiles: [String] = [],
                bestGuess: Bool? = nil, photosInLibrary: Int? = nil, fill: LogStopFill? = nil,
                leftMinutes: Int? = nil, notHere: [String]? = nil) {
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
        self.bestGuess = bestGuess
        self.photosInLibrary = photosInLibrary
        self.fill = fill
        self.leftMinutes = leftMinutes
        self.notHere = notHere
    }
}

/// What tapping the X on New night out does.
public enum LogCloseAction: Equatable {
    /// Nothing was entered: close straight away.
    case closeNow
    /// Something was entered: ask first (Finish later, or Discard).
    case confirmDiscard
}

public enum LogDraftRules {
    /// Whether anything has been entered on New night out: a name, a stop (and so any time, star
    /// or photo, which all live on stops), who was there, Only me, or a date other than the one the screen
    /// opened with.
    /// A name of only spaces or newlines doesn't count.
    public static func hasContent(title: String, stopCount: Int, date: String, startDate: String,
                                  peopleChanged: Bool = false, onlyMe: Bool = false) -> Bool {
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if stopCount > 0 || peopleChanged || onlyMe { return true }
        return date != startDate
    }

    /// Whether closing would lose something. Not a new date or Only me alone: it's one tap to pick again.
    public static func losesSomething(title: String, stopCount: Int, peopleChanged: Bool = false) -> Bool {
        hasContent(title: title, stopCount: stopCount, date: "", startDate: "", peopleChanged: peopleChanged)
    }

    /// Empty form: close. Anything entered: confirm first.
    public static func closeAction(hasContent: Bool) -> LogCloseAction {
        hasContent ? .confirmDiscard : .closeNow
    }

    /// A draft last saved longer ago than this is deleted instead of restored (Ben, Dec 10: 7 days).
    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    // What the X asks on a half-logged night.
    public static let finishLater = "Finish later"
    public static let finishLaterTitle = "Finish this night later?"
    public static let finishLaterMessage = "Lore keeps it on this phone for \(Int(maxAge / 86_400)) days. Tap + to pick it up again."
    public static let finishLaterFailed = "Lore couldn't save this night on your phone. Try again, or tap outside to keep editing."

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
