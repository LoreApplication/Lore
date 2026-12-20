import SwiftUI
import UIKit
import LoreCore

// "Who was there?" after ranking, as the invite loop's first step (Noah's design, Dec 19:
// "Who was there? Invites without picking"). Three optional one-tap ways, and Done always works:
//   * "Sam and Ava again?": your usual people (`UsualPeople`). Someone not on Lore gets a quiet Send.
//   * "Jake was at Smalls too": a friend whose own logged night overlaps yours, from the overlap
//     backend (`fetchSharedNight` after `link_my_night`). Never live location.
//   * "Anyone else? Share the night": the share card is the invite. "Add to your story" (behind
//     the Meta app ID) sits next to Messages.
// Someone with nobody to suggest sees the share option big, and "Pick from contacts" (the system
// picker: only the people they choose, no Contacts permission). "Search for someone" opens the
// full search (WhoWasThereView). The rules are in LoreCore (InviteLoop.swift);
// docs/emotion-guardrails.md, Who was there: togetherness, no guilt, no counts.

// MARK: - The overlap suggestion

@MainActor
final class WhoOverlapModel: ObservableObject {
    @Published private(set) var suggestions: [OverlapFriendSuggestion]
    private let service: OverlapService

    init(service: OverlapService = OverlapServices.live, preloaded: [OverlapFriendSuggestion] = []) {
        self.service = service
        suggestions = preloaded
    }

    /// Waits (up to about 10 s) while the save links the night with friends' stops
    /// (`isLinkPending`), then reads the night as the overlap backend shares it. Nothing with the
    /// feature off, offline, or with nobody overlapping.
    func load(nightId: String?, meId: String?, taggedIds: Set<String>, blockedIds: Set<String>,
              isLinkPending: () -> Bool, waitStep: UInt64 = 500_000_000,
              flag: Bool = LaunchFlags.overlappingNights) async {
        guard flag, let nightId, let meId, SupabaseAPI.isUUID(nightId) else { return }
        var waits = 0
        while isLinkPending(), waits < 20 {
            try? await Task.sleep(nanoseconds: waitStep)
            waits += 1
        }
        guard let night = try? await service.fetchSharedNight(nightId: nightId) else { return }
        suggestions = overlapFriendSuggestions(night.display(for: meId), taggedIds: taggedIds, blockedIds: blockedIds)
    }
}

// MARK: - The night's share link

/// Builds the link that carries the night: the night link (`NightLink`, from a fresh read, so a
/// night made private shares nothing), the owner's invite code and a share token. Closures, so
/// tests run offline.
struct NightShareLinkMaker {
    var token: (String, NightShareLink.Via) async -> String?
    var nightLink: (String) async -> URL?
    var inviteCode: () async -> String?

    func make(nightId: String?, via: NightShareLink.Via) async -> URL? {
        guard let nightId, SupabaseAPI.isUUID(nightId), let base = await nightLink(nightId) else { return nil }
        let t = await token(nightId, via)
        let code = await inviteCode()
        return NightShareLink.url(nightLink: base, inviteCode: code, shareToken: t)
    }

    /// A just-logged night may still be on its way to the server, so the read is tried a few
    /// times.
    static let live = NightShareLinkMaker(
        token: { id, via in try? await SupabaseAPI.shared.nightShareToken(nightId: id, via: via) },
        nightLink: { id in
            for attempt in 0..<4 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
                if let night = try? await SupabaseAPI.shared.fetchLinkedNight(id: id) {
                    return night.shareURL(viewerId: SupabaseAPI.shared.userId, blockedIds: SupabaseAPI.shared.blockedIds)
                }
            }
            return nil
        },
        inviteCode: {
            if let code = SupabaseAPI.shared.myInviteCode { return code }
            return await SupabaseAPI.shared.fetchMyInviteCode()
        })
}

// MARK: - Instagram Story

