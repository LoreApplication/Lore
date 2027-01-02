import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): Part 5's doors and its calls. A take, a photo
// added, taken back or hidden, and a saved night: each is one `CrawlRecapAction` through
// `CrawlCenter.recap`. docs/universe/bar-crawls.md, section 5.8.

extension CrawlServices {
    /// The store the morning after goes through: the one on this phone.
    static var recaps: any CrawlRecapStoring = local

    /// Where the roll's photos are kept: the app's own folder, and nowhere else.
    static var photoFiles = CrawlPhotoFiles.standard

    /// What the log opens with, read ahead of time so the log never waits (`CrawlMorningSeeds`).
    static let mornings = CrawlMorningSeeds()
}

/// The seeds for the crawls you went on, held ready. The log is built in one go and can't wait for
/// the store, so they're read ahead: as the app opens, and whenever a crawl's recap is read.
/// Nothing here is a night: a seed only fills the form (G7).
final class CrawlMorningSeeds: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [CrawlNightSeed] = []

    /// Best first, as the store hands them back (`CrawlConversion.seeds`).
    var seeds: [CrawlNightSeed] {
        lock.lock()
        defer { lock.unlock() }
        return held
    }

    func keep(_ seeds: [CrawlNightSeed]) {
        lock.lock()
        held = seeds
        lock.unlock()
    }

    /// Nobody's signed in any more.
    func clear() { keep([]) }

    /// Reads them again. A store that can't be reached leaves what was held.
    func refresh(from store: any CrawlRecapStoring = CrawlServices.recaps, viewer: CrawlViewer = CrawlServices.viewer) async {
        guard let fresh = try? await store.nightSeeds(for: viewer) else { return }
        keep(fresh)
    }

    /// The seed for the evening dated `nightDate`, once that evening is behind us by the phone's
    /// own clock: never tonight's (`CrawlConversion.morning`).
    func seed(for nightDate: String, now: Date, calendar: Calendar) -> CrawlNightSeed? {
        CrawlConversion.morning(for: nightDate, from: seeds, today: WeekRhythm.dayString(now, calendar: calendar))
    }
}

extension CrawlCenter {
    /// One action on a crawl's morning after. What comes back is the store's: its outcome, and the
    /// recap read again. A refusal (`rollFull`, `notYours`, `notOpen`) isn't an error: it comes back
    /// as the outcome. If the recap can't be read just now, it's the rules' own answer over what was shown.
    func recap(_ action: CrawlRecapAction, on recap: CrawlRecap,
               through store: any CrawlRecapStoring = CrawlServices.recaps,
               now: Date = CrawlServices.now()) async throws -> (outcome: CrawlRecapOutcome, recap: CrawlRecap) {
        let outcome = try await store.recap(action, crawlId: recap.crawlId)
        if let fresh = try? await store.recap(crawlId: recap.crawlId, for: .person(recap.me.id)) { return (outcome, fresh) }
        return (outcome, outcome == .done ? recap.after(action, now: now) : recap)
    }
}

/// One crawl's morning after, as the page holds it: read from the store, and changed one action
/// at a time. A change shows at once (`CrawlRecap.after`) and is put back, with a line, if the
/// store didn't take it.
@MainActor
final class CrawlRecapModel: ObservableObject {
    @Published private(set) var recap: CrawlRecap?
    /// The store is being asked: the buttons wait.
    @Published private(set) var working = false
    /// Why the last tap didn't take.
    @Published var problem: String?

    let crawlId: String
    private let center: CrawlCenter
    private let store: () -> any CrawlRecapStoring
    private let me: () -> CrawlPerson?
    private let now: () -> Date
    let files: CrawlPhotoFiles
    private let mornings: CrawlMorningSeeds
    private let makeId: () -> String
    /// Counts every change shown, so an answer that arrives after a newer one isn't believed.
    private var edits = 0
    private var asking = 0

