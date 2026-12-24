import SwiftUI
import UIKit
import LoreCore

// The first You and the first feed open full, once, for an account made on this phone. What plays
// when, and the made-up nights, are LoreCore's `LoreIntro`; the views are in LoreIntroViews.swift.
// All this keeps is which of the two pages is still to come, on this phone.

@MainActor
final class LoreIntroStore: ObservableObject {
    static let shared = LoreIntroStore()

    /// What's on the full You page. Nil: the real page.
    @Published private(set) var you: YouIntroStage?
    /// The same for the feed.
    @Published private(set) var feed: FeedIntroStage?
    /// "What's yours?" over their own page, until they leave it.
    @Published private(set) var asks = false
    /// That line has its place on the real page while the full one is still over it, so nothing moves
    /// as one fades into the other.
    var showsQuestion: Bool { you != nil || asks }
    /// The tab their own page is on when it shows (`ProfileV2OwnPage`).
    @Published private(set) var landing: ProfileV2Tab?
    private(set) var person = LoreIntroPerson.riley

    private let defaults: UserDefaults
    private let userId: () -> String?
    private let ownName: () -> String
    private let reduceMotion: @MainActor () -> Bool
    private let voiceOver: @MainActor () -> Bool
    private let announce: @MainActor (String) -> Void
    private let sleep: (Double) async -> Void

    private var tab: AppTab?
    private var covered = false
    /// Nil while the feed doesn't know (loading, offline, or another card is asking something).
    private var feedIsEmpty: Bool?
    private var youSteps: [LoreIntroStep<YouIntroStage>] = []
    private var playing: Task<Void, Never>?

