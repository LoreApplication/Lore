import Foundation

// MARK: - What's New: a one-time popup after a big update
//
// When a big update ships (not a patch or a small fix), people who had the app before see one
// clean "What's new" sheet the first time they open the updated app. How it works, and the
// step-by-step checklist for a release, are in docs/whats-new.md.
//
// - The popups live in `WhatsNewCatalog.releases`. Only big releases get an entry; a version with
//   no entry shows nothing.
// - Versions are compared as numbers (`AppVersion`): "1.10" is newer than "1.9".
// - What each account has seen is kept per account on this phone (`WhatsNewStore`).
// - The rules (`whatsNewDecision`) are pure, so LoreCore's tests cover every case. The app only
//   reads the version, asks the rules at a calm moment, and draws the sheet (WhatsNewView.swift).

// MARK: - Versions

/// An app version as numbers: `major.minor.patch`, read from a string like "2.0" or "1.4.2"
/// (the app's `CFBundleShortVersionString`). Missing parts are 0, so "2" == "2.0" == "2.0.0".
/// Compared part by part as numbers, so "1.10" is newer than "1.9".
public struct AppVersion: Comparable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(_ major: Int, _ minor: Int = 0, _ patch: Int = 0) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
    }

    /// Nil unless `string` is one to three whole numbers joined by dots, the form App Store
    /// versions take ("2", "2.0", "2.0.1"). Spaces around it are ignored. "v2.0", "2.0-beta",
    /// "2..0", "2.0.0.1" and "" are all nil.
    public init?(_ string: String) {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            // ASCII digits only: no signs, no spaces, no other scripts' digits. Six at most.
            guard !part.isEmpty, part.count <= 6,
                  part.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
                  let n = Int(part) else { return nil }
            numbers.append(n)
        }
        while numbers.count < 3 { numbers.append(0) }
        self.init(numbers[0], numbers[1], numbers[2])
    }

    /// "2.0" (no patch when it's 0), or "2.0.1".
    public var description: String {
        patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

// MARK: - A release's popup

/// One line on the popup: an SF Symbol, a short headline and one sentence under it.
public struct WhatsNewFeature: Equatable, Hashable {
    /// An SF Symbol name, e.g. "map" or "person.2". `WhatsNewViewTests` (app tests) checks it exists.
    public let symbol: String
    /// A few words, e.g. "Explore your city".
    public let headline: String
    /// One short sentence, e.g. "See the spots your friends loved, all on one map."
    public let detail: String
    /// Nil, the usual case: everyone who sees the popup sees this line. A version, e.g. "1.0.1":
    /// only people whose last seen version is older than it. For something a patch already gave
    /// them, which is news only to those who skipped the patch.
    public let onlyIfLastSeenBelow: String?

    public init(symbol: String, headline: String, detail: String, onlyIfLastSeenBelow: String? = nil) {
        self.symbol = symbol
        self.headline = headline
        self.detail = detail
        self.onlyIfLastSeenBelow = onlyIfLastSeenBelow
    }

    /// Whether someone who last opened `lastSeen` gets this line. A condition that doesn't parse
    /// hides it (`WhatsNewCatalog.problems` reports it).
    func isShown(lastSeen: AppVersion) -> Bool {
        guard let limit = onlyIfLastSeenBelow else { return true }
        return AppVersion(limit).map { lastSeen < $0 } ?? false
    }
}

/// The popup for one big release. See `WhatsNewCatalog.releases` for how to add one.
public struct WhatsNewRelease: Equatable, Identifiable {
    /// Stable and unique, e.g. "lore-2.0". It is what marks the popup as seen on each phone, so
    /// it must never change once the release has shipped (changing it shows the popup again to
    /// everyone who hasn't installed fresh since).
    public let id: String
    /// The first app version that shows this popup, as in Xcode's Version field
    /// (`MARKETING_VERSION`), e.g. "2.0". Patches after it ("2.0.1") don't show it again.
    public let version: String
    /// The sheet's big title, e.g. "What's new in Lore".
    public let title: String
    /// One sentence under the title.
    public let subtitle: String
    /// Three to five highlights, most important first. At least three are for everyone; the rest
    /// may have a condition (`WhatsNewFeature.onlyIfLastSeenBelow`).
    public let features: [WhatsNewFeature]

    public init(id: String, version: String, title: String, subtitle: String, features: [WhatsNewFeature]) {
        self.id = id
        self.version = version
        self.title = title
        self.subtitle = subtitle
        self.features = features
    }

    /// `version` as numbers; nil if it doesn't parse (then the release never shows, and
    /// `WhatsNewCatalog.problems` reports it, which fails the catalog test).
    public var appVersion: AppVersion? { AppVersion(version) }

    /// The popup as someone who last opened `lastSeen` gets it: the same release, without the
    /// highlights that aren't for them.
    func forLastSeen(_ lastSeen: AppVersion) -> WhatsNewRelease {
        WhatsNewRelease(id: id, version: version, title: title, subtitle: subtitle,
                        features: features.filter { $0.isShown(lastSeen: lastSeen) })
    }
}

// MARK: - The catalog

public enum WhatsNewCatalog {
    /// Every big release that has a What's New popup, oldest first.
    ///
    /// Lore 1.0 ships with none: a first launch shows nothing. Patches and small updates never get
    /// an entry: no entry means no popup. Full checklist: docs/whats-new.md.
    ///
    /// To add one for a big update, in the same PR that bumps Xcode's Version (`MARKETING_VERSION`)
    /// to that release, append an entry at the end of this list:
    ///
    ///     WhatsNewRelease(
    ///         id: "lore-2.0",            // stable and unique; never change it once shipped
    ///         version: "2.0",            // the Version that first shows it (2.0.1 won't again)
    ///         title: "What's new in Lore",
    ///         subtitle: "A few things we built for your next night out.",
    ///         features: [                // 3 to 5, most important first (3 or more for everyone)
    ///             WhatsNewFeature(symbol: "map",        // an SF Symbol name
    ///                             headline: "Explore your city",
    ///                             detail: "See the spots your friends loved, all on one map."),
    ///             WhatsNewFeature(symbol: "person.2", headline: "...", detail: "..."),
    ///             WhatsNewFeature(symbol: "sparkles", headline: "...", detail: "..."),
    ///         ]),
    ///
    /// `swift test --package-path Packages/LoreCore` then checks it (`WhatsNewCatalogTests`): a
    /// unique id, a version that parses and is newer than the entry before it, and short copy.
    /// Preview it with the `whats-new` screenshot screen (it shows the newest entry here).
    public static let releases: [WhatsNewRelease] = [
        // Lore 1.0.1, the first update after 1.0. Everyone updating from 1.0 sees these five.
        WhatsNewRelease(
            id: "lore-1.0.1",
            version: "1.0.1",
            title: "What's new in Lore",
            subtitle: "A few things we built for your next night out.",
            features: [
                // Lists redesign (#414).
                WhatsNewFeature(symbol: "list.number", headline: "Your top 10, ranked",
                                detail: "Your top bars, restaurants and clubs on your Lists tab, with a map you can open up."),
                // #418.
                WhatsNewFeature(symbol: "message", headline: "Text a night's link",
                                detail: "Share a saved night: under Share, Text the link opens Messages with it."),
                // #418: on a stop's sheet while logging. Changing a saved stop's place needs the server.
                WhatsNewFeature(symbol: "mappin.and.ellipse", headline: "Change a stop's place",
                                detail: "Logging a night, open a stop and tap Change place. It keeps its time and photos."),
                // #418.
                WhatsNewFeature(symbol: "trash", headline: "Delete a saved photo",
                                detail: "Open a photo on your own night and tap Delete photo to take it off."),
                // #412.
                WhatsNewFeature(symbol: "xmark.circle", headline: "Take a stop off",
                                detail: "Logging a night, each stop has its own X, with Undo if you slip."),
            ]),
        // Lore 1.0.2, a small New Year's update. The pack comes first: it's what the update is for.
        WhatsNewRelease(
            id: "lore-1.0.2",
            version: "1.0.2",
            title: "A New Year's Eve pack",
            subtitle: "Something to open with your group, and two small changes.",
            features: [
                WhatsNewFeature(symbol: "sparkles", headline: "Open it together",
                                detail: "When everyone adds New Year's Eve, your group gets a pack to open together."),
                WhatsNewFeature(symbol: "photo.on.rectangle", headline: "Everyone's photos",
                                detail: "Friends' photos show on nights you share."),
                WhatsNewFeature(symbol: "pin", headline: "Keep your place",
                                detail: "The feed stays put when you come back to it."),
            ]),
    ]

    /// The 1.1 popup, still being written. NOT in `releases`, so no one can be shown it: the live
    /// rules read only `releases`. Since releases are registered, the `whats-new` screenshot screen
    /// shows the newest one (1.0.2), not this draft.
    ///
    /// Its Lists highlights ("Your top 10, ranked", "Straight to the place") and its two 1.0.1
    /// highlights shipped in 1.0.1, and 1.0.1 now has its own popup. Before 1.1 ships, rewrite this
    /// draft around what's new in 1.1.
    ///
    /// To ship it, in the PR that bumps the Version to 1.1 (docs/whats-new.md, "1.1"): check that
    /// every highlight is in that build and that the last two shipped in 1.0.1, then move it into
    /// `releases` and change the id to "lore-1.1".
    public static let lore11Draft = WhatsNewRelease(
        id: "lore-1.1-draft",
        version: "1.1",
        title: "What's new in Lore",
        subtitle: "A few things we built for your next night out.",
        features: [
            // The first two are the Lists redesign (PR #414): ship this only with it. It needs a
            // third highlight for everyone, something new in 1.1, before it can be registered.
            WhatsNewFeature(symbol: "list.number", headline: "Your top 10, ranked",
                            detail: "Your top bars, restaurants and clubs on your Lists tab, with a map you can open up."),
            WhatsNewFeature(symbol: "hand.tap", headline: "Straight to the place",
                            detail: "On your Lists tab, tap any spot in your top 10 to open it."),
            // Due in 1.0.1 (PR #412), so only for people who go from 1.0 straight to 1.1.
            WhatsNewFeature(symbol: "xmark.circle", headline: "Take a stop off",
                            detail: "Logging a night, each stop has its own X, with Undo if you slip.",
                            onlyIfLastSeenBelow: "1.0.1"),
            WhatsNewFeature(symbol: "person.crop.circle", headline: "Your bio, on your card",
                            detail: "It sits under your name now, inside the color on your profile.",
                            onlyIfLastSeenBelow: "1.0.1"),
        ])

    /// A made-up release for tests. Never put it in `releases`.
    public static let sample = WhatsNewRelease(
        id: "sample-2.0",
        version: "2.0",
        title: "What's new in Lore",
        subtitle: "A few things we built for your next night out.",
        features: [
            WhatsNewFeature(symbol: "map", headline: "Explore your city",
                            detail: "See the spots your friends loved, all on one map."),
            WhatsNewFeature(symbol: "person.2", headline: "Nights you shared",
                            detail: "Out with friends who use Lore? Your stops link up with theirs."),
            WhatsNewFeature(symbol: "photo.on.rectangle", headline: "Pick your cover photo",
                            detail: "Choose the shot that leads each night on your profile."),
            WhatsNewFeature(symbol: "sparkles", headline: "A brighter reveal",
                            detail: "A new #1 night gets the moment it deserves."),
        ])

    /// What the screenshot screen and a Debug preview show: the newest registered release (1.0.2
    /// now), or `lore11Draft` if none is registered. Every highlight shows there, conditional ones too.
    public static var preview: WhatsNewRelease { releases.last ?? lore11Draft }

    /// Copy limits, so the sheet stays short and fits at large text sizes.
    public static let featureCount = 3...5
    public static let maxTitleLength = 40
    public static let maxSubtitleLength = 110
    public static let maxHeadlineLength = 32
    public static let maxDetailLength = 90

    /// Everything wrong with `releases`, as plain sentences; empty when it's fine.
    /// `WhatsNewCatalogTests` fails on any, so a bad entry can't merge.
    public static func problems(in releases: [WhatsNewRelease]) -> [String] {
        var out: [String] = []
        var ids = Set<String>()
        var previous: AppVersion? = nil
        for r in releases {
            let name = r.id.isEmpty ? "A release" : "Release \"\(r.id)\""
            if r.id.isEmpty || r.id.unicodeScalars.contains(where: { !idCharacters.contains($0) }) {
                out.append("\(name): the id must be lowercase letters, digits, dots and dashes, e.g. \"lore-2.0\".")
            }
            if !ids.insert(r.id).inserted { out.append("\(name): the id is used twice.") }
            if r.id == sample.id { out.append("\(name): that's the made-up test sample, not a real release.") }
            if r.id == lore11Draft.id {
                out.append("\(name): that's the unfinished 1.1 draft; finish it and give it the id \"lore-1.1\".")
            }
            if let v = r.appVersion {
                if let p = previous, v <= p {
                    out.append("\(name): version \(r.version) must be newer than the release before it (\(p)). Oldest first.")
                }
                previous = v
            } else {
                out.append("\(name): version \"\(r.version)\" isn't a version like \"2.0\" or \"2.1.0\".")
            }
            out += copyProblems(name: name, r)
        }
        return out
    }

    private static let idCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")

    private static func copyProblems(name: String, _ r: WhatsNewRelease) -> [String] {
        var out: [String] = []
        func check(_ text: String, _ what: String, max: Int) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { out.append("\(name): the \(what) is empty.") }
            if t.count > max { out.append("\(name): the \(what) is \(t.count) characters; keep it to \(max).") }
            if text.contains("\n") { out.append("\(name): the \(what) has a line break; the sheet wraps text itself.") }
        }
        check(r.title, "title", max: maxTitleLength)
        check(r.subtitle, "subtitle", max: maxSubtitleLength)
        if !featureCount.contains(r.features.count) {
            out.append("\(name): it has \(r.features.count) highlights; keep to \(featureCount.lowerBound) to \(featureCount.upperBound).")
        }
        let forEveryone = r.features.filter { $0.onlyIfLastSeenBelow == nil }.count
        if forEveryone < r.features.count && forEveryone < featureCount.lowerBound {
            out.append("\(name): only \(forEveryone) highlights are for everyone; at least \(featureCount.lowerBound) must be.")
        }
        for (i, f) in r.features.enumerated() {
            let what = "highlight \(i + 1)"
            if let limit = f.onlyIfLastSeenBelow, AppVersion(limit) == nil {
                out.append("\(name): \(what)'s condition \"\(limit)\" isn't a version like \"2.0\" or \"2.1.0\".")
            }
            if f.symbol.trimmingCharacters(in: .whitespaces).isEmpty || f.symbol.contains(" ") {
                out.append("\(name): \(what) needs an SF Symbol name, e.g. \"map\".")
            }
            check(f.headline, "\(what)'s headline", max: maxHeadlineLength)
            check(f.detail, "\(what)'s description", max: maxDetailLength)
        }
        return out
    }
}

