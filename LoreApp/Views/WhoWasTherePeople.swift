import SwiftUI
import UIKit
import LoreCore

// "Who was there?": one search field over people you follow, people from your past nights and
// (with Contacts access) your contacts; and "+ Add" for a name that matches nothing. Everyone added is an avatar circle with their first name under
// it. Lore users are night tags; everyone else is a name in the night's typed person, as before
// (`WhoPeople` in LoreCore). People who aren't on Lore yet get the night when they join, through
// the claim token in their invite link (PendingNightTags.swift). The search and ranking are pure
// (`whoSearch`, `whoOpeningFaces` in LoreCore).

// MARK: - One circle

/// A person's circle. Lore users: their photo, else initials on an accent wash. Not on Lore yet:
/// initials on a neutral surface inside a dashed outline, with a small badge, a paper plane once
/// invited, a clock until then.
struct PersonCircle: View {
    let icon: WhoIcon
    var size: CGFloat = 44
    /// The invite badge. Off for search results and faces: they aren't on the night yet, so
    /// there's no invite to show.
    var showsBadge = true

    var body: some View {
        circle
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) { badge }
    }

    @ViewBuilder private var circle: some View {
        switch icon.kind {
        case .lore(let friend):
            if friend.avatarUrl.flatMap(URL.init(string:)) != nil {
                // The app's avatar view loads the photo (its fallback, if the photo fails, is
                // the usual initials on accent).
                AvatarView(url: friend.avatarUrl, initial: icon.initials, size: size)
            } else {
                initials(on: Theme.accentWash, color: Theme.accent)
            }
        case .pending:
            initials(on: Theme.surface, color: Theme.text)
                .overlay(Circle().strokeBorder(Theme.fieldBorder, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
        }
    }

    /// The initials are sized from the circle, not the text size: the circle already grows with
    /// the text size (`WhoIconMetrics`), and a Dynamic Type font squeezed into it by
    /// `minimumScaleFactor` could shrink to nothing at accessibility sizes.
    private func initials(on fill: Color, color: Color) -> some View {
        ZStack {
            Circle().fill(fill)
            Text(icon.initials)
                .font(.system(size: WhoIconMetrics.initialsSize(circle: size), weight: .semibold, design: .serif))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(size * 0.12)
                .foregroundColor(color)
                // With a badge in the corner, the initials move up and left a little so the
                // badge never covers a letter ("TL" read as "TI": Ben's #244 review).
                .offset(x: WhoIconMetrics.initialsOffset(circle: size, badged: hasBadge),
                        y: WhoIconMetrics.initialsOffset(circle: size, badged: hasBadge))
        }
    }

    private var hasBadge: Bool {
        if showsBadge, case .pending = icon.kind { return true }
        return false
    }

    @ViewBuilder private var badge: some View {
        if showsBadge, case .pending(let invited) = icon.kind {
            let side = WhoIconMetrics.badgeSize(circle: size)
            Image(systemName: invited ? "paperplane.fill" : "clock.fill")
                .resizable().scaledToFit()
                .frame(width: side * 0.55, height: side * 0.55)
                .foregroundColor(Theme.textSecondary)
                .frame(width: side, height: side)
                .background(Circle().fill(Theme.surface))
                .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                // Inside the circle's own square, never past it: text beside the circle is
                // spaced from the circle, so a badge sticking out crowded it (CI
                // who-invite-batch-xl: Theo's clock against "to share").
                .offset(x: WhoIconMetrics.badgeOverhang(circle: size), y: WhoIconMetrics.badgeOverhang(circle: size))
        }
    }
}

// MARK: - Sizes

/// The sizes on "Who was there?". The circle is 44 pt at standard text and grows with the text
/// size up to 88 pt; the remove ✕ and the invite badge are sized from the circle, so at
/// accessibility sizes they stay in its corners instead of growing over it and hiding the
/// initials (CI screenshots who-people-xl and who-contacts-xl, run 49042291954).
enum WhoIconMetrics {
    static let baseCircle: CGFloat = 44
    static let maxCircle: CGFloat = 88

    /// The circle for a `@ScaledMetric` of `baseCircle`: never below 44 pt, at most 88.
    static func circleSize(scaled: CGFloat) -> CGFloat {
        min(max(baseCircle, scaled), maxCircle)
    }

    /// The remove ✕: 17 pt (the body size) on a 44 pt circle, growing with the circle but at
    /// most 3/10 of it.
    static func removeGlyphSize(circle: CGFloat) -> CGFloat {
        max(17, circle * 0.3)
    }

    /// The paper plane or clock badge at the circle's lower right: about a third of the circle
    /// (it was 0.4 and covered the initials' last letter, Ben's #244 review).
    static func badgeSize(circle: CGFloat) -> CGFloat {
        max(14, circle * 0.34)
    }

    /// How far the initials move up and left when a badge sits in the corner.
    static func initialsOffset(circle: CGFloat, badged: Bool) -> CGFloat {
        badged ? -circle * 0.07 : 0
    }

    /// How far the badge reaches past the circle's square: none. It sits in the lower right
    /// corner inside the circle's bounds, so whatever is beside the circle keeps its full gap.
    static func badgeOverhang(circle: CGFloat) -> CGFloat { 0 }

    /// The gap between a circle (badge included) and the text beside it, as on "Send the night
    /// to …". At least 8 pt at every size (it was about 1 pt at XL: CI who-invite-batch-xl).
    static let besideTextGap: CGFloat = Theme.spaceMD

    /// The clear space left between the badge and the text beside the circle.
    static func badgeToTextGap(circle: CGFloat) -> CGFloat {
        besideTextGap - badgeOverhang(circle: circle)
    }

    /// The initials' type size.
    static func initialsSize(circle: CGFloat) -> CGFloat {
        circle * 0.42
    }

    /// Each tile's column: the caption's scaled width (64 pt at standard text, at most 220),
    /// and always wide enough for the circle with its ✕ sticking out. The row wraps by whole
    /// columns, so at accessibility sizes it takes more lines rather than squeezing anyone.
    static func columnWidth(label: CGFloat, circle: CGFloat) -> CGFloat {
        max(min(max(64, label), 220), circle + 2 * removeGlyphSize(circle: circle) * 0.35 + 8)
    }
}

// MARK: - The row of circles

/// Everyone on the night, at the top of "Who was there?". Each circle is a button that removes
/// that person ("Sam, on Lore, remove"). The row wraps, and at accessibility sizes the names wrap
/// under their circles rather than being cut off.
struct WhoIconRow: View {
    let icons: [WhoIcon]
    let onRemove: (WhoIcon) -> Void
    /// The column under each circle grows with the caption text.
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 64
    /// The circle grows with the text too, from 44 pt, capped (`WhoIconMetrics`).
    @ScaledMetric(relativeTo: .body) private var scaledCircle: CGFloat = WhoIconMetrics.baseCircle

    private var circleSize: CGFloat { WhoIconMetrics.circleSize(scaled: scaledCircle) }
    private var removeGlyph: CGFloat { WhoIconMetrics.removeGlyphSize(circle: circleSize) }
    private var columnWidth: CGFloat { WhoIconMetrics.columnWidth(label: labelWidth, circle: circleSize) }

    var body: some View {
        WrapHStack(spacing: Theme.spaceSM) {
            ForEach(icons) { icon in tile(icon) }
        }
    }

    private func tile(_ icon: WhoIcon) -> some View {
        Button { onRemove(icon) } label: {
            // Leading, so the first circle sits on the screen's one left edge (the search field's).
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                PersonCircle(icon: icon, size: circleSize)
                    .overlay(alignment: .topTrailing) {
                        // A fixed size from the circle, not the body font: at accessibility sizes
                        // the body-sized ✕ grew as big as the circle and covered it.
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: removeGlyph))
                            .foregroundColor(Theme.textSecondary)
                            .background(Circle().fill(Theme.background))
                            .offset(x: removeGlyph * 0.35, y: -removeGlyph * 0.35)
                    }
                Text(icon.shortName)
                    .font(Theme.caption)
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    // A name shorter than the circle sits centred under it.
                    .frame(minWidth: circleSize)
            }
            .padding(.top, 6)
            .frame(width: columnWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(icon.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }
}

/// One-tap faces before you type: the people most likely to have been there. Tapping one adds them.
struct WhoFacesRow: View {
    let faces: [WhoFaceSuggestion]
    let onAdd: (WhoPastPerson) -> Void
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var scaledCircle: CGFloat = WhoIconMetrics.baseCircle

    private var circleSize: CGFloat { WhoIconMetrics.circleSize(scaled: scaledCircle) }
    private var columnWidth: CGFloat { WhoIconMetrics.columnWidth(label: labelWidth, circle: circleSize) }

    var body: some View {
        WrapHStack(spacing: Theme.spaceSM) {
            ForEach(faces) { face in
                let person = face.person
                Button { onAdd(person) } label: {
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        PersonCircle(icon: person.icon, size: circleSize, showsBadge: false)
                        Text(person.icon.shortName)
                            .font(Theme.caption)
                            .foregroundColor(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: circleSize)
                        if let caption = face.caption {
                            Text(caption).font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 6)
                    .frame(width: columnWidth, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(face.label(added: false))
                .accessibilityAddTraits(.isButton)
            }
        }
    }
}

// MARK: - The search field and its results

/// The one search field at the top of "Who was there?".
struct WhoSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    static let placeholder = "Search friends or type a name"
    /// At accessibility sizes the long prompt can't fit one line, and a text field's prompt
    /// shrinks rather than wraps (CI screenshot who-selected-xl).
    static let shortPlaceholder = "Search or add"

    static func placeholder(at size: DynamicTypeSize) -> String {
        size.isAccessibilitySize ? shortPlaceholder : placeholder
    }

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            TextField("", text: $text,
                      prompt: Text(Self.placeholder(at: typeSize)).foregroundColor(Theme.textSecondary))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .textContentType(.name)
                .submitLabel(.done)
                .focused(focused)
                .onSubmit(onSubmit)
                .accessibilityLabel("Search people")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Theme.textSecondary)
                        // At the tap area's right edge: as far from the field's edge as the
                        // magnifying glass is on the left.
                        .minTapTarget(alignment: .trailing)
                }
                .accessibilityLabel("Clear search")
                .padding(.vertical, -Theme.spaceMD)
            }
        }
        .modifier(AppFieldBox())
    }
}

