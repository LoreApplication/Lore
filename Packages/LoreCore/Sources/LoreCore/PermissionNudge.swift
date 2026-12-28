import Foundation

// MARK: - One small row, only when a missing permission is what's holding the screen back
//
// Noah, Dec 23 2026: after onboarding, ask again "only when absolutely necessary, when it's
// completely relevant, for all cases". This is the one rule for photos, location, motion and
// notifications: what a screen could use (`PermissionNudgeMoment`), what iOS says
// (`PermissionNudgeAnswers`) and what was already answered (`PermissionNudgeLog`) go in, and one
// row or nothing comes out. The app draws every one with `PermissionNudgeRow`.
// (Contacts has its own place, on "Who was there?".)

public enum NudgePermission: String, Codable, CaseIterable, Sendable {
    case photos, location, motion, notifications
}

/// Location, as noticing a night's stops needs it: only Always tells Lore about them while it's closed.
public enum NudgeLocationAccess: Equatable, Sendable {
    case notAsked
    /// iOS offers Always once per install. `canAskAlways` is false once it has.
    case whileUsing(canAskAlways: Bool)
    case always
    case denied

    /// Lore can read location at all.
    public var isOn: Bool {
        switch self {
        case .always, .whileUsing: return true
        case .notAsked, .denied: return false
        }
    }
}

/// What iOS says now. A screen fills in the ones it could use; the rest stay allowed.
public struct PermissionNudgeAnswers: Equatable, Sendable {
    public var photos: PermissionAnswer
    public var location: NudgeLocationAccess
    /// `.allowed` on a phone that doesn't keep motion, so nothing is asked there.
    public var motion: PermissionAnswer
    public var notifications: PermissionAnswer

    public init(photos: PermissionAnswer = .allowed, location: NudgeLocationAccess = .always,
                motion: PermissionAnswer = .allowed, notifications: PermissionAnswer = .allowed) {
        self.photos = photos
        self.location = location
        self.motion = motion
        self.notifications = notifications
    }

    /// Nothing more to ask for.
    public func allows(_ permission: NudgePermission) -> Bool {
        switch permission {
        case .photos: return photos.isYes
        // Kept at While Using when iOS offered Always: that's an answer, not a missing permission.
        case .location: return location == .always || location == .whileUsing(canAskAlways: false)
        case .motion: return motion.isYes
        case .notifications: return notifications.isYes
        }
    }

    /// iOS would still show its own prompt. Otherwise only Settings can change it.
    public func asksIOS(_ permission: NudgePermission) -> Bool {
        switch permission {
        case .photos: return photos == .notAsked
        case .location: return location == .notAsked || location == .whileUsing(canAskAlways: true)
        case .motion: return motion == .notAsked
        case .notifications: return notifications == .notAsked
        }
    }
}

/// The screen in front of someone, and what it was missing.
public enum PermissionNudgeMoment: Equatable, Sendable {
    /// New night out on `date` with no stops, once its photos (if Lore can read them) had nothing.
    case emptyNight(date: String)
    /// The morning draft. `hasStops`: there is one to look at. `unsureVisit`: it asks "Were you
    /// here?" about a stop that came from where the phone was, which may have been the ride there.
    case morningDraft(hasStops: Bool, unsureVisit: Bool)
    /// People on Lore were just added to a night, by first name.
    case addedPeople([String])

    /// Moments that are the same one to the person: closing the row on the morning draft and
    /// opening New night out is still logging that night.
    public enum Place: String, Codable, Sendable { case night, people }
    public var place: Place {
        switch self {
        case .emptyNight, .morningDraft: return .night
        case .addedPeople: return .people
        }
    }
}

/// What was answered on the rows, and when onboarding ended. Kept per account on the phone.
public struct PermissionNudgeLog: Codable, Equatable, Sendable {
    struct Act: Codable, Equatable, Sendable {
        let permission: NudgePermission
        let place: PermissionNudgeMoment.Place
        let at: Date
        /// The X. Otherwise the row's button put up iOS's prompt.
        let closed: Bool
    }

    var acts: [Act] = []
    var onboardedAt: Date?
    /// When a row was last on a screen, answered or not.
    var shownAt: Date?
    /// When the one page about Always came up (`PermissionNudgeRule.offersAlways`).
    var alwaysOfferedAt: Date?

    public init() {}

    /// A row is on screen.
    public mutating func show(at now: Date) { shownAt = now }

    /// The page about Always is up. That's the once, however it ends.
    public mutating func offerAlways(at now: Date) { alwaysOfferedAt = now }

    /// That page's button put up iOS's prompt. It counts for location's row like the row's own.
    public mutating func answerAlways(at now: Date) {
        acts.append(Act(permission: .location, place: .night, at: now, closed: false))
    }

