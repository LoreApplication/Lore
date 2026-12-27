import SwiftUI
import UIKit
import LoreCore

// The one small row Lore asks for a permission with after onboarding, wherever it's asked: New night
// out, the morning draft, and after adding people to a night. When it shows and what it says are
// LoreCore's (`PermissionNudgeRule`). A screen puts a `PermissionNudgeSlot` where the row goes and
// hears back when something was answered.

/// What a row reads and asks. The night's come from `NightDraftSources.nudges`; tests and
/// screenshots pass their own.
struct PermissionNudgeServices {
    /// What iOS says now.
    var answers: @MainActor () -> PermissionNudgeAnswers
    /// Reads again what iOS only says after a wait (notifications).
    var refresh: @MainActor () async -> Void = {}
    /// Puts up iOS's own prompt.
    var ask: @MainActor (NudgePermission) async -> Void
    /// Lore's page in the Settings app.
    var openSettings: @MainActor () -> Void = {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
    var store = PermissionNudgeStore()
    var now: () -> Date = { Date() }

    /// Notifications, from iOS. Until the first read nothing is known, so nothing is asked.
    static var notifications: PermissionNudgeServices {
        PermissionNudgeServices(
            answers: {
                guard let status = PushManager.shared.status else { return PermissionNudgeAnswers() }
                return PermissionNudgeAnswers(notifications: PermissionStepsModel.answer(notifications: status))
            },
            refresh: { await PushManager.shared.refresh() },
            ask: { _ in await PushManager.shared.requestPermission() })
    }
}

/// What was answered on the rows, per account on this phone.
struct PermissionNudgeStore {
    static func key(userId: String) -> String { "lore.permissionNudges.\(userId)" }

    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    private var savedKey: String? {
        guard let id = userId(), !id.isEmpty else { return nil }
        return Self.key(userId: id)
    }

    init(defaults: UserDefaults = .standard, userId: @escaping () -> String? = { SupabaseAPI.shared.userId }) {
        self.defaults = defaults
        self.userId = userId
    }

    var log: PermissionNudgeLog {
        guard let savedKey, let data = defaults.data(forKey: savedKey) else { return PermissionNudgeLog() }
        return (try? JSONDecoder().decode(PermissionNudgeLog.self, from: data)) ?? PermissionNudgeLog()
    }

    func save(_ log: PermissionNudgeLog) {
        guard let savedKey, let data = try? JSONEncoder().encode(log) else { return }
        defaults.set(data, forKey: savedKey)
    }

    /// Reads what's kept, changes it and keeps it.
    func update(_ change: (inout PermissionNudgeLog) -> Void) {
        var next = log
        change(&next)
        save(next)
    }

    /// First run is over: a no it just heard isn't asked about again the same day.
    func finishOnboarding(at now: Date = Date()) {
        update { $0.finishOnboarding(at: now) }
    }
}

/// Where a screen's one permission row goes. Draws nothing unless the rule has something to ask.
struct PermissionNudgeSlot: View {
    let moment: PermissionNudgeMoment
    let services: PermissionNudgeServices
    /// Room above the row, only while there is one.
    let topSpacing: CGFloat
    /// iOS answered from the row, or it was turned on in Settings: the screen reads again.
    let onAnswered: (NudgePermission) -> Void

    @State private var answers: PermissionNudgeAnswers
    @State private var log: PermissionNudgeLog
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(moment: PermissionNudgeMoment, services: PermissionNudgeServices, topSpacing: CGFloat = 0,
         onAnswered: @escaping (NudgePermission) -> Void = { _ in }) {
        self.moment = moment
        self.services = services
        self.topSpacing = topSpacing
        self.onAnswered = onAnswered
        _answers = State(initialValue: services.answers())
        _log = State(initialValue: services.store.log)
    }

    private var nudge: PermissionNudge? {
        PermissionNudgeRule.nudge(for: moment, answers: answers, log: log, now: services.now())
    }

    var body: some View {
        VStack(spacing: 0) {
            if let nudge {
                PermissionNudgeRow(nudge: nudge, onTap: { tap(nudge) }, onClose: { close(nudge) })
                    .padding(.top, topSpacing)
                    .transition(.opacity)
                    // Seen counts, so the page about Always doesn't follow it (`offersAlways`).
                    .onAppear {
                        log.show(at: services.now())
                        services.store.save(log)
                    }
            }
        }
        .task {
            await services.refresh()
            answers = services.answers()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { @MainActor in await cameBack() }
        }
    }

    private func tap(_ nudge: PermissionNudge) {
        LNHaptics.selection()
        guard nudge.asksIOS else {
            services.openSettings()
            return
        }
        // Answered as iOS's prompt goes up, whichever way it goes: a no there never turns the row
        // into "Open Settings" on the spot.
        log.ask(nudge.permission, in: moment, at: services.now())
        services.store.save(log)
        Task { @MainActor in
            await services.ask(nudge.permission)
            answers = services.answers()
            onAnswered(nudge.permission)
        }
    }