// MARK: - What an account has seen

/// What one account has seen on this phone. Saved by `WhatsNewStore`.
public struct WhatsNewState: Codable, Equatable {
    /// The newest app version this account has opened here, e.g. "1.0". Only goes up.
    public var lastSeenVersion: String
    /// Releases this account is done with: shown and closed, skipped because they came before
    /// the account started here, or older ones passed over in a jump of several versions.
    public var seenReleaseIds: [String]

    public init(lastSeenVersion: String, seenReleaseIds: [String] = []) {
        self.lastSeenVersion = lastSeenVersion
        self.seenReleaseIds = seenReleaseIds
    }

    /// The same state with `ids` added (once each, sorted) and the version raised to `version`
    /// unless it's already newer.
    func adding(_ ids: [String], version: AppVersion) -> WhatsNewState {
        let last = AppVersion(lastSeenVersion).map { max($0, version) } ?? version
        return WhatsNewState(lastSeenVersion: last.description,
                             seenReleaseIds: Array(Set(seenReleaseIds).union(ids)).sorted())
    }
}

/// When the popup may go up. RootView fills this in at each calm moment.
public struct WhatsNewGate: Equatable {
    /// Signed in. Signed out (login, sign-up, a reset link) there's no account to show it to.
    public var signedIn: Bool
    /// This account has finished onboarding. Never over the first-run intro.
    public var onboardingDone: Bool
    /// Lore is in front.
    public var appActive: Bool
    /// Any sheet or cover is up (the add flow, the debrief, Settings...). Never over another one.
    public var somethingPresented: Bool

