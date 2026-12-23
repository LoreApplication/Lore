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
    /// "Link copied. Add it to your story as a link…": the one hint, shown before Instagram opens.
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

    #if DEBUG
    /// `invite-who-story-hint`: the one hint, held on screen.
    func showHintForScreenshot() { hint = StoryShare.copiedHint }
    #endif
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

// MARK: - The screen (Noah's mockup, Dec 19: shots 01-who, 02-who-added, 09-who-new, 11-who-new-picked)

/// The night at the top: its photo, "ranked · 9.1 · Sat, Dec 19" and its name.
struct WhoNightHeader {
    let title: String
    let date: String
    /// The night's score, or nil while scores are hidden.
    let score: Double?
    let photo: UIImage?

    var line: String { inviteRankedLine(score: score, date: date) }

    static func from(_ result: RevealResult) -> WhoNightHeader {
        WhoNightHeader(title: result.title, date: result.date,
                       score: result.showNightScore ? result.nightScore : nil,
                       photo: result.photos.first?.image)
    }
}

/// The mockup's sizes, in points (invite-clip/tools/app.css), in one place.
enum WhoLook {
    static let titleEdge: CGFloat = 22        // .wmk, .wh2
    static let optionsEdge: CGFloat = 12      // .opts2
    static let optionGap: CGFloat = 10
    static let optionRadius: CGFloat = 28     // .op
    static let face: CGFloat = 36
    static let faceOverlap: CGFloat = 9
    static let rowMinHeight: CGFloat = 48
    static let pill: CGFloat = 44             // .add
    static let shareButton: CGFloat = 48      // .sbtn
    static let done: CGFloat = 56             // .done2
    static let miniCard = CGSize(width: 62, height: 110)
    static let bigMiniCard = CGSize(width: 96, height: 171)
    /// .op.on: an inside ring of the gradient's pink at 55%.
    static let selectedRing = Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255).opacity(0.55)
    /// .mbub: the Messages green.
    static let messagesGreen = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)
}

struct WhoSuggestionsView: View {
    @Binding var person: String
    @Binding var tagged: [SBFriend]
    let header: WhoNightHeader
    let usual: UsualPeopleSuggestion?
    @ObservedObject var overlap: WhoOverlapModel
    /// Friends who joined the plan you sent for this evening. The add flow pre-picks them; each has
    /// a row here, so any of them can be taken off before Done.
    var planJoiners: [SBFriend] = []
    /// The night's card data, as the reveal had it (photos still on the phone).
    let card: ShareCardData
    @ObservedObject var sharer: NightSharer
    let tokenMaker: PendingTokenMaker
    var preview: InviteNightPreview? = nil
    /// People you follow, so a friend from the overlap is tagged with their full record.
    var friends: [SBFriend] = []
    /// Contacts picked on this screen (new user), with the number their Send texts. Held by the
    /// flow, as `sender` is: this view goes away for "Search for someone" and the reveal, and the
    /// people picked are still on the night when it comes back.
    @Binding var picked: [PendingPerson]
    /// Who has been sent the night, so nobody is offered Send twice.
    @ObservedObject var sender: PersonalInviteSender
    /// The back circle: to the reveal (the night is saved either way).
    var onBack: (() -> Void)? = nil
    let onSearch: () -> Void
    let onDone: () -> Void
    /// False draws everything in place at once (screenshots).
    var animatesIn = true

    @State private var pickingContacts = false
    @State private var matching = false
    /// 04-share: the card full size, from a tap on the mini card.
    @State private var showingCard = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var people: WhoPeople { WhoPeople(person: person, tagged: tagged) }

    private var layout: WhoSuggestionLayout {
        WhoSuggestionLayout(hasUsual: usual != nil, overlapCount: overlap.suggestions.count,
                            planJoinerCount: planJoiners.count)
    }

