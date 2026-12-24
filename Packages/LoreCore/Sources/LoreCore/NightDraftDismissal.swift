import Foundation

// "Not a night out" on a drafted night stays said (#370). Tapping + after it offered the same
// night from the same photos again: nothing remembered the answer. Now each answer is kept on
// this phone for the night it was about (2 PM to 7 AM, `NightDraftRules.photoWindow`) with the
// photos that night had then. The draft never comes back for that night, on "+", "Log last
// night", the morning debrief or New night out's own photo fill, unless new photos turn up in
// that window: at least `NightDraftDismissals.newPhotosToOfferAgain` that weren't there before.
//
// Pure logic. The app keeps it in UserDefaults (`NightDraftDismissalStore`).

/// One "Not a night out": the night, and every photo in its window when it was said.
public struct NightDraftDismissal: Codable, Equatable, Sendable {
    /// The night (yyyy-MM-dd, the evening).
    public let nightDate: String
    /// The library ids (PHAsset `localIdentifier`) of the window's photos then, sorted.
    public let photoIds: [String]
    public let dismissedAt: Date

    public init(nightDate: String, photoIds: [String], dismissedAt: Date) {
        self.nightDate = nightDate
        self.photoIds = Array(Set(photoIds)).sorted()
        self.dismissedAt = dismissedAt
    }
}

/// Every night this phone was told wasn't a night out.
public struct NightDraftDismissals: Codable, Equatable, Sendable {
    /// New photos in the window that bring a dismissed night back: as many as make a stop from
    /// photos alone (`NightDraftRules.minPhotosForPhotoStop`). One stray photo isn't a night.
    public static let newPhotosToOfferAgain = NightDraftRules.minPhotosForPhotoStop
    /// Answers older than this are dropped: a draft is only ever offered the morning after.
    public static let keptFor: TimeInterval = 45 * 24 * 60 * 60

    public private(set) var byNight: [String: NightDraftDismissal]

    public init(byNight: [String: NightDraftDismissal] = [:]) {
        self.byNight = byNight
    }

    /// "Not a night out" for `nightDate`, with the window's photos now. Saying it again (after
    /// new photos brought the night back) keeps every photo seen so far.
    public mutating func dismiss(nightDate: String, photoIds: [String], at now: Date) {
        let before = byNight[nightDate]?.photoIds ?? []
        byNight[nightDate] = NightDraftDismissal(nightDate: nightDate, photoIds: before + photoIds, dismissedAt: now)
        prune(now: now)
    }

    /// Photos in the window now that weren't there when it was dismissed.
    public func newPhotoCount(nightDate: String, photoIds: [String]) -> Int {
        guard let d = byNight[nightDate] else { return Set(photoIds).count }
        return Set(photoIds).subtracting(d.photoIds).count
    }

    /// True when `nightDate` was dismissed and its photos haven't changed meaningfully since:
    /// fewer than `newPhotosToOfferAgain` new ones. Photos deleted since don't bring it back.
    public func isDismissed(nightDate: String, photoIds: [String]) -> Bool {
        guard byNight[nightDate] != nil else { return false }
        return newPhotoCount(nightDate: nightDate, photoIds: photoIds) < Self.newPhotosToOfferAgain
    }

    /// Drops answers older than `keptFor`.
    public mutating func prune(now: Date) {
        byNight = byNight.filter { now.timeIntervalSince($0.value.dismissedAt) < Self.keptFor }
    }

    /// As kept on the phone. Nil only if it can't be encoded.
    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    /// What the phone kept, or none for anything unreadable.
    public static func decoded(_ data: Data?) -> NightDraftDismissals {
        guard let data, let value = try? JSONDecoder().decode(NightDraftDismissals.self, from: data) else {
            return NightDraftDismissals()
        }
        return value
    }
}