/// A group of results: a quiet heading (and line under it), then its rows.
struct WhoResultGroup<Rows: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                if let note {
                    Text(note).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, Theme.spaceXS)
            rows()
        }
    }
}

/// One result: their circle, their name and a quiet second line. The whole row adds them.
struct WhoSearchRow: View {
    let icon: WhoIcon
    let title: String
    var detail: String? = nil
    /// The detail is a phone number: kept on one line (`PhoneNumberText`).
    var detailIsNumber = false
    /// What VoiceOver adds after the name ("on Lore", "in your contacts").
    let spoken: String
    /// Not on Lore yet: the row ends in "Invite" instead of a plus. The same one tap adds them, with
    /// their invite ready to send ("Not on Lore yet", and the step after Save).
    var invites = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 36

    static func addLabel(name: String, detail: String) -> String { "\(name), \(detail), add" }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceMD) {
                PersonCircle(icon: icon, size: min(circle, 64), showsBadge: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.body).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail, !detail.isEmpty {
                        if detailIsNumber {
                            PhoneNumberText(number: detail)
                        } else {
                            Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Spacer(minLength: 0)
                if invites {
                    Text("Invite").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize()
                        .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceXS)
                        .overlay(Capsule().stroke(Theme.fieldBorder, lineWidth: 1))
                } else {
                    Image(systemName: "plus.circle")
                        .font(Theme.body)
                        .foregroundColor(Theme.textSecondary)
                }
            }
            .padding(.vertical, Theme.spaceXS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.addLabel(name: title, detail: spoken))
        .accessibilityAddTraits(.isButton)
    }
}