    /// The X on the row.
    public mutating func close(_ permission: NudgePermission, in moment: PermissionNudgeMoment, at now: Date) {
        acts.append(Act(permission: permission, place: moment.place, at: now, closed: true))
    }

    /// The row put up iOS's own prompt. A no there is as good as the X.
    public mutating func ask(_ permission: NudgePermission, in moment: PermissionNudgeMoment, at now: Date) {
        acts.append(Act(permission: permission, place: moment.place, at: now, closed: false))
    }

    /// Onboarding just asked for everything.
    public mutating func finishOnboarding(at now: Date) { onboardedAt = now }
}

/// The row: what they'd get, in plain words, and a button.
public struct PermissionNudge: Equatable, Sendable {
    public let permission: NudgePermission
    /// True: the button puts up iOS's prompt. False: it opens Lore's page in Settings.
    public let asksIOS: Bool
    public let title: String
    public let detail: String
    public let button: String
}

public enum PermissionNudgeRule {
    /// How long a permission stays quiet after its row is answered. People go out about once a
    /// week, so this is roughly four nights out: long enough never to feel chased, short enough
    /// that filling nights in by hand has had time to get old. The 7 days this replaces (the old
    /// Always sheet) came back on the very next night out.
    public static let quietFor: TimeInterval = 30 * day
    /// The second time is an answer for good: Lore doesn't bring that permission up again. The
    /// switch is still in Settings.
    public static let maxAnswers = 2
    /// Closing a row quiets every other one until tomorrow, and answering one either way is the
    /// only ask of that moment, so one missing permission never leads straight to the next.
    public static let restFor: TimeInterval = day
    private static let day: TimeInterval = 24 * 60 * 60

    /// The one row for this moment, or nil. Photos go first: they can fill in this night, while
    /// location and motion can't reach as far.
    public static func nudge(for moment: PermissionNudgeMoment, answers: PermissionNudgeAnswers,
                             log: PermissionNudgeLog, now: Date, timeZone: TimeZone = .current) -> PermissionNudge? {
        guard !isResting(moment, log: log, now: now) else { return nil }
        guard let permission = wanted(moment, answers: answers, now: now, timeZone: timeZone)
            .first(where: { !answers.allows($0) && !isQuiet($0, answers: answers, log: log, now: now) })
        else { return nil }
        let copy = PermissionNudgeCopy.copy(permission, moment: moment, answers: answers)
        return PermissionNudge(permission: permission, asksIOS: answers.asksIOS(permission),
                               title: copy.title, detail: copy.detail, button: copy.button)
    }

    /// Whether the add flow ends on the page about Always (Noah, Dec 23): once ever per account,
    /// after a night is saved. Only on While Using with iOS's Always prompt still to come, and never
    /// for someone who has answered about location since. Another ask today, or one on its way
    /// (`anotherMoment`), and it waits for the next night.
    public static func offersAlways(location: NudgeLocationAccess, log: PermissionNudgeLog,
                                    anotherMoment: Bool, now: Date) -> Bool {
        guard location == .whileUsing(canAskAlways: true), log.alwaysOfferedAt == nil, !anotherMoment,
              !log.acts.contains(where: { $0.permission == .location }) else { return false }
        let last = (log.acts.map(\.at) + [log.shownAt].compactMap { $0 }).max()
        return last.map { now.timeIntervalSince($0) >= restFor } ?? true
    }

    /// What would have helped this screen, most useful first, allowed or not.
    static func wanted(_ moment: PermissionNudgeMoment, answers: PermissionNudgeAnswers, now: Date,
                       timeZone: TimeZone) -> [NudgePermission] {
        switch moment {
        case .emptyNight(let date):
            // Lore keeps where the phone stopped for two weeks. Before that, location wouldn't have
            // known this night either.
            let oldest = storedDayString(now.addingTimeInterval(-NightVisitLog.keepFor), timeZone: timeZone)
            return date >= oldest ? [.photos, .location] : [.photos]
        case .morningDraft(let hasStops, let unsureVisit):
            guard hasStops else { return [.photos, .location] }
            // Location did its part. Motion only tells a stop from the ride there.
            return unsureVisit && answers.location.isOn ? [.photos, .motion] : [.photos]
        case .addedPeople(let names):
            return names.isEmpty ? [] : [.notifications]
        }
    }

    private static func isResting(_ moment: PermissionNudgeMoment, log: PermissionNudgeLog, now: Date) -> Bool {
        log.acts.contains { act in
            now.timeIntervalSince(act.at) < restFor && (act.closed || act.place == moment.place)
        }
    }

