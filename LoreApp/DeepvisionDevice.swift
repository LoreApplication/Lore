import CoreMotion
import Foundation
import LoreCore

// Deepvision on the phone: how it was moving, and what the person said a stop was.
//
// Deepvision (LoreCore) is the one scorer every hint about a stop feeds. Most of its hints already
// have a reader in the app: when and where photos and clips were taken and how high up
// (PhotoLibraryReader, DeviceNightDraftSources), the words in them and what they show
// (PhotoTextReader, PhotoSceneReader; a stop the first read leaves unsure gets one closer read of
// the same photos, `PhotoTextReader.closerText`, before anything is asked of a server), the
// calendar (CalendarEventReader), the phone's visits
// (LocationManager) and Lore's server (SupabaseAPI.fetchDeepvisionSignals). This file has the
// three that had nowhere else to live: Core Motion, the app's one closer look at a stop's places
// (`DeepvisionPlaces`), and the answers people give when Deepvision asks
// (`DeepvisionFeedbackOutbox`).

/// How the phone was moving, from its own record of the past week (Core Motion): still, on foot,
/// or riding. `VisitMotionFilter` uses it so a visit the phone rode through isn't offered as a stop
/// and a photo from the cab doesn't make one.
///
/// Read on the phone, used for the draft and dropped: never saved, logged or sent.
///
/// On while `LaunchFlags.deepvisionMotion` is (it is). Reading never asks: only `ask()` puts up
/// iOS's Motion & Fitness prompt, from the page after the first night or a row that says what it's for
/// (`PermissionNudgeRule`), so an account from before that screen gets a sentence first too.
/// Core Motion keeps about a week, so this is for the morning draft, not for "Add past nights".
enum MotionActivityReader {
    /// The phone's activity in `window`, oldest first. Empty when it isn't read: the flag is off,
    /// the phone doesn't keep it, the person hasn't said yes, or the window hasn't started.
    static func samples(in window: DateInterval, now: Date = Date()) async -> [MotionSample] {
        guard LaunchFlags.deepvisionMotion, CMMotionActivityManager.isActivityAvailable(),
              CMMotionActivityManager.authorizationStatus() == .authorized else { return [] }
        let end = min(window.end, now)
        guard end > window.start else { return [] }
        return await query(from: window.start, to: end)
    }

    /// Core Motion's own read. Before iOS has an answer, this is what makes it ask.
    private static func query(from start: Date, to end: Date) async -> [MotionSample] {
        let manager = CMMotionActivityManager()
        return await withCheckedContinuation { (continuation: CheckedContinuation<[MotionSample], Never>) in
            manager.queryActivityStarting(from: start, to: end, to: OperationQueue()) { activities, _ in
                // The manager has to outlive its question.
                withExtendedLifetime(manager) {
                    continuation.resume(returning: (activities ?? []).map(MotionActivityReader.sample))
                }
            }
        }
    }

    /// What iOS says about Motion & Fitness. Yes where there's nothing to ask: the flag is off, or
    /// the phone doesn't keep motion.
    static func permission() -> PermissionAnswer {
        guard LaunchFlags.deepvisionMotion, CMMotionActivityManager.isActivityAvailable() else { return .allowed }
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    /// The page after the first night (`AlwaysLocationPage`), and the row: a look at the last minute makes iOS ask. What it
    /// reads is dropped.
    static func ask() async -> Bool {
        if permission() == .notAsked {
            let now = Date()
            _ = await query(from: now.addingTimeInterval(-60), to: now)
        }
        return permission().isYes
    }

    static func sample(_ activity: CMMotionActivity) -> MotionSample {
        MotionSample(startsAt: activity.startDate, stationary: activity.stationary, walking: activity.walking,
                     running: activity.running, cycling: activity.cycling, automotive: activity.automotive,
                     confidence: activity.confidence.rawValue)
    }
}

/// The app's one closer look at the places a stop could be (`SupabasePlaceEnrichmentProvider`):
/// the listed opening hours of an unsure stop's top three places, from Lore's server, which asks
/// Google Places for what it hasn't cached (it keeps a place's hours for a day at most). It
/// comes after the closer read of the stop's own photos, which is free and stays on the phone:
/// a sign that settles the stop means nothing is asked. Both photo flows use this one instance ("Add past
/// nights" through `NightImportModel.enricher`, the morning draft through
/// `DeviceNightDraftSources.closerLook`), so it is the session: a stop asked about once is never
/// asked about again while the app runs, however often a screen is drawn or a night is read
/// again, and once the server says the budget is spent nothing more is asked.
///
/// A stop Deepvision is sure of is never asked about (`DeepvisionEnrichmentGate`). Whatever goes
/// wrong (offline, slow, the function not deployed, no key on the server), the guess goes on with
/// the hours a kind of place usually keeps, worked out on the phone.
///
/// On while `LaunchFlags.deepvisionPlaces` is (it is): asking sends the names and pins of up to
/// three public places near an unsaved stop to Lore's server, signed in.
enum DeepvisionPlaces {
    static let shared = SupabasePlaceEnrichmentProvider { query in
        try await SupabaseAPI.shared.fetchPlaceEnrichment(query)
    }

