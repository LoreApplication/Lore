import SwiftUI
import UIKit
import LoreCore

// "Who was there?" as icons: everyone added is an avatar circle with their first name under it.
// Lore users are night tags; everyone else is a name in the night's typed person, as before
// (`WhoPeople` in LoreCore). People who aren't on Lore yet can be added by name (the address
// book is searched for them), by number, or as a name on its own, and get the night when they
// join through the claim token in their invite link (PendingNightTags.swift).

// MARK: - One circle

/// A person's circle. Lore users: their photo, else initials on an accent wash. Not on Lore yet:
/// initials on a neutral surface inside a dashed outline, with a small badge, a paper plane once
/// invited, a clock until then.
struct PersonCircle: View {
    let icon: WhoIcon
    var size: CGFloat = 44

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
        }
    }

    @ViewBuilder private var badge: some View {
        if case .pending(let invited) = icon.kind {
            let side = WhoIconMetrics.badgeSize(circle: size)
            Image(systemName: invited ? "paperplane.fill" : "clock.fill")
                .resizable().scaledToFit()
                .frame(width: side * 0.55, height: side * 0.55)
                .foregroundColor(Theme.textSecondary)
                .frame(width: side, height: side)
                .background(Circle().fill(Theme.surface))
                .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                .offset(x: side * 0.2, y: side * 0.15)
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

    /// The paper plane or clock badge at the circle's lower right.
    static func badgeSize(circle: CGFloat) -> CGFloat {
        max(16, circle * 0.4)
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

/// Everyone on the night, then a "+" circle that opens `addMenu`. Each circle is a button that
/// removes that person ("Sam, on Lore, remove"). The row wraps, and at accessibility sizes the
/// names wrap under their circles rather than being cut off.
struct WhoIconRow<AddMenu: View>: View {
    let icons: [WhoIcon]
    let onRemove: (WhoIcon) -> Void
    @ViewBuilder let addMenu: () -> AddMenu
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
            Menu { addMenu() } label: { plusTile }
                .accessibilityLabel("Add someone")
        }
    }

    private func tile(_ icon: WhoIcon) -> some View {
        Button { onRemove(icon) } label: {
            VStack(spacing: Theme.spaceXS) {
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
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
            .frame(width: columnWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(icon.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }

    private var plusTile: some View {
        VStack(spacing: Theme.spaceXS) {
            Image(systemName: "plus")
                .font(Theme.title)
                .foregroundColor(Theme.accent)
                .frame(width: circleSize, height: circleSize)
                .background(Circle().fill(Theme.surface))
                .overlay(Circle().stroke(Theme.border, lineWidth: 1))
            Text("Add")
                .font(Theme.caption)
                .foregroundColor(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
        .frame(width: columnWidth)
        .contentShape(Rectangle())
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

// MARK: - Adding someone who isn't a friend on Lore

/// How the add sheet opens.
enum AddPersonStart: Int, Identifiable {
    case name, phone
    var id: Int { rawValue }
}

/// Where the add sheet is.
enum AddPersonStage: Equatable {
    /// Type a name. People you follow whose name matches show as you type.
    case name
    /// Looking in the address book.
    case searching
    /// One card matched: "Jordan Lee · (555) 123-4567 — use this?"
    case confirm(PickedContact)
    /// Several cards matched: pick one.
    case pick([PickedContact])
    /// Not in your contacts (or Contacts is off): the other ways to add them.
    case options(contactsOff: Bool)
    /// Name and number.
    case phone
    /// A QR code of their invite link.
    case qr(link: String)
}

/// What the parent made for one person's invite: their claim token when the server could make
/// one, and your invite code.
struct PreparedInvite: Equatable {
    var code: String?
    var token: String?
    /// Set when they couldn't be added (a Lore friend already has that name, say).
    var problem: String? = nil
}

/// "Add by name" and "Add by phone number". The sheet only gathers; the parent adds, matches
/// numbers with `match_contacts` and keeps the night's people.
struct AddPersonSheet: View {
    let start: AddPersonStart
    /// People you follow, for "On Lore" suggestions as you type.
    var friends: [SBFriend] = []
    /// Lore users already on the night: hidden from suggestions, and each can be asked to
    /// pass an invite on.
    var tagged: [SBFriend] = []
    var nightTitle: String = ""
    var onTag: (SBFriend) -> Void = { _ in }
    /// A contact card was picked. Returns a sentence to show, or nil once they're added.
    var onContact: (PickedContact) async -> String? = { _ in nil }
    /// Name and number typed. Returns a sentence to show, or nil once they're added.
    var onPhone: (_ name: String, _ phone: String) async -> String? = { _, _ in nil }
    /// A name on its own. Returns a sentence to show, or nil once they're added.
    var onNameOnly: (String) -> String? = { _ in nil }
    /// Adds them by name if they aren't on the night yet, and makes their invite.
    var onPrepare: (String) async -> PreparedInvite = { _ in PreparedInvite() }
    /// Their invite went out (shared, or the QR code was shown).
    var onInvited: (String) -> Void = { _ in }
    var searchContacts: (String) async -> [PickedContact]? = { await ContactNameSearch.search($0) }
    /// Screenshots start further in.
    var initialStage: AddPersonStage? = nil
    var initialName: String = ""
    var initialPhone: String = ""

    @Environment(\.dismiss) private var dismiss
    @State private var stage: AddPersonStage = .name
    @State private var name = ""
    @State private var phone = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var share: ShareDraft?
    @State private var started = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    content
                    if let problem {
                        Text(problem).font(Theme.caption).foregroundColor(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .sheet(item: $share) { draft in
            ShareSheet(items: [draft.text]) { sent in
                share = nil
                if sent, let who = draft.inviteeName { onInvited(who) }
                if sent, draft.closesSheet { dismiss() }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            name = initialName
            phone = initialPhone.isEmpty ? "" : PhoneNumber.formatted(initialPhone)
            stage = initialStage ?? (start == .phone ? .phone : .name)
        }
    }

    private var navTitle: String { Self.title(for: stage) }

    /// The inline title. Each is short enough to sit centred beside Cancel, at XL too: "Add by
    /// phone number" was too wide, so the bar pushed it off centre (CI screenshot who-phone).
    static func title(for stage: AddPersonStage) -> String {
        switch stage {
        case .phone: return "Add a number"
        case .qr: return "QR code"
        default: return "Add someone"
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private var content: some View {
        switch stage {
        case .name: nameStage
        case .searching:
            HStack(spacing: Theme.spaceSM) {
                ProgressView()
                Text("Looking in your contacts…").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .confirm(let contact): confirmStage(contact)
        case .pick(let contacts): pickStage(contacts)
        case .options(let contactsOff): optionsStage(contactsOff: contactsOff)
        case .phone: phoneStage
        case .qr(let link): qrStage(link)
        }
    }

    // MARK: Name

    private var suggestions: [SBFriend] {
        let onNight = Set(tagged.map(\.id))
        return friendsMatching(name, in: friends.filter { !onNight.contains($0.id) })
    }

    @ViewBuilder private var nameStage: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: "Name")
            AppTextField(placeholder: "Their name", text: $name, label: "Name")
                .textContentType(.name)
                .submitLabel(.search)
                .onSubmit { findInContacts() }
        }
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                FieldLabel(label: "On Lore")
                ForEach(suggestions) { friend in
                    Button {
                        onTag(friend)
                        dismiss()
                    } label: {
                        HStack(spacing: Theme.spaceSM) {
                            PersonCircle(icon: WhoIcon(lore: friend), size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(friend.shownName).font(Theme.body).foregroundColor(Theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("@\(friend.username)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Text("Tag").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                        }
                        .minTapTarget(alignment: .leading)
                    }
                    .accessibilityLabel("Tag \(friend.shownName)")
                }
            }
        }
        PrimaryButton(title: "Find in contacts", disabled: trimmedName.isEmpty || busy) { findInContacts() }
        TextLinkButton(title: "Add by phone number instead") {
            problem = nil
            stage = .phone
        }
    }

    private func findInContacts() {
        problem = nil
        guard !trimmedName.isEmpty else {
            problem = "Add their name."
            return
        }
        stage = .searching
        Task { @MainActor in
            let found = await searchContacts(trimmedName)
            stage = Self.nextStage(afterSearch: found)
        }
    }

    /// Where an address-book search leads: nil (Contacts is off) and no match go to the other
    /// ways to add someone; one card is confirmed; several are picked from.
    static func nextStage(afterSearch found: [PickedContact]?) -> AddPersonStage {
        guard let found else { return .options(contactsOff: true) }
        switch contactNameLookup(matches: found.count) {
        case .noMatch: return .options(contactsOff: false)
        case .one: return .confirm(found[0])
        case .several: return .pick(found)
        }
    }

    // MARK: Contacts

    @ViewBuilder private func confirmStage(_ contact: PickedContact) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text("In your contacts").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                PersonCircle(icon: WhoIcon(pending: contact.title), size: 44)
                    .accessibilityHidden(true)
                Text(contactConfirmLine(name: contact.title, phone: contact.textPhone))
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        if busy {
            ProgressView()
        } else {
            PrimaryButton(title: "Use this") { use(contact) }
            TextLinkButton(title: "Someone else") {
                problem = nil
                stage = .options(contactsOff: false)
            }
        }
    }

    @ViewBuilder private func pickStage(_ contacts: [PickedContact]) -> some View {
        Text("Which \(trimmedName)?").font(Theme.title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(contacts) { contact in
                Button { use(contact) } label: {
                    HStack(spacing: Theme.spaceSM) {
                        PersonCircle(icon: WhoIcon(pending: contact.title), size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(contact.title).font(Theme.body).foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            if let p = contact.textPhone {
                                Text(displayPhone(p)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Theme.spaceSM)
                    .minTapTarget(alignment: .leading)
                }
                .disabled(busy)
                .accessibilityElement(children: .combine)
                Divider().background(Theme.border)
            }
        }
        if busy { ProgressView() }
        TextLinkButton(title: "None of these") {
            problem = nil
            stage = .options(contactsOff: false)
        }
    }

    private func use(_ contact: PickedContact) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task { @MainActor in
            let result = await onContact(contact)
            busy = false
            if let result { problem = result } else { dismiss() }
        }
    }

    // MARK: Not in your contacts

    @ViewBuilder private func optionsStage(contactsOff: Bool) -> some View {
        let who = trimmedName.isEmpty ? "them" : trimmedName
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(contactsOff ? "Add \(who)" : "\(who) isn't in your contacts")
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(contactsOff ? "Lore can't look in your contacts, so choose how to add them."
                             : "Choose how to add them. They'll get this night when they join.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        let options = addPersonOptions(friendsOnNight: !tagged.isEmpty)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            optionRow("phone", "Type their number", "Text them an invite at the end.") {
                problem = nil
                stage = .phone
            }
            optionRow("square.and.arrow.up", "Share an invite link", "Instagram, WhatsApp, AirDrop or anywhere else.") {
                prepare { invite in
                    switch pendingInviteAction(code: invite.code, name: trimmedName, nightTitle: nightTitle,
                                               claimToken: invite.token) {
                    case .failed(let line): problem = line
                    case .share(let message): share = ShareDraft(text: message, inviteeName: trimmedName)
                    }
                }
            }
            if options.contains(.qrCode) {
                optionRow("qrcode", "Show a QR code", "For when you're together: they scan it with their camera.") {
                    prepare { invite in
                        guard let code = invite.code, !code.isEmpty else {
                            problem = inviteCodeMissingMessage
                            return
                        }
                        stage = .qr(link: Invite.link(code: code, claimToken: invite.token))
                    }
                }
            }
            if options.contains(.askFriend) {
                ForEach(Array(tagged.prefix(3))) { friend in
                    optionRow("person.2", "Ask \(friend.shownName) to invite them",
                              "Send \(friend.shownName) the link to pass on.") {
                        prepare { invite in
                            switch askFriendToInviteMessage(name: trimmedName, code: invite.code, claimToken: invite.token) {
                            case .failed(let line): problem = line
                            case .share(let message): share = ShareDraft(text: message)
                            }
                        }
                    }
                }
            }
            optionRow("person.crop.circle.badge.questionmark", "Just add their name",
                      "They stay on the night as a name. You can invite them later.") {
                if let line = onNameOnly(trimmedName) { problem = line } else { dismiss() }
            }
        }
        if busy { ProgressView() }
    }

    private func optionRow(_ symbol: String, _ title: String, _ detail: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                Image(systemName: symbol)
                    .foregroundColor(Theme.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.spaceMD)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityElement(children: .combine)
    }

    /// Puts them on the night (by name) and gets their invite, then runs `then`.
    private func prepare(_ then: @escaping (PreparedInvite) -> Void) {
        guard !busy, !trimmedName.isEmpty else { return }
        busy = true
        problem = nil
        Task { @MainActor in
            let invite = await onPrepare(trimmedName)
            busy = false
            if let line = invite.problem { problem = line } else { then(invite) }
        }
    }

    // MARK: Phone

    @ViewBuilder private var phoneStage: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: "Name")
            AppTextField(placeholder: "Their name", text: $name, label: "Name")
                .textContentType(.name)
        }
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            FieldLabel(label: "Phone")
            TextField("(555) 123-4567", text: $phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .accessibilityLabel("Phone")
                .onChange(of: phone) { _, typed in
                    let shaped = PhoneNumber.formatted(typed)
                    if shaped != typed { phone = shaped }
                }
                .modifier(AppFieldBox())
            Text("Only you see their number. Lore keeps a scrambled copy, never the number itself.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if busy {
            HStack(spacing: Theme.spaceSM) {
                ProgressView()
                Text("Checking who's on Lore…").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        PrimaryButton(title: "Add", disabled: busy || trimmedName.isEmpty || phone.isEmpty) { addPhone() }
    }

    private func addPhone() {
        guard !busy else { return }
        busy = true
        problem = nil
        let n = trimmedName, p = phone
        Task { @MainActor in
            let result = await onPhone(n, p)
            busy = false
            if let result { problem = result } else { dismiss() }
        }
    }

    // MARK: QR

    @ViewBuilder private func qrStage(_ link: String) -> some View {
        Text("Have \(trimmedName.isEmpty ? "them" : trimmedName) scan this with their phone's camera. It opens their invite to this night.")
            .font(Theme.body).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
        if let image = InviteQR.image(for: link) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 260)
                .padding(Theme.spaceMD)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusLG)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("QR code of the invite link for \(trimmedName)")
        }
        PrimaryButton(title: "Done") {
            onInvited(trimmedName)
            dismiss()
        }
    }
}

// MARK: - After saving: one tap to invite everyone

/// "Invite Priya and Dev": after the night is saved, one text per person who isn't on Lore and
/// has a number, one after another. Each text carries that person's own claim token, so the
/// night can only go to them (a group text would hand every link to everyone). Skip is fine;
/// Edit Night still offers each person's invite later.
struct BatchInviteView: View {
    let invitees: [PendingPerson]
    var nightTitle: String = ""
    var tokenMaker: PendingTokenMaker = PendingTokenMaker(nightId: nil)
    let onDone: () -> Void
    /// Screenshots: a queue part-way through.
    var initialQueue: BatchInviteQueue? = nil

    @State private var queue = BatchInviteQueue(names: [])
    @State private var code: String? = SupabaseAPI.shared.myInviteCode
    @State private var compose: WhoInviteDraft?
    @State private var share: ShareDraft?
    @State private var running = false
    @State private var note: String?
    @State private var canText = true
    @State private var started = false

    private var names: [String] { invitees.map(\.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    StepHeader(title: batchInviteTitle(names),
                               sub: "They aren't on Lore yet. Each gets their own text with their own link, so this night is waiting for them when they join.")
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
            }
            PrimaryButton(title: queue.results.isEmpty ? batchInviteTitle(names) : "Send the next one",
                          disabled: running) { sendNext() }
            Button {
                queue.skipRest()
                onDone()
            } label: {
                Text("Skip").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.vertical, 10).frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $compose) { draft in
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
        .sheet(item: $share) { draft in
            ShareSheet(items: [draft.text]) { sent in
                share = nil
                finished(sent ? .sent : .skipped)
            }
        }
        .onAppear {
            canText = MessageComposer.canSendText
            guard !started else { return }
            started = true
            queue = initialQueue ?? BatchInviteQueue(names: names)
        }
    }

    private func row(_ i: Int, _ person: PendingPerson) -> some View {
        HStack(spacing: Theme.spaceSM) {
            PersonCircle(icon: WhoIcon(pending: person.name,
                                       invited: Self.showsInvited(person, result: status(i))),
                         size: WhoIconMetrics.baseCircle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(caption(i, person)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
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

    static func caption(_ person: PendingPerson, result: BatchInviteQueue.Result?) -> String {
        switch result {
        case .sent?: return "Invite sent"
        case .skipped?: return person.invited ? "Invite sent" : "Skipped"
        case .failed?: return "Couldn't send"
        case nil: return person.invited ? "Invite sent" : (person.phone.map(displayPhone) ?? "")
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
            let token = await tokenMaker.token(for: person)
            switch pendingInviteAction(code: code, name: person.name, nightTitle: nightTitle, claimToken: token) {
            case .failed(let line):
                note = line
                running = false
            case .share(let message):
                if canText, let phone = person.phone {
                    compose = WhoInviteDraft(rowId: person.key, recipients: [phone], message: message, viaMessages: true)
                } else {
                    share = ShareDraft(text: message, inviteeName: person.name, closesSheet: false)
                }
            }
        }
    }

    /// One compose closed: record it, then open the next one (or finish).
    private func finished(_ result: BatchInviteQueue.Result) {
        queue.finish(result)
        running = false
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

    @State private var rows: [SBPendingNightTag] = []
    @State private var code: String? = SupabaseAPI.shared.myInviteCode
    @State private var compose: WhoInviteDraft?
    @State private var share: ShareDraft?
    @State private var note: WhoRowNote?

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
            switch pendingInviteAction(code: code, name: row.displayName, nightTitle: nightTitle, claimToken: row.token) {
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