    init(defaults: UserDefaults = .standard,
         userId: @escaping () -> String? = { SupabaseAPI.shared.userId },
         ownName: @escaping () -> String = { FirstRunName.kept },
         reduceMotion: @escaping @MainActor () -> Bool = { UIAccessibility.isReduceMotionEnabled },
         voiceOver: @escaping @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning },
         announce: @escaping @MainActor (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) },
         sleep: @escaping (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.defaults = defaults
        self.userId = userId
        self.ownName = ownName
        self.reduceMotion = reduceMotion
        self.voiceOver = voiceOver
        self.announce = announce
        self.sleep = sleep
    }

    // MARK: What's still to come

    var pending: Set<LoreIntroPlace> {
        guard let key = LoreIntro.key(userId: userId()) else { return [] }
        return Set((defaults.stringArray(forKey: key) ?? []).compactMap(LoreIntroPlace.init(rawValue:)))
    }

    /// First run is over. Both pages are due, once ever, and only for an account made on this phone:
    /// first run also shows when someone signs in on a new one.
    func firstRunFinished(isNewAccount: Bool) {
        guard isNewAccount, let key = LoreIntro.key(userId: userId()), defaults.object(forKey: key) == nil else { return }
        defaults.set(LoreIntroPlace.allCases.map(\.rawValue), forKey: key)
    }

    /// True when `place` was due. It never is again.
    private func take(_ place: LoreIntroPlace) -> Bool {
        var left = pending
        guard left.remove(place) != nil, let key = LoreIntro.key(userId: userId()) else { return false }
        defaults.set(left.map(\.rawValue).sorted(), forKey: key)
        person = .pick(ownName: ownName())
        return true
    }

    // MARK: You

    /// They opened You. True when this is its first time, full page or not (`landing` is set).
    @discardableResult
    func openedYou(nightCount: Int) -> Bool {
        guard take(.you), nightCount < LoreIntro.nightsToSkip else { return false }
        let ending = YouIntroEnding(nightCount: nightCount)
        landing = ending.tab
        if voiceOver() {
            speak(.you)
            return true
        }
        youSteps = LoreIntro.you(ending, reduceMotion: reduceMotion())
        playYou(youSteps)
        return true
    }

    private func playYou(_ steps: [LoreIntroStep<YouIntroStage>]) {
        play(steps, show: { [weak self] stage in
            guard let self else { return }
            // There at once when the page opens; soft from then on.
            if self.you == nil {
                self.you = stage
            } else {
                let seconds = stage.facesLeft.map { $0 < 5 } == true ? LoreIntro.faceFade : LoreIntro.cardFade
                withAnimation(.easeInOut(duration: seconds)) { self.you = stage }
            }
        }, done: { [weak self] in self?.settleYou() })
    }

    /// Their own page, and the question.
    private func settleYou() {
        playing?.cancel()
        withAnimation(.easeInOut(duration: LoreIntro.settle)) {
            you = nil
            asks = true
        }
    }

    // MARK: The feed

    func feedKnows(isEmpty: Bool?) {
        feedIsEmpty = isEmpty
        playFeedIfDue()
    }

    /// The first time the feed is on screen and knows what it has: with nothing in it, it plays; with
    /// a night in it, it never will.
    private func playFeedIfDue() {
        if feed != nil {
            if feedIsEmpty == false { settleFeed() }
            return
        }
        guard tab == .feed, !covered, let feedIsEmpty, take(.feed), feedIsEmpty else { return }
        if voiceOver() { return speak(.feed) }
        play(LoreIntro.feed(reduceMotion: reduceMotion()), show: { [weak self] stage in
            guard let self else { return }
            if self.feed == nil {
                self.feed = stage
            } else {
                withAnimation(.easeInOut(duration: LoreIntro.faceFade)) { self.feed = stage }
            }
        }, done: { [weak self] in self?.settleFeed() })
    }

    private func settleFeed() {
        playing?.cancel()
        withAnimation(.easeInOut(duration: LoreIntro.faceFade)) { feed = nil }
    }

    // MARK: Ways out

    /// A tap or the start of a scroll. The full You page lets go; anything already letting go is over.
    func touched() {
        if feed != nil { return settleFeed() }
        guard let you else { return }
        if you == .full, youSteps.count > 1 {
            playing?.cancel()
            playYou(Array(youSteps.dropFirst()))
        } else {
            settleYou()
        }
    }

    /// Where they are now. Leaving the page, or anything opening over it, ends it.
    func show(tab: AppTab, covered: Bool) {
        self.tab = tab
        self.covered = covered
        if tab != .profile || covered { endYou() }
        if tab != .feed || covered, feed != nil {
            playing?.cancel()
            feed = nil
        }
        playFeedIfDue()
    }

    /// Lore left the screen, or the account signed out.
    func end() {
        endYou()
        playing?.cancel()
        if feed != nil { feed = nil }
    }

    private func endYou() {
        if you != nil {
            playing?.cancel()
            you = nil
        }
        if asks { asks = false }
        if landing != nil { landing = nil }
    }

    // MARK: Playing

    /// The first stage shows before this returns, so the real page never flashes first.
    private func play<Stage: Equatable & Sendable>(_ steps: [LoreIntroStep<Stage>],
                                                   show: @escaping @MainActor (Stage) -> Void,
                                                   done: @escaping @MainActor () -> Void) {
        guard let first = steps.first else { return done() }
        show(first.stage)
        let sleep = self.sleep
        playing = Task { @MainActor in
            await sleep(first.seconds)
            for step in steps.dropFirst() {
                guard !Task.isCancelled else { return }
                show(step.stage)
                await sleep(step.seconds)
            }
            guard !Task.isCancelled else { return }
            done()
        }
    }

    /// After the page itself has been announced, or it would be cut off.
    private func speak(_ place: LoreIntroPlace) {
        let announce = self.announce, sleep = self.sleep
        Task { @MainActor in
            await sleep(1)
            announce(LoreIntroCopy.spoken(place))
        }
    }
}

// MARK: - RootView's side

/// Tells the store where they are.
struct LoreIntroHost: ViewModifier {
    let tab: AppTab
    let covered: Bool
    @Environment(\.scenePhase) private var scenePhase

    private struct Place: Equatable {
        let tab: AppTab
        let covered: Bool
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Place(tab: tab, covered: covered), initial: true) { _, at in
                LoreIntroStore.shared.show(tab: at.tab, covered: at.covered)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { LoreIntroStore.shared.end() }
            }
            .onDisappear { LoreIntroStore.shared.end() }
    }
}
