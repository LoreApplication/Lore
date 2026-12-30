import PhotosUI
import SwiftUI
import LoreCore

// "Add your side" begins with your photos from the night (Noah, Dec 29 2026: "it should pull
// automatically"): the ones on the phone are there already, all picked. Every way in opens this one page
// first: "I was there" and Activity in the add flow, your copy's Edit night, and the stops you were at.
// It never stands between you and ranking, and nothing leaves the phone before the button that says so.

struct SidePhotosPage: View {
    let post: FeedPost
    /// Ranking comes next, so the button says so.
    let thenRanks: Bool
    @ObservedObject var model: NightAddModel
    /// The night's id and how many fit are the server's rules (`NightAddPhotos.limit`).
    var room = NightAddPhotos.limit
    let onNext: () -> Void
    let onClose: () -> Void

    /// Looking has had its time: going on without them is open.
    @State private var waited = false
    /// The button's words changed a moment ago, so a tap meant for the old ones does nothing.
    @State private var settling = false
    @State private var picking = false
    @State private var asking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The longest it waits before you can go on.
    static let patience: TimeInterval = 2

    enum Shows: Equatable { case photos, looking, ask, none }

    static func shows(offered: Int, access: ImportAccess, hasLooked: Bool, hasMine: Bool?) -> Shows {
        if offered > 0 { return .photos }
        if access.canRead ? !hasLooked : hasMine == nil { return .looking }
        return access == .notAsked ? .ask : .none
    }

    private var shows: Shows {
        // With nothing to look through, it only waits to hear whether yours are on the night.
        Self.shows(offered: model.offered(room: room).count, access: model.access, hasLooked: model.hasLooked,
                   hasMine: waited ? false : model.hasMine)
    }

    var body: some View {
        let shows = shows
        let picked = model.picked(room: room).count
        ScreenWithActions {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                StepHeader(title: NightAddPhotos.sideTitle, sub: line(shows), onClose: onClose)
                switch shows {
                case .photos: grid
                case .looking: placeholder
                case .ask, .none: EmptyView()
                }
                if model.missed > 0 {
                    Text(PickedPhotoCopy.missed(model.missed))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, Theme.spaceLG)
            .animation(reduceMotion || MotionEnv.still ? nil : .easeOut(duration: 0.25), value: shows)
        } actions: {
            VStack(spacing: Theme.spaceXS) { actions(shows, picked: picked) }
        }
        .task {
            try? await Task.sleep(for: .seconds(Self.patience))
            waited = true
        }
        .onChange(of: picked == 0) { _, _ in settle() }
        .modifier(SidePhotosPicker(isPresented: $picking, room: room - model.chosen.count, model: model))
    }

    private func line(_ shows: Shows) -> String {
        switch shows {
        case .photos: return NightAddPhotos.sideFound
        case .looking: return NightAddPhotos.sideLooking
        case .ask: return NightAddPhotos.sideAsk
        case .none:
            switch model.access {
            case .allowed: return NightAddPhotos.sideNone
            case .limited: return NightAddPhotos.sideNoneOfSome
            case .denied, .notAsked: return NightAddPhotos.sideChoose
            }
        }
    }

    @ViewBuilder private func actions(_ shows: Shows, picked: Int) -> some View {
        if shows == .ask {
            PrimaryButton(title: NightAddPhotos.sideFind, disabled: asking || model.choosing, busy: asking) {
                asking = true
                Task {
                    await model.ask(for: post)
                    asking = false
                }
            }
            .accessibilityIdentifier("side.find")
            quiet(NightAddPhotos.sideThemselves, busy: model.choosing) { picking = true }
            quiet(NightAddPhotos.skip) { onNext() }
                .accessibilityIdentifier("side.skip")
        } else {
            PrimaryButton(title: NightAddPhotos.sideAction(picked, thenRanks: thenRanks),
                          disabled: settling || model.choosing || (shows == .looking && !waited)) { goOn(picked) }
                .accessibilityIdentifier("side.next")
            quiet(shows == .photos ? NightAddPhotos.sideMore : NightAddPhotos.choosePhotos, busy: model.choosing) { picking = true }
                .opacity(model.offered(room: room).count < room ? 1 : 0)
                .disabled(model.offered(room: room).count >= room)
        }
    }

