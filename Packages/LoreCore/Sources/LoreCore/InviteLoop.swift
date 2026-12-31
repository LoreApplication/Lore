import Foundation

// The invite loop (New Year's launch, Noah's design "Who was there? Invites without picking"):
//
//   1. "Who was there?" right after ranking opens with faces, one tap each, and Done always works:
//      your usual people, a friend whose own logged night overlaps yours ("at Smalls too", never
//      live location), then contacts on Lore (`whoOpeningFaces`). Under them, search, and "Anyone
//      else? Share the night", where the share card is the invite.
//   2. The shared link carries the night and a share token (`s`), so whoever opens it can ask to
//      be added.
//   3. Claim rules (Noah): people you tagged claim their spot at once. Anyone else can only ask,
//      once per night, and only from the owner's own share link. Nothing about them shows anywhere
//      until the owner taps Add. Ignore is silent, and asks expire after 7 days.
//   4. "Add to your story" hands a 9:16 card to Instagram Stories, behind the Meta app ID.
//
// Everything here is pure (Foundation only). The app draws it; the server keeps the rules too
// (supabase/migrations/20261219200100_night_asks.sql).

// MARK: - Names

/// "Sam" for "Sam Park"; the whole name when it has no space.
public func inviteFirstName(_ name: String) -> String {
    let spaced = whoSpaced(name)
    return spaced.split(separator: " ").first.map(String.init) ?? spaced
}

// MARK: - 1a. Your usual people: "Sam and Ava again?"

/// The people you've been out with lately, as one tap: "Sam and Ava again?" · "your last 3 nights out".
public struct UsualPeopleSuggestion: Equatable {
    /// One to `UsualPeople.maxPeople` people, best first. Accounts and names alike.
    public let people: [WhoPastPerson]
    /// How many of your latest nights in a row had every one of them (0 when not in a row).
    public let nightsInARow: Int

    public init(people: [WhoPastPerson], nightsInARow: Int) {
        self.people = people
        self.nightsInARow = nightsInARow
    }

    public var firstNames: [String] { people.map { inviteFirstName($0.name) } }

    /// "Sam and Ava again?", "Sam again?", "Sam, Ava and Jake again?"
    public var title: String { sharedNightNameList(firstNames) + " again?" }

    /// "your last 3 nights out" when they were on each of your latest nights; else a warm,
    /// countless line.
    public var detail: String {
        nightsInARow >= 2 ? "your last \(nightsInARow) nights out" : "out with you lately"
    }

    /// "Add" for one person, "Add both" for two, "Add all" for three.
    public var addTitle: String {
        switch people.count {
        case 0, 1: return "Add"
        case 2: return "Add both"
        default: return "Add all"
        }
    }

    /// What VoiceOver reads on the button: "Add Sam and Ava", or "Sam and Ava added. Remove them".
    public func addLabel(added: Bool) -> String {
        let names = sharedNightNameList(firstNames)
        if added { return "\(names) added. Remove \(people.count == 1 ? "them" : "them all")" }
        return "Add \(names)"
    }

    /// The people on it who aren't on Lore yet (a name from a night's "with" text).
    public var notOnLore: [WhoPastPerson] { people.filter { $0.friend == nil } }
}

public enum UsualPeople {
    /// How many of your latest nights are looked at.
    public static let window = 5
    /// Someone counts as usual from this many of those nights.
    public static let minNights = 2
    /// At most this many people in one suggestion.
    public static let maxPeople = 3
    /// Nights older than this (before the night being logged) don't count.
    public static let maxAgeDays = 120