    /// Who the card names: "with Sam, Ava and Jake".
    private var withNames: [String] { people.icons().map(\.name) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    nightRow.padding(.horizontal, WhoLook.titleEdge).padding(.top, 2)
                    titleBlock.padding(.horizontal, WhoLook.titleEdge).padding(.top, 22)
                    options.padding(.horizontal, WhoLook.optionsEdge).padding(.top, 18)
                }
                .padding(.bottom, 18)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.96),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            footer.padding(.horizontal, Facelift.Space.pageEdge).padding(.bottom, 10)
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
        .background(ContactPicker(isPresented: $pickingContacts) { picks in
            Task { await addPicked(picks) }
        })
        // While the full card is up, it presents the share sheets itself.
        .sheet(item: Binding(get: { showingCard ? nil : sharer.compose }, set: { sharer.compose = $0 })) { draft in
            MessageComposer(recipients: draft.recipients, message: draft.message) { _ in sharer.compose = nil }
                .ignoresSafeArea()
        }
        .sheet(item: Binding(get: { showingCard ? nil : sharer.shareItems }, set: { sharer.shareItems = $0 })) { shared in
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
        .overlay(alignment: .bottom) { if !showingCard { hintBanner } }
        .animation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion), value: sharer.hint)
        .fullScreenCover(isPresented: $showingCard) {
            NightCardShareView(card: card, withNames: withNames, sharer: sharer, photo: header.photo,
                               onClose: { showingCard = false })
        }
    }

    // MARK: Pieces

    /// .lgtop: the back circle, "log a night" in mono, and a spacer the circle's width.
    private var topBar: some View {
        HStack {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                        .foregroundColor(Facelift.Colors.text)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Facelift.Colors.fill))
                }
                .buttonStyle(.plain)
                .disabled(matching)
                .accessibilityLabel("Back to the reveal")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
            Spacer()
            Text("log a night").font(Facelift.Fonts.mono(12.5, relativeTo: .caption))
                .foregroundColor(Facelift.Colors.textSecondary)
                .accessibilityHidden(true)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
    }

    /// .wmk: the 46 pt photo, the ranked line and the night's name.
    private var nightRow: some View {
        HStack(spacing: 12) {
            Group {
                if let photo = header.photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                } else {
                    Facelift.Colors.fill
                }
            }
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(header.line).font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                    .foregroundColor(Facelift.Colors.textSecondary)
                Text(header.title).font(Facelift.Fonts.serif(18, relativeTo: .headline))
                    .foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// .wh2: "Who was there?" (32, upright serif) and its mono line.
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WhoSuggestionLayout.title)
                .font(WhoFont.upright(32, relativeTo: .largeTitle))
                .tracking(-0.64)
                .foregroundColor(Facelift.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(WhoSuggestionLayout.subtitle).font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .foregroundColor(Facelift.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: WhoLook.optionGap) {
            if layout.isFirstTime {
                shareCard.rise(index: 0, reduce: reduceMotion || !animatesIn)
                if !picked.isEmpty { pickedCard.rise(index: 1, reduce: reduceMotion || !animatesIn) }
                pickRow.rise(index: 2, reduce: reduceMotion || !animatesIn)
            } else {
                if !planJoiners.isEmpty { planCard.rise(index: 0, reduce: reduceMotion || !animatesIn) }
                if let usual { usualCard(usual).rise(index: 0, reduce: reduceMotion || !animatesIn) }
                ForEach(Array(overlap.suggestions.enumerated()), id: \.element.id) { i, s in
                    overlapCard(s).rise(index: 1 + i, reduce: reduceMotion || !animatesIn)
                }
                // Contacts picked before a suggestion arrived keep their card, with Send and ✕.
                if !picked.isEmpty {
                    pickedCard.rise(index: 1 + overlap.suggestions.count, reduce: reduceMotion || !animatesIn)
                }
                shareCard.rise(index: 1 + overlap.suggestions.count, reduce: reduceMotion || !animatesIn)
            }
            Button(action: onSearch) {
                Text(WhoSuggestionLayout.searchTitle)
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .underline()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(matching)
            .accessibilityIdentifier("who.search")
        }
    }

    private func usualCard(_ s: UsualPeopleSuggestion) -> some View {
        let added = s.people.allSatisfy { isOn($0) }
        let waiting = added ? s.notOnLore.map { PendingPerson(name: $0.name) } : []
        return WhoOptionCard(selected: added) {
            WhoOptionRow(faces: s.people.map { WhoFace(id: $0.friend?.id, name: $0.name, photo: $0.friend?.avatarUrl) },
                         title: s.title, detail: s.detail, button: s.addTitle, selected: added,
                         label: s.addLabel(added: added)) {
                toggleUsual(s, added: added)
            }
            if !waiting.isEmpty { sendRow(group: waiting) }
        }
    }

    /// Who joined your plan, a row each: picked already, one tap to take off or put back.
    private var planCard: some View {
        WhoOptionCard(selected: planJoiners.allSatisfy { isTagged($0) }) {
            ForEach(planJoiners) { f in
                let added = isTagged(f)
                WhoOptionRow(faces: [WhoFace(id: f.id, name: f.shownName, photo: f.avatarUrl)],
                             title: f.shownName, detail: PlanCopy.joinedYourPlan, button: "Add", selected: added,
                             label: PlanCopy.pickLabel(f.shownName, picked: added)) {
                    FaceliftHaptics.play(added ? .chip : .faceLanded)
                    withAnimation(toggleAnimation) {
                        var p = people
                        if added { p.untag(id: f.id) } else { _ = p.tag(f) }
                        write(p)
                    }
                }
            }
        }
    }

    private func isTagged(_ f: SBFriend) -> Bool { tagged.contains { $0.id.lowercased() == f.id.lowercased() } }

    private func overlapCard(_ s: OverlapFriendSuggestion) -> some View {
        let added = tagged.contains { $0.id.lowercased() == s.friendId.lowercased() }
        return WhoOptionCard(selected: added) {
            WhoOptionRow(faces: [WhoFace(id: s.friendId, name: s.name, photo: s.avatarUrl)], pin: true,
                         title: s.title, detail: s.detail, button: "Add", selected: added,
                         label: s.addLabel(added: added)) {
                FaceliftHaptics.play(added ? .chip : .faceLanded)
                withAnimation(toggleAnimation) {
                    var p = people
                    if added { p.untag(id: s.friendId) } else { _ = p.tag(friend(for: s)) }
                    write(p)
                }
            }
        }
    }

    /// .op.shr: the card as the invite, its words, and Add to your story beside Messages.
    private var shareCard: some View {
        let big = layout.isFirstTime
        let size = big ? WhoLook.bigMiniCard : WhoLook.miniCard
        return WhoOptionCard(selected: false) {
            HStack(alignment: .top, spacing: 12) {
                Button { showingCard = true } label: {
                    NightInviteCard(data: card, withNames: withNames)
                        .scaleEffect(size.width / NightInviteCard.size.width, anchor: .topLeading)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .clipShape(RoundedRectangle(cornerRadius: big ? 12 : 9, style: .continuous))
                }
                .buttonStyle(WhoPressStyle(scale: 0.96))
                .accessibilityLabel(NightInviteCard.label(card, withNames: withNames))
                .accessibilityHint("Shows the card full size")
                .accessibilityIdentifier("who.card")
                VStack(alignment: .leading, spacing: big ? 8 : 5) {
                    Text(layout.shareTitle)
                        .font(big ? WhoFont.upright(19, relativeTo: .title3) : .system(size: 16, weight: .semibold))
                        .foregroundColor(Facelift.Colors.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(layout.shareDetail)
                        .font(.system(size: big ? 14 : 13.5))
                        .lineSpacing(big ? 4 : 3)
                        .foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            }
            shareButtons.padding(.top, 14 - 12)
                // Making the link can take a few seconds: said, and no second tap meanwhile.
                .disabled(sharer.busy)
                .opacity(sharer.busy ? 0.6 : 1)
            if sharer.busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Making the link…").font(Facelift.Fonts.label).foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let note = sharer.note {
                Text(note).font(Facelift.Fonts.label).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var shareButtons: some View {
        let story = sharer.storyOffered
        let row = Group {
            if story {
                WhoShareButton(kind: .story, title: StoryShare.buttonTitle) {
                    FaceliftHaptics.play(.open)
                    Task { await sharer.story(card: renderCard(), photo: header.photo) }
                }
                .layoutValue(key: WhoFlex.self, value: 1.35)
                .accessibilityIdentifier("who.story")
            }
            WhoShareButton(kind: .messages, title: "Messages") {
                FaceliftHaptics.play(.open)
                Task { await sharer.messages(card: renderCard()) }
            }
            .layoutValue(key: WhoFlex.self, value: 1)
            .accessibilityIdentifier("who.messages")
            // The mockup's row is Story and Messages. Until the Meta app ID is set (no Story),
            // the 48 pt More circle (the share sheet) takes Story's place.
            if !story {
                WhoShareButton(kind: .more, title: "More ways to share") {
                    Task { await sharer.more(card: renderCard()) }
                }
                .accessibilityIdentifier("who.more")
            }
        }
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { row }
        } else {
            WhoShareRow(spacing: 8) { row }
        }
    }

    /// .pickc: a dashed row, the contacts icon in a circle, and a chevron.
    private var pickRow: some View {
        Button { pickingContacts = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.plus").font(.system(size: 17, weight: .medium))
                    .foregroundColor(Facelift.Colors.text)
                    .frame(width: 40, height: 40).background(Circle().fill(Facelift.Colors.fill))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(WhoSuggestionLayout.pickTitle).font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(Facelift.Colors.text)
                    Text(WhoSuggestionLayout.pickDetail).font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                        .foregroundColor(Facelift.Colors.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if matching { ProgressView() } else {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Facelift.Colors.textSecondary).accessibilityHidden(true)
                }
            }
            .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 8)
            .frame(minHeight: 60)
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Facelift.Colors.line, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(matching)
        .padding(.top, 2)
        .accessibilityIdentifier("who.contacts")
    }

    /// 11-who-new-picked: the picked people as chips (✕ takes one off), then one Send for those
    /// not on Lore.
    private var pickedCard: some View {
        WhoOptionCard(selected: true) {
            FlowChips(spacing: 8) {
                ForEach(picked, id: \.key) { p in
                    Button { unpick(p) } label: {
                        HStack(spacing: 8) {
                            MatteFace(id: nil, name: p.name, size: 32, ring: false)
                            Text(p.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                            Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                                .foregroundColor(Facelift.Colors.textSecondary)
                        }
                        .padding(.leading, 6).padding(.trailing, 14)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Facelift.Colors.fill))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(p.name), added. Remove")
                }
            }
            sendRow(group: picked)
        }
    }

    /// .sub2: a hairline, the line about who isn't on Lore yet, and a quiet Send.
    private func sendRow(group: [PendingPerson]) -> some View {
        let next = group.first { !sender.sent.contains($0.key) }
        let allSent = next == nil
        return VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(Facelift.Colors.line).frame(height: 1).padding(.top, 12 - 12)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    sendLine(group.map(\.name))
                    sendButton(next, allSent: allSent, names: group.map(\.name))
                }
                VStack(alignment: .leading, spacing: 8) {
                    sendLine(group.map(\.name))
                    sendButton(next, allSent: allSent, names: group.map(\.name))
                }
            }
            .padding(.top, 12)
            if let note = sender.note, group.contains(where: { $0.key == note.rowId }) {
                Text(note.text).font(Facelift.Fonts.label).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "**Sam** isn't on Lore yet. Send the night and they can add their take."
    private func sendLine(_ names: [String]) -> some View {
        let first = names.map(inviteFirstName)
        let rest = String(notOnLoreSendLine(names).dropFirst(sharedNightNameList(first).count))
        return (boldNames(names, weight: .semibold, color: Facelift.Colors.text) + Text(rest))
            .font(.system(size: 13.5)).lineSpacing(2)
            .foregroundColor(Facelift.Colors.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sendButton(_ next: PendingPerson?, allSent: Bool, names: [String]) -> some View {
        WhoAddButton(title: allSent ? "Sent" : "Send", done: false, busy: next.map { sender.busy == $0.key } ?? false,
                     label: allSent ? "Sent to \(sharedNightNameList(names))" : "Send \(next?.name ?? "") the night") {
            guard let next else { return }
            Task { await sender.send(next, nightTitle: header.title, tokenMaker: tokenMaker, preview: preview) }
        }
        .disabled(allSent)
    }

    /// .wfoot: "with Sam, Ava and Jake" (names in the text colour), then Done.
    private var footer: some View {
        VStack(spacing: 10) {
            withLine.frame(minHeight: 16)
            Button(action: onDone) {
                Text(WhoSuggestionLayout.done).font(.system(size: 17, weight: .bold))
                    .foregroundColor(Facelift.Colors.background)
                    .frame(maxWidth: .infinity, minHeight: WhoLook.done)
                    .background(Capsule().fill(Facelift.Colors.text))
                    .contentShape(Capsule())
            }
            .buttonStyle(WhoPressStyle(scale: 0.97))
            // The contacts just picked are still being looked up: leaving now would lose them.
            .disabled(matching)
            .opacity(matching ? 0.5 : 1)
            .accessibilityIdentifier("who.done")
        }
    }

    @ViewBuilder private var withLine: some View {
        if !withNames.isEmpty {
            (Text("with ") + boldNames(withNames, weight: .medium, color: Facelift.Colors.text))
                .font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                .foregroundColor(Facelift.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
        }
    }

    /// #note: the one hint, 116 pt off the bottom of the phone.
    @ViewBuilder private var hintBanner: some View {
        if let hint = sharer.hint {
            WhoHint(text: hint)
                .padding(.horizontal, 20).padding(.bottom, 116 - 34)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Changes

    private var toggleAnimation: Animation {
        Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)
    }

    private func isOn(_ p: WhoPastPerson) -> Bool {
        if let f = p.friend { return tagged.contains { $0.id == f.id } }
        return people.contains(name: p.name)
    }

    private func toggleUsual(_ s: UsualPeopleSuggestion, added: Bool) {
        FaceliftHaptics.play(added ? .chip : .faceLanded)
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
        var answers: [(name: String, phone: String?, account: SBFriend?)] = []
        for pick in picks {
            let name = pick.name.isEmpty ? pick.fullName : pick.name
            guard !name.isEmpty else { continue }
            let card = WhoContact(id: pick.id, name: name, phone: pick.textPhone ?? pick.phones.first ?? "",
                                  allPhones: pick.phones)
            var found: [SBFriend] = []
            if !card.phone.isEmpty { found = await ContactsOnLore.accounts(for: [card], followed: friends) }
            answers.append((name: name, phone: pick.textPhone, account: found.first))
        }
        // Read once the lookups are back: anyone added or taken off while they were out stays so.
        var p = people
        for answer in answers {
            if let account = answer.account {
                _ = p.tag(account)
            } else if p.addPending(answer.name) {
                picked.removeAll { $0.key == whoKey(answer.name) }
                picked.append(PendingPerson(name: answer.name, phone: answer.phone))
            }
        }
        withAnimation(toggleAnimation) { write(p) }
        if !picks.isEmpty { FaceliftHaptics.play(.faceLanded) }
        matching = false
    }

    private func unpick(_ person: PendingPerson) {
        var p = people
        p.removePending(person.name)
        withAnimation(toggleAnimation) {
            write(p)
            picked.removeAll { $0.key == person.key }
        }
    }

    /// The card as an image, at 3x: the Story sticker, and what Messages' share sheet fallback sends.
    private func renderCard() -> UIImage? {
        NightInviteCard.render(data: card, withNames: withNames)
    }
}

// MARK: - The night card as the invite (the mockup's share card C, 9:16)

/// The night card that goes out: the photo on top (12 pt in, rounded), then on the night's own sky
/// the date and neighborhood, the name in Gelasio italic, the score in the gradient, who was there,
/// the stops with their times, and the wordmark. Always dark: it's an image that leaves the app.
struct NightInviteCard: View {
    let data: ShareCardData
    var withNames: [String] = []

    static let size = CGSize(width: 306, height: 544)
    static let ground = Color(red: 0x14 / 255, green: 0x13 / 255, blue: 0x12 / 255)
    /// The sky's own inks (`NightSkyInk`): each clears 4.5:1 on the brightest sky behind a word.
    static let cream = skyInk(NightSkyInk.title)
    static let dateInk = skyInk(NightSkyInk.date)
    static let withInk = skyInk(NightSkyInk.cardWith)
    static let stopInk = skyInk(NightSkyInk.route)
    static let timeInk = skyInk(NightSkyInk.caption)
    static let footInk = skyInk(NightSkyInk.caption)
    static let maxStops = 5

    private var photo: UIImage? {
        let picks = ShareEndView.startingPicks(data)
        return picks.first.flatMap { data.localImages[$0] } ?? data.localImages.values.first
    }

    var body: some View {
        onSky
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, .dark)
            .dynamicTypeSize(.large)
    }

    /// The card on the real sky over the night's last stop, at that stop's time (the sky the night
    /// page and the share card draw), its moon low on the right. A night whose date can't be read
    /// has no sky to work out: plain stars on the dark ground.
    @ViewBuilder private var onSky: some View {
        if let moment = data.skyMoment {
            NightSkyPanel(sky: moment.sky, slot: NightSkyCardVariant.c1Slot) { layers }
        } else {
            layers.background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Self.ground
                    NightCardSky(seed: data.title + data.nightDate)
                }
            }
        }
    }

    private var layers: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            cover
                .frame(width: Self.size.width - 24, height: 262)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .offset(x: 12, y: 12)
            words
                .frame(width: Self.size.width - 36, alignment: .leading)
                .offset(x: 18, y: 290)
            footer
                .frame(width: Self.size.width - 36)
                .offset(x: 18, y: Self.size.height - 16 - 15)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }

    /// The night's photo, untouched: the sky is never on it.
    @ViewBuilder private var cover: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [Color(red: 0x2A / 255, green: 0x22 / 255, blue: 0x24 / 255), Self.ground],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(dateLine).font(Facelift.Fonts.mono(10.5, relativeTo: .caption2)).foregroundColor(Self.dateInk)
                .lineLimit(1).minimumScaleFactor(0.7)
                .onNightSky()
            HStack(alignment: .top, spacing: 12) {
                nameText
                scoreText
            }
            .padding(.top, 3)
            if !withNames.isEmpty {
                withText.onNightSky().padding(.top, 9)
            }
            stopList.padding(.top, 10)
        }
    }

    private var nameText: some View {
        Text(data.title).font(Facelift.Fonts.serif(27, relativeTo: .title))
            .tracking(-0.4)
            .foregroundColor(Self.cream)
            .lineLimit(3)
            .minimumScaleFactor(0.6)
            .onNightSky(lineHeight: 33)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
    }

    @ViewBuilder private var scoreText: some View {
        if let score = data.score, score.isFinite {
            VStack(alignment: .trailing, spacing: 0) {
                Text(String(format: "%.1f", score)).font(.system(size: 40, weight: .semibold, design: .serif))
                    .foregroundStyle(Facelift.Gradients.pastel)
                Text("score").font(Facelift.Fonts.mono(9.5, relativeTo: .caption2)).foregroundColor(Self.dateInk)
            }
            .onNightSky(shadow: false)
        }
    }

    private var stopList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(data.venues.prefix(Self.maxStops).enumerated()), id: \.offset) { _, v in
                stopRow(name: v.name, minutes: v.timeMinutes)
            }
        }
    }

    private func stopRow(name: String, minutes: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(minutes.map { sharedNightClock($0).lowercased() } ?? "")
                .font(Facelift.Fonts.mono(9.5, relativeTo: .caption2)).foregroundColor(Self.timeInk)
                .frame(width: 50, alignment: .leading)
            Text(name).font(.system(size: 12)).foregroundColor(Self.stopInk).lineLimit(1)
        }
        .onNightSky()
    }

    private var footer: some View {
        HStack {
            Image("LoreWordmark").renderingMode(.template).resizable().scaledToFit()
                .frame(height: 15).foregroundColor(Self.cream)
            Spacer()
            if let line = footLine {
                Text(line)
                    .font(Facelift.Fonts.mono(9.5, relativeTo: .caption2)).foregroundColor(Self.footInk)
                    .lineLimit(1)
                    .onNightSky()
            }
        }
    }

    /// "smalls · 1:20 am": the night's last stop.
    private var footLine: String? {
        guard let last = data.venues.last else { return nil }
        let time = last.timeMinutes.map { sharedNightClock($0).lowercased() }
        return [last.name.lowercased(), time].compactMap { $0 }.joined(separator: " · ")
    }

    private var dateLine: String {
        inviteCardDateLine(day: inviteDayLabel(data.nightDate) ?? data.dateLabel, area: data.area)
    }

    private var withText: some View {
        (Text("with ") + boldNames(withNames, weight: .semibold, color: Self.cream))
            .font(.system(size: 13)).foregroundColor(Self.withInk).lineLimit(2)
    }

    /// "Night card: WV Holiday Bar Crawl, Sat, Dec 19, with Sam, Ava and Jake. Stops: …"
    static func label(_ data: ShareCardData, withNames: [String]) -> String {
        var parts = ["Night card: \(data.title)"]
        if let day = inviteDayLabel(data.nightDate) { parts.append(day) }
        if let area = data.area, !area.isEmpty { parts.append("in " + area) }
        if let score = data.score { parts.append(String(format: "scored %.1f", score)) }
        if !withNames.isEmpty { parts.append("with " + sharedNightNameList(withNames.map(inviteFirstName))) }
        let stops = data.venues.prefix(maxStops).map { $0.name }
        return parts.joined(separator: ", ") + (stops.isEmpty ? "" : ". Stops: " + stops.joined(separator: ", "))
    }

    @MainActor
    static func render(data: ShareCardData, withNames: [String]) -> UIImage? {
        let renderer = ImageRenderer(content: NightInviteCard(data: data, withNames: withNames))
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// Plain stars on the card's dark ground, for a night with no readable date
/// (`NightInviteCard.onSky`): placed the same way for the same night, and a small crescent moon by
/// the date. Still, as the card is an image.
struct NightCardSky: View {
    let seed: String

    private var starSeed: UInt64 {
        UInt64(seed.unicodeScalars.reduce(UInt32(17)) { ($0 &* 31) &+ $1.value })
    }

    var body: some View {
        let size = NightInviteCard.size
        ZStack(alignment: .topLeading) {
            StarField(seed: starSeed, count: 46, area: CGRect(x: 0, y: 276, width: size.width, height: size.height - 276))
                .opacity(0.4)
            moon.offset(x: size.width - 32, y: 283)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var moon: some View {
        ZStack {
            Circle().fill(Color(red: 0xFC / 255, green: 0xEB / 255, blue: 0xDC / 255))
            Circle().fill(NightInviteCard.ground).offset(x: 4, y: -2)
        }
        .frame(width: 13, height: 13)
        .clipShape(Circle())
    }
}

// MARK: - The card, full size (04-share)

/// The night card on its own: ✕, "share · wv holiday bar crawl", ••• (the share sheet), the card
/// as big as fits, and Add to your story beside Messages at the bottom.
struct NightCardShareView: View {
    let card: ShareCardData
    let withNames: [String]
    @ObservedObject var sharer: NightSharer
    let photo: UIImage?
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                circle("xmark", label: "Close", action: onClose)
                Spacer()
                Text("share · \(card.title.lowercased())").font(Facelift.Fonts.mono(12.5, relativeTo: .caption))
                    .foregroundColor(Facelift.Colors.textSecondary).lineLimit(1)
                Spacer()
                circle("ellipsis", label: "More ways to share") {
                    Task { await sharer.more(card: NightInviteCard.render(data: card, withNames: withNames)) }
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 52)
            GeometryReader { geo in
                let scale = min(geo.size.width / NightInviteCard.size.width, geo.size.height / NightInviteCard.size.height)
                NightInviteCard(data: card, withNames: withNames)
                    .scaleEffect(scale)
                    .frame(width: NightInviteCard.size.width * scale, height: NightInviteCard.size.height * scale)
                    .shadow(color: .black.opacity(0.45), radius: 25, y: 18)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(NightInviteCard.label(card, withNames: withNames))
            }
            .padding(.horizontal, 40).padding(.vertical, 12)
            WhoShareRow(spacing: 8) {
                if sharer.storyOffered {
                    WhoShareButton(kind: .story, title: StoryShare.buttonTitle) {
                        FaceliftHaptics.play(.open)
                        Task { await sharer.story(card: NightInviteCard.render(data: card, withNames: withNames), photo: photo) }
                    }
                    .layoutValue(key: WhoFlex.self, value: 1.35)
                }
                WhoShareButton(kind: .messages, title: "Messages") {
                    FaceliftHaptics.play(.open)
                    Task { await sharer.messages(card: NightInviteCard.render(data: card, withNames: withNames)) }
                }
                .layoutValue(key: WhoFlex.self, value: 1)
            }
            .padding(.horizontal, Facelift.Space.pageEdge).padding(.bottom, 10)
        }
        .background(Facelift.Colors.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let hint = sharer.hint {
                WhoHint(text: hint).padding(.horizontal, 20).padding(.bottom, 82)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion), value: sharer.hint)
        .sheet(item: $sharer.compose) { draft in
            MessageComposer(recipients: draft.recipients, message: draft.message) { _ in sharer.compose = nil }
                .ignoresSafeArea()
        }
        .sheet(item: $sharer.shareItems) { shared in
            ShareSheet(items: shared.items) { _ in sharer.shareItems = nil }
                .presentationDetents([.medium, .large])
        }
    }

    private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundColor(Facelift.Colors.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Facelift.Colors.fill))
        }
        .buttonStyle(WhoPressStyle(scale: 0.92))
        .accessibilityLabel(label)
    }
}

