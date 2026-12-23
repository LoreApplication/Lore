import Foundation
import CoreLocation
import SwiftUI
import LoreCore

struct PendingVisit: Codable {
    let placeName: String
    let area: String?
    let arrivalISO: String
    /// When the visit began. Nil for visits saved before this was stored; those count as stale.
    var arrivedAt: Date? = nil

    /// How long a detected visit is worth asking about in the morning debrief.
    static let freshFor: TimeInterval = 24 * 60 * 60

    /// True while the visit is recent enough for "Looks like you were at …". Nothing else
    /// clears a visit, so without this one detection brought the full-screen debrief back
    /// every day, naming an older and older place.
    func isFresh(now: Date = Date()) -> Bool {
        guard let arrivedAt else { return false }
        return now.timeIntervalSince(arrivedAt) < Self.freshFor
    }
}

/// Starts and stops visit detection. `CLLocationManager` in the app; tests put a fake in
/// `LocationManager.visits` so they never touch Core Location.
protocol VisitMonitoring: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    func requestWhenInUseAuthorization()
    /// Asks iOS to upgrade While Using to Always. Visits are only delivered in the background
    /// with Always (BB-25), so without it the debrief's "Looks like you were at…" never comes.
    func requestAlwaysAuthorization()
    func startMonitoringVisits()
    func stopMonitoringVisits()
}

extension CLLocationManager: VisitMonitoring {}

