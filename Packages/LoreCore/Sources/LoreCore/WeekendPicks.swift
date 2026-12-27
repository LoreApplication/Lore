import Foundation

// MARK: - Who'd you go out with last weekend?
//
// Sign-up asks, and the answer has one use: the feed offers to build that weekend's night with those
// people, and they're already on it at "Who was there?". Nothing is sent to anyone. It's kept on the
// phone, per account, for a week at most.

/// The people picked, and the weekend they were picked for.
public struct WeekendPicks: Codable, Equatable, Sendable {
    public struct Person: Codable, Equatable, Sendable {
        /// As your contacts call them.
        public let name: String
        /// Their Lore account, or nil when they're not on Lore.
        public let userId: String?
        public let username: String?
        /// The name their account shows, never your contact card's.
        public let displayName: String?
        public let avatarUrl: String?
        /// The contact card's id, to find a number if you choose to send the night. The number itself
        /// isn't kept here.
        public let contactId: String?

        public init(name: String, userId: String? = nil, username: String? = nil, displayName: String? = nil,
                    avatarUrl: String? = nil, contactId: String? = nil) {
            self.name = name
            self.userId = userId
            self.username = username
            self.displayName = displayName
            self.avatarUrl = avatarUrl
            self.contactId = contactId
        }

        /// The account to put on the night, or nil for a name.
        public var friend: SBFriend? {
            guard let userId, let username else { return nil }
            return SBFriend(id: userId, username: username, displayName: displayName, avatarUrl: avatarUrl)
        }
    }

    public let people: [Person]
    /// The weekend's nights that had happened, "yyyy-MM-dd", Friday first.
    public let nights: [String]
    public let pickedOn: String

    /// Kept this long, then forgotten.
    public static let daysKept = 7

    /// Nil with nobody picked.
    public init?(people: [Person], now: Date, calendar: Calendar) {
        let nights = Self.lastWeekend(now: now, calendar: calendar)
        guard !people.isEmpty, !nights.isEmpty else { return nil }
        self.people = people
        self.nights = nights
        pickedOn = morningPromptDay(now: now, calendar: calendar)
    }

    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.weekendPicks.\(id.lowercased())"
    }

    /// The latest weekend whose Saturday night is over: Friday, Saturday and, once it's over too,
    /// Sunday. On a Sunday that's this weekend; on a Saturday, the one before.
    public static func lastWeekend(now: Date, calendar: Calendar) -> [String] {
        let utc = TimeZone(identifier: "UTC") ?? .current
        let days = storedDayCalendar(timeZone: utc)
        // Before 7 AM the night it is now is still yesterday's.
        let tonight = morningPromptDay(now: now, calendar: calendar)
        guard let today = storedDayDate(tonight, timeZone: utc) else { return [] }
        // Sunday is 1: one day back to Saturday, up to seven on a Saturday.
        let back = days.component(.weekday, from: today)
        return [back + 1, back, back - 1].compactMap { count in
            days.date(byAdding: .day, value: -count, to: today).map { storedDayString($0, timeZone: utc) }
        }.filter { $0 < tonight }
    }

    public func isCurrent(now: Date, calendar: Calendar) -> Bool {
        let today = morningPromptDay(now: now, calendar: calendar)
        return FirstSteps.days(from: pickedOn, to: today).map { (0..<Self.daysKept).contains($0) } ?? false
    }

    /// The nights there are still to build.
    public func openNights(logged: Set<String>) -> [String] { nights.filter { !logged.contains($0) } }

    /// The night to open: the one with the most going-out photos, else Saturday, else the first.
    /// `photos` counts them by night, and is empty when Lore can't read photos.
    public static func nightToBuild(_ open: [String], photos: [String: Int]) -> String? {
        let utc = TimeZone(identifier: "UTC") ?? .current
        let days = storedDayCalendar(timeZone: utc)
        let saturday = open.first { night in
            storedDayDate(night, timeZone: utc).map { days.component(.weekday, from: $0) == 7 } ?? false
        }
        let usual = saturday ?? open.first
        let most = open.map { photos[$0] ?? 0 }.max() ?? 0
        guard most > 0, let usual else { return usual }
        return photos[usual] == most ? usual : open.first { photos[$0] == most }
    }

    /// Everyone picked, put on a night with whoever is on it already. Nobody twice, and nobody blocked.
    public func adding(to night: WhoPeople, blockedIds: Set<String> = []) -> WhoPeople {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        var out = night
        for person in people {
            if let friend = person.friend {
                if !blocked.contains(friend.id.lowercased()) { out.tag(friend) }
            } else {
                out.addPending(person.name)
            }
        }
        return out
    }

    /// "Sam and Ava", by first name.
    public var firstNames: String {
        joinedPersonNames(people.map { String($0.name.split(separator: " ").first ?? Substring($0.name)) })
    }
}