    /// The suggestion for a night dated `nightDate` (yyyy-MM-dd), or nil when nobody is usual yet
    /// (a new user, or nobody on two of your latest nights). People already on the night are left
    /// out, and so is the night itself (`excludingNight`).
    public static func suggestion(evenings: [Evening], nightTags: [String: [NightTag]],
                                  excludingNight: String?, nightDate: String,
                                  onNight: WhoPeople, limit: Int = maxPeople) -> UsualPeopleSuggestion? {
        let day = String(nightDate.prefix(10))
        let floor = statDay(day).map { $0.addingTimeInterval(-Double(maxAgeDays) * 86_400) }
        let recent = evenings
            .filter { e in
                guard e.id != excludingNight else { return false }
                let d = String(e.date.prefix(10))
                if !day.isEmpty, d > day { return false }
                if let floor, let when = statDay(d), when < floor { return false }
                return true
            }
            .sorted { a, b in
                if a.date != b.date { return a.date > b.date }
                return (a.loggedAt ?? .distantPast) > (b.loggedAt ?? .distantPast)
            }
            .prefix(window)

        struct Tally { var person: WhoPastPerson; var count: Int; var newest: Int; var nights: Set<Int> }
        var tally: [String: Tally] = [:]
        for (index, night) in recent.enumerated() {
            // One night's people, keyed as everywhere else on "Who was there?" (`WhoPastPerson.id`).
            for p in whoPastPeople(evenings: [night], nightTags: nightTags) {
                if var t = tally[p.id] {
                    t.count += 1
                    t.nights.insert(index)
                    tally[p.id] = t
                } else {
                    tally[p.id] = Tally(person: p, count: 1, newest: index, nights: [index])
                }
            }
        }
        let taggedIds = Set(onNight.tagged.map(\.id))
        let picked = tally.values
            .filter { t in
                guard t.count >= minNights else { return false }
                if let f = t.person.friend { return !taggedIds.contains(f.id) }
                return !onNight.contains(name: t.person.name)
            }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                if a.newest != b.newest { return a.newest < b.newest }
                return whoFold(a.person.name) < whoFold(b.person.name)
            }
            .prefix(limit)
        guard !picked.isEmpty else { return nil }
        // Your latest nights in a row with every one of them on it.
        var inARow = 0
        while inARow < recent.count, picked.allSatisfy({ $0.nights.contains(inARow) }) { inARow += 1 }
        return UsualPeopleSuggestion(people: picked.map(\.person), nightsInARow: inARow)
    }

    /// The same people as faces for "Who was there?" (`whoOpeningFaces`), whoever is on the night
    /// already, so a face stays put once it's tapped.
    public static func people(evenings: [Evening], nightTags: [String: [NightTag]],
                              excludingNight: String?, nightDate: String, limit: Int = 4) -> [WhoPastPerson] {
        suggestion(evenings: evenings, nightTags: nightTags, excludingNight: excludingNight, nightDate: nightDate,
                   onNight: WhoPeople(person: "", tagged: []), limit: limit)?.people ?? []
    }
}

/// "Sam isn't on Lore yet. Send the night and they can add their side." Under the usual people
/// once they're added, next to a quiet Send. Never says anyone is missing.
public func notOnLoreSendLine(_ names: [String]) -> String {
    let first = names.map(inviteFirstName)
    let verb = first.count > 1 ? "aren't" : "isn't"
    return "\(sharedNightNameList(first)) \(verb) on Lore yet. Send the night and they can add their side."
}

// MARK: - 1b. A friend whose own night overlaps: "Jake was at Smalls too"

/// A friend on Lore who logged a stop of yours, at the same place and time (their own logged
/// night, linked by the overlap backend). Never live location: only nights already logged.
public struct OverlapFriendSuggestion: Equatable, Identifiable {
    public let friendId: String
    public let name: String
    public let avatarUrl: String?
    /// The latest stop you were both at.
    public let placeName: String
    public let timeMinutes: Int?
    public var id: String { friendId }

    public init(friendId: String, name: String, avatarUrl: String?, placeName: String, timeMinutes: Int?) {
        self.friendId = friendId
        self.name = name
        self.avatarUrl = avatarUrl
        self.placeName = placeName
        self.timeMinutes = timeMinutes
    }

    public var firstName: String { inviteFirstName(name) }

    /// "Jake was at Smalls too"
    public var title: String { "\(firstName) was at \(placeName) too" }

    /// "logged Smalls · about 1 AM", or "logged Smalls" with no time.
    public var detail: String {
        guard let t = timeMinutes else { return "logged \(placeName)" }
        return "logged \(placeName) · about \(aboutHour(t))"
    }