enum StoryShareSender {
    /// `LoreMetaAppID` in Info.plist. Empty until Noah or Ben registers the Meta app, so the
    /// button stays hidden.
    static var configuredAppId: String? { Bundle.main.object(forInfoDictionaryKey: "LoreMetaAppID") as? String }

    @MainActor
    static var isOffered: Bool {
        StoryShare.isOffered(appId: configuredAppId) { UIApplication.shared.canOpenURL($0) }
    }

    /// The two story colours from the night's photo: its top and bottom halves, averaged and
    /// taken down to a dark shade. Nil without a photo.
    static func colors(from photo: UIImage?) -> (top: String, bottom: String)? {
        guard let cg = photo?.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: 8)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 2, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 2))
            return true
        }
        guard drawn else { return nil }
        // Row 0 of the buffer is the top of the image.
        func shade(_ i: Int) -> String {
            StoryShare.shade(red: Double(pixels[i]) / 255, green: Double(pixels[i + 1]) / 255, blue: Double(pixels[i + 2]) / 255)
        }
        return (shade(0), shade(4))
    }

    /// Puts the sticker, the colours and the link on the pasteboard and opens Instagram. False
    /// when there's no app ID or no image.
    @MainActor
    static func open(card: UIImage, photo: UIImage?, link: URL?) -> Bool {
        guard let url = StoryShare.url(appId: configuredAppId), let png = card.pngData() else { return false }
        let colors = Self.colors(from: photo) ?? (StoryShare.defaultTop, StoryShare.defaultBottom)
        let item = StoryShare.pasteboardItem(sticker: png, topColor: colors.top, bottomColor: colors.bottom,
                                             link: link?.absoluteString)
        UIPasteboard.general.setItems([item], options: [.expirationDate: Date().addingTimeInterval(StoryShare.pasteboardLifetime)])
        UIApplication.shared.open(url)
        return true
    }
}

// MARK: - Sharing the night

struct SharedItems: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// The share option's buttons: Add to your story, Messages, and More (the share sheet).
@MainActor
final class NightSharer: ObservableObject {
    @Published var compose: WhoInviteDraft?
    @Published var shareItems: SharedItems?
    /// "Link copied. Add it as a link sticker…": the one hint, shown before Instagram opens.
    @Published private(set) var hint: String?
    @Published private(set) var busy = false
    @Published private(set) var note: String?

    let nightId: String?
    private let maker: NightShareLinkMaker
    let storyOffered: Bool
    private var links: [NightShareLink.Via: URL] = [:]
    /// How long the hint stays before Instagram opens.
    var hintDelay: UInt64 = 1_600_000_000

    /// `storyOffered` nil: whether this phone can open Instagram Stories with the configured
    /// Meta app ID, read here on the main actor (a default argument would be read off it).
    init(nightId: String?, maker: NightShareLinkMaker = .live, storyOffered: Bool? = nil) {
        self.nightId = nightId
        self.maker = maker
        self.storyOffered = storyOffered ?? StoryShareSender.isOffered
    }

    func link(_ via: NightShareLink.Via) async -> URL? {
        if let known = links[via] { return known }
        let made = await maker.make(nightId: nightId, via: via)
        if let made { links[via] = made }
        return made
    }

    /// Messages with the night's link (pick the chat there). The share sheet on a phone that
    /// can't text.
    func messages(card: UIImage?) async {
        guard !busy else { return }
        busy = true
        note = nil
        let url = await link(.messages)
        busy = false
        guard let url else {
            // No link (private night, offline): the card alone still shares.
            if let card { shareItems = SharedItems(items: [card]) } else { note = Self.noLink }
            return
        }
        if MessageComposer.canSendText {
            compose = WhoInviteDraft(rowId: "night", recipients: [], message: url.absoluteString, viaMessages: true)
        } else {
            shareItems = SharedItems(items: [url])
        }
    }