@MainActor
final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationManager()

    /// The last detected visit, as saved. Read `pendingVisit`, which leaves out a stale one.
    @Published private var savedVisit: PendingVisit? = nil

    /// True when the "Let Lore notice your nights out" sheet should come up at the next calm
    /// moment (BB-25). RootView presents it; `refreshAlwaysAsk` sets it.
    @Published private(set) var alwaysAskDue = false

    /// The last detected visit, while it is fresh enough for the morning debrief to ask about.
    var pendingVisit: PendingVisit? {
        guard let visit = savedVisit, visit.isFresh() else { return nil }
        return visit
    }

    /// Location is allowed (While Using or Always). Only then does a detected visit make the
    /// "Out last night?" reminder open the morning debrief (`lastNightPrompt` in LoreCore).
    var hasPermission: Bool {
        let status = manager.authorizationStatus
        return status == .authorizedAlways || status == .authorizedWhenInUse
    }

    /// Where the phone last was (iOS's cached fix), while location is allowed. Explore's
    /// location button goes there. Read on the phone only, never sent anywhere.
    var lastKnownCoordinate: ExploreCoordinate? {
        guard hasPermission, let loc = manager.location else { return nil }
        let c = ExploreCoordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        return c.isValid ? c : nil
    }

    /// Every recent visit (two weeks, oldest first), for the morning draft ("the night writes
    /// itself"). Kept on this phone only, never sent anywhere; log out clears it.
    @Published private(set) var visitLog: [DraftVisit] = []

    /// The night (yyyy-MM-dd, the evening) the fresh detected visit belongs to, or nil.
    var pendingVisitNightDate: String? {
        guard let arrivedAt = pendingVisit?.arrivedAt else { return nil }
        return visitNightDate(arrivedAt: arrivedAt, calendar: .current)
    }

    private let manager = CLLocationManager()
    /// Where visit detection is started and stopped: `manager`, or a test's fake.
    lazy var visits: VisitMonitoring = manager
    /// True while someone is signed in. Visit detection and saving a visit need it: Core
    /// Location reports authorization each time the manager is created, including at launch
    /// on the login screen after a log out, and a visit saved then would greet the next
    /// account. Tests can replace it.
    var isSignedIn: () -> Bool = { SupabaseAPI.shared.isLoggedIn }
    /// Whose "Not now" the Always ask remembers. Tests can replace it.
    var currentUserId: () -> String? = { SupabaseAPI.shared.userId }
    /// Where the Always ask is remembered. Tests pass their own suite.
    var alwaysAskStore = AlwaysLocationAskStore()
    /// The clock for the "Not now" cooldown. Tests can replace it.
    var now: () -> Date = { Date() }
    private let geocoder = CLGeocoder()
    private let key = "lore.pendingVisit"
    private let visitLogKey = "lore.visitLog"
    private let minDwell: TimeInterval = 25 * 60

    override init() {
        super.init()
        manager.delegate = self
        loadPending()
        loadVisitLog()
    }

    /// Asks for When In Use location, once someone is signed in and only while the phone hasn't
    /// been asked yet. Core Location answers through `authorizationChanged`, which starts visit
    /// detection.
    func requestPermission() {
        guard isSignedIn(), visits.authorizationStatus == .notDetermined else { return }
        visits.requestWhenInUseAuthorization()
    }

    /// A session started: at launch with a stored session, or after a sign-in, sign-up or new
    /// password. Asks for location if it hasn't been asked (BB-24: the launch-time ask ran only
    /// for someone already signed in, so a person who signed up or signed in was never asked),
    /// then starts visit detection if it's allowed.
    func sessionDidStart() {
        // First run asks in its own step (5 of 6, `requestForFirstRun`), after a screen that says
        // why, so a new account isn't asked at sign-up (docs/emotion-guardrails.md).
        if asksAtSessionStart() { requestPermission() }
        startMonitoring()
        refreshAlwaysAsk()
    }

    /// False while this account's first run hasn't finished on this phone (step 5 asks instead), and
    /// after its Not now until a night is logged. Tests can replace it.
    var asksAtSessionStart: () -> Bool = {
        Onboarding.isDone && !LocationFirstRunNotNow.stands(userId: SupabaseAPI.shared.userId)
    }

    /// First run's step 5, "Turn on location": While Using now, and Always straight after it is
    /// granted (Ben's pick), when iOS shows its upgrade prompt once. False when nothing was asked
    /// (signed out, or the phone has answered already), so the step goes straight on.
    @discardableResult
    func requestForFirstRun() -> Bool {
        guard isSignedIn(), visits.authorizationStatus == .notDetermined else { return false }
        firstRunAlwaysPending = true
        visits.requestWhenInUseAuthorization()
        return true
    }

    /// Step 5 asked for While Using and the Always ask follows the answer.
    private(set) var firstRunAlwaysPending = false

    /// Goes up each time Core Location reports an answer, so step 5 knows iOS's prompt closed.
    @Published private(set) var authorizationAnswers = 0

    /// Starts visit detection when someone is signed in and location is allowed. Signing in
    /// calls it after the session is stored; log out and delete account stop it.
    func startMonitoring() {
        guard isSignedIn() else { return }
        let status = visits.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        visits.startMonitoringVisits()
    }
    /// Log out and delete account. Nothing is due for the next account until its session starts.
    func stopMonitoring() {
        visits.stopMonitoringVisits()
        alwaysAskDue = false
    }

    // MARK: Always (BB-25)

    /// Works out whether the Always ask is due for the signed-in account (`AlwaysLocationAsk`):
    /// only while location is While Using, iOS hasn't been asked for Always on this phone, and
    /// "Not now" isn't cooling down or used up.
    func refreshAlwaysAsk() {
        guard isSignedIn(), let uid = currentUserId(), !uid.isEmpty else {
            alwaysAskDue = false
            return
        }
        let notNows = alwaysAskStore.notNows(userId: uid)
        alwaysAskDue = AlwaysLocationAsk.shouldAsk(status: visits.authorizationStatus,
                                                   systemPromptShown: alwaysAskStore.systemPromptShown,
                                                   notNows: notNows, now: now())
    }

    /// "Continue" on the sheet: shows iOS's Always prompt. iOS shows it once per install, so the
    /// phone remembers it was asked and the sheet never comes back, for any account.
    func alwaysAskContinue() {
        alwaysAskDue = false
        guard visits.authorizationStatus == .authorizedWhenInUse else { return }
        alwaysAskStore.markSystemPromptShown()
        visits.requestAlwaysAuthorization()
    }

    /// "Not now", or the sheet swiped away: no ask for 7 days, then at most once more.
    func alwaysAskNotNow() {
        alwaysAskDue = false
        guard let uid = currentUserId(), !uid.isEmpty else { return }
        alwaysAskStore.recordNotNow(userId: uid, at: now())
    }

    /// Log out (and tests): forgets the detected visit and the visit log, which belong to the
    /// account that left.
    func clearPending() {
        savedVisit = nil
        UserDefaults.standard.removeObject(forKey: key)
        visitLog = []
        UserDefaults.standard.removeObject(forKey: visitLogKey)
    }

    private func loadVisitLog() {
        guard let data = UserDefaults.standard.data(forKey: visitLogKey),
              let log = try? JSONDecoder().decode([DraftVisit].self, from: data) else { return }
        visitLog = log
    }

    /// Adds a visit Core Location reported (or updates it: it reports arrival, then departure)
    /// to the log the morning draft reads (`NightVisitLog`). Only while someone is signed in,
    /// like the detected visit. `departure` is nil while the phone is still there.
    /// `accuracy` is in meters; negative when Core Location doesn't know.
    func logVisit(latitude: Double, longitude: Double, arrival: Date, departure: Date?, accuracy: Double? = nil) {
        // Core Location gives distantPast when it doesn't know when the visit began.
        guard isSignedIn(), arrival != Date.distantPast else { return }
        let visit = DraftVisit(arrival: arrival, departure: departure, latitude: latitude, longitude: longitude,
                               accuracy: accuracy, timeZoneId: TimeZone.current.identifier)
        visitLog = NightVisitLog.upsert(visit, into: visitLog, now: now())
        if let data = try? JSONEncoder().encode(visitLog) {
            UserDefaults.standard.set(data, forKey: visitLogKey)
        }
    }

    private func loadPending() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(PendingVisit.self, from: data) else { return }
        savedVisit = v
    }
    /// Not private so tests can put a visit in place.
    func savePending(_ v: PendingVisit) {
        guard visitMayReplace(savedArrival: savedVisit?.arrivedAt, with: v.arrivedAt) else { return }
        savedVisit = v
        if let data = try? JSONEncoder().encode(v) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let dwell: TimeInterval = visit.departureDate == Date.distantFuture
            ? Date().timeIntervalSince(visit.arrivalDate)
            : visit.departureDate.timeIntervalSince(visit.arrivalDate)
        let coord = visit.coordinate
        let accuracy = visit.horizontalAccuracy
        let arrival = visit.arrivalDate
        // Core Location's arrival report has no departure yet (distantFuture).
        let departure: Date? = visit.departureDate == Date.distantFuture ? nil : visit.departureDate
        Task { @MainActor in
            // Every visit goes in the draft's log, short ones too ("Were you here?").
            self.logVisit(latitude: coord.latitude, longitude: coord.longitude,
                          arrival: arrival, departure: departure, accuracy: accuracy)
            self.photoNudgeVisit(arrival: arrival, departure: departure)
            await self.visitDetected(coord: coord, arrival: arrival, dwell: dwell)
        }
    }

    /// The evening photo nudge's "Settled in somewhere good?" (`EveningNudgeScheduler`): only with
    /// Always location and someone signed in. Only the arrival time is kept, on the phone; the
    /// nudge never names the place.
    func photoNudgeVisit(arrival: Date, departure: Date?) {
        guard isSignedIn(), visits.authorizationStatus == .authorizedAlways,
              arrival != Date.distantPast else { return }
        if departure == nil {
            EveningNudgeScheduler.visitArrived(arrival)
        } else {
            EveningNudgeScheduler.visitDeparted(arrival: arrival)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        Task { @MainActor in
            self.authorizationChanged(status)
        }
    }

    /// Location permission changed, or the manager was just created. Starts visit detection
    /// only for a signed-in account (`startMonitoring`).
    func authorizationChanged(_ status: CLAuthorizationStatus) {
        if status == .authorizedAlways || status == .authorizedWhenInUse {
            startMonitoring()
        }
        if firstRunAlwaysPending, status != .notDetermined {
            firstRunAlwaysPending = false
            if FirstRunLocationAsk.asksAlwaysNext(after: status) {
                // iOS shows its Always prompt once per install, so the BB-25 sheet never comes back.
                alwaysAskStore.markSystemPromptShown()
                visits.requestAlwaysAuthorization()
            }
        }
        if status != .notDetermined { authorizationAnswers += 1 }
        // A While Using grant makes the Always ask due; Always or denied takes it away.
        refreshAlwaysAsk()
    }

    /// Core Location reported a visit. Saved only when it was long enough and someone is
    /// signed in; while signed out it is dropped before the place is looked up.
    func visitDetected(coord: CLLocationCoordinate2D, arrival: Date, dwell: TimeInterval) async {
        // Core Location says distantPast when it doesn't know the arrival: no night to put it on.
        guard isSignedIn(), dwell >= minDwell, arrival != Date.distantPast else { return }
        await recordVisit(coord: coord, arrival: arrival)
    }

    private func recordVisit(coord: CLLocationCoordinate2D, arrival: Date) async {
        let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let placemark = try? await geocoder.reverseGeocodeLocation(loc).first
        // Logged out while the place was being looked up: the visit isn't for whoever is next.
        guard isSignedIn() else { return }
        let name = placemark?.name ?? placemark?.thoroughfare ?? "a spot"
        let area = [placemark?.locality, placemark?.administrativeArea]
            .compactMap { $0 }.joined(separator: ", ")
        savePending(PendingVisit(placeName: name,
                                 area: area.isEmpty ? nil : area,
                                 arrivalISO: storedDayString(arrival),
                                 arrivedAt: arrival))
    }
}