    public func addLabel(added: Bool) -> String {
        added ? "\(firstName) added. Remove \(firstName)" : "Add \(firstName)"
    }
}

/// "about 1 AM" for 1:20 AM: the nearest hour, "midnight" and "noon" by name.
public func aboutHour(_ minutes: Int) -> String {
    let m = ((minutes % 1440) + 1440) % 1440
    let h = ((m + 30) / 60) % 24
    switch h {
    case 0: return "midnight"
    case 12: return "noon"
    case 1..<12: return "\(h) AM"
    default: return "\(h - 12) PM"
    }
}

/// The friends to suggest from your night as the overlap backend links it (`display` is your own
/// night, for you): someone else, not a private copy, who logged their own night, and was at a
/// named stop with you (never a private place). Not anyone already tagged or blocked. The one who
/// shared the most stops with you first; each with the latest stop you shared.
public func overlapFriendSuggestions(_ display: SharedNightDisplay, taggedIds: Set<String>,
                                     blockedIds: Set<String> = [], limit: Int = 2) -> [OverlapFriendSuggestion] {
    let me = display.meId.lowercased()
    let tagged = Set(taggedIds.map { $0.lowercased() })
    let blocked = Set(blockedIds.map { $0.lowercased() })
    var found: [(s: OverlapFriendSuggestion, shared: Int)] = []
    for person in display.people {
        let id = person.id.lowercased()
        guard !person.isMe, id != me, !person.isPrivateCopy, person.hasOwnNight,
              !tagged.contains(id), !blocked.contains(id) else { continue }
        let shared = display.stops.filter { stop in
            let ids = Set(stop.peopleIds.map { $0.lowercased() })
            return !stop.isPrivatePlace && ids.contains(me) && ids.contains(id)
                && !stop.name.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard let last = shared.last else { continue }
        found.append((OverlapFriendSuggestion(friendId: person.id, name: person.name, avatarUrl: person.avatarUrl,
                                              placeName: last.name, timeMinutes: last.timeMinutes), shared.count))
    }
    return Array(found.sorted { a, b in
        if a.shared != b.shared { return a.shared > b.shared }
        return whoFold(a.s.name) < whoFold(b.s.name)
    }.prefix(max(0, limit)).map { $0.s })
}

// MARK: - 1c. The screen's layout

/// What "Who was there?" offers under its faces. With nobody to show (a new user), the share option
/// is big.
public struct WhoSuggestionLayout: Equatable {
    /// The faces it opens with (`whoOpeningFaces`).
    public let faceCount: Int

    public init(faceCount: Int) { self.faceCount = max(0, faceCount) }

    /// Nobody to suggest: the share option is big.
    public var isFirstTime: Bool { faceCount == 0 }

    public var shareTitle: String { isFirstTime ? "Share the night" : "Anyone else? Share the night" }
    public var shareDetail: String {
        isFirstTime ? "Post it where your friends already are. Whoever was there taps it and adds their own side."
            : "Whoever was there taps it and adds their side."
    }

    public static let title = "Who was there?"
    public static let subtitle = "optional · they can add their side of it"
    /// The way to the full search (friends on Lore, past nights, contacts).
    public static let searchTitle = "Search for someone"
    public static let done = "Done"

    /// The line over Done: "with Sam, Ava and Jake", or nothing.
    public static func withLine(_ names: [String]) -> String? {
        let first = names.map(inviteFirstName).filter { !$0.isEmpty }
        return first.isEmpty ? nil : "with " + sharedNightNameList(first)
    }
}

// MARK: - Text the link

/// "Text the link" on a night already saved: Messages opens with the night's link and nobody picked,
/// so it can go to anyone, on Lore or not.
public enum TextNightLink {
    public static let title = "Text the link"
    /// While the link is made, which can take a few seconds.
    public static let making = "Making the link…"

    /// Whether a night offers it.
    /// - isFriendsNightCopy: your copy of a friend's night. The night is theirs to send.
    /// - isSaved: its first save has reached the server. Until then there is nothing to link to.
    /// - hidesSharing: Only me, or on its way there or back.
    public static func isOffered(nightId: String, isOwnNight: Bool, isFriendsNightCopy: Bool, isSaved: Bool,
                                 hidesSharing: Bool) -> Bool {
        UUID(uuidString: nightId) != nil && isOwnNight && !isFriendsNightCopy && isSaved && !hidesSharing
    }
}

// MARK: - 2. The share link carries the night

/// The night's link (`NightLink.url`) plus the owner's invite code (`code`, so sign-up is filled
/// in) and a share token (`s`), so whoever opens it can ask to be added. The page passes `code`
/// and `t` through an install (#320); `s` reaches the app directly through a Universal Link.
public enum NightShareLink {
    public static let tokenParam = "s"

    /// Where a link was shared, so the owner's Activity can say "from your story".
    public enum Via: String, CaseIterable, Equatable {
        case story, messages, link

        /// "from your story" · "from Messages" · "from your link"
        public var activityLine: String {
            switch self {
            case .story: return "from your story"
            case .messages: return "from Messages"
            case .link: return "from your link"
            }
        }
    }

    /// The night link with `code` and `s` added to its query, its # part kept as it is. A missing
    /// or malformed code or token is left out (the link still opens the night).
    public static func url(nightLink: URL, inviteCode: String?, shareToken: String?) -> URL {
        guard var comps = URLComponents(url: nightLink, resolvingAgainstBaseURL: false) else { return nightLink }
        var items = (comps.queryItems ?? []).filter { $0.name != "code" && $0.name != tokenParam }
        if let code = inviteCode.flatMap(InviteLink.normalizedCode) {
            items.append(URLQueryItem(name: "code", value: code))
        }
        if let token = shareToken.flatMap(Invite.normalizedClaimToken) {
            items.append(URLQueryItem(name: tokenParam, value: token))
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url ?? nightLink
    }

    /// The share token a link carries (32 hex characters, lowercased), or nil. Reads the invite
    /// page's `…/invite.html?night=<id>&s=<token>` and `lore://night/<id>?s=<token>`.
    public static func shareToken(from url: URL) -> String? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let raw = comps.queryItems?.first(where: { $0.name.lowercased() == tokenParam })?.value
        else { return nil }
        return Invite.normalizedClaimToken(raw)
    }
}

// MARK: - 3. Claim and ask rules

/// Someone who opened the owner's share link and asked to be added. Only the owner ever sees it,
/// as one quiet Activity row.
public struct NightAsk: Equatable, Identifiable, Decodable {
    public let id: String
    public let nightId: String
    public let nightTitle: String
    public let askerId: String
    public let askerUsername: String
    public let askerDisplayName: String?
    public let askerAvatarURL: String?
    public let via: NightShareLink.Via?
    public let createdAt: Date

    public init(id: String, nightId: String, nightTitle: String, askerId: String, askerUsername: String,
                askerDisplayName: String?, askerAvatarURL: String? = nil, via: NightShareLink.Via?,
                createdAt: Date) {
        self.id = id
        self.nightId = nightId
        self.nightTitle = nightTitle
        self.askerId = askerId
        self.askerUsername = askerUsername
        self.askerDisplayName = askerDisplayName
        self.askerAvatarURL = askerAvatarURL
        self.via = via
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, via
        case nightId = "night_id", nightTitle = "night_title", askerId = "asker_id"
        case askerUsername = "asker_username", askerDisplayName = "asker_display_name"
        case askerAvatarURL = "asker_avatar_url", createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        nightId = try c.decode(String.self, forKey: .nightId).lowercased()
        nightTitle = try c.decodeIfPresent(String.self, forKey: .nightTitle) ?? ""
        askerId = try c.decode(String.self, forKey: .askerId).lowercased()
        askerUsername = try c.decodeIfPresent(String.self, forKey: .askerUsername) ?? ""
        askerDisplayName = try c.decodeIfPresent(String.self, forKey: .askerDisplayName)
        askerAvatarURL = try c.decodeIfPresent(String.self, forKey: .askerAvatarURL)
        via = try c.decodeIfPresent(String.self, forKey: .via).flatMap(NightShareLink.Via.init(rawValue:))
        let raw = try c.decode(String.self, forKey: .createdAt)
        guard let date = ActivityEvent.parseTimestamp(raw) else {
            throw DecodingError.dataCorruptedError(forKey: .createdAt, in: c, debugDescription: "Unreadable time: \(raw)")
        }
        createdAt = date
    }

    /// The rows of a `my_night_asks` answer. Rows this build can't read are skipped.
    public static func decodeList(_ data: Data) throws -> [NightAsk] {
        struct Lenient: Decodable {
            let ask: NightAsk?
            init(from decoder: Decoder) throws { ask = try? NightAsk(from: decoder) }
        }
        return try JSONDecoder().decode([Lenient].self, from: data).compactMap(\.ask)
    }

    /// "Jules" for "Jules Mercer", else the username.
    public var askerName: String {
        let d = askerDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return d.isEmpty ? askerUsername : inviteFirstName(d)
    }
}

public enum NightAskRules {
    /// Asks go quiet after this long: no longer shown, and Add no longer works.
    public static let expiry: TimeInterval = 7 * 24 * 60 * 60

    /// Past `expiry`. A time from the future (a clock off by a bit) counts as fresh.
    public static func isExpired(_ createdAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(createdAt) >= expiry
    }

    /// The owner's Activity rows: not expired, nobody blocked, one per person per night (the
    /// newest), newest first.
    public static func inbox(_ asks: [NightAsk], now: Date, blockedIds: Set<String> = []) -> [NightAsk] {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        var seen = Set<String>()
        return asks
            .filter { !isExpired($0.createdAt, now: now) && !blocked.contains($0.askerId.lowercased()) }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id }
            .filter { seen.insert($0.nightId.lowercased() + "|" + $0.askerId.lowercased()).inserted }
    }

    /// Where someone looking at a night stands.
    public enum ViewerState: Equatable {
        /// Signed out, or opened without the owner's share link: nothing to offer.
        case nothing
        /// Their own night.
        case owner
        /// Tagged on it (or claimed their spot): it's theirs already.
        case onNight
        /// Opened the owner's share link and hasn't asked yet: "Ask Noah to add you".
        case canAsk
        /// Asked already, whatever came of it. Never says it was ignored.
        case asked
    }

    /// `asked`: this phone (or the server) knows they asked for this night. Only someone who
    /// opened the owner's own share link (a valid token) can ask, and only once.
    public static func viewerState(viewerId: String?, ownerId: String, taggedIds: Set<String>,
                                   shareToken: String?, asked: Bool) -> ViewerState {
        guard let viewer = viewerId?.lowercased(), !viewer.isEmpty else { return .nothing }
        if viewer == ownerId.lowercased() { return .owner }
        if taggedIds.contains(where: { $0.lowercased() == viewer }) { return .onNight }
        if asked { return .asked }
        return shareToken.flatMap(Invite.normalizedClaimToken) == nil ? .nothing : .canAsk
    }

    /// What `ask_to_join_night` answers.
    public enum AskResult: String, Equatable {
        /// Asked (or had asked before): the owner gets one quiet Activity row.
        case asked
        /// Already on the night.
        case onNight = "on_night"
        case own
        /// The link is older than its 30 days.
        case expired
        /// Unknown token, a block either way, or the night is private or gone. All read the same.
        case invalid
    }

    /// What `answer_night_ask` answers.
    public enum AnswerResult: String, Equatable {
        case added, ignored
        /// Expired, answered already, or not yours.
        case gone
    }

    /// The one button on a friend's night: your side of it when you're on it, an ask when you aren't.
    public static let wasThere = "I was there"

    /// The button for someone who isn't on the night. Only someone the owner tagged says "I was there".
    public static func askButton(owner: String?, invite: Bool = LaunchFlags.inviteIsTheNight) -> String {
        invite ? askTitle(owner: owner) : wasThere
    }

    /// What it does for someone who isn't on the night, for VoiceOver: "Ask Noah to add you".
    public static func askTitle(owner: String?) -> String {
        owner.map { "Ask \(inviteFirstName($0)) to add you" } ?? "Ask to be added"
    }

    /// The words after an ask from the night itself, when it didn't leave the owner's row in place. Never why.
    public static func askedLine(_ result: AskResult, owner: String?) -> String {
        switch result {
        case .asked: return askedTitle(owner: owner)
        case .onNight: return ActivityPromptCopy.alreadyOn
        case .own, .expired, .invalid: return ActivityPromptCopy.askClosed
        }
    }

    public static let askHeading = "Were you here?"

    /// "noah shared this night", under the owner's face.
    public static func sharedLine(owner: String?) -> String {
        owner.map { "\(inviteFirstName($0).lowercased()) shared this night" } ?? "shared with you"
    }

    /// Under the ask: what happens, and that nothing shows before it does.
    public static func askNote(owner: String?) -> String {
        "This asks \(owner.map(inviteFirstName) ?? "them") to add you. Nothing about you shows on the night until then."
    }

    /// "Asked Noah."
    public static func askedTitle(owner: String?) -> String {
        owner.map { "Asked \(inviteFirstName($0))." } ?? "Asked."
    }

    /// The same whatever the owner does, so an Ignore is never told.
    public static func askedNote(owner: String?) -> String {
        "If \(owner.map(inviteFirstName) ?? "they") \(owner == nil ? "add" : "adds") you, the night shows up on your Lore."
    }

    public static func askFailure(_ result: AskResult) -> String? {
        switch result {
        case .asked, .onNight, .own: return nil
        case .expired: return "This link is too old to ask from. A fresh share of the night works."
        case .invalid: return "Couldn't ask from this link."
        }
    }

    /// The owner's one Activity row: "Jules asked to be added to WV Holiday Bar Crawl".
    public static func activityParts(_ ask: NightAsk) -> (name: String, middle: String, title: String) {
        let title = ask.nightTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return (ask.askerName, " asked to be added to ", title.isEmpty ? "your night" : title)
    }

    public static func activityText(_ ask: NightAsk) -> String {
        let p = activityParts(ask)
        return p.name + p.middle + p.title
    }

    /// "from your story · 2h", or just "2h".
    public static func activityDetail(_ ask: NightAsk, now: Date, calendar: Calendar = .current) -> String {
        let time = ActivityInbox.timeLabel(ask.createdAt, now: now, calendar: calendar)
        guard let via = ask.via else { return time }
        return via.activityLine + " · " + time
    }

    /// After Add: "Jules is on WV Holiday Bar Crawl."
    public static func addedLine(_ ask: NightAsk) -> String {
        let p = activityParts(ask)
        return "\(p.name) is on \(p.title)."
    }
}