    /// The card and the link in the iPhone share sheet.
    func more(card: UIImage?) async {
        guard !busy else { return }
        busy = true
        note = nil
        let url = await link(.link)
        busy = false
        let items: [Any] = [card as Any?, url as Any?].compactMap { $0 }
        if items.isEmpty { note = Self.noLink } else { shareItems = SharedItems(items: items) }
    }

    /// Copies the link, shows the one hint, then hands the card to Instagram Stories.
    func story(card: UIImage?, photo: UIImage?) async {
        guard storyOffered, !busy, let card else { return }
        busy = true
        note = nil
        let url = await link(.story)
        hint = StoryShare.copiedHint
        try? await Task.sleep(nanoseconds: hintDelay)
        hint = nil
        busy = false
        if !StoryShareSender.open(card: card, photo: photo, link: url) {
            note = "Couldn't open Instagram. Try again."
        }
    }

    static let noLink = "Couldn't make the link. Try again in a moment."
}

/// "Send" next to someone not on Lore: Messages with their own invite (their claim token), so
/// opening it claims their spot at once.
@MainActor
final class PersonalInviteSender: ObservableObject {
    @Published var compose: WhoInviteDraft?
    @Published var share: ShareDraft?
    @Published private(set) var sent: Set<String> = []
    @Published private(set) var busy: String?
    @Published private(set) var note: WhoRowNote?
    private var tokens: [String: String] = [:]

    func send(_ person: PendingPerson, nightTitle: String, tokenMaker: PendingTokenMaker,
              preview: InviteNightPreview?) async {
        guard busy == nil else { return }
        busy = person.key
        note = nil
        let code: String?
        if let c = SupabaseAPI.shared.myInviteCode { code = c } else { code = await SupabaseAPI.shared.fetchMyInviteCode() }
        let sender = await InviteSender.displayName()
        let shown = await InvitePreviewLoader.resolved(preview, nightId: tokenMaker.nightId)
        let token = await tokenMaker.token(for: person)
        if let token { tokens[person.key] = token }
        busy = nil
        switch pendingInviteAction(code: code, senderName: sender, nightTitle: nightTitle, preview: shown, claimToken: token) {
        case .failed(let line):
            note = WhoRowNote(rowId: person.key, text: line)
        case .share(let message):
            switch WhoNotOnLoreSection.route(phone: person.phone, canText: MessageComposer.canSendText) {
            case .messages(let recipients):
                compose = WhoInviteDraft(rowId: person.key, recipients: recipients, message: message, viaMessages: true)
            case .shareSheet:
                share = ShareDraft(text: message, inviteeName: person.name)
            }
        }
    }

    func finished(_ key: String, _ outcome: MessageComposer.Outcome) {
        switch outcome {
        case .sent: sent.insert(key)
        case .failed: note = WhoRowNote(rowId: key, text: "Couldn't send the text. Try again.")
        case .cancelled: break
        }
    }

    func markSent(_ key: String) { sent.insert(key) }
}

// MARK: - The screen

/// The night at the top: its photo, "ranked · 9.1 · Sat, Dec 19" and its name.
struct WhoNightHeader {
    let title: String
    let date: String
    /// "9.1", or nil while scores are hidden.
    let score: String?
    let photo: UIImage?

    var line: String {
        (["ranked"] + [score, formatShareCardDate(date)].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
    }

    static func from(_ result: RevealResult) -> WhoNightHeader {
        WhoNightHeader(title: result.title, date: result.date,
                       score: result.showNightScore ? String(format: "%.1f", result.nightScore) : nil,
                       photo: result.photos.first?.image)
    }
}

struct WhoSuggestionsView: View {
    @Binding var person: String
    @Binding var tagged: [SBFriend]
    let header: WhoNightHeader
    let usual: UsualPeopleSuggestion?
    @ObservedObject var overlap: WhoOverlapModel
    /// The night's card, as the reveal drew it (photos still on the phone).
    let card: ShareCardData
    @ObservedObject var sharer: NightSharer
    let tokenMaker: PendingTokenMaker
    var preview: InviteNightPreview? = nil
    /// People you follow, so a friend from the overlap is tagged with their full record.
    var friends: [SBFriend] = []
    /// Contacts picked on this screen (new user), with the number their Send texts.
    @State var picked: [PendingPerson] = []
    let onSearch: () -> Void
    let onDone: () -> Void
    /// False draws everything in place at once (screenshots).
    var animatesIn = true