/// "Add to this group" and the contacts row: a symbol, then one line of text, on the same left edge as
/// the results.
struct WhoActionRow: View {
    let symbol: String
    let title: String
    var accessibilityLabel: String? = nil
    /// A word at the row's end: "Continue" when the tap brings up iOS's prompt.
    var trailing: String? = nil
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 36

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceMD) {
                Image(systemName: symbol)
                    .font(Theme.body)
                    .foregroundColor(Theme.text)
                    .frame(width: min(circle, 64), height: min(circle, 64))
                    .background(Circle().fill(Theme.surface))
                    .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                    .accessibilityHidden(true)
                Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let trailing {
                    Text(trailing).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                }
            }
            .padding(.vertical, Theme.spaceXS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel ?? [title, trailing].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Your display name for the night's text, asked for once per screen. Nil signed out or
/// offline: the text then says "A friend".
enum InviteSender {
    static func displayName() async -> String? {
        (try? await SupabaseAPI.shared.fetchMyProfile())?.displayName
    }
}

// MARK: - A text on its way out

/// A text on its way out of a sheet, shown by one `.sheet(item:)`.
struct ShareDraft: Identifiable {
    let id = UUID()
    let text: String
    /// Whose invite it is (marked invited when it goes out), or nil.
    var inviteeName: String? = nil
    var closesSheet = true
}

// MARK: - After saving: one tap to invite everyone

/// "Send the night to Jess and Theo": after the night is saved, one tap sends everyone added
/// who isn't on Lore their own link, one after another: a text to anyone with a number, the
/// share sheet for a name on its own. Each link carries that person's own claim token, so the
/// night can only go to them (a group text would hand every link to everyone). The text is
/// `nightInviteMessage`, signed with your first name. Skip is fine; Edit Night still offers each
/// person's invite later.
struct BatchInviteView: View {
    let invitees: [PendingPerson]
    var nightTitle: String = ""
    var tokenMaker: PendingTokenMaker = PendingTokenMaker(nightId: nil)
    let onDone: () -> Void
    /// Screenshots: a queue part-way through.
    var initialQueue: BatchInviteQueue? = nil
    /// For someone with only a name: the friend on this night to ask for their number
    /// ("Ask Sam for Theo’s number"), by `whoKey` of their name.
    var askFriends: [String: SBFriend] = [:]
    /// Screenshots: the ask's share sheet already open.
    var initialAsk: ShareDraft? = nil
    /// The night's title, date and stops, for the route in the text and the night on the invite
    /// page. Its privacy is read from the server before the first text goes out
    /// (`InvitePreviewLoader`); a private night shows nothing.
    var preview: InviteNightPreview? = nil
    /// The step's title and its first button, when "Send the night to Jess and Theo" isn't right
    /// (the invite inbox on Activity: many people, each for their own night).
    var titleOverride: String? = nil
    /// Told each time someone's invite goes out, by name (the inbox drops them at once).
    var onSent: ((String) -> Void)? = nil

    @State private var queue = BatchInviteQueue(names: [])
    @State private var code: String? = SupabaseAPI.shared.myInviteCode
    @State private var compose: WhoInviteDraft?
    @State private var share: ShareDraft?
    @State private var running = false
    /// A compose is up and hasn't said how it went (`finished`).
    @State private var waitingForAnswer = false
    @State private var note: String?
    @State private var canText = true
    @State private var started = false
    /// Your display name, for the text's signature. Asked for on the first send.
    @State private var sender: String?
    @State private var askedSender = false
    /// The preview with the night's privacy read, once the first text is on its way.
    @State private var sentPreview: InviteNightPreview?
    @State private var previewRead = false
    /// "Ask Sam for Theo’s number", on its way out. Not one of the night's invites.
    @State private var ask: ShareDraft?
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The circles grow with the text, as on "Who was there?" (`WhoIconMetrics`).
    @ScaledMetric(relativeTo: .body) private var scaledCircle: CGFloat = WhoIconMetrics.baseCircle

    private var names: [String] { invitees.map(\.name) }
    private var stepTitle: String { titleOverride ?? batchInviteTitle(names) }

    var body: some View {
        // The buttons are pinned at standard sizes and follow the list at accessibility sizes, as on
        // "Who was there?".
        ScreenWithActions {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    StepHeader(title: stepTitle,
                               sub: "They aren't on Lore yet. Each gets their own link, so the night is waiting for them when they join.")
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        ForEach(Array(invitees.enumerated()), id: \.offset) { i, person in
                            row(i, person)
                        }
                    }
                    if running || !queue.results.isEmpty {
                        Text(queue.progressLine).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    if let note {
                        Text(note).font(Theme.caption).foregroundColor(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            VStack(spacing: Theme.spaceMD) {
                PrimaryButton(title: queue.results.isEmpty ? stepTitle : "Send the next one",
                              disabled: running) { sendNext() }
                Button {
                    queue.skipRest()
                    onDone()
                } label: {
                    Text("Skip").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                        .padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .sheet(item: $compose, onDismiss: composeClosed) { draft in
            MessageComposer(recipients: draft.recipients, message: draft.message) { outcome in
                compose = nil
                switch outcome {
                case .sent: finished(.sent)
                case .cancelled: finished(.skipped)
                case .failed: finished(.failed)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $share, onDismiss: composeClosed) { draft in
            ShareSheet(items: [draft.text]) { sent in
                share = nil
                finished(sent ? .sent : .skipped)
            }
        }
        .sheet(item: $ask) { draft in
            ShareSheet(items: [draft.text])
        }
        .onAppear {
            canText = MessageComposer.canSendText
            guard !started else { return }
            started = true
            queue = initialQueue ?? BatchInviteQueue(names: names)
            if let initialAsk { ask = initialAsk }
        }
    }

    private func row(_ i: Int, _ person: PendingPerson) -> some View {
        // The badge stays inside the circle's bounds, so this gap is the badge's gap too.
        HStack(alignment: .center, spacing: WhoIconMetrics.besideTextGap) {
            PersonCircle(icon: WhoIcon(pending: person.name,
                                       invited: Self.showsInvited(person, result: status(i))),
                         size: WhoIconMetrics.circleSize(scaled: scaledCircle))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if Self.captionIsNumber(person, result: status(i)) {
                    PhoneNumberText(number: caption(i, person))
                } else {
                    Text(caption(i, person)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Only a name: one quiet ask to a friend who was there. Nothing is looked up.
                if person.phone == nil, let friend = askFriends[person.key] {
                    AskForNumberLink(friend: friend, name: person.name) {
                        ask = ShareDraft(text: askForNumberMessage(friend: friend, name: person.name))
                    }
                    // Snug under the caption at standard sizes; its own space at XL, where it
                    // sat tight under "Gets a link to share" (Ben's #244 review).
                    .padding(.vertical, typeSize.isAccessibilitySize ? Theme.spaceXS : -Theme.spaceSM)
                }
            }
            Spacer(minLength: 0)
        }
        // The ask is a button of its own; otherwise the row reads as one.
        .accessibilityElement(children: person.phone == nil && askFriends[person.key] != nil ? .contain : .combine)
    }

    private func status(_ i: Int) -> BatchInviteQueue.Result? {
        i < queue.results.count ? queue.results[i] : nil
    }

    /// The paper plane once their invite went out, here or before (the same state "Who was
    /// there?" shows for them); the clock until then.
    static func showsInvited(_ person: PendingPerson, result: BatchInviteQueue.Result?) -> Bool {
        person.invited || result == .sent
    }

    private func caption(_ i: Int, _ person: PendingPerson) -> String {
        Self.caption(person, result: status(i))
    }

    /// The caption is their number (no invite yet, and a number on the card).
    static func captionIsNumber(_ person: PendingPerson, result: BatchInviteQueue.Result?) -> Bool {
        result == nil && !person.invited && person.phone != nil
    }

    static func caption(_ person: PendingPerson, result: BatchInviteQueue.Result?) -> String {
        switch result {
        case .sent?: return "Invite sent"
        case .skipped?: return person.invited ? "Invite sent" : "Skipped"
        case .failed?: return "Couldn't send"
        case nil: return person.invited ? "Invite sent" : (person.phone.map(displayPhone) ?? "Gets a link to share")
        }
    }

    private func sendNext() {
        guard !running else { return }
        guard let i = queue.next else {
            onDone()
            return
        }
        running = true
        note = nil
        let person = invitees[i]
        Task { @MainActor in
            if code == nil { code = await SupabaseAPI.shared.fetchMyInviteCode() }
            if !askedSender {
                askedSender = true
                sender = await InviteSender.displayName()
            }
            // Their spot first: it waits for the night to reach the server, and the preview is read there.
            let token = await tokenMaker.token(for: person)
            if let wait = tokenMaker.holdUp(for: person) {
                note = wait
                running = false
                return
            }
            if !previewRead {
                sentPreview = await InvitePreviewLoader.resolved(preview, nightId: tokenMaker.nightId)
                // One that couldn't be read names nothing: asked again for the next person.
                previewRead = preview == nil || sentPreview?.isPrivate != nil
            }
            switch pendingInviteAction(code: code, senderName: sender, nightTitle: person.nightTitle ?? nightTitle,
                                       preview: sentPreview, claimToken: token) {
            case .failed(let line):
                note = line
                running = false
            case .share(let message):
                #if DEBUG
                // Simulator tests: the text a friend would get (the simulator can't send it).
                FakeServer.recordOutgoingText(message, to: person.phone)
                #endif
                waitingForAnswer = true
                if canText, let phone = person.phone {
                    compose = WhoInviteDraft(rowId: person.key, recipients: [phone], message: message, viaMessages: true)
                } else {
                    share = ShareDraft(text: message, inviteeName: person.name, closesSheet: false)
                }
            }
        }
    }

    /// A compose left the screen. Swiped away, it gives no answer of its own, and "Send the next
    /// one" stayed off for good. Not when the next one is already up.
    private func composeClosed() {
        guard compose == nil, share == nil else { return }
        finished(.skipped)
    }

    /// One compose closed: record it, then open the next one (or finish).
    private func finished(_ result: BatchInviteQueue.Result) {
        // Once per compose: its own answer, or its sheet closing without one.
        guard waitingForAnswer else { return }
        waitingForAnswer = false
        queue.finish(result)
        running = false
        if result == .sent, let i = queue.results.indices.last, invitees.indices.contains(i) {
            onSent?(invitees[i].name)
        }
        if result == .failed { note = "Couldn't send that text. Tap to try the next one." }
        if queue.isDone {
            onDone()
        } else if result != .failed {
            // The next compose opens once this one has gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sendNext() }
        }
    }
}

// MARK: - Later, from the night

/// On Edit Night: people added to this night who haven't joined yet, each with their invite.
/// Their numbers aren't kept, so Messages opens for you to pick them (or the share sheet).
struct PendingInvitesSection: View {
    let nightId: String
    var nightTitle: String = ""
    /// The night's title, date and stops (see `BatchInviteView.preview`).
    var preview: InviteNightPreview? = nil

    @State private var rows: [SBPendingNightTag] = []
    @State private var code: String? = SupabaseAPI.shared.myInviteCode
    @State private var compose: WhoInviteDraft?
    @State private var share: ShareDraft?
    @State private var note: WhoRowNote?
    @State private var sender: String?
    @State private var askedSender = false

    var body: some View {
        Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    Text("Not on Lore yet").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    ForEach(rows, id: \.token) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Theme.spaceSM) {
                                PersonCircle(icon: WhoIcon(pending: row.displayName), size: 32)
                                    .accessibilityHidden(true)
                                TextLinkButton(title: pendingInviteTitle(row.displayName)) { invite(row) }
                            }
                            if let note, note.rowId == row.token {
                                Text(note.text).font(Theme.caption).foregroundColor(Theme.accent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .task { rows = await SupabaseAPI.shared.fetchPendingNightTags(nightId: nightId) }
        .sheet(item: $compose) { draft in
            MessageComposer(recipients: [], message: draft.message) { outcome in
                compose = nil
                if outcome == .failed { note = WhoRowNote(rowId: draft.rowId, text: "Couldn't send the text. Try again.") }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $share) { draft in
            ShareSheet(items: [draft.text])
        }
    }

    private func invite(_ row: SBPendingNightTag) {
        note = nil
        Task { @MainActor in
            if code == nil { code = await SupabaseAPI.shared.fetchMyInviteCode() }
            if !askedSender {
                askedSender = true
                sender = await InviteSender.displayName()
            }
            let shown = await InvitePreviewLoader.resolved(preview, nightId: nightId)
            switch pendingInviteAction(code: code, senderName: sender, nightTitle: nightTitle,
                                       preview: shown, claimToken: row.token) {
            case .failed(let line):
                note = WhoRowNote(rowId: row.token, text: line)
            case .share(let message):
                if MessageComposer.canSendText {
                    compose = WhoInviteDraft(rowId: row.token, recipients: [], message: message, viaMessages: true)
                } else {
                    share = ShareDraft(text: message)
                }
            }
        }
    }
}

// MARK: - Phone numbers

/// A phone number as a caption, on one line: at accessibility sizes it wrapped after the area
/// code ("(555)" / "201-0011", CI who-search-xl and who-invite-batch-xl). It never breaks inside
/// the number; if the number is wider than the room, it shrinks a little to fit instead.
struct PhoneNumberText: View {
    let number: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line.fixedSize()
            line.lineLimit(1).minimumScaleFactor(Self.minimumScale).allowsTightening(true)
        }
    }

    /// The smallest the number shrinks to, as a share of the caption size.
    static let minimumScale: CGFloat = 0.6

    private var line: some View {
        Text(number).font(Theme.caption).foregroundColor(Theme.textSecondary)
    }
}

// MARK: - Name-only people (NameOnlyPeople.swift in LoreCore)

/// The last resort, last in the results and smaller than they are: "Add “Theo” as just a name".
struct WhoJustANameRow: View {
    let name: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .caption) private var circle: CGFloat = 22

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: "plus")
                    .font(.system(size: min(circle, 40) * 0.5, weight: .semibold))
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: min(circle, 40), height: min(circle, 40))
                    .overlay(Circle().strokeBorder(Theme.fieldBorder, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])))
                    .accessibilityHidden(true)
                Text(whoAddTitle(name)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(name) as just a name")
    }
}

/// One quiet question with two answers: "Link Theo on 3 other nights?" (Link · Someone else) on
/// "Who was there?", and "Theo Lam joined from Karaoke for Kemi" on the feed.
struct NameOnlyLinkCard: View {
    let title: String
    let detail: String
    var icon: WhoIcon? = nil
    var primary: String = "Link"
    var secondary: String = "Someone else"
    let onPrimary: () -> Void
    let onSecondary: () -> Void
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 40
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The buttons line up under the text beside the circle, except at accessibility sizes,
    /// where they start at the card's edge so the words have the whole width.
    static func buttonsIndent(hasIcon: Bool, circle: CGFloat, accessibilitySize: Bool) -> CGFloat {
        hasIcon && !accessibilitySize ? circle + Theme.spaceMD : 0
    }

    private var primaryButton: some View {
        Button(action: onPrimary) {
            Text(primary).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize()
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                .overlay(Capsule().stroke(Theme.text, lineWidth: 1.5))
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var secondaryButton: some View {
        Button(action: onSecondary) {
            Text(secondary).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                .fixedSize()
                .padding(.horizontal, Theme.spaceSM)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                if let icon {
                    PersonCircle(icon: icon, size: min(circle, 64), showsBadge: false).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty {
                        Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            // Side by side when they fit on one line each; stacked otherwise (XL), never broken
            // mid-word ("Some-one else" at XL in the first render).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) {
                    primaryButton
                    secondaryButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    primaryButton
                    secondaryButton
                }
            }
            .padding(.leading, Self.buttonsIndent(hasIcon: icon != nil, circle: min(circle, 64),
                                                  accessibilitySize: typeSize.isAccessibilitySize))
        }
        .padding(Theme.spaceMD + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD + 2))
    }
}

/// The feed's "Is this the Theo from your other 2 nights?": only you see it, and only you decide.
struct JoinedLinkCards: View {
    let offers: [JoinedLinkOffer]
    let onAnswer: (JoinedLinkOffer, Bool) -> Void

    var body: some View {
        // One at a time: the next one shows once this one is answered.
        if let offer = offers.first {
            NameOnlyLinkCard(title: joinedLinkTitle(offer), detail: joinedLinkQuestion(offer),
                             icon: WhoIcon(lore: offer.friend),
                             onPrimary: { onAnswer(offer, true) }, onSecondary: { onAnswer(offer, false) })
        }
    }
}

/// "Ask Sam for Theo’s number": the share sheet with a short message. Nothing is looked up.
struct AskForNumberLink: View {
    let friend: SBFriend
    let name: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(askForNumberTitle(friend: friend, name: name))
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text).underline()
                .fixedSize(horizontal: false, vertical: true)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}