// MARK: - 4. Instagram Story

/// "Add to your story": the card as a sticker over two colours from the night's photo, through
/// Instagram's `instagram-stories://share` pasteboard keys. It needs a Meta app ID (Noah or Ben
/// registers it); with none, the button is hidden.
public enum StoryShare {
    public static let scheme = "instagram-stories"
    public static let stickerKey = "com.instagram.sharedSticker.stickerImage"
    public static let topColorKey = "com.instagram.sharedSticker.backgroundTopColor"
    public static let bottomColorKey = "com.instagram.sharedSticker.backgroundBottomColor"
    /// The night's link rides on the same pasteboard item, so it pastes into the story's link.
    public static let plainTextKey = "public.utf8-plain-text"
    public static let urlKey = "public.url"
    /// How long the pasteboard keeps it.
    public static let pasteboardLifetime: TimeInterval = 5 * 60

    public static let buttonTitle = "Add to your story"
    public static let copiedHint = "Link copied. Add it to your story as a link so friends who were there can add theirs."

    /// When there's no photo to take colours from: Lore's night sky.
    public static let defaultTop = "#2B190D"
    public static let defaultBottom = "#14100D"

    /// The app ID as configured, trimmed; nil when empty.
    public static func appId(_ configured: String?) -> String? {
        let id = configured?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return id.isEmpty ? nil : id
    }

