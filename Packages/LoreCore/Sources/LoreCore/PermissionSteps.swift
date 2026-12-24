import Foundation

// MARK: - First run, steps 4 to 6 of 6: your people, your places, the morning after
//
// Mockup: onboarding-perms, "the pick" (Dec 19 2026). Each permission is one Lore screen, then
// Apple's prompt, then something you can see. Nothing can be closed or skipped (Noah, Dec 22):
// each is answered in Apple's prompt. After a no, one screen says what you'd go without, with a
// way to change your mind and a way to go on. Lore never requires a permission (App Review 5.1.1).
// The views are `PermissionStepsView` in the app; everything here is pure so tests can check it.

/// The three permission steps, numbered as first run counts them.
public enum PermissionStep: Int, CaseIterable, Sendable {
    case people = 4
    case places = 5
    case notifications = 6

    /// First run has six steps; these are the last three.
    public static let totalSteps = 6

    /// "Step 4 of 6", for VoiceOver on the progress dots.
    public var progressLabel: String { "Step \(rawValue) of \(Self.totalSteps)" }
}

/// What iOS says about one permission, as the steps need it.
public enum PermissionAnswer: Equatable, Sendable {
    case notAsked
    case allowed
    /// Contacts on iOS 18: only the contacts the person picked. Treated as a yes.
    case limited
    case denied

    public var isYes: Bool { self == .allowed || self == .limited }
}

/// One screen of the three steps.
public enum PermissionScreen: Equatable, Sendable {
    /// "Lore's better with your people."
    case peoplePrime
    /// Don't Allow on contacts: what you'd go without.
    case peopleLater
    /// "Already on Lore", with Select all.
    case peopleFound
    /// "Who do you go out with most?"
    case peopleGoTo
    /// "Lore can fill in your night for you."
    case placesPrime
    /// Don't Allow on location.
    case placesLater
    /// Motion & Fitness, still part of step 5: a stop, or just the ride there.
    case motionPrime
    /// Don't Allow on motion.
    case motionLater
    /// "The morning after."
    case notifyPrime
    /// "You're set." (on), or what you'd go without (off). Both open the profile.
    case notifyDone(on: Bool)
    /// The steps are over: the profile opens.
    case finished

    public var step: PermissionStep? {
        switch self {
        case .peoplePrime, .peopleLater, .peopleFound, .peopleGoTo: return .people
        case .placesPrime, .placesLater, .motionPrime, .motionLater: return .places
        case .notifyPrime, .notifyDone: return .notifications
        case .finished: return nil
        }
    }
}

/// What happened on a screen.
public enum PermissionEvent: Equatable, Sendable {
    /// On from a screen that asks for nothing ("Next", "Go on without it", "Open my profile").
    case next
    /// iOS answered the contacts ask (or had answered already). `onLore`: accounts matched;
    /// `contacts`: contacts with a number Lore can see.
    case contactsAnswered(PermissionAnswer, onLore: Int, contacts: Int)
    /// Done or Skip for now on the go-to pick.
    case goToDone
    /// iOS answered the location ask, or it was changed in Settings.
    case locationAnswered(granted: Bool)
    /// iOS answered the motion ask, or it was changed in Settings.
    case motionAnswered(granted: Bool)
    /// iOS answered the notifications ask.
    case notificationsAnswered(granted: Bool)
}

/// Which screen comes next. A step already allowed is skipped, except contacts: the matches are the
/// payoff, so that step still runs and its button goes straight to them. A step already refused
/// opens on what you'd go without, as only Settings can change it then.
public struct PermissionStepsFlow: Equatable, Sendable {
    public let contacts: PermissionAnswer
    public let location: PermissionAnswer
    /// `.allowed` on a phone that doesn't keep motion, so nothing is asked there.
    public let motion: PermissionAnswer
    public let notifications: PermissionAnswer

    public init(contacts: PermissionAnswer, location: PermissionAnswer, motion: PermissionAnswer = .allowed,
                notifications: PermissionAnswer) {
        self.contacts = contacts
        self.location = location
        self.motion = motion
        self.notifications = notifications
    }

    /// Where the steps start.
    public var first: PermissionScreen { contacts == .denied ? .peopleLater : .peoplePrime }