    private func close(_ nudge: PermissionNudge) {
        LNHaptics.selection()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            log.close(nudge.permission, in: moment, at: services.now())
        }
        services.store.save(log)
    }

    /// Back in Lore, maybe from Settings: what was turned on there reaches the screen.
    @MainActor
    private func cameBack() async {
        let shown = nudge?.permission
        await services.refresh()
        answers = services.answers()
        if let shown, answers.allows(shown) { onAnswered(shown) }
    }
}

/// How the row looks: an icon, what they'd get, one button and an X.
struct PermissionNudgeRow: View {
    let nudge: PermissionNudge
    let onTap: () -> Void
    let onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var symbol: String {
        switch nudge.permission {
        case .photos: return "photo.on.rectangle"
        case .location: return "location"
        case .motion: return "figure.walk"
        case .notifications: return "bell"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // At accessibility sizes the words need the width.
            if !typeSize.isAccessibilitySize {
                IconInCircle(systemName: symbol, base: 40, cap: 60, fill: LN.fill, tint: LN.text)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    // Clear of the X.
                    Text(nudge.title).ln(15.5, .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.trailing, 30)
                    Text(nudge.detail).ln(13).foregroundColor(LN.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Button(action: onTap) {
                    Text(nudge.button).ln(14.5, .bold).foregroundColor(LN.pink)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LNPressStyle())
                .accessibilityIdentifier("nudge.button")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 3)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LN.card))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundColor(LN.text2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LNPressStyle())
            // Not "Close": that's the screen's own X.
            .accessibilityLabel(PermissionNudgeCopy.close)
            .accessibilityIdentifier("nudge.close")
        }
    }
}

/// "Want to know when Sam adds to this night?", right after people on Lore were added to a night. Takes no
/// room when there's nobody to hear from, or notifications are on. A name that was only typed can't
/// add anything, so it isn't one of `people`.
struct AddedPeopleNudge: View {
    let people: [SBFriend]
    var services: PermissionNudgeServices = .notifications

    var body: some View {
        PermissionNudgeSlot(moment: .addedPeople(people.map { WhoIcon(lore: $0).shortName }), services: services,
                            topSpacing: 12)
    }
}

#if DEBUG
/// The row in its places (`nudge-…`, `-dark` for dark): New night out (`location`, `location-off`),
/// the morning draft (`motion`), and the end of the add flow (`notifications`, and
/// the page about Always, `always`). Photos are in
/// `lognight-nophotos`, `lognight-photos-off` and `autodraft-photo-ask`. Made-up data; nothing is asked.
struct PermissionNudgeShotScreen: View {
    static let bases = ["nudge-location", "nudge-location-off", "nudge-motion", "nudge-notifications",
                        "nudge-always"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String
    @StateObject private var auth: AuthModel = {
        let auth = AuthModel()
        auth.currentUsername = AutoDraftShots.username
        return auth
    }()

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(LN.bg.ignoresSafeArea())
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    @ViewBuilder private var content: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "nudge-location": log(location: .notAsked)
        case "nudge-location-off": log(location: .denied)
        case "nudge-motion": AutoDraftShotScreen.debrief(AutoDraftShots.draft(motion: .notAsked), auth: auth)
        case "nudge-notifications": end
        case "nudge-always": AlwaysLocationPage(asksMotion: true, onContinue: {}, onNotNow: {})
        default: EmptyView()
        }
    }

    /// New night out the morning after Dec 12, with nothing in its photos.
    private func log(location: NudgeLocationAccess) -> some View {
        let sources = FixtureNightDraftSources()
        sources.locationAccess = location
        sources.clock = AutoDraftShots.morning
        var flow = FlowState()
        flow.date = AutoDraftShots.nightDate
        return LogNightView(flow: .constant(flow), auth: auth, onClose: {}, photoSource: sources, animatesIn: false,
                            clock: { AutoDraftShots.morning })
    }

    private var end: some View {
        let sam = SBFriend(id: "0de00000-0000-4000-8000-0000000000e3", username: "sam.k",
                           displayName: "Sam Park", avatarUrl: nil)
        let services = PermissionNudgeServices(answers: { PermissionNudgeAnswers(notifications: .notAsked) },
                                               ask: { _ in }, store: PermissionNudgeStore(userId: { nil }))
        return ShareEndView(data: ShareEndShotScreen.data,
                            headline: ShareEnding.headline(position: 2, total: 12, bucket: .loved,
                                                           passed: "Dinner at Dante", moment: nil),
                            onClose: {}, onWho: {}, animatesIn: false)
            .safeAreaInset(edge: .bottom, spacing: 0) { AddedPeopleNudge(people: [sam], services: services) }
            .padding(.horizontal, LN.edge).padding(.top, 6).padding(.bottom, 8)
    }
}
#endif