    /// `instagram-stories://share?source_application=<app id>`, or nil without an app ID.
    public static func url(appId configured: String?) -> URL? {
        guard let id = appId(configured) else { return nil }
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = "share"
        comps.queryItems = [URLQueryItem(name: "source_application", value: id)]
        return comps.url
    }

    /// The button shows only with an app ID and Instagram on the phone.
    public static func isOffered(appId configured: String?, canOpen: (URL) -> Bool) -> Bool {
        guard let url = url(appId: configured) else { return false }
        return canOpen(url)
    }

    /// The one pasteboard item: the sticker, the two colours, and the link (when there is one).
    public static func pasteboardItem(sticker: Data, topColor: String, bottomColor: String,
                                      link: String?) -> [String: Any] {
        var item: [String: Any] = [stickerKey: sticker, topColorKey: topColor, bottomColorKey: bottomColor]
        if let link, !link.isEmpty {
            item[plainTextKey] = link
            if let url = URL(string: link) { item[urlKey] = url }
        }
        return item
    }

    /// "#2B190D" for 0...1 components.
    public static func hex(red: Double, green: Double, blue: Double) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v.isFinite ? v : 0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// A photo's average colour taken down to a dark, story-background shade, so the card always
    /// stands out: kept at most `maxBrightness` bright, hue kept.
    public static func shade(red: Double, green: Double, blue: Double, maxBrightness: Double = 0.22) -> String {
        let top = max(red, green, blue)
        guard top.isFinite, top > 0 else { return defaultBottom }
        let k = min(1, maxBrightness / top)
        return hex(red: red * k, green: green * k, blue: blue * k)
    }
}