    @StateObject private var sender = PersonalInviteSender()
    @State private var pickingContacts = false
    @State private var matching = false
    @State private var shown = false
    @State private var cardImage: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var people: WhoPeople { WhoPeople(person: person, tagged: tagged) }

    private var layout: WhoSuggestionLayout {
        WhoSuggestionLayout(hasUsual: usual != nil, overlapCount: overlap.suggestions.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    nightRow
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        Text(WhoSuggestionLayout.title)
                            .font(Theme.display).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(WhoSuggestionLayout.subtitle)
                            .font(Theme.caption.monospaced()).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    options
                }
                .padding(.bottom, Theme.spaceLG)
            }
            footer
        }
        .background(ContactPicker(isPresented: $pickingContacts) { picks in
            Task { await addPicked(picks) }
        })
        .sheet(item: $sharer.compose) { draft in
            MessageComposer(recipients: draft.recipients, message: draft.message) { _ in sharer.compose = nil }
                .ignoresSafeArea()
        }
        .sheet(item: $sharer.shareItems) { shared in
            ShareSheet(items: shared.items) { _ in sharer.shareItems = nil }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $sender.compose) { draft in
            MessageComposer(recipients: draft.recipients, message: draft.message) { outcome in
                sender.compose = nil
                sender.finished(draft.rowId, outcome)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $sender.share) { draft in
            ShareSheet(items: [draft.text]) { done in
                sender.share = nil
                if done, let name = draft.inviteeName { sender.markSent(whoKey(name)) }
            }
        }
        .overlay(alignment: .bottom) { hintBanner }
        .task {
            if !animatesIn || reduceMotion {
                shown = true
            } else {
                withAnimation(.easeOut(duration: 0.45)) { shown = true }
            }
            if cardImage == nil { cardImage = renderCard() }
        }
    }

    // MARK: Pieces