/// #note: "Link copied. Add it to your story as a link…" on glass, the link in a circle.
struct WhoHint: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "link").font(.system(size: 14, weight: .semibold))
                .foregroundColor(Facelift.Colors.text)
                .frame(width: 30, height: 30).background(Circle().fill(Facelift.Colors.fill))
                .padding(.top, 1)
                .accessibilityHidden(true)
            (Text("Link copied.").fontWeight(.bold) + Text(String(text.dropFirst("Link copied.".count))))
                .font(.system(size: 14, weight: .medium)).lineSpacing(2)
                .foregroundColor(Facelift.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 14).padding(.trailing, 16).padding(.top, 12).padding(.bottom, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(Facelift.Colors.glass, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Facelift.Colors.glassLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 15, y: 10)
        .accessibilityElement(children: .combine)
        .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
    }
}

// MARK: - Building blocks

/// Gelasio upright isn't bundled (only its italics are), so upright titles use the system serif
/// (New York), the mockup's own fallback (`font-family: Gelasio, "New York", Georgia, serif`).
enum WhoFont {
    static func upright(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        let scaled = UIFontMetrics(forTextStyle: uiStyle(style)).scaledValue(for: size)
        return .system(size: scaled, weight: .semibold, design: .serif)
    }

    static func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}