    private func quiet(_ title: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                if busy { LineLoader().accessibilityHidden(true) }
                Text(title).fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.body).foregroundColor(Theme.text)
            .frame(maxWidth: .infinity)
            .minTapTarget()
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func goOn(_ picked: Int) {
        FaceliftHaptics.answer()
        if picked > 0, let nightId = post.nightId {
            // In the background: they go up while you rank.
            Task { await model.add(to: nightId, room: room) }
        }
        onNext()
    }

    private func settle() {
        settling = true
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            settling = false
        }
    }

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: Theme.spaceSM), count: 3) }

    private var grid: some View {
        let ids = model.offered(room: room)
        return LazyVGrid(columns: columns, spacing: Theme.spaceSM) {
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { NightAddThumb(id: id, number: i + 1, count: ids.count, model: model) }
            }
        }
    }

    /// Where they'll be. It holds still.
    private var placeholder: some View {
        LazyVGrid(columns: columns, spacing: Theme.spaceSM) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.border).opacity(0.5)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The photos first, then `content`, in one sheet. Straight to `content` when yours are on the night.
struct SidePhotosFirst<Content: View>: View {
    let post: FeedPost
    let onClose: () -> Void
    @ViewBuilder let content: Content
    @StateObject private var model: NightAddModel
    @State private var isDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(post: FeedPost, onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.post = post
        self.onClose = onClose
        self.content = content()
        _model = StateObject(wrappedValue: NightAddFinder.shared.start(post))
    }

    var body: some View {
        Group {
            if isDone || model.hasMine == true {
                content
            } else {
                SidePhotosPage(post: post, thenRanks: false, model: model, onNext: { isDone = true }, onClose: onClose)
                    .padding(AddFlowView.edgePadding)
                    .background(Theme.background.ignoresSafeArea())
            }
        }
        .transition(.opacity)
        .animation(reduceMotion || MotionEnv.still ? nil : .easeInOut(duration: 0.25), value: isDone)
    }
}

/// Your copy of a friend's night, to edit after your photos.
struct SideEdit: Identifiable {
    let copyId: String
    let post: FeedPost
    var id: String { copyId }
}

struct SideEditSheet: ViewModifier {
    @Binding var side: SideEdit?
    let model: AppModel
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        content.sheet(item: $side, onDismiss: onDismiss) { open in
            SidePhotosFirst(post: open.post, onClose: { side = nil }) {
                EditNightView(eveningId: open.copyId, model: model,
                              isPresented: Binding(get: { side != nil }, set: { if !$0 { side = nil } }))
            }
        }
    }
}

/// "I was there" with a night of your own that date: your photos, then the stops you were at go on it.
struct AddToMineSheet: ViewModifier {
    @Binding var night: FeedPost?
    let onDismiss: () -> Void
    /// The server can't add stops: it's ranked as a night of its own, once this sheet is gone.
    let onFallback: (FeedPost) -> Void

    func body(content: Content) -> some View {
        content.sheet(item: $night, onDismiss: onDismiss) { post in
            SidePhotosFirst(post: post, onClose: { night = nil }) {
                AddToMyNightView(model: AddToMyNightModel(sourceNightId: post.nightId ?? "",
                                                          ownerName: post.who == "someone" ? "" : post.who),
                                 onFallback: {
                                     // The photos have had their turn here.
                                     NightAddFinder.shared.answer(post.nightId)
                                     DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { onFallback(post) }
                                 },
                                 onAdded: { NotificationCenter.default.post(name: .overlapAddedToNight, object: nil) })
            }
        }
    }
}