    private var nightRow: some View {
        HStack(spacing: Theme.spaceMD) {
            Group {
                if let photo = header.photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                } else {
                    Theme.surface.overlay(Image(systemName: "moon.stars.fill").foregroundColor(Theme.textSecondary))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(header.line).font(Theme.caption.monospaced()).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(header.title).font(Theme.title.italic()).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var options: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            if let usual {
                usualCard(usual).rise(shown, index: 0, reduce: reduceMotion || !animatesIn)
            }
            ForEach(Array(overlap.suggestions.enumerated()), id: \.element.id) { i, s in
                overlapCard(s).rise(shown, index: 1 + i, reduce: reduceMotion || !animatesIn)
            }
            shareCard.rise(shown, index: 2, reduce: reduceMotion || !animatesIn)
            if layout.showsPickFromContacts {
                if !picked.isEmpty { pickedCard }
                pickRow.rise(shown, index: 3, reduce: reduceMotion || !animatesIn)
            }
            Button(action: onSearch) {
                Text(WhoSuggestionLayout.searchTitle)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("who.search")
        }
    }

    private func usualCard(_ s: UsualPeopleSuggestion) -> some View {
        let added = s.people.allSatisfy { isOn($0) }
        let waiting = added ? s.notOnLore.map { PendingPerson(name: $0.name) } : []
        return WhoOptionCard(selected: added) {
            WhoOptionRow(faces: s.people.map(\.icon), title: s.title, detail: s.detail,
                         button: s.addTitle, selected: added, label: s.addLabel(added: added)) {
                toggleUsual(s, added: added)
            }
            ForEach(waiting, id: \.key) { p in
                Divider().background(Theme.border)
                sendRow(p)
            }
        }
    }

    private func overlapCard(_ s: OverlapFriendSuggestion) -> some View {
        let added = tagged.contains { $0.id.lowercased() == s.friendId.lowercased() }
        return WhoOptionCard(selected: added) {
            WhoOptionRow(faces: [WhoIcon(lore: friend(for: s))], pin: true, title: s.title, detail: s.detail,
                         button: "Add", selected: added, label: s.addLabel(added: added)) {
                withAnimation(toggleAnimation) {
                    var p = people
                    if added { p.untag(id: s.friendId) } else { _ = p.tag(friend(for: s)) }
                    write(p)
                }
            }
        }
    }

    private var shareCard: some View {
        let big = layout.isFirstTime
        return WhoOptionCard(selected: false) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                miniCard(width: big ? 96 : 62)
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    Text(layout.shareTitle)
                        .font(big ? Theme.title : Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(layout.shareDetail)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            shareButtons
            if let note = sharer.note {
                Text(note).font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var shareButtons: some View {
        let story = sharer.storyOffered
        let row = Group {
            if story {
                WhoShareButton(title: StoryShare.buttonTitle, systemImage: "plus.circle", style: .story) {
                    Task { await sharer.story(card: cardImage ?? renderCard(), photo: header.photo) }
                }
                .accessibilityIdentifier("who.story")
            }
            WhoShareButton(title: "Messages", systemImage: "message.fill", style: .messages) {
                Task { await sharer.messages(card: cardImage ?? renderCard()) }
            }
            .accessibilityIdentifier("who.messages")
            WhoShareButton(title: story ? "" : "More", systemImage: "ellipsis", style: .quiet,
                           label: "More ways to share") {
                Task { await sharer.more(card: cardImage ?? renderCard()) }
            }
            .accessibilityIdentifier("who.more")
        }
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.spaceSM) { row }
        } else {
            HStack(spacing: Theme.spaceSM) { row }
        }
    }

    private func miniCard(width: CGFloat) -> some View {
        let scale = width / ShareCardView.size.width
        return Group {
            if let cardImage {
                Image(uiImage: cardImage).resizable().scaledToFit()
            } else {
                Theme.surface
            }
        }
        .frame(width: width, height: ShareCardView.size.height * scale)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSM, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(ShareEndView.cardLabel(card))
    }

    private var pickRow: some View {
        Button { pickingContacts = true } label: {
            HStack(spacing: Theme.spaceMD) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(Theme.title3Sans).foregroundColor(Theme.text)
                    .frame(width: 44, height: 44).background(Circle().fill(Theme.surface))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(WhoSuggestionLayout.pickTitle).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    Text(WhoSuggestionLayout.pickDetail).font(Theme.caption.monospaced()).foregroundColor(Theme.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if matching { ProgressView() } else {
                    Image(systemName: "chevron.right").foregroundColor(Theme.textSecondary).accessibilityHidden(true)
                }
            }
            .padding(Theme.spaceLG)
            .frame(minHeight: 44)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.fieldBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(matching)
        .accessibilityIdentifier("who.contacts")
    }

    /// The contacts picked here: Lore accounts are tagged; everyone else gets a quiet Send.
    private var pickedCard: some View {
        WhoOptionCard(selected: true) {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                ForEach(picked, id: \.key) { p in
                    HStack(spacing: Theme.spaceSM) {
                        PersonCircle(icon: WhoIcon(pending: p.name), size: 32, showsBadge: false).accessibilityHidden(true)
                        Text(p.name).font(Theme.body).foregroundColor(Theme.text)
                        Spacer(minLength: 0)
                        Button { unpick(p) } label: {
                            Image(systemName: "xmark").font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
                                .minTapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Take \(p.name) off the night")
                    }
                    sendRow(p)
                }
            }
        }
    }

    private func sendRow(_ p: PendingPerson) -> some View {
        let sent = sender.sent.contains(p.key)
        return VStack(alignment: .leading, spacing: Theme.spaceXS) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceMD) {
                    sendLine(p)
                    Spacer(minLength: Theme.spaceSM)
                    sendButton(p, sent: sent)
                }
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    sendLine(p)
                    sendButton(p, sent: sent)
                }
            }
            if let note = sender.note, note.rowId == p.key {
                Text(note.text).font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sendLine(_ p: PendingPerson) -> some View {
        Text(notOnLoreSendLine([p.name])).font(Theme.meta).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sendButton(_ p: PendingPerson, sent: Bool) -> some View {
        WhoPillButton(title: sent ? "Sent" : "Send", filled: false, selected: sent,
                      busy: sender.busy == p.key,
                      label: sent ? "Sent to \(p.name)" : "Send \(p.name) the night") {
            Task { await sender.send(p, nightTitle: header.title, tokenMaker: tokenMaker, preview: preview) }
        }
    }

    private var footer: some View {
        VStack(spacing: Theme.spaceSM) {
            if let line = WhoSuggestionLayout.withLine(people.icons().map(\.name)) {
                Text(line).font(Theme.caption.monospaced()).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PrimaryButton(title: WhoSuggestionLayout.done, action: onDone)
                .accessibilityIdentifier("who.done")
        }
    }

    @ViewBuilder private var hintBanner: some View {
        if let hint = sharer.hint {
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                Image(systemName: "link").foregroundColor(Theme.accent).accessibilityHidden(true)
                Text(hint).font(Theme.meta).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.spaceLG)
            .background(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous).stroke(Theme.border, lineWidth: 1))
            .padding(.bottom, 90)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: hint) }
        }
    }

    // MARK: Changes

    private var toggleAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75)
    }

    private func isOn(_ p: WhoPastPerson) -> Bool {
        if let f = p.friend { return tagged.contains { $0.id == f.id } }
        return people.contains(name: p.name)
    }

    private func toggleUsual(_ s: UsualPeopleSuggestion, added: Bool) {
        withAnimation(toggleAnimation) {
            var p = people
            for one in s.people {
                if let f = one.friend {
                    if added { p.untag(id: f.id) } else { _ = p.tag(f) }
                } else {
                    if added { p.removePending(one.name) } else { _ = p.addPending(one.name) }
                }
            }
            write(p)
        }
    }

    private func write(_ p: WhoPeople) {
        tagged = p.tagged
        person = p.person
    }

    private func friend(for s: OverlapFriendSuggestion) -> SBFriend {
        friends.first { $0.id.lowercased() == s.friendId.lowercased() }
            ?? SBFriend(id: s.friendId, username: s.firstName.lowercased(), displayName: s.name, avatarUrl: s.avatarUrl)
    }

    /// Picked contacts: anyone on Lore is tagged; everyone else is on the night by name, with the
    /// number their Send texts. Each number is checked with `match_contacts`, as Find Friends does.
    private func addPicked(_ picks: [PickedContact]) async {
        guard !picks.isEmpty else { return }
        matching = true
        var p = people
        for pick in picks {
            let name = pick.name.isEmpty ? pick.fullName : pick.name
            guard !name.isEmpty else { continue }
            let card = WhoContact(id: pick.id, name: name, phone: pick.textPhone ?? pick.phones.first ?? "",
                                  allPhones: pick.phones)
            var found: [SBFriend] = []
            if !card.phone.isEmpty { found = await ContactsOnLore.accounts(for: [card], followed: friends) }
            if let account = found.first {
                _ = p.tag(account)
            } else if p.addPending(name) {
                picked.removeAll { $0.key == whoKey(name) }
                picked.append(PendingPerson(name: name, phone: pick.textPhone))
            }
        }
        write(p)
        matching = false
    }

    private func unpick(_ person: PendingPerson) {
        var p = people
        p.removePending(person.name)
        write(p)
        picked.removeAll { $0.key == person.key }
    }

    private func renderCard() -> UIImage? {
        let picks = ShareEndView.startingPicks(card)
        let backdrop = picks.first.flatMap { card.localImages[$0] }.flatMap(NightBackdrop.make(from:))
        return ShareCardView.render(data: card, images: card.localImages, picked: picks, backdrop: backdrop)
    }
}