    private static func screen(_ answer: PermissionAnswer, ask: PermissionScreen, refused: PermissionScreen,
                               after: PermissionScreen) -> PermissionScreen {
        switch answer {
        case .notAsked: return ask
        case .denied: return refused
        case .allowed, .limited: return after
        }
    }

    private var afterPeople: PermissionScreen {
        Self.screen(location, ask: .placesPrime, refused: .placesLater, after: afterPlaces)
    }
    private var afterPlaces: PermissionScreen {
        Self.screen(motion, ask: .motionPrime, refused: .motionLater, after: afterMotion)
    }
    private var afterMotion: PermissionScreen {
        Self.screen(notifications, ask: .notifyPrime, refused: .notifyDone(on: false), after: .finished)
    }

    /// The screen after `screen` when `event` happens there. Anything that doesn't belong to the
    /// screen leaves it where it is.
    public func next(after screen: PermissionScreen, _ event: PermissionEvent) -> PermissionScreen {
        switch (screen, event) {
        // From the later screen too: they changed their mind in Settings.
        case (.peoplePrime, .contactsAnswered(let answer, let onLore, let contacts)),
             (.peopleLater, .contactsAnswered(let answer, let onLore, let contacts)):
            switch answer {
            case .limited:
                // The ones they shared, plus Add more, even when none of them is on Lore yet.
                return .peopleFound
            case .allowed:
                if onLore > 0 { return .peopleFound }
                return contacts > 0 ? .peopleGoTo : afterPeople
            case .denied, .notAsked:
                return .peopleLater
            }
        case (.peopleLater, .next):
            return afterPeople
        case (.peopleFound, .next):
            return .peopleGoTo
        case (.peopleGoTo, .goToDone):
            return afterPeople
        case (.placesPrime, .locationAnswered(let granted)), (.placesLater, .locationAnswered(let granted)):
            return granted ? afterPlaces : .placesLater
        case (.placesLater, .next):
            return afterPlaces
        case (.motionPrime, .motionAnswered(let granted)), (.motionLater, .motionAnswered(let granted)):
            return granted ? afterMotion : .motionLater
        case (.motionLater, .next):
            return afterMotion
        case (.notifyPrime, .notificationsAnswered(let granted)),
             (.notifyDone(on: false), .notificationsAnswered(let granted)):
            return .notifyDone(on: granted)
        case (.notifyDone, .next):
            return .finished
        default:
            return screen
        }
    }
}

// MARK: - Already on Lore: Select all

/// The people a contact match found, and which of them the person follows (or asked to).
/// Select all follows everyone here who isn't followed yet, in one tap.
public struct FoundOnLore: Equatable, Sendable {
    /// Account ids, lowercased, in the order shown. Each once.
    public let ids: [String]
    public private(set) var followed: Set<String>

    public init(ids: [String], followed: Set<String> = []) {
        var seen = Set<String>()
        let unique = ids.map { $0.lowercased() }.filter { seen.insert($0).inserted }
        self.ids = unique
        self.followed = Set(followed.map { $0.lowercased() }).intersection(unique)
    }

    /// Who Select all follows: everyone here not followed yet, in order.
    public var selectAllTargets: [String] { ids.filter { !followed.contains($0) } }

    /// Everyone here is followed: the button reads "All followed".
    public var allFollowed: Bool { !ids.isEmpty && selectAllTargets.isEmpty }

    public func isFollowed(_ id: String) -> Bool { followed.contains(id.lowercased()) }

    public mutating func markFollowed<S: Sequence>(_ ids: S) where S.Element == String {
        for id in ids where self.ids.contains(id.lowercased()) { followed.insert(id.lowercased()) }
    }

    public mutating func markUnfollowed(_ id: String) {
        followed.remove(id.lowercased())
    }
}

// MARK: - Who do you go out with most?

/// The go-to pick: 3 to 5 people for the inner ring. Five at most; fewer than three is allowed
/// (the button just says Done), and none is Skip for now. Kept on the phone, and nobody is told.
public struct GoToPick: Equatable, Sendable {
    /// What the screen asks for.
    public static let suggested: ClosedRange<Int> = 3...5
    public static let maxPicks = 5

    /// Picked keys, in the order they were tapped (the number on each face).
    public private(set) var picked: [String]

