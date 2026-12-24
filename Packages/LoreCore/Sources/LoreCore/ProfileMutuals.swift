import Foundation

// Profile v2 on someone else's profile (mockups 6A, 6B, 8A, 8B, 8C, Dec 17):
//
// - "You and Ben both go out with Jake and Sam": one line under the bio, two small faces, then
//   "and 2 others". From `profile_mutuals` (ProfileReads.swift). Hidden when there's nobody in
//   common. A tap lists them; each opens their profile.
// - "38 nights · Top 3% in NYC": their Top % (`friend_city_rank`) sits quietly in the nights line,
//   the same as yours. Turned off, too few nights and below the top half all look the same: the
//   line just ends.
//
// The server applies every privacy rule. These only pick the words.

// MARK: - Mutuals (6A, 6B)

extension MutualPerson {
    /// "Jake" from "Jake Moreno"; the username when there's no display name.
    public var firstName: String {
        let shown = shownName.isEmpty ? "Someone" : shownName
        return shown.split(separator: " ").first.map(String.init) ?? shown
    }

    /// The letter on their face when there's no photo.
    public var initial: String {
        String((username.isEmpty ? firstName : username).prefix(1)).uppercased()
    }
}

/// A piece of the mutuals line: plain words, or a name (drawn in bold, in the text color).
public struct MutualsLinePart: Equatable, Sendable {
    public let text: String
    public let isName: Bool

    public init(_ text: String, isName: Bool = false) {
        self.text = text
        self.isName = isName
    }
}

public enum ProfileMutualsCopy {
    /// How many faces and names the line shows before "and 2 others".
    public static let namedLimit = 2

    /// How many people the app asks `profile_mutuals` for: the most it gives, so the sheet can
    /// list them all in the usual case.
    public static let fetchLimit = 10

    /// "You and Ben both go out with Jake and Sam", in parts. Two names at most, then "and 1
    /// other" / "and 3 others", counting everyone who qualifies (`total`), not only the people
    /// sent. Nil when there's nobody in common: the line hides.
    public static func line(friendFirstName: String, mutuals: ProfileMutuals) -> [MutualsLinePart]? {
        guard !mutuals.people.isEmpty else { return nil }
        let names = mutuals.people.prefix(namedLimit).map(\.firstName)
        let others = max(0, mutuals.total - names.count)
        var parts = [MutualsLinePart("You and \(friendFirstName) both go out with ")]
        switch (names.count, others) {
        case (1, 0):
            parts.append(MutualsLinePart(names[0], isName: true))
        case (1, _):
            parts += [MutualsLinePart(names[0], isName: true), MutualsLinePart(othersText(others))]
        case (_, 0):
            parts += [MutualsLinePart(names[0], isName: true), MutualsLinePart(" and "),
                      MutualsLinePart(names[1], isName: true)]
        default:
            parts += [MutualsLinePart(names[0], isName: true), MutualsLinePart(", "),
                      MutualsLinePart(names[1], isName: true), MutualsLinePart(othersText(others))]
        }
        return parts
    }

    private static func othersText(_ others: Int) -> String {
        others == 1 ? " and 1 other" : " and \(others) others"
    }

    /// The whole line as one string (VoiceOver reads this).
    public static func lineText(friendFirstName: String, mutuals: ProfileMutuals) -> String? {
        line(friendFirstName: friendFirstName, mutuals: mutuals)?.map(\.text).joined()
    }

    /// The sheet's heading: "You and Ben both go out with".
    public static func sheetTitle(friendFirstName: String) -> String {
        "You and \(friendFirstName) both go out with"
    }

    /// Under each name in the sheet: "In your circle and Ben's".
    public static func rowSubtitle(friendFirstName: String) -> String {
        "In your circle and \(friendFirstName)\u{2019}s"
    }

    /// Under the list when more people qualify than the server sent: "And 3 more".
    public static func moreLine(_ mutuals: ProfileMutuals) -> String? {
        let more = mutuals.total - mutuals.people.count
        return more > 0 ? "And \(more) more" : nil
    }

    /// Under the list.
    public static let sheetFootnote =
        "From the people in both your circles. Private accounts aren\u{2019}t listed. Tap a name to open their profile."
}

// MARK: - Top % on a friend (8A, 8B, 8C)

/// What a friend's nights line shows after a `friend_city_rank` load: their tier, or nothing.
/// A failed call is nothing too, so "turned off", "too few nights", "below the top half" and "no
/// answer" all look the same: the line just ends.
public func friendCityRankShown(_ fetch: CityRankFetch) -> CityRankBucket? {
    switch fetch {
    case .answered(let bucket): return bucket
    case .failed: return nil
    }
}

public enum FriendCityRankCopy {
    /// The sheet's heading: "Top 3% in NYC".
    public static func title(_ bucket: CityRankBucket, city: String = "NYC") -> String {
        cityRankLine(bucket, city: city)
    }

    /// In their terms, never yours: "Ben has logged more nights out in NYC than most people on Lore."
    public static func headline(firstName: String, city: String = "NYC") -> String {
        "\(firstName) has logged more nights out in \(city) than most people on Lore."
    }

    /// The fine print: a rough band, not a ranking, and anyone can turn theirs off.
    public static let explainer =
        "Counted from public nights in the five boroughs. It\u{2019}s a rough band, not a ranking: no one sees a position or a list, and it only shows for the top half. Anyone can turn theirs off in Settings, under Anonymous trends."

    /// VoiceOver for the tappable part of the nights line: "Top 3 percent in NYC".
    public static func accessibilityLabel(_ bucket: CityRankBucket, city: String = "NYC") -> String {
        "Top \(bucket.rawValue) percent in \(city)"
    }

    public static let accessibilityHint = "What this means"

    public static let done = "Got it"
}
