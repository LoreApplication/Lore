import SwiftUI
import LoreCore

// Report and block (CB-32): the "…" menu on someone else's night, comment or account row,
// the report sheet it opens, and the Blocked people list on Profile.
//
// To add the menu somewhere new, build a `ReportTarget` and drop in
// `ModerationMenu(target:)`. It shows nothing for your own content, for sample content,
// and when logged out, so the call site needs no checks of its own.

/// What a block does, in one sentence. Shown before blocking and above the blocked list.
private let blockConsequence = BlockCopy.consequence

// MARK: - Menu

/// Report and Block for one night, comment or account.
struct ModerationMenu: View {
    let target: ReportTarget
    /// True draws the round button used on feed cards; false a bare glyph for rows and nav bars.
    var circled = true
    /// The 44 pt glass circle of a night page's top bar, over its sky.
    var onGlass = false
    /// Runs once a block is saved, for a view that should close or reload when that happens.
    var onBlocked: (() -> Void)? = nil
    /// The feed card's •••: Share first, on any night (your own too), then Report and Block.
    /// The menu then shows even when there's nothing to report.
    var onShare: (() -> Void)? = nil
    /// "Try this night", first in the menu (straight to the share sheet). Nil hides it: not
    /// offered on this night (`TryThisNight.isOffered`).
    var onTry: (() -> Void)? = nil
    /// "Only me", on a night of your own.
    var onOnlyMe: ((OnlyMeRequest) -> Void)? = nil
    /// Set when you're tagged on this night: adds "Leave this night" (just above Report), which
    /// turns this on. The caller shows the question with `.leaveNight(_:isPresented:onLeft:)`. A
    /// binding, not a second closure: callers pass `onBlocked` as a trailing closure.
    var confirmLeave: Binding<Bool>? = nil
    /// Set on the profile of someone who follows you: adds "Remove follower", which turns this on.
    /// The caller asks, with `.removeFollowerConfirmation(_:)`.
    var askRemoveFollower: Binding<Bool>? = nil

    @State private var showReport = false
    @State private var confirmBlock = false
    @State private var blocking = false
    @State private var errorText: String? = nil

