import Foundation

// The App Clip (LoreClip/, docs/app-clip.md), from Noah's mockup "Who was there? Invites and the App
// Clip" (Dec 19). Someone opens a friend's night link and, with no install:
//
//   1. sees the night: its photo, its name over the faint real sky, its stops;
//      "Noah added you to this night" (a personal link, with a claim token) or "Were you here?"
//      (the night shared to a story or a chat, with a share token);
//   2. taps their gut (Loved, Fine, Meh) right there, under the night;
//   3. can pick a favorite stop, then Continue with Apple (always last). Who they are comes from the
//      link: the person a personal link was made for, or an ask from a share. "Not Sam?" opens
//      "Which one are you?" (the people Noah tagged by name, and "Ask Noah to add you");
//   4. "Your take is in." or "Asked Noah.", with "Get the full app" (SKOverlay) once, at the end.
//
// The claim rule (Noah's call, Dec 19): only someone the night's owner tagged claims a spot at once,
// and only by the personal link made for that tag. Anyone else asks, and nothing about them shows
// on the night until the owner adds them. The server keeps the same rule
// (supabase/migrations/20261220150001_app_clip.sql); this file is what the clip shows and asks for.
//
// Everything here is pure (Foundation only), so it's tested offline (AppClipTests).

// MARK: - The link

/// The address that opened the clip: Lore's invite page with a night (`night`), a claim token (`t`)
/// for someone the owner tagged, a share token (`s`) from the owner's share, and the owner's invite
/// code (`code`, so a new account can be made), plus the short preview after the `#`.
public struct ClipLink: Equatable {
    public let nightId: String?
    public let claimToken: String?
    public let shareToken: String?
    public let inviteCode: String?
    public let preview: ClipLinkPreview
    /// "I was there" was tapped on the web page already (`InviteLink.saidThere`).
    public let saidThere: Bool

    public init(nightId: String?, claimToken: String?, shareToken: String?, inviteCode: String?,
                preview: ClipLinkPreview = ClipLinkPreview(), saidThere: Bool = false) {
        let link = InviteLink(code: inviteCode, claimToken: claimToken, nightId: nightId)
        self.nightId = link.nightId
        self.claimToken = link.claimToken
        self.shareToken = shareToken.flatMap(Invite.normalizedClaimToken)
        self.inviteCode = link.code
        self.preview = preview
        self.saidThere = saidThere && link.claimToken != nil
    }

    /// The query name of the share token (PR #357's `NightShareLink.tokenParam`).
    public static let shareParam = "s"

    /// "Noah added you to this night" (a personal link) or "Were you here?" (a share).
    public enum Kind: Equatable { case added, shared }

    public var kind: Kind { claimToken != nil ? .added : .shared }

    /// The night link or invite the clip was opened with, or nil when it isn't Lore's invite page
    /// (`InviteLink.parse`: https, Lore's host, `/Lore/invite` or `/Lore/invite.html`) or names
    /// no night and holds no spot. A plain invite (`?code=` only) is `PlainInvite`.
    public static func parse(_ url: URL) -> ClipLink? {
        guard let invite = InviteLink.parse(url) else { return nil }
        let share = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name.lowercased() == shareParam })?.value
        let link = ClipLink(nightId: invite.nightId, claimToken: invite.claimToken, shareToken: share,
                            inviteCode: invite.code, preview: ClipLinkPreview.parse(url),
                            saidThere: invite.saidThere)
        guard link.nightId != nil || link.claimToken != nil else { return nil }
        return link
    }
}

/// What a link carries after its `#`, shown while the night loads (and when it can't): the same
/// text the public invite page shows, under the same rules (docs/night-link.md). The night link's
/// `title`, `when`, `with` and `stop=<name>~<HH:MM>~<lat>,<lng>`, and the invite link's `from`.
public struct ClipLinkPreview: Equatable {
    public struct Stop: Equatable {
        public let name: String
        public let timeMinutes: Int?
        public let latitude: Double?
        public let longitude: Double?

