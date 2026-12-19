import CoreMotion
import Foundation
import LoreCore

// Deepvision on the phone: how it was moving.
//
// Deepvision (LoreCore) is the one scorer every hint about a stop feeds. Most of its hints already
// have a reader in the app: when and where photos were taken and how high up (PhotoLibraryReader,
// DeviceNightDraftSources), the words in them (PhotoTextReader), the calendar (CalendarEventReader),
// the phone's visits (LocationManager) and Lore's server (SupabaseAPI.fetchDeepvisionSignals). This
// file is the one that was missing: Core Motion.

/// How the phone was moving, from its own record of the past week (Core Motion): still, on foot,
/// or riding. `VisitMotionFilter` uses it so a visit the phone rode through isn't offered as a stop
/// and a photo from the cab doesn't make one.
///
/// Read on the phone, used for the draft and dropped: never saved, logged or sent.
///
/// Off unless `LaunchFlags.deepvisionMotion` is on. Turned on, the first read makes iOS ask for
/// Motion & Fitness (the app's NSMotionUsageDescription says why); after a No it's never read.
/// Core Motion keeps about a week, so this is for the morning draft, not for "Add past nights".
enum MotionActivityReader {
    /// The phone's activity in `window`, oldest first. Empty when it isn't read: the flag is off,
    /// the phone doesn't keep it, the person said no, or the window hasn't started.
    static func samples(in window: DateInterval, now: Date = Date()) async -> [MotionSample] {
        guard LaunchFlags.deepvisionMotion, CMMotionActivityManager.isActivityAvailable() else { return [] }
        let status = CMMotionActivityManager.authorizationStatus()
        guard status == .authorized || status == .notDetermined else { return [] }
        let end = min(window.end, now)
        guard end > window.start else { return [] }
        let manager = CMMotionActivityManager()
        return await withCheckedContinuation { (continuation: CheckedContinuation<[MotionSample], Never>) in
            manager.queryActivityStarting(from: window.start, to: end, to: OperationQueue()) { activities, _ in
                // The manager has to outlive its question.
                withExtendedLifetime(manager) {
                    continuation.resume(returning: (activities ?? []).map(MotionActivityReader.sample))
                }
            }
        }
    }

    static func sample(_ activity: CMMotionActivity) -> MotionSample {
        MotionSample(startsAt: activity.startDate, stationary: activity.stationary, walking: activity.walking,
                     running: activity.running, cycling: activity.cycling, automotive: activity.automotive,
                     confidence: activity.confidence.rawValue)
    }
}