/// "Sam, Ava and Jake" with each first name set apart (bold, in `color`), the joins plain.
func boldNames(_ names: [String], weight: Font.Weight, color: Color) -> Text {
    let first = names.map(inviteFirstName)
    var out = Text("")
    for (i, n) in first.enumerated() {
        if i > 0 { out = out + Text(i == first.count - 1 ? " and " : ", ") }
        out = out + Text(n).fontWeight(weight).foregroundColor(color)
    }
    return out
}

/// A face on an option: a photo when there is one, else the matte tone.
struct WhoFace {
    let id: String?
    let name: String
    let photo: String?
}

/// .op: a card 28 pt round on the card ground, a hairline glass edge, the pink ring once chosen.
struct WhoOptionCard<Content: View>: View {
    let selected: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: WhoLook.optionRadius, style: .continuous).fill(Facelift.Colors.card))
            .overlay(RoundedRectangle(cornerRadius: WhoLook.optionRadius, style: .continuous)
                .strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: WhoLook.optionRadius, style: .continuous)
                .strokeBorder(WhoLook.selectedRing, lineWidth: 1.5).opacity(selected ? 1 : 0))
            .accessibilityElement(children: .contain)
    }
}

/// .row1: faces (36 pt, 9 pt overlap, the pin badge for an overlap), the words, the one-tap button.
struct WhoOptionRow: View {
    let faces: [WhoFace]
    var pin = false
    let title: String
    let detail: String
    let button: String
    let selected: Bool
    let label: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = WhoLook.face

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                facesView
                words
                Spacer(minLength: 4)
                pillButton
            }
            .frame(minHeight: WhoLook.rowMinHeight)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) { facesView; words }
                pillButton
            }
        }
    }

    private var facesView: some View {
        let size = min(face, 56)
        return HStack(spacing: -WhoLook.faceOverlap) {
            ForEach(Array(faces.prefix(3).enumerated()), id: \.offset) { _, f in
                MatteFace(id: f.id, name: f.name, photoURL: f.photo.flatMap(URL.init(string:)), size: size)
                    .opacity(selected ? 0.55 : 1)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if pin {
                Image(systemName: "mappin").font(.system(size: 10, weight: .bold))
                    .foregroundColor(Facelift.Colors.text)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Facelift.Colors.card))
                    .overlay(Circle().stroke(Facelift.Colors.card, lineWidth: 1.5))
                    .offset(x: 5, y: 4)
            }
        }
        .padding(.leading, 2)
        .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 16, weight: .semibold)).tracking(-0.16)
                .foregroundColor(Facelift.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                .foregroundColor(Facelift.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var pillButton: some View {
        WhoAddButton(title: button, done: selected, label: label, action: action)
    }
}

/// .add: 44 pt, text-coloured, "Add both"; .add.done: a 44 pt gradient circle with a check.
struct WhoAddButton: View {
    let title: String
    let done: Bool
    var busy = false
    var quiet = false
    /// .add's 64; the Activity row's Add and Ignore are 88.
    var minWidth: CGFloat = 64
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView().tint(quiet ? Facelift.Colors.text : Facelift.Colors.background)
                } else if done {
                    Image(systemName: "checkmark").font(.system(size: 16, weight: .heavy))
                } else {
                    Text(title).font(.system(size: 14.5, weight: .bold))
                }
            }
            .foregroundColor(done ? Facelift.Colors.ink : (quiet ? Facelift.Colors.text : Facelift.Colors.background))
            .padding(.horizontal, done ? 0 : 14)
            .frame(minWidth: done ? 44 : minWidth, minHeight: WhoLook.pill)
            .frame(width: done ? 44 : nil)
            .background {
                if done {
                    Circle().fill(Facelift.Gradients.pastel).faceliftGrain()
                        .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .clear],
                                                                      startPoint: .top, endPoint: .center), lineWidth: 1))
                        .clipShape(Circle())
                } else {
                    Capsule().fill(quiet ? Facelift.Colors.fill : Facelift.Colors.text)
                }
            }
            .opacity(isEnabled ? 1 : 0.55)
            .fixedSize()
            .contentShape(Capsule())
        }
        .buttonStyle(WhoPressStyle(scale: 0.95))
        .disabled(busy)
        .accessibilityLabel(label)
        .accessibilityAddTraits(done ? .isSelected : [])
    }
}