        public init(name: String, timeMinutes: Int? = nil, latitude: Double? = nil, longitude: Double? = nil) {
            self.name = name
            self.timeMinutes = timeMinutes
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public let from: String?
    public let title: String?
    /// yyyy-MM-dd.
    public let date: String?
    public let with: [String]
    public let stops: [Stop]

    public init(from: String? = nil, title: String? = nil, date: String? = nil, with: [String] = [],
                stops: [Stop] = []) {
        self.from = from
        self.title = title
        self.date = date
        self.with = with
        self.stops = stops
    }

    public var isEmpty: Bool { title == nil && stops.isEmpty }

    public static func parse(_ url: URL) -> ClipLinkPreview {
        guard let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment,
              !fragment.isEmpty else { return ClipLinkPreview() }
        func decoded(_ raw: Substring) -> String {
            let text = String(raw).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            return InviteNightPreview.capped(whoSpaced(text))
        }
        var from: String?, title: String?, date: String?, with: [String] = [], stops: [Stop] = []
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "from" where from == nil:
                from = InviteNightPreview.senderFirstName(decoded(parts[1]))
            case "title" where title == nil:
                let t = decoded(parts[1])
                title = t.isEmpty ? nil : t
            case "when" where date == nil:
                let d = decoded(parts[1])
                date = statDay(d) != nil ? d : nil
            case "with" where with.count < NightLink.maxNames:
                let w = decoded(parts[1])
                if !w.isEmpty { with.append(w) }
            case "stop" where stops.count < NightLink.maxStops:
                // Split on ~ before decoding: a ~ inside a name is %7E.
                let pieces = parts[1].split(separator: "~", omittingEmptySubsequences: false)
                let name = decoded(pieces[0])
                guard !name.isEmpty else { continue }
                let time = pieces.count > 1 ? clockMinutes(String(pieces[1])) : nil
                var lat: Double?, lng: Double?
                if pieces.count > 2 {
                    let ll = pieces[2].split(separator: ",").compactMap { Double($0) }
                    if ll.count == 2, (-90...90).contains(ll[0]), (-180...180).contains(ll[1]) {
                        lat = ll[0]
                        lng = ll[1]
                    }
                }
                stops.append(Stop(name: name, timeMinutes: time, latitude: lat, longitude: lng))
            default:
                break
            }
        }
        return ClipLinkPreview(from: from, title: title, date: date, with: with, stops: stops)
    }

    /// "21:30" → 1290. Nil for anything else.
    static func clockMinutes(_ s: String) -> Int? {
        let p = s.split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0..<24).contains(h), (0..<60).contains(m)
        else { return nil }
        return h * 60 + m
    }
}

// MARK: - The night, as the server tells the clip

/// The night a valid link opens (`clip_night`, through the `clip-night` function): enough to draw
/// the clip and nothing more. Never ratings, takes or other people's photos.
public struct ClipNight: Equatable, Decodable {
    public struct Stop: Equatable, Decodable {
        public let name: String
        public let timeMinutes: Int?
        public let isPrivatePlace: Bool
        public let latitude: Double?
        public let longitude: Double?

        public init(name: String, timeMinutes: Int? = nil, isPrivatePlace: Bool = false,
                    latitude: Double? = nil, longitude: Double? = nil) {
            self.name = name
            self.timeMinutes = timeMinutes
            self.isPrivatePlace = isPrivatePlace
            self.latitude = latitude
            self.longitude = longitude
        }

        enum CodingKeys: String, CodingKey {
            case name, latitude, longitude
            case timeMinutes = "time_minutes", placeKind = "place_kind"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try c.decodeIfPresent(String.self, forKey: .placeKind)
            isPrivatePlace = kind == "private"
            let raw = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            name = isPrivatePlace ? "A private place" : InviteNightPreview.capped(whoSpaced(raw))
            timeMinutes = try c.decodeIfPresent(Int.self, forKey: .timeMinutes)
            latitude = isPrivatePlace ? nil : try c.decodeIfPresent(Double.self, forKey: .latitude)
            longitude = isPrivatePlace ? nil : try c.decodeIfPresent(Double.self, forKey: .longitude)
        }
    }

    /// Someone the owner tagged by name who isn't on Lore yet (a pending tag): "Sam".
    public struct TaggedName: Equatable, Decodable, Identifiable {
        /// The pending tag's id.
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id.lowercased()
            self.name = name
        }