// MARK: - Labels the mockup uses

/// The night card's line over the title: "sat, dec 19 · west village". An area like
/// "Brooklyn, NY" keeps only its place; with no area it is the day alone.
public func inviteCardDateLine(day: String, area: String?) -> String {
    let place = area?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    return [day, place].filter { !$0.isEmpty }.joined(separator: " · ").lowercased()
}

/// "Sat, Dec 19" for a stored yyyy-MM-dd date (the mockup's night line and card), in English
/// like the rest of Lore's copy. Nil for anything else.
public func inviteDayLabel(_ stored: String) -> String? {
    let head = String(stored.prefix(10))
    let calendar = storedDayCalendar(timeZone: TimeZone(identifier: "UTC") ?? .current)
    guard let parts = storedDayParts(head), let date = calendar.date(from: parts) else { return nil }
    return DateLabelFormatters.shared.string(date, "EEE, MMM d", locale: Locale(identifier: "en_US_POSIX"), calendar: calendar)
}

/// "ranked · 9.1 · Sat, Dec 19": the night's line over "Who was there?". No score while scores
/// are still hidden.
public func inviteRankedLine(score: Double?, date: String) -> String {
    var parts = ["ranked"]
    if let score, score.isFinite { parts.append(String(format: "%.1f", score)) }
    if let day = inviteDayLabel(date) { parts.append(day) }
    return parts.joined(separator: " · ")
}