// MARK: - First run's step 5

enum FirstRunLocationAsk {
    /// Always is asked right after While Using is granted, and only then (Allow Once also reads
    /// as While Using; iOS doesn't tell them apart).
    static func asksAlwaysNext(after status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse
    }

    /// What step 5 tells the flow about Core Location's answer so far.
    static func answer(_ status: CLAuthorizationStatus) -> PermissionAnswer {
        switch status {
        case .notDetermined: return .notAsked
        case .authorizedAlways, .authorizedWhenInUse: return .allowed
        default: return .denied
        }
    }
}

// MARK: - The ask before the Always ask (BB-25)

/// When the "Let Lore notice your nights out" sheet may come up. Pure, so tests can check it.
enum AlwaysLocationAsk {
    /// How long "Not now" keeps the sheet away.
    static let notNowCooldown: TimeInterval = 7 * 24 * 60 * 60
    /// "Not now" taps before Lore stops asking: the first ask, and one more after the cooldown.
    static let maxNotNows = 2

    /// True when the sheet is due: location is While Using (never when it's Always, denied,
    /// restricted or not asked yet), iOS hasn't shown its Always prompt on this phone, and
    /// "Not now" (`notNows`, oldest first) was tapped fewer than twice, the last time at least
    /// 7 days before `now`.
    static func shouldAsk(status: CLAuthorizationStatus, systemPromptShown: Bool,
                          notNows: [Date], now: Date) -> Bool {
        guard status == .authorizedWhenInUse, !systemPromptShown, notNows.count < maxNotNows else {
            return false
        }
        guard let last = notNows.last else { return true }
        return now.timeIntervalSince(last) >= notNowCooldown
    }