    public init(signedIn: Bool, onboardingDone: Bool, appActive: Bool, somethingPresented: Bool) {
        self.signedIn = signedIn
        self.onboardingDone = onboardingDone
        self.appActive = appActive
        self.somethingPresented = somethingPresented
    }

    /// True when the popup may be presented now.
    public var isOpen: Bool { signedIn && onboardingDone && appActive && !somethingPresented }
}

/// What to do about What's New right now.
public enum WhatsNewDecision: Equatable {
    /// Nothing now. Either nothing is due, or a popup is due but has to wait (signed out,
    /// onboarding, another sheet up, Lore in the background): ask again at the next calm moment.
    case nothing
    /// Save this state and show nothing: an account's first launch on this version (fresh
    /// install or new account), or an update with no big release in it.
    case save(WhatsNewState)
    /// Show this release's popup. When it's closed, save `afterDismiss`.
    case show(WhatsNewRelease, afterDismiss: WhatsNewState)
}

/// The rules, in order:
/// 1. Signed out, or a version that doesn't parse: nothing.
/// 2. No saved state for this account (a fresh install, or a new account on this phone): save
///    today's version as seen, with every release up to it, and show nothing. Only people who
///    had Lore before an update see its popup. This is saved even during onboarding.
/// 3. The releases due are those newer than the last version seen, up to and including today's,
///    and not seen yet. None due (a patch, a small update, or nothing new): save today's version
///    if it's newer, and show nothing.
/// 4. One or more due: wait for an open gate (signed in, onboarding done, Lore in front, nothing
///    else presented), then show only the newest. Closing it marks every due release seen, so
///    after a jump of several versions (1.0 to 3.0 past 2.0) only 3.0's shows, once.
///
/// The release in `.show` holds only this account's highlights: one with `onlyIfLastSeenBelow`
/// is left out unless the last version seen is older than that.
public func whatsNewDecision(state: WhatsNewState?, currentVersion: String,
                             releases: [WhatsNewRelease] = WhatsNewCatalog.releases,
                             gate: WhatsNewGate) -> WhatsNewDecision {
    guard gate.signedIn, let current = AppVersion(currentVersion) else { return .nothing }
    guard let state, let lastSeen = AppVersion(state.lastSeenVersion) else {
        // First time for this account here (or a saved version that can't be read): a baseline.
        // Releases already marked seen stay seen.
        let upToNow = releases.filter { ($0.appVersion.map { $0 <= current }) ?? false }.map(\.id)
        return .save(WhatsNewState(lastSeenVersion: current.description, seenReleaseIds: state?.seenReleaseIds ?? [])
            .adding(upToNow, version: current))
    }
    let due = whatsNewDueReleases(lastSeen: lastSeen, seen: Set(state.seenReleaseIds),
                                  current: current, releases: releases)
    guard let newest = due.last else {
        return current > lastSeen ? .save(state.adding([], version: current)) : .nothing
    }
    guard gate.isOpen else { return .nothing }
    return .show(newest.forLastSeen(lastSeen), afterDismiss: state.adding(due.map(\.id), version: current))
}