        enum CodingKeys: String, CodingKey { case id, name }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id).lowercased()
            name = clipFirstName(try c.decodeIfPresent(String.self, forKey: .name) ?? "")
        }
    }

    public let id: String
    public let title: String
    /// yyyy-MM-dd.
    public let date: String
    /// "West Village", or nil.
    public let area: String?
    /// The owner's first name: "Noah".
    public let ownerName: String
    public let stops: [Stop]
    /// People tagged by name who aren't on Lore yet. At most `ClipRules.maxRows`.
    public let taggedNew: [TaggedName]
    /// First names of people on the night who are on Lore (public accounts only), the owner left out.
    public let onLore: [String]
    /// The pending tag the link's claim token is for, when it holds a spot that's still open.
    public let claimTagId: String?
    /// The link may ask the owner (a live share token, or a personal link held by someone else).
    public let canAsk: Bool
    /// A short-lived signed link to the night's cover photo, or nil.
    public let coverURL: URL?

    public init(id: String, title: String, date: String, area: String?, ownerName: String, stops: [Stop],
                taggedNew: [TaggedName], onLore: [String], claimTagId: String?, canAsk: Bool, coverURL: URL?) {
        self.id = id.lowercased()
        self.title = title
        self.date = date
        self.area = area
        self.ownerName = ownerName
        self.stops = stops
        self.taggedNew = taggedNew
        self.onLore = onLore
        self.claimTagId = claimTagId?.lowercased()
        self.canAsk = canAsk
        self.coverURL = coverURL
    }

    enum CodingKeys: String, CodingKey {
        case id, title, date, area, stops
        case ownerName = "owner_name", taggedNew = "tagged_new", onLore = "on_lore"
        case claimTagId = "claim_tag_id", canAsk = "can_ask", coverURL = "cover_url"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        title = InviteNightPreview.capped(whoSpaced(try c.decodeIfPresent(String.self, forKey: .title) ?? ""))
        date = try c.decodeIfPresent(String.self, forKey: .date).map { String($0.prefix(10)) } ?? ""
        let a = try c.decodeIfPresent(String.self, forKey: .area).map(whoSpaced) ?? ""
        area = a.isEmpty ? nil : a
        let owner = clipFirstName(try c.decodeIfPresent(String.self, forKey: .ownerName) ?? "")
        ownerName = owner
        stops = try c.decodeIfPresent([Stop].self, forKey: .stops) ?? []
        taggedNew = Array((try c.decodeIfPresent([TaggedName].self, forKey: .taggedNew) ?? [])
            .filter { !$0.name.isEmpty }.prefix(ClipRules.maxRows))
        onLore = (try c.decodeIfPresent([String].self, forKey: .onLore) ?? [])
            .map(clipFirstName).filter { !$0.isEmpty }
        claimTagId = try c.decodeIfPresent(String.self, forKey: .claimTagId)?.lowercased()
        canAsk = try c.decodeIfPresent(Bool.self, forKey: .canAsk) ?? false
        let raw = try c.decodeIfPresent(String.self, forKey: .coverURL) ?? ""
        coverURL = URL(string: raw).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
    }

    /// The `clip-night` answer: `{"night": {...}}`, or `{"night": null}` for a link that opens nothing.
    public static func decodeAnswer(_ data: Data) throws -> ClipNight? {
        struct Answer: Decodable { let night: ClipNight? }
        return try JSONDecoder().decode(Answer.self, from: data).night
    }

    /// The night from the link alone, while the server answers (or when it can't): no photo, no
    /// names to pick, no asks.
    public static func fromPreview(_ link: ClipLink) -> ClipNight? {
        let p = link.preview
        guard let title = p.title, let id = link.nightId ?? link.claimToken else { return nil }
        return ClipNight(id: id, title: title, date: p.date ?? "", area: nil, ownerName: p.from ?? "",
                         stops: p.stops.map { ClipNight.Stop(name: $0.name, timeMinutes: $0.timeMinutes,
                                                             latitude: $0.latitude, longitude: $0.longitude) },
                         taggedNew: [], onLore: [], claimTagId: nil, canAsk: false, coverURL: nil)
    }

    /// Where and when the sky is drawn: the last stop with a time (its coordinates, else the West
    /// Village), else the night at 11 PM.
    public var skyMoment: (date: Date, latitude: Double, longitude: Double, stopName: String?, time: Int?)? {
        let last = stops.last { $0.timeMinutes != nil } ?? stops.last
        guard let when = NightSky.moment(date: date, minutes: last?.timeMinutes) else { return nil }
        return (when, last?.latitude ?? NightSky.defaultLatitude, last?.longitude ?? NightSky.defaultLongitude,
                last?.name, last?.timeMinutes)
    }
}

// MARK: - Which one are you, and what happens

/// What the person picked on "Which one are you?".
public enum ClipChoice: Hashable {
    /// One of the names the owner tagged (a pending tag's id).
    case person(String)
    /// "Ask Noah to add you".
    case ask
}

/// What the clip asks the server for once they've signed in.
public enum ClipRequest: Equatable {
    /// Claim the spot the personal link holds: on the night at once.
    case claim(token: String)
    /// Ask the owner. Nothing about them shows until the owner adds them.
    case ask
    /// Nothing this link can do (a share link that has expired, say).
    case none
}

/// One row of "Which one are you?".
public struct ClipRow: Equatable, Identifiable {
    public let choice: ClipChoice
    public let title: String
    public let detail: String
    /// The face's letter, or nil for the ask row's plus.
    public let initial: String?

    public var id: String {
        switch choice {
        case let .person(tag): return "p:" + tag
        case .ask: return "ask"
        }
    }
}

