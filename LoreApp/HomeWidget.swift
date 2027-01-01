import SwiftUI
import LoreCore
// Always there on iOS. The Linux type-check has no WidgetKit.
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Keeps the Home Screen widget's file (`WidgetSnapshotStore` in LoreCore) up to date: written as your
/// nights and plans change, gone when the account leaves this phone (`AuthModel`).
@MainActor
enum HomeWidget {
    /// Nil folder without the App Group (unsigned builds): nothing is kept. Tests use a folder of their own.
    static var store = WidgetSnapshotStore(folder: FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: ClipHandoff.appGroup))

    /// `owner` is the account the change is about: one that has left writes nothing.
    static func update(owner: String?, _ change: (inout WidgetSnapshot) -> Void) {
        guard owner != nil, SupabaseAPI.shared.isLoggedIn, isStillSignedIn(as: owner) else { return }
        if store.update(change) { redraw() }
    }

    /// Nights known to be Only me leave the Home Screen; nothing else changes.
    static func takeOffOnlyMe(in db: AppDatabase, owner: String?) {
        update(owner: owner) { $0.nights.removeAll { db.evenings[$0.id]?.privacy != nil } }
    }

    static func clear() {
        if store.clear() { redraw() }
    }

    /// Nobody is signed in as Lore opens (a phone restored from a backup, a log out cut short).
    /// "Can't tell", before the phone's first unlock, isn't "nobody".
    static func clearIfSignedOut() {
        guard !SupabaseAPI.shared.isLoggedIn, SupabaseAPI.shared.vault.isReadable else { return }
        clear()
    }

    private static func redraw() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshotStore.kind)
        #endif
    }

    /// Whether the widget is on this phone's Home Screen.
    nonisolated static func isOnHomeScreen() async -> Bool {
        #if canImport(WidgetKit)
        return await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { found in
                done.resume(returning: ((try? found.get()) ?? []).contains { $0.kind == WidgetSnapshotStore.kind })
            }
        }
        #else
        return false
        #endif
    }
}

/// The Home Screen widget, on RootView: what it draws, and the plan a tap on it opens.
struct HomeWidgetHost: ViewModifier {
    let model: AppModel
    let isBusy: () -> Bool

    func body(content: Content) -> some View {
        content
            .modifier(HomeWidgetFeed(model: model))
            .modifier(PlanPageHost(isBusy: isBusy))
    }
}

/// Hands the widget your nights once they've loaded, and your plans once they're read.
@MainActor
struct HomeWidgetFeed: ViewModifier {
    @ObservedObject var model: AppModel
    @ObservedObject private var plans = WeekPlans.shared
    @Environment(\.scenePhase) private var scenePhase
    /// The account this RootView is for.
    @State private var owner = SupabaseAPI.shared.userId
    @State private var plansAsked: Date?

    private struct Nights: Equatable {
        let loaded: Bool
        let saved: Bool
        let revision: Int
    }

    init(model: AppModel) { self.model = model }

    func body(content: Content) -> some View {
        content
            // Straight away: a night just made Only me, or deleted, must not wait on the Home Screen.
            .onChange(of: Nights(loaded: model.serverLibraryApplied, saved: model.isShowingSavedLibrary, revision: model.dbRevision),
                      initial: true) { _, now in
                guard now.loaded else {
                    // The phone's own copy can be older than the widget: it only ever takes one off.
                    if now.saved { HomeWidget.takeOffOnlyMe(in: model.db, owner: owner) }
                    return
                }
                let nights = WidgetSnapshot.nights(from: model.db)
                HomeWidget.update(owner: owner) { $0.nights = nights }
            }
            .onChange(of: plans.forWidget, initial: true) { _, found in
                guard let found else { return }
                HomeWidget.update(owner: owner) { $0.plans = found }
            }
            .task(id: scenePhase) { await readPlans() }
    }

    /// Plans are otherwise read only on Explore: one cancelled since would stay on the Home Screen.
    /// Only for someone who has the widget, and every ten minutes at most.
    private func readPlans() async {
        guard LaunchFlags.weekRhythm, scenePhase == .active, SupabaseAPI.shared.isLoggedIn,
              plansAsked.map({ Date().timeIntervalSince($0) > 600 }) ?? true, await HomeWidget.isOnHomeScreen() else { return }
        plansAsked = Date()
        await plans.refresh()
    }
}

// MARK: - A tap on a plan

/// The plan the widget asked for (`PlanPageLink`), until RootView can open it.
final class PlanPageRouter: ObservableObject {
    static let shared = PlanPageRouter()
    @Published var planId: String?
}

/// Opens that plan's page, once nothing else is on screen.
@MainActor
struct PlanPageHost: ViewModifier {
    let isBusy: () -> Bool
    @ObservedObject private var router = PlanPageRouter.shared
    @State private var open: WeekOpenPlan?
    @State private var isGone = false

    init(isBusy: @escaping () -> Bool) { self.isBusy = isBusy }

    func body(content: Content) -> some View {
        content
            .task(id: router.planId) { await openPlan() }
            // The same page Your plans opens.
            .sheet(item: $open) { plan in
                if WeekPlans.shared.canMake {
                    PlanInviteSheet(open: plan, onClose: { open = nil })
                } else {
                    WeekPlanSheet(open: plan, plans: WeekPlans.shared) { open = nil }
                }
            }
            .alert(PlanPageLink.goneTitle, isPresented: $isGone) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(PlanPageLink.goneMessage)
            }
    }

    private func openPlan() async {
        guard let id = router.planId else { return }
        let plans = WeekPlans.shared
        if plans.open(id) == nil { await plans.refresh() }
        repeat {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
        } while isBusy() || UIApplication.shared.applicationState != .active
        open = plans.open(id)
        isGone = open == nil
        // Last: clearing it restarts (cancels) this task.
        router.planId = nil
    }
}