// MARK: - Building blocks

/// One option: a rounded card, outlined in the accent once chosen.
struct WhoOptionCard<Content: View>: View {
    let selected: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) { content }
            .padding(Theme.spaceLG)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(selected ? Theme.accent.opacity(0.7) : Theme.border, lineWidth: selected ? 1.5 : 1))
            .accessibilityElement(children: .contain)
    }
}

/// Faces, a title, a quiet line, and the one-tap button.
struct WhoOptionRow: View {
    let faces: [WhoIcon]
    var pin = false
    let title: String
    let detail: String
    let button: String
    let selected: Bool
    let label: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 36

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                facesView
                words
                Spacer(minLength: Theme.spaceSM)
                pill
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                HStack(spacing: Theme.spaceMD) { facesView; words }
                pill
            }
        }
    }

    private var facesView: some View {
        let size = min(face, 56)
        return HStack(spacing: -size * 0.3) {
            ForEach(Array(faces.prefix(3).enumerated()), id: \.offset) { _, icon in
                PersonCircle(icon: icon, size: size, showsBadge: false)
                    .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if pin {
                Image(systemName: "mappin.circle.fill")
                    .font(Theme.caption).foregroundColor(Theme.text)
                    .background(Circle().fill(Theme.surface))
            }
        }
        .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(Theme.caption.monospaced()).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var pill: some View {
        WhoPillButton(title: button, filled: true, selected: selected, label: label, action: action)
    }
}

/// "Add both" / ✓ / "Send": 44 pt tall at least.
struct WhoPillButton: View {
    let title: String
    let filled: Bool
    let selected: Bool
    var busy = false
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView()
                } else if selected && filled {
                    Image(systemName: "checkmark").font(Theme.body.weight(.bold))
                } else if selected {
                    Label(title, systemImage: "checkmark").font(Theme.body.weight(.semibold))
                } else {
                    Text(title).font(Theme.body.weight(.semibold))
                }
            }
            .foregroundColor(selected && filled ? Theme.onAccent : (filled ? Theme.background : Theme.text))
            .padding(.horizontal, selected && filled ? 0 : Theme.spaceLG)
            .frame(minWidth: 44, minHeight: 44)
            .background(Capsule().fill(selected && filled ? Theme.accent : (filled ? Theme.text : Theme.background)))
            .overlay(Capsule().stroke(filled ? Color.clear : Theme.fieldBorder, lineWidth: 1))
            .fixedSize()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The share option's buttons.