/// .sbtn: 48 pt. Story: the gradient with the ring icon; Messages: the fill with the green
/// bubble; More: a 48 pt circle.
struct WhoShareButton: View {
    enum Kind { case story, messages, more }
    let kind: Kind
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                switch kind {
                case .story:
                    ZStack {
                        Circle().strokeBorder(Facelift.Colors.ink.opacity(0.9), lineWidth: 2)
                        Image(systemName: "plus").font(.system(size: 10, weight: .heavy))
                    }
                    .frame(width: 22, height: 22)
                    Text(title).lineLimit(1).minimumScaleFactor(0.8)
                case .messages:
                    Image(systemName: "message.fill").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(WhoLook.messagesGreen))
                    Text(title).lineLimit(1).minimumScaleFactor(0.8)
                case .more:
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold))
                }
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(kind == .story ? Facelift.Colors.ink : Facelift.Colors.text)
            .padding(.horizontal, kind == .more ? 0 : 16)
            .frame(minWidth: WhoLook.shareButton, maxWidth: kind == .more ? WhoLook.shareButton : .infinity,
                   minHeight: WhoLook.shareButton)
            .background {
                if kind == .story {
                    Capsule().fill(Facelift.Gradients.pastel).faceliftGrain()
                        .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .clear],
                                                                       startPoint: .top, endPoint: .center), lineWidth: 1))
                        .clipShape(Capsule())
                } else {
                    Capsule().fill(Facelift.Colors.fill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(WhoPressStyle(scale: 0.96))
        .accessibilityLabel(title)
    }
}

