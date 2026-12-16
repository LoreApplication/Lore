import SwiftUI
import LoreCore

// Report and block (CB-32): the "…" menu on someone else's night, comment or account row,
// the report sheet it opens, and the Blocked people list on Profile.
//
// To add the menu somewhere new, build a `ReportTarget` and drop in
// `ModerationMenu(target:)`. It shows nothing for your own content, for sample content,
// and when logged out, so the call site needs no checks of its own.

/// What a block does, in one sentence. Shown before blocking and above the blocked list.
private let blockConsequence =
    "You won't see each other's nights, comments, likes or tags, and neither of you can follow or tag the other."

// MARK: - Menu

/// Report and Block for one night, comment or account.
struct ModerationMenu: View {
    let target: ReportTarget
    /// True draws the round button used on feed cards; false a bare glyph for rows and nav bars.
    var circled = true
    /// Runs once a block is saved, for a view that should close or reload when that happens.
    var onBlocked: (() -> Void)? = nil
    /// The feed card's •••: Share first, on any night (your own too), then Report and Block.
    /// The menu then shows even when there's nothing to report.
    var onShare: (() -> Void)? = nil
    /// "Try this night", first in the menu (straight to the share sheet). Nil hides it: not
    /// offered on this night (`TryThisNight.isOffered`).
    var onTry: (() -> Void)? = nil
    /// Set when you're tagged on this night: adds "Leave this night" (just above Report), which
    /// turns this on. The caller shows the question with `.leaveNight(_:isPresented:onLeft:)`. A
    /// binding, not a second closure: callers pass `onBlocked` as a trailing closure.
    var confirmLeave: Binding<Bool>? = nil

    @State private var showReport = false
    @State private var confirmBlock = false
    @State private var blocking = false
    @State private var errorText: String? = nil

    private var isShown: Bool {
        #if DEBUG
        // The Find Friends screenshot is signed out but draws the row a signed-in person sees.
        if ScreenshotHarness.suggestedPeople != nil { return true }
        #endif
        return target.isActionable
    }

    var body: some View {
        if isShown || onShare != nil || onTry != nil {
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
                        Button(action: { showReport = true }) {
                            Label(target.reportLabel, systemImage: "flag")
                        }
                    case .block:
                        Button(role: .destructive, action: { confirmBlock = true }) {
                            Label("Block \(target.handle)", systemImage: "hand.raised")
                        }
                    }
                }
            } label: {
                glyph
            }
            .disabled(blocking)
            .accessibilityLabel(target.isActionable ? "More options for \(target.handle)" : "More options")
            .sheet(isPresented: $showReport) {
                ReportSheet(target: target, isPresented: $showReport, onBlocked: onBlocked)
            }
            .confirmationDialog("Block \(target.handle)?", isPresented: $confirmBlock,
                                titleVisibility: .visible) {
                Button("Block", role: .destructive) { block() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(blockConsequence) They aren't told.")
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

    private var glyph: some View {
        Image(systemName: "ellipsis")
            .font(onShare == nil && onTry == nil ? Theme.caption : Theme.body).fontWeight(.semibold)
            .foregroundColor(Theme.textSecondary)
            .roundGlyph(filled: circled)
            // The feed card's ••• gets the full 44 pt.
            .frame(minWidth: onShare == nil && onTry == nil ? 34 : 44,
                   minHeight: onShare == nil && onTry == nil ? 34 : 44)
            .contentShape(Rectangle())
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

/// Pick a reason, add a note if you want, send. Afterwards it offers to block the account.
struct ReportSheet: View {
    let target: ReportTarget
    @Binding var isPresented: Bool
    var onBlocked: (() -> Void)? = nil

    @ObservedObject private var blocks = BlockList.shared
    @State private var reason: ReportReason? = nil
    @State private var note = ""
    @State private var sending = false
    @State private var sent = false
    @State private var blocking = false
    @State private var failure: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    if sent { confirmation } else { form }
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(target.reportLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !sent {
                        Button("Cancel") { isPresented = false }.foregroundColor(Theme.textSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: "What's wrong?")
            WrapHStack(spacing: 7) {
                ForEach(ReportReason.allCases) { option in
                    let on = reason == option
                    Button(action: { reason = option }) {
                        Text(option.label)
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(on ? Theme.accent : Theme.surface)
                            .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                            .clipShape(Capsule())
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: "Anything to add? (optional)")
            TextField("A sentence about what happened…", text: $note, axis: .vertical)
                .font(Theme.body)
                .foregroundColor(Theme.text)
                .tint(Theme.accent)
                .lineLimit(3...6)
                .padding(Theme.spaceMD)
                .background(Theme.surface).cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.fieldBorder, lineWidth: 1))
            Text("Only the Lore team sees reports. \(sentenceHandle) isn't told.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        failureLine

        PrimaryButton(title: sending ? "Sending…" : "Send report", disabled: reason == nil || sending) {
            send()
        }
        .padding(.top, Theme.spaceXS)
    }

    @ViewBuilder
    private var confirmation: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text("Report sent.")
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            Text("The Lore team will take a look.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
        }

        if blocks.contains(target.userId) {
            Text("\(sentenceHandle) is blocked.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Button(action: block) {
                    Text(blocking ? "Blocking…" : "Block \(target.handle)")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                }
                .disabled(blocking)
                Text(blockConsequence)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        failureLine

        PrimaryButton(title: "Done") { isPresented = false }
            .padding(.top, Theme.spaceXS)
    }

    @ViewBuilder
    private var failureLine: some View {
        if let failure {
            Text(failure)
                .font(Theme.caption).foregroundColor(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The handle at the start of a sentence: "@maya", or "This account".
    private var sentenceHandle: String {
        let handle = target.handle
        return handle.hasPrefix("@") ? handle : handle.prefix(1).uppercased() + handle.dropFirst()
    }

    private func send() {
        guard let reason, !sending else { return }
        sending = true
        failure = nil
        Task { @MainActor in
            do {
                try await SupabaseAPI.shared.submitReport(target, reason: reason, note: note)
                sent = true
            } catch {
                failure = plainMessage(error, fallback: "Couldn't send your report. Try again.")
            }
            sending = false
        }
    }

    private func block() {
        guard !blocking else { return }
        blocking = true
        failure = nil
        Task { @MainActor in
            do {
                try await blocks.block(target.userId)
                isPresented = false
                onBlocked?()
            } catch {
                failure = plainMessage(error, fallback: "Couldn't block that account. Try again.")
            }
            blocking = false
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
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 50)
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
                            Text("Nobody's blocked. Use the menu on a night or in Find friends if you need to.")
                                .font(Theme.body).foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                }
                .padding(18)
            }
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
    }

    @ViewBuilder
    private func row(_ user: SBProfile) -> some View {
        // An account with no readable profile still gets a row, so it can be unblocked.
        let known = !user.username.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Theme.spaceMD) {
                AvatarView(url: user.avatarUrl,
                           initial: String(user.username.prefix(1)).uppercased(),
                           size: 38, bg: Theme.accent)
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