struct WhoShareButton: View {
    enum Style { case story, messages, quiet }
    let title: String
    let systemImage: String
    let style: Style
    var label: String? = nil
    let action: () -> Void

    /// Pink, peach and lavender, as on the + button.
    static let storyGradient = LinearGradient(
        colors: [Color(red: 0.97, green: 0.66, blue: 0.77), Color(red: 1.0, green: 0.81, blue: 0.64),
                 Color(red: 0.80, green: 0.71, blue: 0.94)],
        startPoint: .leading, endPoint: .trailing)

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                Image(systemName: systemImage)
                    .foregroundColor(style == .messages ? Color(red: 0.2, green: 0.78, blue: 0.35) : nil)
                    .accessibilityHidden(true)
                if !title.isEmpty { Text(title).fixedSize(horizontal: false, vertical: true) }
            }
            .font(Theme.body.weight(.semibold))
            .foregroundColor(style == .story ? Color(red: 0.08, green: 0.06, blue: 0.05) : Theme.text)
            .padding(.horizontal, Theme.spaceLG)
            .frame(minWidth: 44, minHeight: 44)
            .frame(maxWidth: style == .quiet ? nil : .infinity)
            .background {
                if style == .story {
                    Capsule().fill(Self.storyGradient)
                } else {
                    Capsule().fill(Theme.background)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title)
    }
}