/// The mockups' press: a small scale-in, none with Reduce Motion.
struct WhoPressStyle: ButtonStyle {
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// .sbtns: the share buttons share the row by flex (story 1.35, Messages 1); one with no flex
/// keeps its own width (the 48 pt More).
struct WhoFlex: LayoutValueKey {
    static let defaultValue: CGFloat = 0
}

struct WhoShareRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        let ideal = subviews.reduce(gaps) { $0 + $1.sizeThatFits(.unspecified).width }
        let width = proposal.width ?? ideal
        // As tall as the buttons are at the width each one gets, so a title that wraps isn't cut.
        let height = zip(subviews, widths(in: width, subviews: subviews)).map { sub, w in
            sub.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    /// Each button's share of `total`.
    private func widths(in total: CGFloat, subviews: Subviews) -> [CGFloat] {
        let fixed = subviews.filter { $0[WhoFlex.self] == 0 }.reduce(CGFloat(0)) { $0 + $1.sizeThatFits(.unspecified).width }
        let flex = subviews.reduce(CGFloat(0)) { $0 + $1[WhoFlex.self] }
        let free = max(0, total - fixed - spacing * CGFloat(max(0, subviews.count - 1)))
        return subviews.map { s in
            s[WhoFlex.self] > 0 && flex > 0 ? free * s[WhoFlex.self] / flex : s.sizeThatFits(.unspecified).width
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (s, w) in zip(subviews, widths(in: bounds.width, subviews: subviews)) {
            s.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

/// Chips that wrap onto more lines (.chips2), as wide as their widest line. Measured and placed for
/// the same width with the same maths (`chipRowLayout`): placing again for the narrower hugged
/// width could wrap a chip the height had no room for (see `flowLayoutWidth`). A chip wider than
/// the line is narrowed to it, so a long name can't run off the screen.
struct FlowChips: Layout {
    var spacing: CGFloat = 8

    private func rows(width: CGFloat?, subviews: Subviews) -> ChipRowLayout {
        let sizes = subviews.map { sub -> ChipSize in
            let size = sub.sizeThatFits(.unspecified)
            return ChipSize(width: Double(size.width), height: Double(size.height))
        }
        return chipRowLayout(sizes, maxWidth: width.map { Double($0) } ?? .infinity, spacing: Double(spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = rows(width: proposal.width, subviews: subviews)
        return CGSize(width: CGFloat(result.width), height: CGFloat(result.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = rows(width: proposal.width, subviews: subviews)
        for (sub, frame) in zip(subviews, result.frames) {
            sub.place(at: CGPoint(x: bounds.minX + CGFloat(frame.x), y: bounds.minY + CGFloat(frame.y)),
                      proposal: ProposedViewSize(width: CGFloat(frame.width), height: CGFloat(frame.height)))
        }
    }
}

private extension View {
    /// The options rise in one after another (80 ms, then 70 ms apart, 14 pt, `settle`); in place
    /// at once with Reduce Motion.
    func rise(index: Int, reduce: Bool) -> some View {
        modifier(WhoRise(index: index, reduce: reduce))
    }
}

private struct WhoRise: ViewModifier {
    let index: Int
    let reduce: Bool
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .opacity(up || reduce ? 1 : 0)
            .offset(y: up || reduce ? 0 : 14)
            .onAppear {
                guard !reduce else { return }
                withAnimation(Facelift.Motion.settle.delay(0.08 + Double(index) * 0.07)) { up = true }
            }
    }
}

#if DEBUG
// MARK: - Screenshots (`invite-who`, `invite-who-added`, `invite-who-new`, `invite-who-new-picked`, `-dark`, `-light`)

enum InviteWhoShots {
    static let screens = ["invite-who", "invite-who-dark", "invite-who-light", "invite-who-added", "invite-who-new",
                          "invite-who-new-picked", "invite-who-new-dark", "invite-who-story-hint", "invite-card"]

    static let sam = WhoPastPerson(name: "Sam", friend: nil, nights: 3, lastDate: "2026-12-12")
    static let ava = WhoPastPerson(name: "Ava Brooks", friend: SBFriend(id: "0de00000-0000-4000-8000-0000000000a2",
                                                                       username: "avab", displayName: "Ava Brooks",
                                                                       avatarUrl: nil),
                                   nights: 3, lastDate: "2026-12-12")
    static let jake = OverlapFriendSuggestion(friendId: "0de00000-0000-4000-8000-0000000000e2", name: "Jake",
                                              avatarUrl: nil, placeName: "Smalls", timeMinutes: 80)

    /// The mockup's night: WV Holiday Bar Crawl, Sat, Dec 19, 9.1, three stops.
    static var card: ShareCardData {
        var data = ShareEndShotScreen.data
        data = ShareCardData(title: "WV Holiday Bar Crawl", person: "", score: 9.1, dateLabel: "Dec 19, 2026",
                             venues: [(name: "Bar Pisellino", category: .drinks, timeMinutes: 21 * 60 + 10),
                                      (name: "Employees Only", category: .drinks, timeMinutes: 23 * 60 + 5),
                                      (name: "Smalls", category: .drinks, timeMinutes: 80)],
                             photoURLs: data.photoURLs, photoStops: data.photoStops, localImages: data.localImages,
                             nightDate: "2026-12-19")
        data.area = "West Village"
        data.venuePlaces = [NightSkyPlace(latitude: 40.7344, longitude: -74.0035),
                            NightSkyPlace(latitude: 40.7340, longitude: -74.0061),
                            NightSkyPlace(latitude: 40.7344, longitude: -74.0027)]
        return data
    }
}

struct InviteWhoShotScreen: View {
    let name: String
    @State private var person = ""
    @State private var tagged: [SBFriend] = []
    @StateObject private var overlap: WhoOverlapModel
    @StateObject private var sharer: NightSharer
    @StateObject private var sender = PersonalInviteSender()
    @State private var picked: [PendingPerson]

    init(name: String) {
        self.name = name
        _picked = State(initialValue: name == "invite-who-new-picked"
            ? [PendingPerson(name: "Sam", phone: "(555) 201-0102"), PendingPerson(name: "Ava", phone: "(555) 201-0103")]
            : [])
        let isNew = name.hasPrefix("invite-who-new")
        _overlap = StateObject(wrappedValue: WhoOverlapModel(service: FakeOverlapService(),
                                                             preloaded: isNew ? [] : [InviteWhoShots.jake]))
        _sharer = StateObject(wrappedValue: NightSharer(
            nightId: nil, maker: NightShareLinkMaker(token: { _, _ in nil }, nightLink: { _ in nil }, inviteCode: { nil }),
            storyOffered: true))
    }

    var body: some View {
        if name == "invite-card" {
            NightCardShareView(card: InviteWhoShots.card, withNames: ["Sam", "Ava", "Jake"], sharer: sharer,
                               photo: nil, onClose: {})
        } else {
            who
        }
    }

    private var who: some View {
        let isNew = name.hasPrefix("invite-who-new")
        return WhoSuggestionsView(
            person: $person, tagged: $tagged,
            header: WhoNightHeader(title: "WV Holiday Bar Crawl", date: "2026-12-19", score: 9.1,
                                   photo: ShareEndShotScreen.result.photos.first?.image),
            usual: isNew ? nil : UsualPeopleSuggestion(people: [InviteWhoShots.sam, InviteWhoShots.ava], nightsInARow: 3),
            overlap: overlap, card: InviteWhoShots.card, sharer: sharer,
            tokenMaker: PendingTokenMaker(nightId: nil),
            picked: $picked, sender: sender,
            onBack: {}, onSearch: {}, onDone: {}, animatesIn: false)
            .preferredColorScheme(name.hasSuffix("-light") ? .light : .dark)
            .onAppear {
                if name == "invite-who-added" || name == "invite-who-story-hint" {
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
                    _ = p.addPending("Ava")
                    person = p.person
                    tagged = p.tagged
                }
                if name == "invite-who-story-hint" { sharer.showHintForScreenshot() }
            }
    }
}
#endif