/// Releases due for an account, oldest first: newer than `lastSeen`, no newer than `current`,
/// not in `seen`. Releases whose version doesn't parse are left out.
func whatsNewDueReleases(lastSeen: AppVersion, seen: Set<String>, current: AppVersion,
                         releases: [WhatsNewRelease]) -> [WhatsNewRelease] {
    releases
        .compactMap { r in r.appVersion.map { (r, $0) } }
        .filter { r, v in v > lastSeen && v <= current && !seen.contains(r.id) }
        // Stable for equal versions (which the catalog test rules out anyway).
        .enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }
        .map(\.element.0)
}

// MARK: - Where it's kept, and the one call the app makes

/// Where each account's `WhatsNewState` is kept on this phone: `UserDefaults.standard` in the
/// app, a suite of their own in tests. One key per account, like onboarding, so a second account
/// on the phone is treated as new here. Deleting the app clears it, so a reinstall counts as a
/// fresh install.
public struct WhatsNewStore {
    public static func key(userId: String) -> String { "lore.whatsNew.\(userId.lowercased())" }

    public let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func state(userId: String) -> WhatsNewState? {
        guard let data = defaults.data(forKey: Self.key(userId: userId)) else { return nil }
        return try? JSONDecoder().decode(WhatsNewState.self, from: data)
    }

