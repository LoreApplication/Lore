import SwiftUI
import LoreCore

// "A friend's invite is the night" (`LaunchFlags.inviteIsTheNight`): a link to a night you're on opens
// the night itself, with everyone and every photo you may see, and one button. "I was there" goes on to
// "How was the night?" (`InvitedNightGutView`), at most one face-off, then your card. Adding your photos
// and ranking each place come later, from the night's page (`RankPlacesRow`).
//
// Two ways in, one page: a claimed invite or a friend's tag (`AddedNightSheet`), and a night's own link
// opened by someone on it (`OpenedNightPage`). Someone who isn't on it never gets this page.

// MARK: - "I was there", said before Lore was here

/// "I was there" tapped on the web page or in the App Clip, kept until the night opens so Lore never asks
/// twice. It only skips that question: the claim still decides whether you're on the night.
struct SaidThereStore {
    static let key = "lore.saidThere"
    /// As long as the claim it came with (`PendingClaimStore`).
    static let keepFor = PendingClaimStore.keepFor
    var defaults: UserDefaults = .standard
    var now: () -> Date = Date.init

    /// From an invite link: the night isn't known until its spot is claimed.
    func save(token: String) { keep(["token": token]) }

    /// From the App Clip, already on the night, with "How was the night?" if it was answered there.
    func save(night: String, gut: ClipGut? = nil) {
        var said = ["night": night.lowercased()]
        said["gut"] = gut?.rawValue
        keep(said)
    }

    /// The spot this token held is claimed: it was about this night.
    func claimed(token: String?, night: String?) {
        guard let token, let night, said()?["token"] == token else { return }
        save(night: night)
    }

    func isFor(night: String) -> Bool { said()?["night"] == night.lowercased() }
    func gut(night: String) -> ClipGut? { isFor(night: night) ? said()?["gut"].flatMap(ClipGut.init(rawValue:)) : nil }
    func clear() { defaults.removeObject(forKey: Self.key) }

    private func keep(_ said: [String: String]) {
        defaults.set(said.merging(["at": String(now().timeIntervalSince1970)]) { $1 }, forKey: Self.key)
    }

    private func said() -> [String: String]? {
        guard let said = defaults.dictionary(forKey: Self.key) as? [String: String],
              let at = said["at"].flatMap(Double.init) else { return nil }
        let age = now().timeIntervalSince1970 - at
        return age > -300 && age < Self.keepFor ? said : nil
    }
}

// MARK: - The night