public enum ClipRules {
    /// At most this many tagged names on "Which one are you?".
    public static let maxRows = 6

    /// The rows: the names the owner tagged who aren't on Lore (the one this personal link is for
    /// first), then "Ask Noah to add you" when the link may ask.
    public static func rows(_ night: ClipNight) -> [ClipRow] {
        let owner = night.ownerName
        var people = night.taggedNew
        if let mine = night.claimTagId, let i = people.firstIndex(where: { $0.id == mine }) {
            people.insert(people.remove(at: i), at: 0)
        }
        var rows = people.map {
            ClipRow(choice: .person($0.id), title: $0.name, detail: ClipCopy.taggedAs(owner: owner, name: $0.name),
                    initial: $0.name.first.map { String($0).uppercased() })
        }
        if night.canAsk {
            rows.append(ClipRow(choice: .ask, title: ClipCopy.askRow(owner: owner),
                                detail: ClipCopy.askRowDetail(owner: owner), initial: nil))
        }
        return rows
    }

    /// Picked before they tap anything: the person a personal link is for.
    public static func preselected(_ night: ClipNight) -> ClipChoice? {
        guard let mine = night.claimTagId, night.taggedNew.contains(where: { $0.id == mine }) else { return nil }
        return .person(mine)
    }

    /// The claim rule. Picking the name a personal link was made for claims it at once. Any other
    /// pick (a name without its link, or "Ask") is an ask, when the link may ask. The server checks
    /// the same thing again, so a changed app can't claim more.
    public static func request(for choice: ClipChoice, night: ClipNight, link: ClipLink) -> ClipRequest {
        if case let .person(tag) = choice, let token = link.claimToken, night.claimTagId == tag {
            return .claim(token: token)
        }
        return night.canAsk && (link.shareToken != nil || link.claimToken != nil) ? .ask : .none
    }

    /// The button under the rows: "Continue" for a claim, "Ask Noah" for an ask.
    public static func continueTitle(for choice: ClipChoice?, night: ClipNight, link: ClipLink) -> String {
        guard let choice else { return ClipCopy.continueTitle }
        if case .ask = request(for: choice, night: night, link: link) { return ClipCopy.askButton(owner: night.ownerName) }
        return ClipCopy.continueTitle
    }

    /// The stops to pick a favorite from: public places, each name once. Empty when the night has
    /// none, and then there is nothing to pick.
    public static func favorites(_ night: ClipNight) -> [String] {
        var seen = Set<String>()
        return night.stops.filter { !$0.isPrivatePlace && !$0.name.isEmpty }.map(\.name).filter { seen.insert($0).inserted }
    }

    /// Whether the take can be saved: the gut take is all it needs. The favorite is optional, so a
    /// take is one tap before signing in.
    public static func canSave(gut: ClipGut?) -> Bool { gut != nil }

    /// Whether opening a link loads its night: a new link always; the one already open again only
    /// while its night hasn't come from the server (it failed, or wasn't there yet).
    public static func loads(_ link: ClipLink, open current: ClipLink?, nightIsLive: Bool) -> Bool {
        link != current || !nightIsLive
    }

    /// A new account's `users` row. Only columns an insert may name (20261208050000_rls_policies.sql):
    /// the server refuses the whole row for any other, so the display name goes in after it. The
    /// server puts its own invite code over this one.
    public static func newProfile(userId: String, username: String) -> [String: String] {
        ["id": userId, "username": username, "invite_code": "CLIP" + String(UUID().uuidString.prefix(8))]
    }

    /// The name Apple gave, on one line and at most 60 letters. Nil when there isn't one.
    public static func displayName(_ name: String?) -> String? {
        let clean = whoSpaced(name ?? "")
        return clean.isEmpty ? nil : String(clean.prefix(60))
    }

    /// Who a tap on the night speaks for, with nothing asked: the person a personal link was made
    /// for, else an ask when the link may ask (from a share, every pick is an ask anyway). Nil only
    /// when the link can do neither.
    public static func startingChoice(_ night: ClipNight) -> ClipChoice? {
        preselected(night) ?? (night.canAsk ? .ask : nil)
    }

    /// "Not Sam?" on the take, for a personal link passed on to someone else. Nil for an ask.
    public static func notYouTitle(for choice: ClipChoice?, night: ClipNight) -> String? {
        guard case let .person(tag)? = choice, let who = night.taggedNew.first(where: { $0.id == tag }) else { return nil }
        return "Not \(who.name)?"
    }
}

// MARK: - The night first (`LaunchFlags.inviteIsTheNight`)