    var body: some View {
        if target.isActionable || onShare != nil || onTry != nil || onOnlyMe != nil {
            Menu {
                ForEach(feedCardMenuItems(canModerate: target.isActionable, canTry: onTry != nil)
                            .filter { $0 != .share || onShare != nil },
                        id: \.self) { item in
                    switch item {
                    case .tryThisNight:
                        Button(action: { onTry?() }) {
                            Label(TryThisNight.title, systemImage: "paperplane")
                        }
                    case .share:
                        Button(action: { onShare?() }) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    case .report:
                        // Only with Report (someone else's night), as before the feed card's
                        // Share and Try this night joined the menu.
                        if let confirmLeave {
                            Button(action: { confirmLeave.wrappedValue = true }) {
                                Label("Leave this night", systemImage: "person.crop.circle.badge.minus")
                            }
                        }
                        if let askRemoveFollower {
                            Button(action: { askRemoveFollower.wrappedValue = true }) {
                                Label(FollowersCopy.menuItem, systemImage: "person.badge.minus")
                            }
                        }
                        Button(action: { showReport = true }) {
                            Label(target.reportLabel, systemImage: "flag")
                        }
                    case .block:
                        Button(role: .destructive, action: { confirmBlock = true }) {
                            Label("Block \(target.handle)", systemImage: "hand.raised")
                        }
                    }
                }
                if let onOnlyMe, case .night(let id, _, _) = target { OnlyMeMenuItem(nightId: id, ask: onOnlyMe) }
            } label: {
                glyph
            }
            .disabled(blocking)
            .failureHaptic(errorText)
            .accessibilityLabel(target.isActionable ? "More options for \(target.handle)" : "More options")
            .sheet(isPresented: $showReport) {
                ReportSheet(target: target, isPresented: $showReport, onBlocked: onBlocked)
            }
            .confirmationDialog(BlockCopy.question(handle: target.handle), isPresented: $confirmBlock,
                                titleVisibility: .visible) {
                Button(BlockCopy.confirmAction, role: .destructive) { block() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(BlockCopy.questionMessage)
            }
            // Same pattern as a failed save from a bookmark: there is no row to put the line in.
            .alert("Couldn't block", isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    @ViewBuilder private var glyph: some View {
        if onGlass {
            FaceliftCircle(symbol: "ellipsis", glass: true)
        } else {
            Image(systemName: "ellipsis")
                .font(onShare == nil && onTry == nil ? Theme.caption : Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.textSecondary)
                .roundGlyph(filled: circled)
                // The full 44 pt everywhere: beside a comment, a person and a request it was 34.
                .minTapTarget()
        }
    }

    private func block() {
        guard !blocking else { return }
        blocking = true
        Task { @MainActor in
            do {
                try await BlockList.shared.block(target.userId)
                onBlocked?()
            } catch {
                errorText = plainMessage(error, fallback: "Couldn't block that account. Try again.")
            }
            blocking = false
        }
    }
}

// MARK: - Long-press menu

extension View {
    /// Report and Block on a long press, for a row that also has the ••• (`ModerationMenu`), such
    /// as a comment. Nothing on your own content, on sample content, or when logged out.
    func moderationContextMenu(_ target: ReportTarget?, onBlocked: (() -> Void)? = nil) -> some View {
        modifier(ModerationContextMenu(target: target, onBlocked: onBlocked))
    }
}

/// The long-press twin of `ModerationMenu`: the same Report sheet and the same Block question.
struct ModerationContextMenu: ViewModifier {
    let target: ReportTarget?
    var onBlocked: (() -> Void)? = nil

    @State private var showReport = false
    @State private var confirmBlock = false
    @State private var blocking = false
    @State private var errorText: String? = nil

    @ViewBuilder
    func body(content: Content) -> some View {
        if let target, !moderationMenuItems(canModerate: target.isActionable).isEmpty {
            content
                .contextMenu {
                    ForEach(moderationMenuItems(canModerate: target.isActionable), id: \.self) { item in
                        if item == .block {
                            Button(role: .destructive, action: { confirmBlock = true }) {
                                Label("Block \(target.handle)", systemImage: "hand.raised")
                            }
                            .disabled(blocking)
                        } else {
                            Button(action: { showReport = true }) {
                                Label(target.reportLabel, systemImage: "flag")
                            }
                        }
                    }
                }
                .sheet(isPresented: $showReport) {
                    ReportSheet(target: target, isPresented: $showReport, onBlocked: onBlocked)
                }
                .confirmationDialog(BlockCopy.question(handle: target.handle), isPresented: $confirmBlock,
                                    titleVisibility: .visible) {
                    Button(BlockCopy.confirmAction, role: .destructive) { block(target) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(BlockCopy.questionMessage)
                }
                .failureHaptic(errorText)
                .alert("Couldn't block", isPresented: Binding(
                    get: { errorText != nil },
                    set: { if !$0 { errorText = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorText ?? "")
                }
        } else {
            content
        }
    }

    private func block(_ target: ReportTarget) {
        guard !blocking else { return }
        blocking = true
        Task { @MainActor in
            do {
                try await BlockList.shared.block(target.userId)
                onBlocked?()
            } catch {
                errorText = plainMessage(error, fallback: "Couldn't block that account. Try again.")
            }
            blocking = false
        }
    }
}

// MARK: - Leave a night

extension View {
    /// Asks "Leave this night?" and takes you off it: `nightId` is the friend's night, not your
    /// copy. `onLeft` runs once the server has done it; a failure shows an alert.
    func leaveNight(_ nightId: String, isPresented: Binding<Bool>,
                    onLeft: @escaping () -> Void = {}) -> some View {
        modifier(LeaveNightConfirmation(nightId: nightId, isPresented: isPresented, onLeft: onLeft))
    }
}

struct LeaveNightConfirmation: ViewModifier {
    static let message = "Your tags come off, and your friend can't tag you on it again unless you rejoin. Your own night, likes and comments stay. If you don't follow your friend, you won't see their night anymore."

    let nightId: String
    @Binding var isPresented: Bool
    let onLeft: () -> Void

    @State private var leaving = false
    @State private var errorText: String? = nil

    func body(content: Content) -> some View {
        content
            .question("Leave this night?", message: Self.message, action: "Leave",
                      isPresented: $isPresented, onConfirm: leave)
            .failureHaptic(errorText)
            // Same pattern as a failed block: the card has no line to put this in.
            .alert("Couldn't leave", isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        Task { @MainActor in
            errorText = await leaveFriendsNight(id: nightId)
            if errorText == nil { onLeft() }
            leaving = false
        }
    }
}

/// "You left this night." with the way back beside it: Undo right after leaving, Rejoin later.
/// Show it while `LeftNightsStore` has the night. It goes away once you are back on it.
struct LeftNightLine: View {
    let text: String
    let night: LeftNight
    var onRejoined: () -> Void = {}

    @State private var rejoining = false
    @State private var errorText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) { parts }
                VStack(alignment: .leading, spacing: 0) { parts }
            }
            if let errorText {
                Text(errorText)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .failureHaptic(errorText)
    }

    @ViewBuilder private var parts: some View {
        Text(text)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
        Button(action: rejoin) {
            Text(night.actionTitle)
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                .underline()
                .minTapTarget(alignment: .leading)
        }
        .disabled(rejoining)
        .accessibilityLabel(night.justLeft ? "Undo, put me back on this night" : "Rejoin this night")
    }

    private func rejoin() {
        guard !rejoining else { return }
        rejoining = true
        Task { @MainActor in
            errorText = await rejoinFriendsNight(id: night.nightId)
            if errorText == nil { onRejoined() }
            rejoining = false
        }
    }
}

// MARK: - Report sheet

/// The Report sheet's state and its two requests. The rules (what may happen next) are LoreCore's
/// `ReportFlow`; this runs the calls. The calls are passed in, so tests run it on fakes.
@MainActor
final class ReportSheetModel: ObservableObject {
    @Published private(set) var flow: ReportFlow
    @Published var reason: ReportReason?
    @Published var note: String
    /// "Block @name?" is showing. Nothing is blocked while it is.
    @Published var asksToBlock = false

    private let submit: @MainActor (ReportReason, String) async throws -> Void
    private let blockAccount: @MainActor () async throws -> Void

    init(flow: ReportFlow = ReportFlow(), reason: ReportReason? = nil, note: String = "",
         submit: @escaping @MainActor (ReportReason, String) async throws -> Void,
         block: @escaping @MainActor () async throws -> Void) {
        self.flow = flow
        self.reason = reason
        self.note = note
        self.submit = submit
        self.blockAccount = block
    }

    /// The real calls: the report to Supabase, the block through `BlockList`.
    convenience init(target: ReportTarget) {
        self.init(submit: { reason, note in
                      try await SupabaseAPI.shared.submitReport(target, reason: reason, note: note)
                  },
                  block: { try await BlockList.shared.block(target.userId) })
    }

    /// Send report, or Try again. Does nothing without a reason, or while a send is on its way.
    func send() async {
        guard let reason, flow.startSending(reasonPicked: true) else { return }
        do {
            try await submit(reason, note)
            flow.sendSucceeded()
        } catch {
            flow.sendFailed(plainMessage(error, fallback: "Couldn't send your report. Try again."))
        }
    }

    /// The "Block @name" button. It only asks: nothing is blocked until `confirmBlock`.
    func askToBlock() {
        if flow.askToBlock() { asksToBlock = true }
    }

    /// Cancel on the question, or it was swiped away: nothing is blocked.
    func cancelBlock() {
        asksToBlock = false
        flow.cancelBlock()
    }

    /// Block on the question: makes the one block call. True once the block is saved.
    @discardableResult
    func confirmBlock() async -> Bool {
        asksToBlock = false
        guard flow.confirmBlock() else { return false }
        do {
            try await blockAccount()
            flow.blockSucceeded()
            return true
        } catch {
            flow.blockFailed(plainMessage(error, fallback: "Couldn't block that account. Try again."))
            return false
        }
    }
}

/// Pick a reason, add a note if you want, send. While it sends, the button says "Sending…" and the
/// sheet stays put; if it fails, a box says the report wasn't sent, with Try again. Once it's in,
/// the page says "Report sent" with a check, and offers to block the account, which asks first.
struct ReportSheet: View {
    let target: ReportTarget
    @Binding var isPresented: Bool
    var onBlocked: (() -> Void)? = nil

    @ObservedObject private var blocks = BlockList.shared
    @StateObject private var model: ReportSheetModel
    @FocusState private var noteFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Where the page scrolls when the state changes, so the answer is on screen at XL too.
    private static let sendID = "report.send"
    private static let sentID = "report.sent"
    private static let doneID = "report.done"

    /// `model` is for screenshots and tests; the app leaves it out.
    init(target: ReportTarget, isPresented: Binding<Bool>, onBlocked: (() -> Void)? = nil,
         model: ReportSheetModel? = nil) {
        self.target = target
        _isPresented = isPresented
        self.onBlocked = onBlocked
        _model = StateObject(wrappedValue: model ?? ReportSheetModel(target: target))
    }

    private var flow: ReportFlow { model.flow }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spaceLG) {
                        if flow.isSent { sentPage } else { form }
                    }
                    .padding(18)
                }
                // A tick later, so a page that just swapped in (Report sent) has laid out.
                .onChange(of: flow.submit) { _, _ in DispatchQueue.main.async { scroll(proxy, for: .submit) } }
                .onChange(of: flow.block) { _, _ in DispatchQueue.main.async { scroll(proxy, for: .block) } }
                // Screenshots open on a later state; in the app the sheet opens on the form.
                .onAppear { DispatchQueue.main.async { scroll(proxy, for: .any, animated: false) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background.ignoresSafeArea())
            // The page itself says "Report sent", so the title doesn't say it again.
            .navigationTitle(target.reportLabel)
            .navigationBarTitleDisplayMode(.inline)
            // A solid bar: iOS 26's see-through one let the page's text show behind the title.
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !flow.isSent {
                        Button("Cancel") { isPresented = false }
                            .foregroundColor(flow.canClose ? Theme.textSecondary : Theme.border)
                            .disabled(!flow.canClose)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    // At the accessibility sizes the page's own Done is below the first screen.
                    if flow.isSent && big {
                        Button("Done") { isPresented = false }
                            .foregroundColor(flow.canClose ? Theme.accent : Theme.border)
                            .disabled(!flow.canClose)
                    }
                }
            }
        }
        // Not while the report or a block is on its way: closing then would leave you guessing.
        .interactiveDismissDisabled(!flow.canClose)
        .question(blockQuestion.title, message: blockQuestion.message,
                  action: BlockCopy.confirmAction, isPresented: $model.asksToBlock,
                  onConfirm: confirmBlock, onCancel: { model.cancelBlock() })
        .onChange(of: flow.isSent) { _, sent in
            guard sent else { return }
            noteFocused = false
            UIAccessibility.post(notification: .announcement, argument: "Report sent.")
        }
        .onChange(of: flow.sendFailure) { _, failure in
            guard let failure else { return }
            UIAccessibility.post(notification: .announcement, argument: "Your report wasn't sent. \(failure)")
        }
    }

    // MARK: The form

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: "What's wrong?")
            WrapHStack(spacing: 7) {
                ForEach(ReportReason.allCases) { option in
                    let on = model.reason == option
                    Button(action: { model.reason = option }) {
                        Text(option.label)
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(on ? Theme.accent : Theme.surface)
                            .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                            .clipShape(Capsule())
                            .minTapTarget()
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .disabled(!flow.canEdit)
        // Locked while it sends: dimmed, so it reads as locked.
        .opacity(flow.canEdit ? 1 : 0.5)

        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: "Anything to add? (optional)")
                // Dims with the field while it sends, as "What's wrong?" does.
                .opacity(flow.canEdit ? 1 : 0.5)
            TextField("A sentence about what happened…", text: $model.note,
                      prompt: Text("A sentence about what happened…").foregroundColor(Theme.textSecondary),
                      axis: .vertical)
                .font(Theme.body)
                .foregroundColor(Theme.text)
                .tint(Theme.accent)
                .lineLimit(3...6)
                .focused($noteFocused)
                .padding(Theme.spaceMD)
                .background(Theme.surface).cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.fieldBorder, lineWidth: 1))
                .disabled(!flow.canEdit)
                .opacity(flow.canEdit ? 1 : 0.5)
            Text("Only the Lore team sees reports. \(sentenceHandle) isn't told.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            if let failure = flow.sendFailure {
                problem("Your report wasn't sent.", failure)
            }
            PrimaryButton(title: flow.sendTitle,
                          disabled: !flow.canSend(reasonPicked: model.reason != nil),
                          busy: flow.isSending) {
                noteFocused = false
                Task { await model.send() }
            }
            .padding(.top, Theme.spaceXS)
        }
        .id(Self.sendID)
    }

    // MARK: Sent

    @ViewBuilder
    private var sentPage: some View {
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.display)
                .imageScale(.large)
                .foregroundColor(Theme.accent)
                // Big enough to see at a glance; capped so it doesn't push the words off screen at XL.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.bottom, Theme.spaceXS)
            Text("Report sent")
                .font(Theme.title).foregroundColor(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("Thanks for telling us. The Lore team will take a look.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
            Text("\(sentenceHandle) isn't told.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spaceMD)
        .accessibilityElement(children: .combine)
        .id(Self.sentID)

        if blocks.contains(target.userId) && !flow.isBlocking {
            Text("\(sentenceHandle) is blocked.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .frame(maxWidth: .infinity)
        } else if flow.offersBlock || flow.isBlocking {
            blockOffer
        }

        PrimaryButton(title: "Done", disabled: !flow.canClose) { isPresented = false }
            .padding(.top, Theme.spaceXS)
            .id(Self.doneID)
    }

    /// "Block @name", under a line. Tapping it asks "Block @name?" first (`ReportFlow`).
    private var blockOffer: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Rectangle().fill(Theme.border).frame(height: 1)
                .padding(.bottom, Theme.spaceXS)
            Text(BlockCopy.offer)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(blockConsequence)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { model.askToBlock() }) {
                HStack(spacing: Theme.spaceSM) {
                    if flow.isBlocking { ProgressView().tint(Theme.textSecondary) }
                    Text(flow.isBlocking ? "Blocking…" : BlockCopy.button(handle: target.handle, accessibility: big))
                }
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(flow.isBlocking ? Theme.textSecondary : Theme.destructive)
                .multilineTextAlignment(.center)
                .padding(.vertical, Theme.spaceMD)
                .padding(.horizontal, Theme.spaceSM)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG)
                    .stroke(Theme.fieldBorder, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(flow.isBlocking)
            // VoiceOver always hears who, even when the XL button just says "Block".
            .accessibilityLabel(flow.isBlocking ? "Blocking \(target.handle)" : "Block \(target.handle)")
            .padding(.top, Theme.spaceXS)
            if let failure = flow.blockFailure {
                problem("They aren't blocked.", failure)
                    // The same gap above the box as between it and Done.
                    .padding(.top, Theme.spaceMD)
            }
        }
    }

    // MARK: Parts

    /// Accessibility text sizes, where a long handle in big type breaks mid-word.
    private var big: Bool { typeSize.isAccessibilitySize }

    private var blockQuestion: (title: String, message: String) {
        BlockCopy.questionText(handle: target.handle, accessibility: big)
    }

    private enum ScrollCause { case submit, block, any }

    /// Brings the answer on screen: the send button (Sending…, or the failure box above it), the
    /// top of the sent page, or the block button (Blocking…, or its failure box) down to Done.
    private func scroll(_ proxy: ScrollViewProxy, for cause: ScrollCause, animated: Bool = true) {
        let target: (id: String, anchor: UnitPoint)?
        if !flow.isSent {
            target = cause != .block && flow.submit != .editing ? (Self.sendID, .bottom) : nil
        } else if cause != .submit && (flow.isBlocking || flow.blockFailure != nil) {
            // Done right under it, so neither the answer nor the way out is cut off.
            target = (Self.doneID, .bottom)
        } else if cause != .block {
            target = (Self.sentID, .top)
        } else {
            target = nil
        }
        guard let target else { return }
        if animated, !reduceMotion {
            withAnimation(Facelift.Motion.push) { proxy.scrollTo(target.id, anchor: target.anchor) }
        } else {
            proxy.scrollTo(target.id, anchor: target.anchor)
        }
    }

    /// A failed request, in a box that can't be missed: what didn't happen, then why.
    private func problem(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(Theme.body)
                .foregroundColor(Theme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                Text(detail)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceMD)
        .background(Theme.surface).cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.warning, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    /// The handle at the start of a sentence: "@maya", or "This account".
    private var sentenceHandle: String {
        let handle = target.handle
        return handle.hasPrefix("@") ? handle : handle.prefix(1).uppercased() + handle.dropFirst()
    }

    /// Block on the question (the sheet has closed by then). Once it's saved, this sheet closes
    /// too and the caller hears about it.
    private func confirmBlock() {
        Task { @MainActor in
            if await model.confirmBlock() {
                isPresented = false
                onBlocked?()
            }
        }
    }
}

// MARK: - Blocked people

/// Everyone the signed-in user has blocked, each with Unblock. Opened from Settings.
struct BlockedUsersView: View {
    @Binding var isPresented: Bool

    @State private var users: [SBProfile] = []
    @State private var loading = true
    @State private var loadError: String? = nil
    @State private var busy: Set<String> = []
    /// The row whose unblock failed, and why. Shown under that row.
    @State private var rowFailure: (id: String, text: String)? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !users.isEmpty {
                        Text(blockConsequence)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, Theme.spaceSM)
                        ForEach(users) { user in row(user) }
                        Text("Unblocking doesn't follow anyone again.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .padding(.top, Theme.spaceMD)
                    } else if loading {
                        ScreenLoading(screen: .people, padding: 50, line: "Loading.")
                    } else if let loadError {
                        VStack(alignment: .leading, spacing: Theme.spaceSM) {
                            Text(loadError)
                                .font(Theme.caption).foregroundColor(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(action: { Task { await load() } }) {
                                Text("Try again")
                                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                            }
                        }
                    } else {
                        VStack(spacing: Theme.spaceSM) {
                            Image(systemName: "hand.raised").font(Theme.display).foregroundColor(Theme.border)
                            Text("Nobody's blocked. Use the menu on a night, a comment or a profile if you need to.")
                                .font(Theme.body).foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                }
                .padding(18)
            }
            .loaderFades(loading && users.isEmpty)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Blocked people")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        .task { await load() }
        .failureHaptic(rowFailure?.text)
    }

    @ViewBuilder
    private func row(_ user: SBProfile) -> some View {
        // An account with no readable profile still gets a row, so it can be unblocked.
        let known = !user.username.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Theme.spaceMD) {
                AvatarView(url: user.avatarUrl,
                           initial: String(user.username.prefix(1)).uppercased(),
                           size: 38, bg: personFaceColor(user.id))
                VStack(alignment: .leading, spacing: 2) {
                    Text(known ? (user.displayName?.isEmpty == false ? user.displayName! : user.username)
                               : "Someone on Lore")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    if known {
                        Text("@\(user.username)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                }
                Spacer()
                if busy.contains(user.id) {
                    ProgressView()
                } else {
                    Button(action: { unblock(user) }) {
                        Text("Unblock")
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(Theme.accent)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Theme.accentWash)
                            .clipShape(Capsule())
                            .minTapTarget()
                    }
                    .accessibilityLabel(known ? "Unblock @\(user.username)" : "Unblock")
                }
            }
            if let failure = rowFailure, failure.id == user.id {
                Text(failure.text)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Theme.spaceMD)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    @MainActor
    private func load() async {
        loading = true
        do {
            users = try await BlockList.shared.loadUsers()
            loadError = nil
        } catch SupabaseAPI.Err.api(let message) {
            loadError = message
        } catch {
            loadError = "Couldn't load the people you've blocked. Try again."
        }
        loading = false
    }

    private func unblock(_ user: SBProfile) {
        guard !busy.contains(user.id) else { return }
        busy.insert(user.id)
        rowFailure = nil
        Task { @MainActor in
            do {
                try await BlockList.shared.unblock(user.id)
                users.removeAll { $0.id == user.id }
            } catch {
                rowFailure = (user.id, plainMessage(error, fallback: "Couldn't unblock that account. Try again."))
            }
            busy.remove(user.id)
        }
    }
}

// MARK: - Screenshots

#if DEBUG
/// Debug builds only: the Report sheet's states for PR screenshots (`report-…`), on made-up data.
/// The sheet runs on fake calls that never reach the network.
enum ReportShots {
    /// - `report-form`: a reason picked and a note typed, ready to send.
    /// - `report-sending`: the same while it sends: "Sending…" with a spinner, the form locked.
    /// - `report-failed`: the send didn't go through: "Your report wasn't sent." and Try again.
    /// - `report-sent`: "Report sent" with a check, then the offer to block.
    /// - `report-block-confirm`: Block tapped on that page: "Block @…?" with Block and Cancel.
    /// - `report-block-failed`: the block didn't go through: the offer again, with why.
    static let screens = ["report-form", "report-sending", "report-failed", "report-sent",
                          "report-block-confirm", "report-block-failed"]

    /// A long handle, so the XL shots show how it wraps.
    static let target = ReportTarget.night(id: "0de00000-0000-4000-8000-0000000000f1",
                                           ownerId: "0de00000-0000-4000-8000-0000000000f2",
                                           ownerName: "alexandra.montgomery")
}

/// One `report-…` screen: the Report sheet, presented over a plain page as in the app.
struct ReportShotScreen: View {
    let name: String
    @StateObject private var model: ReportSheetModel
    @State private var presented = true

    init(name: String) {
        self.name = name
        let flow: ReportFlow
        switch name {
        case "report-sending": flow = ReportFlow(submit: .sending)
        case "report-failed": flow = ReportFlow(submit: .failed("No connection. Try again."))
        case "report-sent", "report-block-confirm": flow = ReportFlow(submit: .sent)
        case "report-block-failed": flow = ReportFlow(submit: .sent, block: .failed("No connection. Try again."))
        default: flow = ReportFlow()
        }
        // Calls that never finish: the screens hold still on the state they were given.
        let preview = ReportSheetModel(flow: flow, reason: .spam,
                                       note: "Keeps posting the same link on everyone's nights.",
                                       submit: { _, _ in try await Task.sleep(nanoseconds: 3_600_000_000_000) },
                                       block: { try await Task.sleep(nanoseconds: 3_600_000_000_000) })
        _model = StateObject(wrappedValue: preview)
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text("Lore").font(Theme.display).foregroundColor(Theme.text)
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $presented) {
            ReportSheet(target: ReportShots.target, isPresented: $presented, model: model)
        }
        .task {
            guard name == "report-block-confirm" else { return }
            // After the Report sheet is up: the same call the "Block @…" button makes.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            model.askToBlock()
        }
    }
}
#endif