private extension View {
    /// The options come up one after another; in place at once with Reduce Motion.
    func rise(_ shown: Bool, index: Int, reduce: Bool) -> some View {
        self.opacity(shown || reduce ? 1 : 0)
            .offset(y: shown || reduce ? 0 : 14)
            .animation(reduce ? nil : .easeOut(duration: 0.45).delay(0.08 + Double(index) * 0.07), value: shown)
    }
}

#if DEBUG
// MARK: - Screenshots (`invite-who`, `invite-who-added`, `invite-who-new`, `invite-who-new-picked`, `-dark`)

enum InviteWhoShots {
    static let screens = ["invite-who", "invite-who-dark", "invite-who-added", "invite-who-new",
                          "invite-who-new-picked", "invite-who-new-dark"]

    static let sam = WhoPastPerson(name: "Sam", friend: nil, nights: 3, lastDate: "2026-12-12")
    static let ava = WhoPastPerson(name: "Ava Brooks", friend: SBFriend(id: "0de00000-0000-4000-8000-0000000000a2",
                                                                       username: "avab", displayName: "Ava Brooks",
                                                                       avatarUrl: nil),
                                   nights: 3, lastDate: "2026-12-12")
    static let jake = OverlapFriendSuggestion(friendId: "0de00000-0000-4000-8000-0000000000e2", name: "Jake",
                                              avatarUrl: nil, placeName: "Smalls", timeMinutes: 80)
}

struct InviteWhoShotScreen: View {
    let name: String
    @State private var person = ""
    @State private var tagged: [SBFriend] = []
    @StateObject private var overlap: WhoOverlapModel
    @StateObject private var sharer: NightSharer

    init(name: String) {
        self.name = name
        let isNew = name.hasPrefix("invite-who-new")
        _overlap = StateObject(wrappedValue: WhoOverlapModel(service: FakeOverlapService(),
                                                             preloaded: isNew ? [] : [InviteWhoShots.jake]))
        _sharer = StateObject(wrappedValue: NightSharer(
            nightId: nil, maker: NightShareLinkMaker(token: { _, _ in nil }, nightLink: { _ in nil }, inviteCode: { nil }),
            storyOffered: true))
    }

    var body: some View {
        let isNew = name.hasPrefix("invite-who-new")
        WhoSuggestionsView(
            person: $person, tagged: $tagged,
            header: WhoNightHeader(title: "WV Holiday Bar Crawl", date: "2026-12-19", score: "9.1",
                                   photo: ShareEndShotScreen.result.photos.first?.image),
            usual: isNew ? nil : UsualPeopleSuggestion(people: [InviteWhoShots.sam, InviteWhoShots.ava], nightsInARow: 3),
            overlap: overlap, card: ShareEndShotScreen.data, sharer: sharer,
            tokenMaker: PendingTokenMaker(nightId: nil),
            picked: name == "invite-who-new-picked" ? [PendingPerson(name: "Sam", phone: "(555) 201-0102"),
                                                       PendingPerson(name: "Jules", phone: "(555) 201-0103")] : [],
            onSearch: {}, onDone: {}, animatesIn: false)
            .padding(AddFlowView.edgePadding)
            .background(Theme.background.ignoresSafeArea())
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
            .onAppear {
                if name == "invite-who-added" {
                    var p = WhoPeople(person: "", tagged: [])
                    _ = p.addPending("Sam")
                    if let ava = InviteWhoShots.ava.friend { _ = p.tag(ava) }
                    _ = p.tag(SBFriend(id: InviteWhoShots.jake.friendId, username: "jake", displayName: "Jake", avatarUrl: nil))
                    person = p.person
                    tagged = p.tagged
                }
                if name == "invite-who-new-picked" {
                    var p = WhoPeople(person: "", tagged: [])
                    _ = p.addPending("Sam")
                    _ = p.addPending("Jules")
                    person = p.person
                    tagged = p.tagged
                }
            }
    }
}
#endif