struct InvitedNightView: View {
    let night: AddedNight
    /// Over the date, on last night's: "Sam added you to last night".
    var kicker: String? = nil
    let onWasThere: () -> Void
    let onClose: () -> Void
    @State private var confirmLeave = false
    @State private var photoLinks = SignedPhotoLinks()
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LNScreen(actionsTop: 8, actionsBottom: 12) {
            VStack(alignment: .leading, spacing: 0) {
                InvitedNightPhotos(urls: photoLinks.links(for: night.photoURLs), seed: night.title + night.date,
                                   stopCount: night.stops.count)
                VStack(alignment: .leading, spacing: 0) {
                    if let kicker {
                        Text(kicker).ln(15).foregroundColor(LN.text2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 6)
                    }
                    Text(formatNightDate(night.date)).lnMono(12).foregroundColor(LN.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(night.title).lnSerif(34).tracking(-0.5).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 2)
                    who.padding(.top, 12)
                    InvitedNightStops(stops: night.stops.map { ($0.name, $0.timeMinutes) }).padding(.top, 14)
                }
                .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, Theme.spaceXL)
            }
        } actions: {
            LNButton(title: NightAskRules.wasThere) {
                FaceliftHaptics.play(.open)
                onWasThere()
            }
            .accessibilityIdentifier("invite.wasThere")
        }
        .overlay(alignment: .top) {
            HStack {
                Button(action: onClose) { FaceliftCircle(symbol: "xmark", glass: true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("invite.close")
                Spacer(minLength: 0)
                // Leave, report or block, as on the night's own page.
                ModerationMenu(target: night.moderationTarget, onGlass: true, onBlocked: onClose, confirmLeave: $confirmLeave)
            }
            .padding(.horizontal, 16).padding(.top, 12)
        }
        .background(LN.bg.ignoresSafeArea())
        .leaveNight(night.nightId, isPresented: $confirmLeave, onLeft: onClose)
        .signedPhotoReload(id: night.photoURLs) {
            let links = await SupabaseAPI.shared.refreshedPhotoLinks(night.photoURLs)
            if !Task.isCancelled { photoLinks = links }
        }
    }

    /// The faces, then "Sam, Ava and you".
    @ViewBuilder private var who: some View {
        if let line = night.peopleWithYou {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                HStack(spacing: -8) {
                    ForEach(night.faces.prefix(4), id: \.id) { face in
                        MatteFace(id: face.id, name: face.name, photoURL: face.photoURL.flatMap(URL.init(string:)), size: 32)
                    }
                }
                .accessibilityHidden(true)
                Text(line).ln(15.5).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The night's photos at the top: one wide, then up to two under it. Its sky with none.
struct InvitedNightPhotos: View {
    let urls: [String]
    let seed: String
    let stopCount: Int
    var height: CGFloat = 350
    @State private var opened: PhotoPage?

    var body: some View {
        VStack(spacing: 3) {
            if urls.isEmpty {
                LNSkyArt(seed: seed, category: nil, stopCount: stopCount).frame(height: height).clipped()
                    .accessibilityHidden(true)
            } else {
                photo(0, height: urls.count > 1 ? height * 0.64 : height)
                if urls.count > 1 {
                    HStack(spacing: 3) {
                        ForEach(1..<min(3, urls.count), id: \.self) { photo($0, height: height * 0.36) }
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 100).allowsHitTesting(false)
        }
        .fullScreenCover(item: $opened) { PhotoPagerView(urls: urls, startIndex: $0.index) }
    }

    private func photo(_ i: Int, height: CGFloat) -> some View {
        Button { FaceliftHaptics.play(.open); opened = PhotoPage(index: i) } label: {
            Color.clear.frame(height: height)
                .overlay {
                    CachedImage(url: URL(string: urls[i])) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else { LN.fill }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if i == 2, urls.count > 3 {
                        Text("+\(urls.count - 3)").ln(14, .semibold).foregroundColor(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(.black.opacity(0.55))).padding(8)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo \(i + 1) of \(urls.count)")
    }
}

/// The places, numbered, with their times when they're known.
struct InvitedNightStops: View {
    let stops: [(name: String, minutes: Int?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.offset) { i, stop in
                HStack(spacing: 12) {
                    Text("\(i + 1)").lnMono(12).foregroundColor(LN.text)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(Circle().fill(LN.fill))
                    Text(stop.name).ln(16, .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let minutes = stop.minutes {
                        Text(NightRibbonText.clockLabelLower(minutes)).lnMono(12).foregroundColor(LN.text2)
                    }
                }
                .frame(minHeight: 48)
                .overlay(alignment: .bottom) { if i < stops.count - 1 { Rectangle().fill(LN.line).frame(height: 1) } }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - How was the night?

/// The whole night in one tap: its photo, the question, three faces.
struct InvitedNightGutView: View {
    let title: String
    let date: String
    let photoURL: String?
    let onPick: (Bucket) -> Void
    @State private var picked: Bucket?
    @State private var tapGate = AnswerTapGate()
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    if !typeSize.isAccessibilitySize {
                        card.padding(.top, 14)
                    }
                    Spacer(minLength: 24)
                    Text(RankFunCopy.nightGutQuestion).lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("one tap").lnMono(12).foregroundColor(LN.text2)
                        .padding(.top, 8).padding(.bottom, 20)
                    let row = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    row { ForEach([Bucket.loved, .fine, .meh], id: \.self) { button($0) } }
                        .padding(.bottom, 34)
                }
                .padding(.horizontal, LN.edge)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear { tapGate.shown(at: ProcessInfo.processInfo.systemUptime) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 262)
                .overlay {
                    CachedImage(url: photoURL.flatMap(URL.init(string:))) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else {
                            LNSkyArt(seed: title + date, category: nil, stopCount: 3)
                        }
                    }
                }
                .clipped()
            Text(formatNightDate(date).lowercased()).lnMono(11.5).foregroundColor(LN.text2)
                .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .frame(maxWidth: 300)
        .background(LN.card)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
        .shadow(color: .black.opacity(0.42), radius: 23, y: 22)
        .rotationEffect(.degrees(-2.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func button(_ b: Bucket) -> some View {
        let on = picked == b
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return Button {
            guard picked == nil, tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
            LNHaptics.selection()
            picked = b
            onPick(b)
        } label: {
            VStack(spacing: 11) {
                ReactionFaceView(kind: b, size: 44, color: on ? LN.ink : nil)
                Text(RankFunCopy.spotBand(b)).ln(15.5, .bold).foregroundColor(on ? LN.ink : LN.text)
            }
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 88 : 132)
            .background(shape.fill(on ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.card)))
            .overlay(shape.strokeBorder(LN.glassline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityLabel(RankFunCopy.spotBand(b))
        .accessibilityIdentifier("rank.bucket.\(b.rawValue)")
    }
}

// MARK: - Later: each place

/// "Rank each place", on the page of a night of yours you ranked as a whole. One place at a time, in the
/// night's order, and gone once they all are. Closing it leaves the rest for another day.
struct RankPlacesRow: View {
    @ObservedObject var model: AppModel
    let nightId: String
    @State private var ranking: RerankTarget?
    @State private var was: String?

    static let title = "Rank each place"

    /// The places of a ranked night that aren't ranked, someone's place left out. None for a night that isn't.
    static func left(_ nightId: String, in db: AppDatabase, flag: Bool = LaunchFlags.inviteIsTheNight) -> [String] {
        guard flag, db.eveningBucket[nightId] != nil else { return [] }
        return (db.evenings[nightId]?.stopIds ?? []).filter { id in
            guard let place = db.items[id] else { return false }
            return place.bucket == nil && !PrivatePlace.isPrivate(subtype: place.subtype)
        }
    }

    var body: some View {
        let left = Self.left(nightId, in: model.db)
        VStack(spacing: 0) {
            if !left.isEmpty, model.rerankEnabled {
                TextLinkButton(title: Self.title + " →") {
                    FaceliftHaptics.play(.open)
                    open(left.first)
                }
                .accessibilityIdentifier("night.rankPlaces")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(item: $ranking, onDismiss: next) { target in
            RerankView(target: target, model: model, isPresented: Binding(get: { ranking != nil }, set: { if !$0 { ranking = nil } }))
        }
    }

    private func open(_ id: String?) {
        was = id
        ranking = id.map(RerankTarget.stop)
    }

    /// The one that was up is ranked: the next one. Closed without ranking it: that's enough for now.
    private func next() {
        guard let was, model.db.items[was]?.bucket != nil else { return }
        open(Self.left(nightId, in: model.db).first)
    }
}