    public func save(_ state: WhatsNewState, userId: String) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.key(userId: userId))
    }
}

/// A popup to put up, and what to save once it's closed.
public struct WhatsNewPresentation: Identifiable, Equatable {
    public let release: WhatsNewRelease
    public let afterDismiss: WhatsNewState
    public var id: String { release.id }

    public init(release: WhatsNewRelease, afterDismiss: WhatsNewState) {
        self.release = release
        self.afterDismiss = afterDismiss
    }
}

/// The rules plus the store, for one app version. The app makes one of these (`live` in
/// WhatsNewView.swift) and calls `check` at calm moments and `dismissed` when the sheet closes.
public struct WhatsNewEvaluator {
    public let store: WhatsNewStore
    public let currentVersion: String
    public let releases: [WhatsNewRelease]

    public init(store: WhatsNewStore, currentVersion: String,
                releases: [WhatsNewRelease] = WhatsNewCatalog.releases) {
        self.store = store
        self.currentVersion = currentVersion
        self.releases = releases
    }

    /// Runs the rules for `userId`: saves a baseline or a newer version when that's the answer,
    /// and returns the popup to show now, or nil. A nil `userId` (signed out) does nothing.
    public func check(userId: String?, gate: WhatsNewGate) -> WhatsNewPresentation? {
        guard let userId, !userId.isEmpty else { return nil }
        switch whatsNewDecision(state: store.state(userId: userId), currentVersion: currentVersion,
                                releases: releases, gate: gate) {
        case .nothing:
            return nil
        case .save(let state):
            store.save(state, userId: userId)
            return nil
        case .show(let release, let after):
            return WhatsNewPresentation(release: release, afterDismiss: after)
        }
    }