/// The clip with one button: the night, "I was there", your name and Apple, on the night, then one tap.
///
/// Who may do what is `ClipRules`' and the server's, as before. A personal link's spot is claimed as soon
/// as they've signed in (`claim_pending_night_tag`), so they're on the night even if they stop there. From
/// a share there is no "I was there": they ask (`ask_to_join_night`), and rank it if they're added.
public enum ClipInvite {
    /// What the night's one button does.
    public enum Button: Equatable {
        /// The link is this person's own: "I was there".
        case wasThere
        /// "Ask Sam to add you".
        case ask
        /// An old or used link: no button, only the app.
        case none
    }

    /// `isLive` false: only the link's own preview so far, so the kind of link says which it will be.
    public static func button(_ night: ClipNight, link: ClipLink, isLive: Bool) -> Button {
        guard isLive else { return link.kind == .added ? .wasThere : .ask }
        if ClipRules.preselected(night) != nil, link.claimToken != nil { return .wasThere }
        return night.canAsk ? .ask : .none
    }

    /// What comes after signing in.
    public enum Next: Equatable {
        /// On the night: "How was the night?"
        case rank
        /// Asked: that's all until the owner adds them.
        case asked
        /// One line, and back to the button.
        case failed(String)
    }

    /// What a claim or an ask left them with. An answer nobody knows is a no.
    public static func next(_ result: ClipTakeResult) -> Next {
        switch result {
        case .claimed, .onNight: return .rank
        case .asked: return .asked
        case .own, .expired, .invalid: return .failed(result.failure ?? ClipCopy.unavailable)
        }
    }

    /// The status in a `claim_pending_night_tag` or `ask_to_join_night` answer: rows with a `status`.
    public static func status(_ data: Data) -> ClipTakeResult {
        struct Row: Decodable { let status: String? }
        let rows = (try? JSONDecoder().decode([Row].self, from: data))
            ?? (try? JSONDecoder().decode(Row.self, from: data)).map { [$0] } ?? []
        return rows.first?.status.flatMap(ClipTakeResult.init(rawValue:)) ?? .invalid
    }

    /// The name already in the box: the one the owner added them by. Empty for an ask.
    public static func startingName(_ choice: ClipChoice?, night: ClipNight) -> String {
        guard case let .person(tag)? = choice else { return "" }
        return night.taggedNew.first { $0.id == tag }?.name ?? ""
    }

    /// Who a new account is: what they typed, else Apple's name.
    public static func accountName(typed: String, given: String?, family: String?) -> String? {
        ClipRules.displayName(typed) ?? ClipRules.displayName([given, family].compactMap { $0 }.joined(separator: " "))
    }

    // MARK: The words

    public static let wasThere = NightAskRules.wasThere
    public static func addedTitle(owner: String) -> String { ClipCopy.addedTitle(owner: owner) }
    public static func sharedTitle(owner: String) -> String {
        owner.isEmpty ? "A night shared with you" : "\(owner) shared this night"
    }
    public static let nameTitle = "What do your friends call you?"
    public static func nameNote(owner: String) -> String {
        "that's the name \(owner.isEmpty ? "your friend" : owner) added. tap to change it"
    }
    public static let namePlaceholder = "Your name"
    public static let rankTitle = RankFunCopy.nightGutQuestion
    public static let rankNote = "one tap"
    /// "Loved it", "Good", "Meh", as in the app.
    public static func gutTitle(_ gut: ClipGut) -> String { RankFunCopy.spotBand(gut.bucket) }
    public static let endTitle = "You're on the night."
    /// "With Sam and Ava. See their photos, and add yours, in Lore." Only people who may be named.
    public static func endDetail(owner: String, onLore: [String], hasPhotos: Bool) -> String {
        var seen = Set<String>()
        let names = ([owner] + onLore).map(clipFirstName).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        let with = names.isEmpty ? "" : "With \(sharedNightNameList(Array(names.prefix(3)))). "
        return with + (hasPhotos ? "See their photos, and add yours, in Lore." : "Add your photos in Lore.")
    }
    public static func askedDetail(owner: String) -> String {
        "If \(owner.isEmpty ? "they add" : owner + " adds") you, the night is yours to rank."
    }
}

/// A gut take: one tap, ranked properly later in the app.
public enum ClipGut: String, CaseIterable, Equatable, Codable {
    case loved, fine, meh

    public var bucket: Bucket {
        switch self {
        case .loved: return .loved
        case .fine: return .fine
        case .meh: return .meh
        }
    }

    public var title: String {
        switch self {
        case .loved: return "Loved"
        case .fine: return "Fine"
        case .meh: return "Meh"
        }
    }