    public init(picked: [String] = []) {
        var seen = Set<String>()
        self.picked = Array(picked.filter { seen.insert($0).inserted }.prefix(Self.maxPicks))
    }

    public enum Toggle: Equatable, Sendable {
        /// Picked, as number `position` (1-based).
        case added(position: Int)
        case removed
        /// Already five: nothing changed.
        case full
    }

    /// A tap on a face: picks it, or takes it back off.
    @discardableResult
    public mutating func toggle(_ key: String) -> Toggle {
        if let i = picked.firstIndex(of: key) {
            picked.remove(at: i)
            return .removed
        }
        guard picked.count < Self.maxPicks else { return .full }
        picked.append(key)
        return .added(position: picked.count)
    }

    /// 1-based, or nil when not picked.
    public func position(of key: String) -> Int? {
        picked.firstIndex(of: key).map { $0 + 1 }
    }

    public var canFinish: Bool { !picked.isEmpty }

    /// The main button: "Pick a few" (off), "Done", then "Put them on my inner ring" from three.
    public var buttonTitle: String {
        if picked.isEmpty { return PermissionStepsCopy.goToPickAFew }
        return picked.count < Self.suggested.lowerBound ? PermissionStepsCopy.goToDone : PermissionStepsCopy.goToRing
    }
}

// MARK: - Matching: hashed, normalised numbers only

/// What goes to `match_contact_hashes`: each contact number normalised to E.164
/// (`PhoneNumber.e164`) and hashed on the phone. No name, no raw number and no contact id
/// leaves the phone; `contactIdsByHash` stays here to tie a match back to its contact card.
public struct ContactHashRequest: Equatable, Sendable {
    /// The server reads at most this many hashes a call.
    public static let batchSize = 300

    /// Each hash once, sorted, so a repeat of the same address book sends the same batches.
    public let hashes: [String]
    /// Which contacts carry each hash. On the phone only.
    public let contactIdsByHash: [String: [String]]

    /// `hash` is SHA-256 hex of the E.164 string in the app (`PhoneHash.sha256Hex`).
    public init(contacts: [(id: String, phones: [String])], hash: (String) -> String) {
        var byHash: [String: [String]] = [:]
        for contact in contacts {
            let numbers = Set(contact.phones.compactMap(Self.normalised))
            for number in numbers.sorted() {
                let h = hash(number)
                if byHash[h]?.contains(contact.id) != true { byHash[h, default: []].append(contact.id) }
            }
        }
        contactIdsByHash = byHash
        hashes = byHash.keys.sorted()
    }

    /// The one spelling a number is hashed in: E.164 ("+15552010001"), or nil when it can't be
    /// one (too short, a letter, a US number that isn't real). The server normalises
    /// `users.phone` the same way (`lore_private.phone_e164`).
    public static func normalised(_ raw: String) -> String? {
        PhoneNumber.e164(raw)
    }

    /// The hashes in calls of at most `batchSize`.
    public var batches: [[String]] {
        stride(from: 0, to: hashes.count, by: Self.batchSize).map {
            Array(hashes[$0..<min($0 + Self.batchSize, hashes.count)])
        }
    }
}

// MARK: - The backdrop behind the steps

/// One star of the placeholder backdrop, in unit coordinates (0...1 across and down).
public struct BackdropStar: Equatable, Sendable {
    public let x: Double
    public let y: Double
    /// Radius in points.
    public let radius: Double
    /// 0...1, the brightest it gets.
    public let brightness: Double
    /// 0...2π, where in its slow twinkle it starts.
    public let phase: Double
}

/// The placeholder backdrop (a slow, faint star field that grows as faces land) and the rules
/// any backdrop keeps: faint enough, under a scrim, that text over it stays 4.5:1 or better.
public enum OnboardingBackdropSpec {
    /// Stars before anyone lands, and how many each landed face adds, up to `maxStars`.
    public static let baseStars = 28
    public static let starsPerFace = 6
    public static let maxStars = 96

    /// The brightest a star is drawn (its opacity over the background).
    public static let maxStarOpacity = 0.3
    /// The scrim under every word and button: the background color at this opacity.
    public static let scrimOpacity = 0.85
    /// The slowest-turning sky: degrees a second. Idle motion stays under a degree a second.
    public static let driftDegreesPerSecond = 0.25