    /// The popup was closed (its button, or swiped down): it and any older due release are seen.
    /// Only for the account it was shown to.
    public func dismissed(_ shown: WhatsNewPresentation, userId: String?) {
        guard let userId, !userId.isEmpty else { return }
        // Merged with what's saved now, in case something else was saved while it was up.
        let saved = store.state(userId: userId)
        let merged = saved.map { s -> WhatsNewState in
            let v = AppVersion(shown.afterDismiss.lastSeenVersion) ?? AppVersion(0)
            return s.adding(shown.afterDismiss.seenReleaseIds, version: v)
        } ?? shown.afterDismiss
        store.save(merged, userId: userId)
    }

    /// Saves what needs saving without ever showing anything: an account's first launch on this
    /// version (so a fresh install or new account never sees that version's popup), or a newer
    /// version with nothing due. The app calls it as soon as the signed-in screens appear, even
    /// while onboarding or another sheet is up. A due popup stays due.
    public func recordVersion(userId: String?) {
        _ = check(userId: userId, gate: WhatsNewGate(signedIn: true, onboardingDone: false,
                                                     appActive: false, somethingPresented: true))
    }

    /// True when a popup is due for `userId` and only waiting for a calm moment. Saves nothing.
    public func hasPending(userId: String?) -> Bool {
        guard let userId, !userId.isEmpty, let current = AppVersion(currentVersion),
              let state = store.state(userId: userId),
              let lastSeen = AppVersion(state.lastSeenVersion) else { return false }
        return !whatsNewDueReleases(lastSeen: lastSeen, seen: Set(state.seenReleaseIds),
                                    current: current, releases: releases).isEmpty
    }
}