    public var detail: String {
        switch self {
        case .loved: return "top of the night"
        case .fine: return "it was fine"
        case .meh: return "not great"
        }
    }
}

/// What `clip_add_take` answers.
public enum ClipTakeResult: String, Equatable {
    /// Claimed their spot: the take is on the night.
    case claimed
    /// Already on the night (tagged on Lore, or claimed before): the take is on the night.
    case onNight = "on_night"
    /// Asked the owner: the take stays theirs alone until the owner adds them.
    case asked
    /// It's their own night.
    case own
    /// The link is too old.
    case expired
    /// Anything else: an unknown or used link, a block either way, a private or deleted night.
    case invalid

    public static func parse(_ data: Data) -> ClipTakeResult {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if let s = try? JSONDecoder().decode(String.self, from: data) { return ClipTakeResult(rawValue: s) ?? .invalid }
        return ClipTakeResult(rawValue: text) ?? .invalid
    }

    /// The take is on the night now, so the full app can open on it.
    public var isOnNight: Bool { self == .claimed || self == .onNight }

    /// The last screen: "Your take is in." or "Asked Noah.".
    public var endsAsAsk: Bool { self == .asked }

    /// One plain line for a result that ends nowhere, or nil.
    public var failure: String? {
        switch self {
        case .claimed, .onNight, .asked: return nil
        case .own: return "This is your own night. Open it in Lore."
        case .expired: return "This link is too old. Ask your friend for a fresh one."
        case .invalid: return ClipCopy.unavailable
        }
    }
}

// MARK: - The words

/// Every line the clip shows, from the mockup. The owner is named where the mockup says "he": the
/// clip can't know anyone's pronouns.
public enum ClipCopy {
    public static let unavailable = "This night isn't available. Ask your friend to tell you about it."
    /// The night couldn't be asked for (no connection), with `tryAgain` under it.
    public static let loadFailed = "Couldn't reach Lore. Check your connection and try again."
    public static let tryAgain = "Try again"
    /// Brings up the system's "Get the full app", from a night that isn't available or a plain invite.
    public static let getApp = "Get Lore"

    // A plain invite: no night in it.
    public static func inviteTitle(from username: String?) -> String {
        username.map { "@\($0) invited you to Lore" } ?? "You're invited to Lore"
    }
    public static let inviteDetail = "Log and rank your nights out, and see your friends' too."

    // The night.
    public static func addedTitle(owner: String) -> String {
        owner.isEmpty ? "You were added to this night" : "\(owner) added you to this night"
    }
    public static let addedDetail = "say how it was · no app needed"
    public static let sharedTitle = "Were you here?"
    public static func sharedDetail(owner: String) -> String {
        owner.isEmpty ? "shared with you" : "\(owner.lowercased()) shared this night"
    }
    /// Over the three gut buttons on the night: one tap is the take.
    public static func takePrompt(_ kind: ClipLink.Kind) -> String {
        kind == .added ? "How was it?" : "I was there. It was…"
    }
    public static let stopsLabel = "stops"

    // Which one are you?
    public static let whichTitle = "Which one are you?"
    public static func whichDetail(owner: String, canAsk: Bool) -> String {
        let who = owner.isEmpty ? "Your friend" : owner
        return canAsk ? "\(who) tagged these people. Not on the list? Ask \(owner.isEmpty ? "them" : owner) to add you."
            : "\(who) tagged these people."
    }
    public static func taggedAs(owner: String, name: String) -> String {
        owner.isEmpty ? "tagged as \(name.lowercased())" : "\(owner.lowercased()) tagged you as \(name.lowercased())"
    }
    public static func askRow(owner: String) -> String {
        owner.isEmpty ? "Ask to be added" : "Ask \(owner) to add you"
    }
    public static func askRowDetail(owner: String) -> String {
        "nothing shows until \(owner.isEmpty ? "they add" : owner.lowercased() + " adds") you"
    }
    public static func askButton(owner: String) -> String { owner.isEmpty ? "Ask" : "Ask \(owner)" }
    public static let continueTitle = "Continue"
    /// "Ava's already on Lore and adds theirs in the app." Nil with nobody.
    public static func onLoreLine(_ names: [String]) -> String? {
        let first = names.map(clipFirstName).filter { !$0.isEmpty }
        guard !first.isEmpty else { return nil }
        if first.count == 1 { return "\(first[0])'s already on Lore and adds theirs in the app." }
        return "\(sharedNightNameList(first)) are already on Lore and add theirs in the app."
    }