/// Like the night page's picker, but what's picked joins the others on the page.
private struct SidePhotosPicker: ViewModifier {
    @Binding var isPresented: Bool
    let room: Int
    let model: NightAddModel
    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            // The library's own ids, so one that's on the page already isn't there twice. No permission.
            .photosPicker(isPresented: $isPresented, selection: $picked, maxSelectionCount: max(1, room),
                          matching: .images, photoLibrary: .shared())
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await model.choose(items) }
            }
    }
}

/// By "Add your side" on "Noah added you to a night": what there is to add, before the tap.
struct SidePhotosTeaser: View {
    let post: FeedPost
    @StateObject private var model: NightAddModel
    static let height: CGFloat = 52

    init(post: FeedPost, model: @autoclosure @escaping () -> NightAddModel) {
        self.post = post
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        let shows = model.access == .allowed && model.hasMine != true
        let line = NightAddPhotos.teaser(found: shows ? model.found.count : nil, hasMine: model.hasMine == true,
                                         ranked: YourSide.isRanked(copy: RankedCopies.copy(of: post.nightId ?? ""),
                                                                   in: MyNightsSnapshot.shared.db))
        HStack(spacing: Theme.spaceMD) {
            if shows, !model.found.isEmpty {
                HStack(spacing: Theme.spaceXS) {
                    ForEach(NightDraftRules.pickPhotos(model.found, max: 4), id: \.self) { id in
                        Theme.border
                            .overlay { if let image = model.thumbs[id] { Image(uiImage: image).resizable().scaledToFill() } }
                            .frame(width: 40, height: Self.height)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .task { await model.loadThumb(id) }
                    }
                }
                .accessibilityHidden(true)
            }
            if let line {
                Text(line).font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("side.teaser")
            }
        }
        // The thumbnails' room is kept from the start, so the button never moves as they come in.
        .frame(maxWidth: .infinity, minHeight: shows ? Self.height : nil, alignment: .leading)
    }
}

// MARK: - Screenshots

#if DEBUG
/// `side-photos-found`: six from the night. `-ask`: no access yet. `-none`: nothing found. Each `-dark` too.
struct SidePhotosShotScreen: View {
    let name: String
    static let screens: Set<String> = Set(["found", "ask", "none"].flatMap { ["side-photos-\($0)", "side-photos-\($0)-dark"] })

    var body: some View {
        SidePhotosPage(post: AddedNightShots.demo.rankPost, thenRanks: true, model: Self.model(name), onNext: {}, onClose: {})
            .padding(AddFlowView.edgePadding)
            .background(Theme.background.ignoresSafeArea())
    }

    private struct Library: ImportPhotoReading {
        let access: ImportAccess
        let count: Int
        func requestAccess() async -> ImportAccess { access }
        func photos(from start: Date, to end: Date) async -> [ImportPhoto] {
            (0..<count).map { ImportPhoto(id: "p\($0)", takenAt: start.addingTimeInterval(Double($0 + 1) * 1_800), latitude: 0, longitude: 0) }
        }
    }

    private struct Pictures: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? {
            let looks: [(UIColor, String)] = [(.systemOrange, "wineglass"), (.systemPurple, "music.note"), (.systemTeal, "fork.knife")]
            let look = looks[(Int(id.dropFirst()) ?? 0) % looks.count]
            return await MainActor.run { ScreenshotHarness.placeholderPhoto(look.0, look.1) }
        }
        func image(_ id: String) async -> UIImage? { await thumbnail(id) }
    }

    /// One a screen, started once: the page is drawn again as it fills in.
    private static var models: [String: NightAddModel] = [:]

    static func model(_ name: String) -> NightAddModel {
        if let model = models[name] { return model }
        let model = NightAddModel(library: Library(access: name.contains("-ask") ? .notAsked : .allowed, count: name.contains("-found") ? 6 : 0),
                                  images: Pictures(), visits: { [] }, fetchMine: { _, _ in (false, nil) })
        models[name] = model
        model.start(AddedNightShots.demo.rankPost)
        return model
    }
}
#endif