    /// True when RootView can put the sheet up without covering anything: Lore is in front,
    /// onboarding is done, no sheet or cover is open, and you're on a tab, not a screen pushed
    /// from one.
    static func isCalmMoment(appActive: Bool, onboardingDone: Bool, somethingPresented: Bool,
                             atTabRoot: Bool) -> Bool {
        appActive && onboardingDone && !somethingPresented && atTabRoot
    }
}

/// Where the Always ask is remembered. `UserDefaults.standard` in the app; tests pass a suite.
///
/// "Not now" is per account (`lore.alwaysAsk.notNow.<user id>`), like onboarding and the
/// morning debrief. Whether iOS's Always prompt was shown is for the whole phone
/// (`lore.alwaysAsk.systemPromptShown`): iOS shows it once per install, so a second account's
/// "Continue" would do nothing.
struct AlwaysLocationAskStore {
    static let systemPromptKey = "lore.alwaysAsk.systemPromptShown"
    static func notNowKey(userId: String) -> String { "lore.alwaysAsk.notNow.\(userId)" }

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var systemPromptShown: Bool { defaults.bool(forKey: Self.systemPromptKey) }
    func markSystemPromptShown() { defaults.set(true, forKey: Self.systemPromptKey) }

    /// When this account tapped "Not now", oldest first.
    func notNows(userId: String) -> [Date] {
        let stamps = defaults.array(forKey: Self.notNowKey(userId: userId)) as? [Double] ?? []
        return stamps.map { Date(timeIntervalSince1970: $0) }
    }