    // Your take.
    public static let takeTop = "your take"
    public static let takeTitle = "How was it?"
    public static let takeDetail = "Your gut, in one tap. Rank it properly later if you like."
    public static let favoriteLabel = "favorite stop"
    public static let favoriteHint = "optional"
    public static let claimNote = "saves your take · it moves to Lore if you get the app"
    public static func askNote(owner: String) -> String {
        "your take stays private until \(owner.isEmpty ? "they add" : owner.lowercased() + " adds") you"
    }
    /// Under Continue with Apple, which can make an account: what the app's sign-up says (LoginView).
    /// Markdown, for its two links.
    public static let terms = "By continuing, you agree to the [Terms](https://loreapplication.github.io/Lore/terms.html) "
        + "and [Privacy Policy](https://loreapplication.github.io/Lore/privacy.html). "
        + "Lore has no tolerance for objectionable content or abusive\u{00A0}users."

    // The end.
    public static let doneTitle = "Your take is in."
    /// "See how yours compares with Noah's and Ava's in Lore.", as plain text and the names to bold.
    public static func doneDetail(owner: String, onLore: [String]) -> (text: String, bold: [String]) {
        let names = ([owner] + onLore).map(clipFirstName).filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0.lowercased()).inserted }.prefix(3).map { $0 + "'s" }
        guard !unique.isEmpty else { return ("See how yours compares in Lore.", []) }
        return ("See how yours compares with \(sharedNightNameList(Array(unique))) in Lore.", Array(unique))
    }
    public static func doneCardLine(date: String) -> String { "your take · " + ClipDates.short(date).lowercased() }
    public static let compareLine = "Their scores show once you open Lore."
    public static func askedTitle(owner: String) -> String { owner.isEmpty ? "Asked." : "Asked \(owner)." }
    /// A privacy reassurance (CopyLintTests allows it): nothing about them shows until they're added.
    public static let askedTail = "Until then it's only yours."
    public static func askedDetail(owner: String) -> String {
        let who = owner.isEmpty ? "they add" : owner + " adds"
        return "If \(who) you, your take goes on the night. " + askedTail
    }
    public static let askedCardLine = "your take · only you can see it"
    public static func favoriteLine(_ stop: String) -> String { "favorite stop " + stop }
    public static let getAppTitle = "Lore"
    public static let getAppDetail = "Log and rank your nights out"
}

// MARK: - Dates and times, as the mockup writes them

public enum ClipDates {
    static func parts(_ ymd: String) -> DateComponents? {
        guard let d = NightSky.ymd(ymd) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = cal.date(from: DateComponents(year: d.y, month: d.m, day: d.d)) else { return nil }
        return cal.dateComponents([.weekday, .month, .day], from: date)
    }

    static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "Sat, Dec 19", or "" for a date it can't read.
    public static func short(_ ymd: String) -> String {
        guard let c = parts(ymd), let w = c.weekday, let m = c.month, let d = c.day else { return "" }
        return "\(weekdays[w - 1]), \(months[m - 1]) \(d)"
    }

    /// "Sat, Dec 19 · 3 stops" (the night) or "sat, dec 19 · 3 stops" (the take's header).
    public static func nightLine(_ ymd: String, stops: Int) -> String {
        let count = stops == 1 ? "1 stop" : "\(stops) stops"
        let day = short(ymd)
        return day.isEmpty ? count : "\(day) · \(count)"
    }

    /// "9:10 PM", "1:20 AM", "12:05 AM".
    public static func clock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        let h = m / 60, mm = m % 60
        let h12 = h % 12 == 0 ? 12 : h % 12
        return "\(h12):" + String(format: "%02d", mm) + (h < 12 ? " AM" : " PM")
    }
}

// MARK: - The hand-off to the full app

/// The clip's session, left in the App Group container the clip and the app share, so whoever gets
/// the full app is already signed in and their take is there. Read once by the app at launch when it
/// has no session of its own, then deleted. Kept for `lifetime` at most.
public struct ClipHandoff: Codable, Equatable {
    public static let appGroup = "group.com.noahbutler.LoreApp"
    public static let fileName = "clip-handoff.json"
    public static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    public let accessToken: String
    public let refreshToken: String
    public let userId: String
    public let username: String
    public let savedAt: Date
    /// The night their take is on, so the full app ends its first run there. Nil for an ask (it isn't
    /// their night until the owner adds them), and in a hand-off from before this was kept.
    public let nightId: String?
    /// "I was there" was said in the clip, so the app doesn't ask it again. Missing in an older hand-off.
    public var saidThere: Bool? = nil
    /// "How was the night?", if they answered it there: the app puts the night in their lore with it.
    public var gut: ClipGut? = nil

    public init(accessToken: String, refreshToken: String, userId: String, username: String, savedAt: Date,
                nightId: String? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.userId = userId
        self.username = username
        self.savedAt = savedAt
        self.nightId = nightId
    }