    /// `recap`: what to show before the store has been read (a screenshot's, a test's).
    init(crawlId: String, center: CrawlCenter, recap: CrawlRecap? = nil,
         store: @escaping () -> any CrawlRecapStoring = { CrawlServices.recaps },
         me: @escaping () -> CrawlPerson? = { CrawlServices.me() },
         now: @escaping () -> Date = { CrawlServices.now() },
         files: CrawlPhotoFiles = CrawlServices.photoFiles, mornings: CrawlMorningSeeds = CrawlServices.mornings,
         makeId: @escaping () -> String = { UUID().uuidString.lowercased() }) {
        self.crawlId = crawlId
        self.center = center
        self.recap = recap
        self.store = store
        self.me = me
        self.now = now
        self.files = files
        self.mornings = mornings
        self.makeId = makeId
    }

    /// Reads the recap, and the seeds the log opens with. A store that can't be reached leaves
    /// what was there.
    func load() async {
        guard let me = me() else { return }
        let started = edits
        let read: CrawlRecap?
        do { read = try await store().recap(crawlId: crawlId, for: .person(me.id)) } catch { return }
        // A change was shown while this was on its way: what it read may be from before it.
        guard started == edits else { return }
        // Nil is an answer too: the night isn't over yet, or the crawl is gone.
        recap = read
        await mornings.refresh(from: store(), viewer: .person(me.id))
    }

    /// One action: shown at once, then the store's answer. Nil when the store couldn't be reached
    /// (the page is back as it was, and says so).
    @discardableResult
    func act(_ action: CrawlRecapAction) async -> CrawlRecapOutcome? {
        guard let before = recap else { return nil }
        problem = nil
        asking += 1
        working = true
        defer {
            asking -= 1
            working = asking > 0
        }
        recap = before.after(action, now: now())
        edits += 1
        let mine = edits
        do {
            let result = try await center.recap(action, on: before, through: store(), now: now())
            // Something newer has been shown since: reading again is the safe way to the truth.
            if edits == mine { recap = result.recap } else { await reread() }
            return result.outcome
        } catch {
            if edits == mine { recap = before } else { await reread() }
            problem = CrawlRecapCopy.failed
            return nil
        }
    }

    private func reread() async {
        guard let me = me(), let fresh = try? await store().recap(crawlId: crawlId, for: .person(me.id)) else { return }
        edits += 1
        recap = fresh
    }

    // MARK: The taps

    /// "How was the crawl?", and the favorite stop after it.
    @discardableResult
    func give(_ gut: ClipGut, favoriteStopId: String?) async -> CrawlRecapOutcome? {
        guard let me = me() else { return nil }
        return await act(.give(CrawlTake(personId: me.id, gut: gut, favoriteStopId: favoriteStopId)))
    }

    /// "Add yours": each picked photo is made smaller, copied into the app's own folder, and put
    /// on the roll under the bar the plan had the crawl at when it was taken. A photo the roll
    /// doesn't take leaves no file behind.
    func add(_ pictures: [Data]) async {
        for picture in pictures {
            guard let me = me(), let recap else { return }
            let id = makeId()
            guard let ready = CrawlPhotoImport.prepare(picture, timeZone: recap.plan.timeZone),
                  let ref = try? files.save(ready.data, crawlId: crawlId, photoId: id) else {
                problem = CrawlRecapCopy.photoFailed
                continue
            }
            let photo = CrawlPhoto(id: id, personId: me.id,
                                   stopId: ready.takenAt.flatMap { CrawlRecapRules.stopId(forPhotoAt: $0, plan: recap.plan) },
                                   takenAt: ready.takenAt ?? now(), ref: ref)
            let outcome = await act(.addPhoto(photo))
            if outcome != .done { files.remove(ref) }
            if outcome == .rollFull {
                problem = CrawlRecapCopy.rollFull
                return
            }
        }
    }

    /// "Take it back": off the roll, and its file with it.
    func takeBack(_ photoId: String) async {
        guard let me = me(), let tile = recap?.tiles.first(where: { $0.id == photoId }) else { return }
        if await act(.takeBack(photoId: photoId, by: me.id)) == .done { files.remove(tile.photo.ref) }
    }

    /// The host: out of the roll, and still its owner's.
    func hide(_ photoId: String) async {
        guard let me = me() else { return }
        await act(.hide(photoId: photoId, by: me.id))
    }
}