    func recordNotNow(userId: String, at date: Date) {
        let stamps = notNows(userId: userId).map(\.timeIntervalSince1970) + [date.timeIntervalSince1970]
        defaults.set(stamps, forKey: Self.notNowKey(userId: userId))
    }
}

/// The short explanation before iOS's Always prompt, in the same voice and parts as the
/// notification ask (`NotificationPrompt`): an accent glyph, plain copy that says what Lore does
/// and doesn't do, an accent button and a quiet "Not now". "Continue" shows iOS's prompt.
struct AlwaysLocationAskView: View {
    static let title = "Let Lore notice your nights out"
    static let bodyCopy = "With location set to Always, Lore can spot the places you visit and offer to log them the next morning. It only looks for places you stop at and never tracks your route."
    static let continueAction = "Continue"
    static let notNowAction = "Not now"
    /// Theme text styles, so the sheet follows Dynamic Type (tests check it scales).
    static let titleFont = Theme.title
    static let bodyFont = Theme.body

    /// Standard text: a sheet a bit over half the screen. Accessibility sizes: the whole screen,
    /// with the buttons after the copy (`ScreenWithActions`).
    static func detents(at size: DynamicTypeSize) -> Set<PresentationDetent> {
        size.isAccessibilitySize ? [.large] : [.fraction(0.6), .large]
    }

    let onContinue: () -> Void
    let onNotNow: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                Image(systemName: "location.fill")
                    .font(Theme.body).fontWeight(.semibold)
                    .foregroundColor(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.accentWash).clipShape(Circle())
                    .accessibilityHidden(true)
                Text(Self.title)
                    .font(Self.titleFont).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.bodyCopy)
                    .font(Self.bodyFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.spaceXL)
            .padding(.bottom, Theme.spaceLG)
        } actions: {
            VStack(spacing: Theme.spaceSM) {
                PrimaryButton(title: Self.continueAction, action: onContinue)
                Button(action: onNotNow) {
                    Text(Self.notNowAction)
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .padding(.top, Theme.spaceXS)
        }
        .padding(.horizontal, Theme.spaceXL)
        .padding(.vertical, Theme.spaceLG)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents(Self.detents(at: typeSize))
        .presentationDragIndicator(.visible)
    }
}

// MARK: - First run's Not now on location

/// Not now on first run's step 5, per account on this phone. Not now means not now: the next launch
/// doesn't put iOS's prompt up with no screen before it. Logging a night ends it
/// (docs/emotion-guardrails.md: "location once a night is logged").
enum LocationFirstRunNotNow {
    static func key(userId: String) -> String { "location.firstRunNotNow.\(userId)" }

    static func record(userId: String?, defaults: UserDefaults = .standard) {
        guard let userId, !userId.isEmpty else { return }
        defaults.set(true, forKey: key(userId: userId))
    }

    static func nightLogged(userId: String?, defaults: UserDefaults = .standard) {
        guard let userId, !userId.isEmpty else { return }
        defaults.removeObject(forKey: key(userId: userId))
    }

    static func stands(userId: String?, defaults: UserDefaults = .standard) -> Bool {
        guard let userId, !userId.isEmpty else { return false }
        return defaults.bool(forKey: key(userId: userId))
    }
}