    /// The account logged out of this phone: the next one starts a session of its own.
    static func forgetSession() {
        Task { await shared.reset() }
    }
}

/// The answers people give about a stop's place ("it was the second choice", "yes, that's it",
/// "no, it was this one"), waiting on the phone for their night to be kept, and sent to Lore's crowd
/// data once it has been (`DeepvisionFeedback`, `deepvision_feedback`). Both photo flows hold their
/// answers here: "Add past nights" (`NightImportModel`) and the morning draft (`AutoDraftModel`).
///
/// On while `LaunchFlags.deepvisionFeedback` is, which it is in every build (Ben, Dec 20). Off,
/// nothing is held and nothing is sent. It is a new kind of data on Lore's server, so a build with
/// it on ships only with the migration applied and the privacy policy and App Store label updated.
///
/// It can never get in the way. Holding an answer is a few values in memory. Sending waits for the
/// night to be saved, runs on its own, and is never waited on: whatever goes wrong (offline, the
/// function not on the server, a night that was edited since) loses the answer and nothing else.
/// Answers are kept in memory only, so closing the app forgets the ones not sent.
final class DeepvisionFeedbackOutbox: @unchecked Sendable {
    static let shared = DeepvisionFeedbackOutbox()

    private let lock = NSLock()
    private var queue = DeepvisionFeedbackQueue()
    private let isOn: Bool
    private let send: @Sendable (DeepvisionFeedbackBatch) async -> Void

    /// `isOn` and `send` are the flag and the server unless a test says otherwise.
    init(isOn: Bool = LaunchFlags.deepvisionFeedback,
         send: @escaping @Sendable (DeepvisionFeedbackBatch) async -> Void = { await SupabaseAPI.shared.sendDeepvisionFeedback($0) }) {
        self.isOn = isOn
        self.send = send
    }

    /// How many answers are waiting.
    var heldCount: Int {
        lock.lock(); defer { lock.unlock() }
        return queue.held.count
    }

    /// Holds an answer until its night is kept. Nil (nothing to learn from, or nothing that should
    /// leave the phone) is ignored, and so is everything when feedback is off.
    func hold(_ answer: DeepvisionFeedback?) {
        guard isOn, let answer else { return }
        lock.lock(); defer { lock.unlock() }
        queue.hold(answer)
    }

    /// The stop became someone's place, or was taken off the night: its answer is forgotten.
    func forget(_ stop: DeepvisionFeedbackContext) {
        lock.lock(); defer { lock.unlock() }
        queue.forget(stop)
    }

    /// The night was skipped, or its draft put away: its answers are forgotten.
    func discard(nightDate: String) {
        lock.lock(); defer { lock.unlock() }
        queue.discard(nightDate: nightDate)
    }

    /// The account logged out of this phone: every answer is forgotten.
    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        queue.removeAll()
    }

    /// The night on `date` is saved on Lore's server, with stops at `venues` (its public places,
    /// `PrivatePlace.publicNames`: never what a house party was called): its answers go, the
    /// ones whose place is still on the night. Returns at once; the sending is never waited on.
    func nightSaved(date: String, venues: [String]) {
        guard isOn, let batch = release(nightDate: date, venues: venues) else { return }
        let send = self.send
        Task.detached(priority: .utility) { await send(batch) }
    }

    private func release(nightDate: String, venues: [String]) -> DeepvisionFeedbackBatch? {
        lock.lock(); defer { lock.unlock() }
        return queue.release(nightDate: nightDate, venues: venues)
    }
}