    private static func isQuiet(_ permission: NudgePermission, answers: PermissionNudgeAnswers,
                                log: PermissionNudgeLog, now: Date) -> Bool {
        // Onboarding asked and iOS has a no: not again the same day.
        if !answers.asksIOS(permission), let done = log.onboardedAt, now.timeIntervalSince(done) < restFor {
            return true
        }
        // Always is explained once, on its own page after the first night (`offersAlways`). A row before
        // that was a second location ask minutes after sign-up's. Someone who has answered about
        // location before never gets that page, so their row keeps to the usual 30 days.
        let acts = log.acts.filter { $0.permission == permission }
        if permission == .location, answers.location == .whileUsing(canAskAlways: true),
           log.alwaysOfferedAt == nil, acts.isEmpty {
            return true
        }
        guard let last = acts.map(\.at).max() else { return false }
        return acts.count >= maxAnswers || now.timeIntervalSince(last) < quietFor
    }
}

// MARK: - Copy

/// What each row says. It names what they'd get, and never what they've lost.
public enum PermissionNudgeCopy {
    public static let openSettings = PhotoSuggestText.settingsButton
    /// VoiceOver, on the X.
    public static let close = "Not now"

    public static let draftPhotosTitle = "Add last night's photos?"
    public static let draftPhotosDetail = "Lore matches them to your stops on your phone. Limited access works too."
    public static let draftPhotosOffDetail = "Turn them on in Settings and Lore can match last night's photos to your stops."

    public static let locationTitle = "Let the next one fill itself in"
    public static let locationDetail = "With location on, Lore notes where you stop and has your night ready the next morning. Never your route, and friends never see where you are."
    public static let locationButton = "Continue"
    public static let alwaysDetail = "Set location to Always and Lore can note where you stop while it's closed, so your night is ready the next morning. Never your route."
    public static let alwaysButton = "Continue"
    public static let locationOffDetail = "Location is off for Lore. Set it to Always in Settings and Lore notes where you stop, never your route."

    public static let motionTitle = "A stop, or just the ride there?"
    public static let motionDetail = "Lore can tell from how your phone was moving: still, walking or riding. It stays on your phone."
    public static let motionButton = "Continue"
    public static let motionOffDetail = "Motion is off for Lore. Turn it on in Settings and Lore can tell the two apart. It stays on your phone."

    /// The page after the first night, about Always and motion together. Its button is never "Allow",
    /// "Turn on" or the like: iOS's prompts are where they choose.
    public static let alwaysPageButton = "Continue"
    public static let alwaysPageTitle = "Let the next one fill itself in"
    public static let alwaysPageDetail = "Lore notes the places you stop, so your next night is ready in the morning. Friends never see where you are."
    /// What comes next, why motion, and that no is fine: the page has no way past iOS's prompts.
    public static func alwaysPageNext(asksMotion: Bool) -> String {
        asksMotion ? "Your iPhone asks about location, then motion, which tells a stop from the ride there. You can say no to either."
            : "Your iPhone asks next. You can say no."
    }

    // What the server sends the night's owner today: one digest a day of the photos, lines and stops
    // others added (`push_targets_for_shared_night_digest`). A gut take alone sends nothing.
    public static let notificationsDetail = "If they add a photo, a line or a stop, you get one notification a day."
    public static let notificationsButton = "Continue"
    public static let notificationsOffDetail = "Notifications are off for Lore. Turn them on in Settings and photos, lines and stops they add come in one daily roundup."

    /// "Want to know when Sam adds to this night?"
    public static func notificationsTitle(_ names: [String]) -> String {
        switch names.count {
        case 1: return "Want to know when \(names[0]) adds to this night?"
        case 2: return "Want to know when \(names[0]) or \(names[1]) adds to this night?"
        default: return "Want to know when your friends add to this night?"
        }
    }

    static func copy(_ permission: NudgePermission, moment: PermissionNudgeMoment,
                     answers: PermissionNudgeAnswers) -> (title: String, detail: String, button: String) {
        let asks = answers.asksIOS(permission)
        switch permission {
        case .photos:
            if case .emptyNight(let date) = moment {
                return asks
                    ? (PhotoSuggestText.askTitle, PhotoSuggestText.askBody(date: date), PhotoSuggestText.askButton)
                    : (PhotoSuggestText.offTitle, PhotoSuggestText.offBody(date: date), openSettings)
            }
            return asks ? (draftPhotosTitle, draftPhotosDetail, PhotoSuggestText.askButton)
                : (PhotoSuggestText.offTitle, draftPhotosOffDetail, openSettings)
        case .location:
            switch answers.location {
            case .notAsked: return (locationTitle, locationDetail, locationButton)
            case .whileUsing: return (locationTitle, alwaysDetail, alwaysButton)
            case .denied, .always: return (locationTitle, locationOffDetail, openSettings)
            }
        case .motion:
            return asks ? (motionTitle, motionDetail, motionButton) : (motionTitle, motionOffDetail, openSettings)
        case .notifications:
            var names: [String] = []
            if case .addedPeople(let added) = moment { names = added }
            return asks ? (notificationsTitle(names), notificationsDetail, notificationsButton)
                : (notificationsTitle(names), notificationsOffDetail, openSettings)
        }
    }
}