    public static func starCount(landedFaces: Int) -> Int {
        min(maxStars, baseStars + max(0, landedFaces) * starsPerFace)
    }

    /// The same seed always gives the same sky, and a bigger count only adds stars: the ones
    /// already there never move.
    public static func stars(count: Int, seed: UInt64 = 2026) -> [BackdropStar] {
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        return (0..<max(0, count)).map { _ in
            BackdropStar(x: next(), y: next(), radius: 0.6 + next() * 1.1,
                         brightness: 0.35 + next() * 0.65, phase: next() * 2 * .pi)
        }
    }

    /// `top` at `alpha` over `bottom`, per sRGB channel.
    public static func blend(_ top: UInt32, over bottom: UInt32, alpha: Double) -> UInt32 {
        func ch(_ c: UInt32, _ shift: UInt32) -> Double { Double((c >> shift) & 0xFF) }
        var out: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let v = ch(top, shift) * alpha + ch(bottom, shift) * (1 - alpha)
            out |= UInt32(max(0, min(255, v.rounded()))) << shift
        }
        return out
    }

    /// The worst pixel text can sit on: the brightest star (drawn in `star`) over `background`,
    /// then the scrim (the background again) over that.
    public static func worstTextBackdrop(star: UInt32, background: UInt32) -> UInt32 {
        let lit = blend(star, over: background, alpha: maxStarOpacity)
        return blend(background, over: lit, alpha: scrimOpacity)
    }
}

// MARK: - Copy

/// What Lore says about contacts outside first run. Find Friends and people search send the numbers
/// themselves (`match_contacts`), and the server keeps none of them.
public enum ContactsCopy {
    /// Markdown, for its link.
    public static let matching = "Lore checks your contacts' numbers on its server to find friends. "
        + "It doesn't keep or post them. [Privacy Policy](https://loreapplication.github.io/Lore/privacy.html)"
}

/// Every line on the three steps. No emoji, no guilt, and Not now is always fine.
public enum PermissionStepsCopy {
    public static let next = "Next"
    /// On every screen after a no.
    public static let changedMind = "I changed my mind"
    public static let goOnWithout = "Go on without it"

    // 4 · Your people
    public static let peopleTitle = "Lore's better with"
    public static let peopleTitleEmphasis = "your people."
    public static let peopleSubtitle = "Find who's already here."
    /// The privacy line (PR: "New data type: contacts (hashed phone numbers)"), its second
    /// sentence in bold on screen. About this step only: later checks send the numbers
    /// (`ContactsCopy.matching`), and adding someone who isn't on Lore to a night keeps their name.
    public static let privacyLead = "Matched privately."
    public static let privacyBold = "Sends coded numbers, no names."
    public static let privacyLine = privacyLead + " " + privacyBold
    public static let privacyDetail = "Nothing is posted, and nobody is told."
    public static let peopleAction = "Find my people"

    public static let laterTitle = "Without contacts"
    public static let laterSubtitle = "You'd look friends up one at a time."
    public static let laterLead = "Tag people when you log a night and they show up here."
    public static let laterBold = "Find friends"
    public static let laterTail = "is there whenever you want it."
    public static let laterDetail = laterLead + " " + laterBold + " " + laterTail

    public static let foundTitle = "Already on Lore"
    public static let foundSubtitle = "From your contacts. Follow who you like."
    public static let foundSubtitleLimited = "From the contacts you shared."
    public static let selectAll = "Select all"
    public static let selectAllDetail = "everyone here"
    public static let allFollowed = "All followed"
    public static let follow = "Follow"
    public static let following = "Following"
    public static let requested = "Requested"
    public static let addMoreTitle = "Only the ones you shared"
    public static let addMoreDetail = "Add more contacts whenever you like."
    public static let addMore = "Add more"
    public static let foundNone = "Nobody from the contacts you shared yet."