/// The night card's neighborhood and sky, from the stops as they were logged.
public enum InviteCardScene {
    /// The neighborhood on the card's date line: the one most stops name, else the one most of
    /// their spots are in (a stop found by its place on the map has no name for it), else nil.
    public static func area(areas: [String?], places: [NightSkyPlace?],
                            table: [ExploreNeighbourhood] = ExploreNeighbourhoods.newYork) -> String? {
        if let named = NightNameChips.mainArea(areas) { return named }
        let hoods = places.compactMap { $0 }
            .map { ExploreCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
            .filter(\.isValid)
            .map { ExploreNeighbourhoods.area(for: $0, in: table).name }
        return NightNameChips.mainArea(hoods)
    }

    /// Where each of the card's stops is, by name: the card's stops are in timeline order and the
    /// logged ones may not be. Two stops with one name each keep their own spot, in order.
    public static func places(venues: [String],
                              stops: [(name: String, latitude: Double?, longitude: Double?)]) -> [NightSkyPlace?] {
        var left = stops
        return venues.map { venue in
            guard let at = left.firstIndex(where: { WeekPlace.key($0.name) == WeekPlace.key(venue) }) else { return nil }
            let stop = left.remove(at: at)
            guard let lat = stop.latitude, let lng = stop.longitude,
                  ExploreCoordinate(latitude: lat, longitude: lng).isValid else { return nil }
            return NightSkyPlace(latitude: lat, longitude: lng)
        }
    }
}
