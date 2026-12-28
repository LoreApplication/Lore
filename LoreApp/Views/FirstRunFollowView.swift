import SwiftUI
import LoreCore

// First run's "Who can follow you?" (Dec 28 2026), between your nights and your people: before Lore looks
// for anyone you know. "Anyone on Lore" is picked already and is what a new account is, so going on with
// it sends nothing. "People you approve" is Settings' Private account, and counts as set only once the
// server has been asked and says so.

// MARK: - LoreCore's halves, for SwiftUI

/// Sends the answer to "Who can follow you?" for the account signed in (LoreCore's `FollowRuleSaving`).
@MainActor
final class FollowRuleSaver: ObservableObject {
    static let shared = FollowRuleSaver()

    let core: FollowRuleSaving
    /// "People you approve" was picked and isn't known to be saved.
    var isWaiting: Bool { core.isWaiting }

    init(core: FollowRuleSaving? = nil) {
        let core = core ?? FollowRuleSaving(save: { try await SupabaseAPI.shared.setAccountPrivate($0) },
                                            read: { try await SupabaseAPI.shared.fetchAccountPrivate() },
                                            userId: { SupabaseAPI.shared.userId })
        self.core = core
        core.onChange = { [weak self] in self?.objectWillChange.send() }
    }

    func retry() async { await core.retry() }
    func letGo() async { await core.letGo() }
}

/// The page (LoreCore's `FollowRulePage`).
@MainActor
final class FirstRunFollowModel: ObservableObject {
    let page: FollowRulePage

    init(saver: FollowRuleSaver? = nil, isNewAccount: Bool) {
        page = FollowRulePage(saver: (saver ?? .shared).core, isNewAccount: isNewAccount)
        page.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

// MARK: - The question

struct FirstRunFollowView: View {
    @ObservedObject var model: FirstRunFollowModel
    @ObservedObject private var saver: FollowRuleSaver
    let onBack: () -> Void
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: FirstRunFollowModel, saver: FollowRuleSaver? = nil,
         onBack: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.model = model
        _saver = ObservedObject(wrappedValue: saver ?? .shared)
        self.onBack = onBack
        self.onDone = onDone
    }

    private var isSaving: Bool { model.page.phase == .saving }

    private var note: String? {
        switch model.page.phase {
        case .notSaved(.approved): return FollowRuleCopy.notPrivateYet
        case .notSaved(.anyone): return FollowRuleCopy.notOpenYet
        case .picking, .saving: return model.page.couldNotCheck ? FollowRuleCopy.unknown : nil
        }
    }

    private var action: String {
        switch model.page.phase {
        case .picking: return FirstRunCopy.continueAction
        case .saving: return FollowRuleCopy.saving
        case .notSaved: return FollowRuleCopy.tryAgain
        }
    }

    var body: some View {
        FirstRunPage(step: PermissionStep.people.rawValue, onBack: isSaving ? nil : onBack) {
            FirstRunHeader(title: FollowRuleCopy.title, line: FollowRuleCopy.line)
            VStack(spacing: 12) {
                ForEach(FollowRule.allCases, id: \.self) { option($0) }
            }
            if let note {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.circle").font(.system(.body, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(note).font(.system(.subheadline)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(PermStyle.text)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("firstRun.followNote")
                .transition(.opacity)
            }
        } actions: {
            FirstRunButton(title: action, disabled: isSaving) { goOn() }
            if case .notSaved = model.page.phase {
                FirstRunQuietButton(title: FollowRuleCopy.goOn, action: onDone)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.page.phase)
        .task {
            // Saved while another step was up: Back doesn't say it isn't.
            model.page.saverChanged(isWaiting: saver.isWaiting)
            await model.page.load()
        }
        .onChange(of: saver.isWaiting) { _, waiting in model.page.saverChanged(isWaiting: waiting) }
        .onChange(of: note) { _, line in
            if let line { UIAccessibility.post(notification: .announcement, argument: line) }
        }
    }

    private func goOn() {
        Task { if await model.page.goOn() { onDone() } }
    }

    private func option(_ rule: FollowRule) -> some View {
        let on = model.page.picked == rule
        return Button {
            guard !on else { return }
            OnboardingHaptics.play(.chip)
            model.page.pick(rule)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(FollowRuleCopy.name(rule)).font(Facelift.Fonts.card(21, relativeTo: .title3))
                        .foregroundColor(PermStyle.text)
                    Text(FollowRuleCopy.detail(rule)).font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                mark(on)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(PermStyle.card))
            .overlay {
                if on {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(PermStyle.gradient, lineWidth: 2)
                } else {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(PermStyle.glassline)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.98))
        .disabled(isSaving)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(FollowRuleCopy.name(rule)). \(FollowRuleCopy.detail(rule))")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(rule == .anyone ? "firstRun.anyone" : "firstRun.approved")
    }

    @ViewBuilder private func mark(_ on: Bool) -> some View {
        if on {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundColor(PermStyle.ink)
                .frame(width: 24, height: 24).background(Circle().fill(PermStyle.gradient))
        } else {
            Circle().strokeBorder(PermStyle.text2.opacity(0.5), lineWidth: 1.5).frame(width: 24, height: 24)
        }
    }
}

// MARK: - Once first run is over

/// Over Feed and Profile while "People you approve" still isn't saved: what's true now, and Try again.
/// Closing it is for this launch only.
struct FollowRuleBanner: View {
    @ObservedObject private var saver = FollowRuleSaver.shared
    @State private var closed = false

    var body: some View {
        if saver.isWaiting, !closed {
            SyncBanner(message: FollowRuleCopy.notPrivateYetElsewhere,
                       onRetry: { Task { await saver.retry() } }) { closed = true }
        }
    }
}

/// RootView: tries an unsaved "People you approve" again when Lore opens, comes forward or is back online.
struct FollowRuleHost: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { await FollowRuleSaver.shared.retry() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await FollowRuleSaver.shared.retry() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in
                Task { await FollowRuleSaver.shared.retry() }
            }
    }
}

#if DEBUG
/// `first-run-follow`: as it opens. `-approved`: the other one picked. `-unsaved`: no connection, after
/// Continue. `-dark` for dark. No network: the server is made up.
struct FirstRunFollowShot: View {
    static let bases = ["first-run-follow", "first-run-follow-approved", "first-run-follow-unsaved"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String
    @StateObject private var saver: FollowRuleSaver
    @StateObject private var model: FirstRunFollowModel

    init(name: String) {
        self.name = name
        let unsaved = UnsavedPrivateChoice(defaults: UserDefaults(suiteName: "first-run-follow-shot") ?? .standard)
        unsaved.forget("shot")
        let saver = FollowRuleSaver(core: FollowRuleSaving(save: { _ in throw URLError(.notConnectedToInternet) },
                                                           read: { throw URLError(.notConnectedToInternet) },
                                                           userId: { "shot" }, unsaved: unsaved))
        _saver = StateObject(wrappedValue: saver)
        _model = StateObject(wrappedValue: FirstRunFollowModel(saver: saver, isNewAccount: true))
    }

    var body: some View {
        FirstRunFollowView(model: model, saver: saver, onBack: {}, onDone: {})
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
            .task {
                guard name.contains("approved") || name.contains("unsaved") else { return }
                model.page.pick(.approved)
                if name.contains("unsaved") { _ = await model.page.goOn() }
            }
    }
}
#endif
