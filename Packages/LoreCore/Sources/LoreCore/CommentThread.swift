import Foundation

// A night's comments as a conversation (`LaunchFlags.commentBubbles`): who is on which side, whose face
// shows once for several in a row, and the ones written here that haven't been posted yet.

public enum CommentThread {
    /// One comment, or one on its way, oldest first.
    public struct Item: Equatable, Sendable {
        public let id: String
        public let userId: String
        /// Nil when its time couldn't be read.
        public let date: Date?

        public init(id: String, userId: String, date: Date?) {
            self.id = id
            self.userId = userId
            self.date = date
        }
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public let id: String
        /// Yours: on the right, in the tinted bubble.
        public let isMine: Bool
        /// By whoever's night it is.
        public let isOwner: Bool
        /// The first of a run: it has the face, the name and the time.
        public let startsRun: Bool
    }

    /// Two comments by one person this close together are one run.
    public static let runGap: TimeInterval = 5 * 60

    /// `merges` off gives every comment its own name, at text sizes where one comment fills the screen.
    public static func rows(_ items: [Item], me: String?, owner: String?, merges: Bool = true) -> [Row] {
        items.enumerated().map { i, item in
            Row(id: item.id, isMine: same(item.userId, me), isOwner: same(item.userId, owner),
                startsRun: !merges || i == 0 || !follows(item, items[i - 1]))
        }
    }

    private static func follows(_ next: Item, _ last: Item) -> Bool {
        guard same(next.userId, last.userId), let a = last.date, let b = next.date else { return false }
        return abs(b.timeIntervalSince(a)) <= runGap
    }

    private static func same(_ a: String, _ b: String?) -> Bool {
        guard let b, !b.isEmpty else { return false }
        return a.caseInsensitiveCompare(b) == .orderedSame
    }

    /// After the time, on a comment by whoever's night it is.
    public static func ownerMark(_ row: Row) -> String? {
        guard row.isOwner else { return nil }
        return row.isMine ? "your night" : "their night"
    }

    /// "2h · their night".
    public static func meta(when: String, mark: String?) -> String {
        [when, mark ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "Sam's night · Dec 19", under the night's name at the top. Empty when neither is known.
    public static func nightLine(who: String, isMine: Bool, date: String?) -> String {
        let name = who.trimmingCharacters(in: .whitespacesAndNewlines)
        let whose = isMine ? "Your night" : name.isEmpty || name == "someone" ? "" : "\(name)'s night"
        return meta(when: whose, mark: date)
    }

    public static let sending = "Sending…"
    public static let didntSend = "Didn't send. Try again."
    public static let empty = "No comments yet."
}

/// A comment written here that isn't known to be posted.
public struct UnsentComment: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let text: String
    public let at: Date
    /// The comments there were before its first try (`commentAlreadyPosted`). Nil: the thread wasn't loaded.
    public var known: [String]?

    public init(id: String = UUID().uuidString, text: String, at: Date = Date(), known: [String]? = nil) {
        self.id = id
        self.text = text
        self.at = at
        self.known = known
    }
}

/// What you wrote on each night and haven't posted, kept on this phone: closing the comments, or Lore,
/// loses neither a comment that didn't send nor one you hadn't finished.
public struct UnsentComments: Codable, Equatable, Sendable {
    public struct Night: Codable, Equatable, Sendable {
        public var draft = ""
        public var comments: [UnsentComment] = []
        var touched = Date.distantPast
        var isEmpty: Bool { draft.isEmpty && comments.isEmpty }

        public init() {}
    }

    /// Only drafts are ever let go for room: a comment that didn't send stays until it's sent or deleted.
    static let draftLimit = 20

    private var nights: [String: Night] = [:]

    public init() {}

    public func night(_ nightId: String) -> Night { nights[nightId.lowercased()] ?? Night() }

    public mutating func set(draft: String, comments: [UnsentComment], on nightId: String, now: Date = Date()) {
        var night = Night()
        night.draft = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : draft
        night.comments = comments
        night.touched = now
        nights[nightId.lowercased()] = night.isEmpty ? nil : night
        let drafts = nights.filter { $0.value.comments.isEmpty }.sorted { $0.value.touched < $1.value.touched }
        for old in drafts.dropLast(Self.draftLimit) { nights[old.key] = nil }
    }
}