    public func isFresh(now: Date) -> Bool {
        now.timeIntervalSince(savedAt) < Self.lifetime && savedAt.timeIntervalSince(now) < 300
            && !refreshToken.isEmpty && !userId.isEmpty && !username.isEmpty
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return try e.encode(self)
    }

    /// The hand-off in `data`, when it's whole and fresh; nil otherwise.
    public static func decode(_ data: Data, now: Date) -> ClipHandoff? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        guard let h = try? d.decode(ClipHandoff.self, from: data), h.isFresh(now: now) else { return nil }
        return h
    }
}

// MARK: - A username for a new account made in the clip

public enum ClipUsername {
    /// "sam_park" from Apple's name, else "lore": lowercase letters, digits and underscores,
    /// 3 to 20 of them. A number is added when it's taken (`candidates`).
    public static func base(givenName: String?, familyName: String?) -> String {
        let raw = [givenName, familyName].compactMap { $0 }.joined(separator: " ")
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var lastUnderscore = false
        for ch in folded.unicodeScalars {
            if (97...122).contains(ch.value) || (48...57).contains(ch.value) {
                out.unicodeScalars.append(ch)
                lastUnderscore = false
            } else if !out.isEmpty, !lastUnderscore {
                out.append("_")
                lastUnderscore = true
            }
        }
        while out.hasSuffix("_") { out.removeLast() }
        out = String(out.prefix(16))
        while out.hasSuffix("_") { out.removeLast() }
        return out.count >= 3 ? out : "lore"
    }

    /// The names to try, in order: the base, then the base with two to four digits from `seed`.
    public static func candidates(base: String, seed: UInt64, count: Int = 5) -> [String] {
        var out = [base]
        var x = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
        for i in 0..<max(0, count - 1) {
            x ^= x << 13
            x ^= x >> 7
            x ^= x << 17
            let digits = i < 2 ? 100 : 10_000
            out.append(base + String(Int(x % UInt64(digits - digits / 10)) + digits / 10))
        }
        return out
    }
}

/// "Sam" for "Sam Park"; the whole name when it has no space. (PR #357 has the same helper as
/// `inviteFirstName`; this one keeps its own name so the two can merge in either order.)
func clipFirstName(_ name: String) -> String {
    let spaced = whoSpaced(name)
    return spaced.split(separator: " ").first.map(String.init) ?? spaced
}

// MARK: - A balanced title (CSS `text-wrap: balance`)

/// The night's name on the night block wraps the way the mockup's does: in as few lines as fit, and
/// as even as they can be ("WV Holiday / Bar Crawl", not "WV Holiday Bar / Crawl").
public enum BalancedLines {
    /// The lines for `text` in `maxWidth`, where `width` measures a piece of text. Words longer than
    /// the width get a line of their own.
    public static func lines(_ text: String, maxWidth: Double, width: (String) -> Double) -> [String] {
        let words = text.split(separator: " ").map(String.init)
        guard words.count > 1, maxWidth > 0 else { return words.isEmpty ? [] : [words.joined(separator: " ")] }
        let fewest = greedy(words, maxWidth, width).count
        guard fewest > 1 else { return [words.joined(separator: " ")] }
        // The narrowest width that still takes no more lines.
        var low = 0.0, high = maxWidth
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if greedy(words, mid, width).count <= fewest { high = mid } else { low = mid }
        }
        return greedy(words, high, width)
    }

    static func greedy(_ words: [String], _ maxWidth: Double, _ width: (String) -> Double) -> [String] {
        var lines: [String] = []
        var line = ""
        for w in words {
            let next = line.isEmpty ? w : line + " " + w
            if line.isEmpty || width(next) <= maxWidth {
                line = next
            } else {
                lines.append(line)
                line = w
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }
}

// MARK: - Apple's name

/// The name Sign in with Apple gave the clip, kept until the profile is made. Apple gives it only
/// the first time someone continues, so a try that failed after it (no signal, say) made the next
/// one's account with no name.
public struct ClipAppleName {
    static let key = "lore.clip.appleName"
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Apple's name when it gave one (kept from now on), else the kept one.
    public func name(given: String?, family: String?) -> (given: String?, family: String?) {
        if [given, family].contains(where: { !($0 ?? "").isEmpty }) {
            defaults.set([given ?? "", family ?? ""], forKey: Self.key)
            return (given, family)
        }
        guard let kept = defaults.stringArray(forKey: Self.key), kept.count == 2 else { return (given, family) }
        return (kept[0].isEmpty ? nil : kept[0], kept[1].isEmpty ? nil : kept[1])
    }

    public func forget() { defaults.removeObject(forKey: Self.key) }
}
