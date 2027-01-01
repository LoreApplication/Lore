import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`): the People tab. The person whose profile it is in
// the middle, their people around them (from `circle`, which decides who may be shown), a line to
// each (thicker for more nights together) and thin lines between friends who go out together
// too. Tap a face for that person's profile, a line for the nights those two shared. Under the
// web the same people as a list, for VoiceOver and large text.

/// The person in the middle.
struct CircleOwner: Equatable {
    let id: String
    let firstName: String
    let initial: String
    let avatarURL: String?
}

/// Two people whose shared nights a tap on a line lists.
struct CirclePair: Identifiable, Equatable {
    let a: String
    let b: String
    /// "Ben and Maya", "You and Ben".
    let title: String
    /// Already loaded ("You and Ben"), so the sheet doesn't ask again.
    var nightIds: [String]? = nil
    var id: String { "\(a)|\(b)" }
}

struct CircleWebView: View {
    let circle: CirclePayload
    let loaded: Bool
    let isOwn: Bool
    let owner: CircleOwner
    /// The signed-in person: their face says "You".
    let myId: String?
    /// Your own photo and initial, for "You" in someone else's circle.
    var myAvatarURL: String? = nil
    var myInitial: String? = nil
    let onOpenMember: (CircleMember) -> Void
    let onOpenPair: (CirclePair) -> Void
    /// A tap on "You": your own Profile tab, on People.
    var onOpenOwnProfile: () -> Void = {}

    @State private var showsPrivateNote = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !loaded {
            ScreenLoading(screen: .people)
        } else if circle.isEmpty {
            if isOwn {
                emptyOwn
            }
            // Someone else's with nobody to show: no web and nothing said about it.
        } else {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                heading
                if !circle.members.isEmpty || circle.privateCount > 0 {
                    web
                }
                caption
                if showsPrivateNote {
                    Text(ProfileV2Copy.privateExplanation(circle.privateCount))
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                }
                memberList
            }
        }
    }

    // MARK: Pieces

    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                headingTitle
                Spacer(minLength: Theme.spaceSM)
                headingSub
            }
            VStack(alignment: .leading, spacing: 2) {
                headingTitle
                headingSub
            }
        }
    }

    private var headingTitle: some View {
        Text(ProfileV2Copy.circleHeading(isOwn: isOwn, firstName: owner.firstName))
            .font(Theme.title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var headingSub: some View {
        Text(ProfileV2Copy.circleSubheading(isOwn: isOwn))
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var emptyOwn: some View {
        VStack(spacing: Theme.spaceSM) {
            ScreenStateMark(screen: .people)
            Text(ProfileV2Copy.emptyOwnCircle)
                .font(Theme.body).foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spaceXL).padding(.horizontal, Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
    }

    /// "+2 private · Tap a face to see their circle".
    private var caption: some View {
        HStack(spacing: Theme.spaceXS) {
            if circle.privateCount > 0 {
                Text(ProfileV2Copy.privateBubble(circle.privateCount))
                Text("·").accessibilityHidden(true)
            }
            Text(ProfileV2Copy.tapHint)
        }
        .font(Theme.caption).foregroundColor(Theme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .center)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    // MARK: Web

    private var maxWeight: Int { circle.members.map(\.weight).max() ?? 0 }

    private func display(_ member: CircleMember) -> CircleMemberDisplay {
        CircleMemberDisplay(member: member, myId: myId, isOwnCircle: isOwn,
                            myAvatarURL: myAvatarURL, myInitial: myInitial)
    }

    private func tap(_ member: CircleMember) {
        switch display(member).tap {
        case .pushProfile: onOpenMember(member)
        case .showOwnProfile: onOpenOwnProfile()
        }
    }

    /// Every line: one from the middle to each member, and each friend-to-friend edge.
    private var lines: [(a: String, b: String)] {
        circle.members.map { (a: CircleLayout.centerId, b: $0.userId) } + circle.edges.map { (a: $0.a, b: $0.b) }
    }

    private var web: some View {
        GeometryReader { geo in
            let layout = CircleLayout.layout(
                members: circle.members.map { CircleLayoutInput(id: $0.userId, weight: $0.weight) },
                privateCount: circle.privateCount, width: Double(geo.size.width))
            ZStack(alignment: .topLeading) {
                // The lines, under everything. A tap near one lists those two's nights.
                linesLayer(layout)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        tapLines(at: location, layout: layout)
                    }
                    .accessibilityHidden(true)
                centerFace(layout.center)
                ForEach(layout.members, id: \.id) { placement in
                    if let member = circle.members.first(where: { $0.userId == placement.id }) {
                        face(member, placement)
                    }
                }
                if let bubble = layout.privateBubble {
                    privateBubble(bubble)
                }
            }
        }
        .frame(height: CircleLayout.preferredHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ProfileV2Copy.webSummary(isOwn: isOwn, firstName: owner.firstName,
                                                     memberNames: circle.members.map { display($0).label },
                                                     privateCount: circle.privateCount))
    }

    private func point(_ p: CirclePoint) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    private func linesLayer(_ layout: CircleLayoutResult) -> some View {
        let centre = point(layout.center.center)
        return ZStack {
            Color.clear
            ForEach(circle.edges, id: \.self) { edge in
                if let a = layout.placement(for: edge.a), let b = layout.placement(for: edge.b) {
                    Path { p in
                        p.move(to: point(a.center))
                        p.addLine(to: point(b.center))
                    }
                    .stroke(Theme.textSecondary.opacity(0.35),
                            style: StrokeStyle(lineWidth: CircleLayout.edgeWidth, lineCap: .round))
                }
            }
            ForEach(layout.members, id: \.id) { placement in
                let weight = circle.members.first(where: { $0.userId == placement.id })?.weight ?? 0
                Path { p in
                    p.move(to: centre)
                    p.addLine(to: point(placement.center))
                }
                .stroke(placement.rank == 0 ? Theme.accent : Theme.textSecondary.opacity(0.5),
                        style: StrokeStyle(lineWidth: CircleLayout.spokeWidth(weight: weight, maxWeight: maxWeight),
                                           lineCap: .round))
            }
            if let bubble = layout.privateBubble {
                Path { p in
                    p.move(to: centre)
                    p.addLine(to: point(bubble.center))
                }
                .stroke(Theme.textSecondary.opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
            }
        }
    }

    private func tapLines(at location: CGPoint, layout: CircleLayoutResult) {
        guard let hit = CircleLayout.lineHit(at: CirclePoint(x: Double(location.x), y: Double(location.y)),
                                             lines: lines, in: layout) else { return }
        onOpenPair(pair(hit.a, hit.b))
    }

    /// The pair for a line. A line from the middle is the profile's person and that member.
    private func pair(_ a: String, _ b: String) -> CirclePair {
        let first = a == CircleLayout.centerId ? owner.id : a
        return CirclePair(a: first, b: b, title: ProfileV2Copy.pairTitle(name(of: first), name(of: b)))
    }

    private func name(of id: String) -> String {
        if id.lowercased() == myId?.lowercased() { return "You" }
        if id.lowercased() == owner.id.lowercased() { return owner.firstName }
        return circle.members.first(where: { $0.userId.lowercased() == id.lowercased() })?.firstName ?? "Someone"
    }

    private func centerFace(_ placement: CircleNodePlacement) -> some View {
        AvatarView(url: owner.avatarURL, initial: owner.initial, size: CGFloat(placement.radius * 2),
                   bg: personFaceColor("u:" + owner.id.lowercased()))
            .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
            .position(point(placement.center))
            .accessibilityHidden(true)
    }

    private func face(_ member: CircleMember, _ placement: CircleNodePlacement) -> some View {
        let side = CGFloat(placement.radius * 2)
        let shown = display(member)
        return ZStack {
            Button { tap(member) } label: {
                AvatarView(url: shown.avatarURL, initial: shown.initial, size: side,
                           bg: personFaceColor("u:" + member.userId.lowercased()))
                    .overlay(Circle().stroke(shown.isMe ? Theme.accent : Color.clear, lineWidth: 1.5).padding(-3))
                    .frame(width: max(side, Theme.minTarget), height: max(side, Theme.minTarget))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(point(placement.center))
            .accessibilityLabel(shown.accessibilityLabel)
            .accessibilityHint(shown.isMe ? "Opens your profile" : "Opens their circle")
            // The names would crowd the faces at accessibility sizes; the list below has them.
            if !typeSize.isAccessibilitySize {
                Text(shown.label)
                    .font(Theme.caption.weight(shown.isMe ? .semibold : .medium))
                    .foregroundColor(shown.isMe ? Theme.accent : Theme.text)
                    .lineLimit(1)
                    .frame(width: CircleLayout.labelHalfWidth * 2)
                    .position(x: placement.center.x, y: placement.center.y + placement.radius + 9)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func privateBubble(_ placement: CircleNodePlacement) -> some View {
        let side = CGFloat(placement.radius * 2)
        return Button { withAnimation(Facelift.Motion.quick) { showsPrivateNote.toggle() } } label: {
            Text("+\(circle.privateCount)")
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: side, height: side)
                .overlay(Circle().strokeBorder(Theme.textSecondary.opacity(0.6),
                                               style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .frame(width: max(side, Theme.minTarget), height: max(side, Theme.minTarget))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .position(point(placement.center))
        .accessibilityLabel(circle.privateCount == 1 ? "1 private person" : "\(circle.privateCount) private people")
        .accessibilityHint("Says why they aren't shown")
    }

    // MARK: List

    /// The same people as rows: name, "7 nights together", "Mutual". What VoiceOver and large
    /// text use; a tap opens their profile, and an action lists your nights together.
    private var memberList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(circle.members) { member in
                CircleMemberRow(shown: display(member), member: member,
                                onOpen: { tap(member) },
                                onNights: { onOpenPair(pair(CircleLayout.centerId, member.userId)) })
                Rectangle().fill(Theme.border).frame(height: 1)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

/// One person under the web: name, "7 nights together", "Mutual" (never on your own circle,
/// never on you). A tap opens their profile, or your own Profile tab for "You"; an action lists
/// the nights together.
struct CircleMemberRow: View {
    let shown: CircleMemberDisplay
    let member: CircleMember
    let onOpen: () -> Void
    let onNights: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 36

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Theme.spaceMD) {
                AvatarView(url: shown.avatarURL, initial: shown.initial,
                           size: min(face, 64), bg: personFaceColor("u:" + member.userId.lowercased()))
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.name)
                        .font(Theme.body.weight(.semibold)).foregroundColor(shown.isMe ? Theme.accent : Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ProfileV2Copy.nightsTogether(member.nightsTogether))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if shown.showsMutual && typeSize.isAccessibilitySize { mutualTag }
                }
                Spacer(minLength: 0)
                if shown.showsMutual && !typeSize.isAccessibilitySize { mutualTag }
            }
            .padding(.vertical, Theme.spaceSM)
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.accessibilityLabel)
        .accessibilityHint(shown.isMe ? "Opens your profile" : "Opens their circle")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Nights together", onNights)
    }

    private var mutualTag: some View {
        Text("Mutual")
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            .padding(.horizontal, Theme.spaceSM).padding(.vertical, 2)
            .background(Theme.accentWash)
            .clipShape(Capsule())
            .fixedSize()
    }
}

// MARK: - Nights those two shared

/// "You and Ben" (and a tap on a line): the nights both people are on that you can see, newest
/// first (`PeopleNightsOrder`, whatever order they arrive in), so the first row is the night a
/// person's card calls the latest. A tap on one opens it.
struct CircleNightsSheet: View {
    let pair: CirclePair
    /// Screenshot screens: the rows, given up front.
    var fixture: [SBNightBrief]? = nil
    /// Over the list, as wide as the page (a friend's shared web and film strip). It is handed
    /// what opens a night from here.
    var top: ((@escaping (String) -> Void) -> AnyView)? = nil

    init(pair: CirclePair, fixture: [SBNightBrief]? = nil, fixturePosts: [FeedPost] = [],
         top: ((@escaping (String) -> Void) -> AnyView)? = nil) {
        self.pair = pair
        self.fixture = fixture
        self.top = top
        _posts = State(initialValue: fixturePosts)
    }

    private enum Phase: Equatable {
        case loading
        case loaded([SBNightBrief])
        case failed
    }

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var openNight: ProfileV2NightID?
    /// The nights in full, for their photos, places and scores. They come after the names.
    @State private var posts: [FeedPost]
    @Environment(\.nightScoresVisible) private var showScores

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let top { top({ openNight = ProfileV2NightID(value: $0) }) }
                    content
                        .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceLG)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .loaderFades(phase == .loading)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(pair.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.accent)
                }
            }
        }
        .task { if phase == .loading { await load() } }
        .onReceive(BlockList.shared.$ids.dropFirst()) { posts.removeFriendPhotos(addedBy: $0) }
        .fullScreenCover(item: $openNight) { item in
            FriendNightPage(nightId: item.value,
                            loaded: posts.first { ($0.nightId ?? $0.id).lowercased() == item.value.lowercased() })
                .swipeDownClosesNight()
        }
        .closesForRanking()
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ScreenLoading(screen: .nights)
        case .failed:
            VStack(spacing: Theme.spaceSM) {
                Text("Couldn't load these nights.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                TextLinkButton(title: "Try again") { Task { await load() } }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.spaceXL)
        case .loaded(let nights) where nights.isEmpty:
            Text("No nights to show here.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.spaceXL)
        case .loaded(let nights):
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                // The page over it, when there is one, says how many.
                if top == nil {
                    Text(PeopleSharedCopy.title(nights: nights.count))
                        .font(Facelift.Fonts.serifUpright(27, relativeTo: .title)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                SharedNightsWall(rows: rows(nights), routes: routes) { openNight = ProfileV2NightID(value: $0) }
            }
        }
    }

    /// Each night with its photo and score once they've loaded; its name and date until then.
    private func rows(_ nights: [SBNightBrief]) -> [FriendSharedNightRow] {
        let full = Dictionary(friendSharedNights(ids: nights.map(\.id), posts: posts, db: AppDatabase(), members: [],
                                                 showScores: showScores).rows.map { ($0.id.lowercased(), $0) },
                              uniquingKeysWith: { a, _ in a })
        return nights.map {
            full[$0.id.lowercased()] ?? FriendSharedNightRow(id: $0.id, title: $0.title, date: $0.date, coverURL: nil, score: nil)
        }
    }

    private var routes: [String: [String]] {
        Dictionary(posts.map { (($0.nightId ?? $0.id).lowercased(), $0.stops.map(\.name)) }, uniquingKeysWith: { a, _ in a })
    }

    private func load() async {
        if let fixture {
            phase = .loaded(PeopleNightsOrder.newestFirst(fixture, date: { $0.date }))
            return
        }
        phase = .loading
        do {
            let ids: [String]
            if let known = pair.nightIds {
                ids = known
            } else {
                ids = try await SupabaseAPI.shared.fetchNightsTogether(pair.a, pair.b)
            }
            let briefs = try await SupabaseAPI.shared.fetchNightBriefs(ids: ids)
            let nights = PeopleNightsOrder.newestFirst(briefs, date: { $0.date })
            phase = .loaded(nights)
            // A few at a time, the newest first, so the top of the page has its photos soonest.
            for start in stride(from: 0, to: nights.count, by: 12) {
                let ids = nights[start..<min(start + 12, nights.count)].map(\.id)
                guard let more = try? await SupabaseAPI.shared.fetchFeedNights(ids: ids) else { return }
                withAnimation(Facelift.Motion.quick) { posts += more.map { $0.toFeedPost() } }
            }
        } catch {
            if phase == .loading { phase = .failed }
        }
    }
}

/// Nights two people had, as pictures: the latest big across the top with where it went, then the rest
/// two by two at uneven heights. A night with no photo has its night sky.
struct SharedNightsWall: View {
    let rows: [FriendSharedNightRow]
    /// Each night's places, by lowercased id.
    var routes: [String: [String]] = [:]
    let onOpen: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let gap: CGFloat = 10

    var body: some View {
        VStack(spacing: Self.gap) {
            if typeSize.isAccessibilitySize {
                ForEach(rows) { tile($0, height: 340, big: true) }
            } else {
                if let first = rows.first { tile(first, height: 300, big: true) }
                let rest = Array(rows.dropFirst())
                if rest.count == 1 {
                    tile(rest[0], height: 190, big: false)
                } else if !rest.isEmpty {
                    HStack(alignment: .top, spacing: Self.gap) {
                        column(rest, side: 0)
                        column(rest, side: 1)
                    }
                }
            }
        }
    }

    /// Every other night, newest at the top, tall and short in turn; the other column starts short.
    private func column(_ rest: [FriendSharedNightRow], side: Int) -> some View {
        let mine = rest.enumerated().filter { $0.offset % 2 == side }.map(\.element)
        return LazyVStack(spacing: Self.gap) {
            ForEach(Array(mine.enumerated()), id: \.element.id) { i, row in
                tile(row, height: (i + side) % 2 == 0 ? 226 : 172, big: false)
            }
        }
    }

    private func tile(_ row: FriendSharedNightRow, height: CGFloat, big: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: big ? 26 : 20, style: .continuous)
        let places = (routes[row.id.lowercased()] ?? []).filter { !$0.isEmpty }
        return Button { FaceliftHaptics.play(.open); onOpen(row.id) } label: {
            Color.clear
                .frame(maxWidth: .infinity).frame(height: height)
                .overlay {
                    ZStack {
                        LNSkyArt(seed: row.title, category: nil, stopCount: places.count, showsIcon: row.coverURL == nil)
                        if let url = row.coverURL { ProfilePhoto(url: url) }
                    }
                }
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.3),
                                           .init(color: .clear, location: 0.42), .init(color: .black.opacity(0.82), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) { words(row, places: places, big: big) }
                .overlay(alignment: .topTrailing) {
                    if let score = row.score {
                        Text(score)
                            .font(Facelift.Fonts.serifUpright(big ? 24 : 17, relativeTo: .headline)).foregroundColor(.white)
                            .padding(.trailing, big ? 18 : 12).padding(.top, big ? 14 : 10)
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.pressResponse)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PeopleSharedCopy.tileLabel(title: row.title, date: row.date, score: row.score)
            + OwnNightVisibility.shared.spokenSuffix(row.id))
        .accessibilityHint("Opens the night")
        .accessibilityAddTraits(.isButton)
    }

    private func words(_ row: FriendSharedNightRow, places: [String], big: Bool) -> some View {
        VStack(alignment: .leading, spacing: big ? 6 : 3) {
            Text(row.title.isEmpty ? "A night out" : row.title)
                .font(Facelift.Fonts.serif(big ? 27 : 17, relativeTo: big ? .title : .headline))
                .foregroundColor(.white)
                .lineLimit(big ? 3 : 2)
            if big, !places.isEmpty {
                Text(places.prefix(3).joined(separator: " \u{2192} "))
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(.white.opacity(0.85))
                    .lineLimit(2)
            }
            if !row.date.isEmpty {
                OnlyMeDated(nightId: row.id, font: .caption2, color: .white) {
                    Text(PeopleWebCopy.shortDate(row.date) ?? formatShareCardDate(row.date))
                        .font(Facelift.Fonts.mono(11, relativeTo: .caption2)).foregroundColor(.white.opacity(0.7))
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(big ? 18 : 12)
    }
}

#if DEBUG
/// `nights-together`(-dark), for PR screenshots. Made up.
struct NightsTogetherShot: View {
    static let screens = ["nights-together", "nights-together-dark"]

    var body: some View {
        let posts = WeekShots.satRecent + WeekShots.publicPosts.values.map(\.0) + WeekShots.memories.values
        CircleNightsSheet(pair: CirclePair(a: "a", b: "b", title: "You and Sam"),
                          fixture: posts.map { SBNightBrief(id: $0.nightId ?? $0.id, userId: nil, title: $0.title, date: $0.nightDate ?? "") },
                          fixturePosts: posts)
    }
}
#endif
