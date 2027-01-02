import Foundation
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1). This folder, LoreApp/Universe, is a synchronized
// folder: a file dropped in here is built into the app with no project edit.
// docs/universe/bar-crawls.md, sections 4 and 5.4.
//
// Nothing in this folder reaches a server or sends a notification (`CrawlCopyGuardTests`): crawls on
// this branch live on the device, behind the protocols in LoreCore's CrawlStore.swift.

/// The one question the app asks: is this piece of bar crawls on? In Release the answer is the
/// launch flags, which are all off. A Debug build can be launched with `-LoreUniverseBarCrawls YES`
/// to walk through the feature on a simulator, over the made-up world in `CrawlSeed`.
enum CrawlSwitch {
    static func isOn(_ feature: CrawlFeature) -> Bool {
        #if DEBUG
        return CrawlGate.isOn(feature, debugOverride: debugOverride)
        #else
        return CrawlGate.isOn(feature)
        #endif
    }

    #if DEBUG
    /// `-LoreUniverseBarCrawls YES`.
    static let launchArgument = "LoreUniverseBarCrawls"
    /// `-LoreUniverseBarCrawlsClock before|tonight|morning` stops the clock at one of the seed's three
    /// moments, so the night itself and the morning after can be walked through on any day.
    static let clockArgument = "LoreUniverseBarCrawlsClock"

    /// Only ever from the launch arguments, read once. A value saved in the app's defaults can't turn it on.
    static let debugOverride = override(in: launchArguments)
    static let debugMoment = moment(in: launchArguments)

    private static var launchArguments: [String: Any] {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    }

    static func override(in arguments: [String: Any]) -> Bool {
        switch arguments[launchArgument] {
        case let flag as Bool: return flag
        case let text as String: return (text as NSString).boolValue
        case let number as NSNumber: return number.boolValue
        default: return false
        }
    }

    static func moment(in arguments: [String: Any]) -> CrawlSeed.Moment? {
        guard override(in: arguments) else { return nil }
        switch (arguments[clockArgument] as? String)?.lowercased() {
        case "before": return .weekBefore
        case "tonight": return .atStopTwo
        case "morning": return .morningAfter
        default: return nil
        }
    }
    #endif

    /// The store is the made-up world, and the phone is Noah's: only in a Debug walk through.
    static var isSeeded: Bool {
        #if DEBUG
        return debugOverride
        #else
        return false
        #endif
    }
}

/// The doors crawl code goes through: the store, the route estimator, the clock, and who's looking.
/// Each later part adds its own door in its own file (for example `extension CrawlServices { static
/// var rsvps: any CrawlRSVPStoring = local }` in CrawlCenter+RSVP.swift), so this file is written once.
/// Tests swap a door for a fake and put it back.
enum CrawlServices {
    /// The clock. Stopped at a seed moment when the Debug walk through asks for one.
    static var now: () -> Date = launchClock

    /// The store on this phone. Every part's door opens onto it.
    static let local: LocalCrawlStore = makeLocal()

    static var plans: any CrawlPlanStoring = local

    /// Apple Maps' own walks, falling back to the grid rule leg by leg (`MapKitCrawlRouteEstimator`).
    /// Under tests and screenshots it's the grid rule alone, which never waits and never differs.
    static var routes: any CrawlRouteEstimating = MapKitCrawlRouteEstimator.forLaunch()

    /// Whose phone this is, as someone on a crawl. Nil: nobody, and every crawl reads as signed out.
    ///
    /// On this branch the only person there can be is the seed's own (Noah), in a Debug walk
    /// through: no crawl file may ask the server who is signed in, and the local world has no
    /// real accounts in it. The day crawls have a server, this door is where the signed-in account goes.
    static var me: () -> CrawlPerson? = { CrawlSwitch.isSeeded ? CrawlSeed.me : nil }

    static var viewer: CrawlViewer { me().map { .person($0.id) } ?? .signedOut }

    /// Where the world is kept between launches. Not used by the Debug walk through (it starts
    /// from the seed every launch, and writes nothing) or under tests.
    static let file = CrawlWorldFile.standard

    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    private static var launchClock: () -> Date {
        #if DEBUG
        if let moment = CrawlSwitch.debugMoment { return { moment.date } }
        #endif
        return { Date() }
    }

    private static func makeLocal() -> LocalCrawlStore {
        let clock: @Sendable () -> Date = { CrawlServices.now() }
        if CrawlSwitch.isSeeded {
            return LocalCrawlStore(world: CrawlSeed.world(now: now()), now: clock)
        }
        if isTesting {
            return LocalCrawlStore(now: clock)
        }
        let file = Self.file
        return LocalCrawlStore(world: file.read() ?? .empty, now: clock, onChange: { file.write($0) })
    }

    /// Signing out takes the phone's crawls with it: the file, and what the store holds.
    ///
    /// Nothing calls this yet. Part 1's hooks are the only edits to existing files, and none of
    /// them is at sign-out; it's here, tested, for the day the flags turn on (section 11).
    static func signedOut(store: LocalCrawlStore = CrawlServices.local, file: CrawlWorldFile = CrawlServices.file,
                          seen: CrawlSeenPlaces = CrawlServices.seenPlaces,
                          photos: CrawlPhotoFiles = CrawlServices.photoFiles,
                          mornings: CrawlMorningSeeds = CrawlServices.mornings) async {
        await store.replace(with: .empty)
        file.remove()
        // And where they stood on each crawl (Part 3, CrawlCenter+RSVP.swift).
        seen.clear()
        // And the roll's photos, and what the log would have opened with (Part 5, CrawlCenter+Recap.swift).
        photos.removeAll()
        mornings.clear()
    }
}

/// The local world as a JSON file in Application Support.
struct CrawlWorldFile: Sendable {
    static let name = "universe-bar-crawls.json"

    let url: URL

    static var standard: CrawlWorldFile {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return CrawlWorldFile(url: folder.appendingPathComponent(name))
    }

    /// Nil when there's no file, or it can't be read as a world (an older build's, or a damaged one).
    func read() -> CrawlWorld? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? CrawlWorld.decoded(from: data)
    }

    func write(_ world: CrawlWorld) {
        guard let data = try? world.encoded() else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