    public static let goToTitle = "Who do you go out with"
    public static let goToTitleEmphasis = "most?"
    public static let goToSubtitle = "Pick 3 to 5. They go on your inner ring."
    public static let goToHonestLead = "Lore can't see who you text or call, so"
    public static let goToHonestBold = "you choose."
    public static let goToHonestTail = "Nobody is told they were picked, and you can change it any time."
    public static let goToHonest = goToHonestLead + " " + goToHonestBold + " " + goToHonestTail
    public static let goToInviteHeader = "invite your go-to people · not on Lore yet"
    public static let goToInviteDetail = "gets your night and a link"
    public static let goToSomeoneElse = "Someone else"
    public static let goToSearch = "Search your contacts"
    public static let send = "Send"
    public static let sent = "Sent"
    public static let goToPickAFew = "Pick a few"
    public static let goToDone = "Done"
    public static let goToRing = "Put them on my inner ring"
    public static let goToSkip = "Skip for now"
    public static let goToFull = "Five is plenty. Tap one to swap."
    public static let goToSet = "Your inner ring is set"

    /// The text that goes with a night's link in Messages.
    public static let nightInvite = "Logging our nights on Lore. Add your take on this one?"

    /// The Messages text: the latest night's link when there is one, else the plain invite.
    public static func inviteMessage(nightLink: String?, inviteCode: String?) -> String {
        guard let nightLink, !nightLink.isEmpty else { return Invite.message(code: inviteCode) }
        return nightInvite + "\n" + nightLink
    }

    // 5 · Your places
    public static let placesTitle = "Lore can fill in your"
    public static let placesTitleEmphasis = "night for you."
    public static let placesSubtitle = "Where you went, when, and the sky over it."
    public static let whileUsingTitle = "While using"
    public static let whileUsingDetail = "Names the bar you're at when you log."
    public static let alwaysTitle = "Always"
    public static let alwaysDetail = "Notices where you stopped, so the morning after is already written."
    public static let placesTrust = "Places you stop, never your route. Friends never see where you are."
    public static let placesAction = "Turn on location"
    /// The three stops on the map, in the night's order.
    public static let placesStops: [(name: String, time: String)] = [
        ("Bar Pisellino", "9:10 pm"), ("Employees Only", "11:05 pm"), ("Smalls", "1:20 am"),
    ]

    public static let placesLaterTitle = "Without location"
    public static let placesLaterSubtitle = "You'd fill in your nights by hand."
    public static let placesLaterRows: [(title: String, detail: String)] = [
        ("No night waiting for you", "Lore writes it from where you stopped."),
        ("No bar names filled in", "You'd search for each stop yourself."),
    ]
    public static let motionTitle = "A stop, or just"
    public static let motionTitleEmphasis = "the ride there."
    public static let motionSubtitle = "Lore can tell the two apart."
    public static let motionRows: [(title: String, detail: String)] = [
        ("Still, walking or riding", "That's all Lore looks at, and only for the night it's writing."),
        ("Stays on your phone", "It's never saved or sent."),
    ]
    public static let motionAction = "Turn on motion"
    public static let motionLaterTitle = "Without motion"
    public static let motionLaterSubtitle = "Lore guesses your stops from less."
    public static let motionLaterRows: [(title: String, detail: String)] = [
        ("More to tidy up", "A long red light can look like a stop."),
    ]

    // 6 · The morning after. iOS's prompt comes next, so it names everything Lore sends: the morning
    // reminder, the evening photo one, and friends' nights (`push-notify`, one each). It used to say
    // "One a day, at most", which friends' nights break.
    public static let notifyTitle = "The morning"
    public static let notifyTitleEmphasis = "after."
    public static let notifySubtitle = "A reminder or two, and your friends' nights."
    public static let notifyTime = "11:00"
    public static let pushTitle = "Out last night?"
    public static let pushBody = "Your night's ready to log: Bar Pisellino, Employees Only, Smalls."
    public static let pushAlso = "Sam added his take: 9.4"
    public static let lateMorningTitle = "Late morning, after a night out"
    public static let lateMorningDetail = "Your night, half logged. Never a nudge on a night in."
    public static let friendsTitle = "Your friends' nights"
    public static let friendsDetail = "When someone you follow logs one or tags you."
    public static let notifyAction = "Turn on notifications"
    public static let notifyOnTitle = "You're set."
    public static let notifyOnSubtitle = "See you the morning after a night out."
    public static let notifyOffTitle = "Without notifications"
    public static let notifyOffSubtitle = "Your nights wait on the feed instead."
    public static let tooMuchTitle = "Too much?"
    public static let settingsTitle = "Changed your mind?"
    public static let settingsDetail = "It's one switch in Settings, Notifications, Lore."
    public static let openProfile = "Open my profile"
}
