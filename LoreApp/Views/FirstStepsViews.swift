import SwiftUI
import UIKit
import LoreCore

// The guide's card on the feed, and the unlit pieces: a night's outline on Feed and stars around you
// on People. Explore needs none: its neighborhoods light up as you log. When each shows is LoreCore's
// `FirstSteps`, through `FirstStepsStore`.

// MARK: - Shared pieces

/// A star with four points.
struct FirstStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: c.y), control: CGPoint(x: c.x + rect.width * 0.1, y: c.y - rect.height * 0.1))
        p.addQuadCurve(to: CGPoint(x: c.x, y: rect.maxY), control: CGPoint(x: c.x + rect.width * 0.1, y: c.y + rect.height * 0.1))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: c.y), control: CGPoint(x: c.x - rect.width * 0.1, y: c.y + rect.height * 0.1))
        p.addQuadCurve(to: CGPoint(x: c.x, y: rect.minY), control: CGPoint(x: c.x - rect.width * 0.1, y: c.y - rect.height * 0.1))
        p.closeSubpath()
        return p
    }
}

/// The unlit star: an outline.
private struct FirstStar: View {
    let size: CGFloat

    var body: some View {
        FirstStarShape().stroke(PermStyle.text2, lineWidth: 1.3)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The next thing to do, breathing softly. Reduce Motion holds it still at its brightest; the
/// others stay a little dimmer.
private struct Breathing: ViewModifier {
    let on: Bool
    @State private var up = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { on && !reduceMotion && !MotionEnv.still }

    func body(content: Content) -> some View {
        content
            .scaleEffect(up ? 1.05 : 1)
            .opacity(moves ? (up ? 1 : 0.6) : (on ? 1 : 0.6))
            .animation(moves ? .easeInOut(duration: 2.2).repeatForever(autoreverses: true) : .easeOut(duration: 0.3),
                       value: up)
            .onAppear { up = moves }
            .onChange(of: moves) { _, now in up = now }
    }
}

/// Plays a piece's glow once it's filled and on screen: the haptic, `lit` for a moment, then done.
private struct LightsUp: ViewModifier {
    let piece: FirstPiece
    @Binding var lit: Bool
    @ObservedObject private var store = FirstStepsStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(piece: FirstPiece, lit: Binding<Bool>) {
        self.piece = piece
        _lit = lit
    }

    func body(content: Content) -> some View {
        content.task(id: store.isLighting(piece)) {
            guard store.isLighting(piece) else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            FaceliftHaptics.play(piece == .person ? .faceLanded : .saved)
            withAnimation(Facelift.Motion.resolved(Facelift.Motion.bouncy, reduceMotion: reduceMotion)) { lit = true }
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                store.seen(piece)
                lit = false
            }
        }
    }
}

// MARK: - The feed

/// The feed's one spot for all of it: the guide's card, then the first night's outline.
struct FirstStepsFeed: View {
    /// No other card is asking for something (`FeedTopCard`).
    let showsGuide: Bool
    /// No friend's night to show yet. Theirs come before an outline of yours.
    let showsNight: Bool
    let suggested: [SBProfile]
    let following: Set<String>
    @ObservedObject private var store = FirstStepsStore.shared
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var faces: [SBProfile] {
        guard store.card?.question == .people, ContactSync.permissionStatus().canRead else { return [] }
        return Array(suggested.filter { !following.contains($0.id) }.prefix(5))
    }

    var body: some View {
        if showsGuide, let card = store.card {
            GuideCard(card: card, faces: faces, onAnswer: answer)
                .transition(.opacity)
        }
        if showsNight, store.isDrawn(.night) {
            // Add past nights has nothing to read with photos turned off.
            let photosOff = PhotoLibraryReader().access == .denied
            FirstNightSpot(lit: lit, title: store.nightTitle, breathes: store.breathing == .night,
                           detail: photosOff ? FirstStepsCopy.nightDetailWithoutPhotos : FirstStepsCopy.nightDetail) {
                FaceliftHaptics.play(.open)
                store.errand = photosOff ? .log(yesterdayNightDate()) : .pastNights
            }
            .modifier(LightsUp(piece: .night, lit: $lit))
            .transition(.opacity)
        }
    }

    private func answer(_ yes: Bool) {
        // The log's sun plays its own pair of taps as it opens.
        let opensLog = yes && store.card?.question?.nightToLog != nil
        if !opensLog { FaceliftHaptics.play(.chip) }
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { store.answer(yes) }
        let spoken = [store.card?.reply, store.card?.question.map(FirstStepsCopy.title)].compactMap { $0 }
        UIAccessibility.post(notification: .announcement, argument: spoken.joined(separator: " "))
    }
}

/// One question and its two answers. An answer changes the card in place.
struct GuideCard: View {
    let card: FirstStepsStore.Card
    var faces: [SBProfile] = []
    let onAnswer: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                if let reply = card.reply {
                    Text(reply)
                        .font(card.question == nil ? Facelift.Fonts.card(19, relativeTo: .title3)
                                                   : Facelift.Fonts.mono(12.5, relativeTo: .caption))
                        .foregroundColor(card.question == nil ? PermStyle.text : PermStyle.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let question = card.question {
                    Text(FirstStepsCopy.title(question))
                        .font(Facelift.Fonts.card(21, relativeTo: .title3)).foregroundColor(PermStyle.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let detail = FirstStepsCopy.detail(question) {
                        Text(detail).font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let question = card.question {
                if question == .people, let line = FirstStepsCopy.faces(faces.count) { faceRow(line) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { answers(question) }
                    VStack(alignment: .leading, spacing: 10) { answers(question) }
                }
            }
        }
        .id(String(describing: card))
        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                                         removal: .opacity))
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(PermStyle.glassline))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func faceRow(_ line: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: -8) {
                ForEach(faces, id: \.id) { person in
                    PeopleMatteFace(id: person.id, name: person.displayName ?? person.username,
                                    photo: person.avatarUrl, size: 44)
                }
            }
            .accessibilityHidden(true)
            Text(line).font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func answers(_ question: GuideQuestion) -> some View {
        pill(FirstStepsCopy.yes(question), leads: true)
        pill(FirstStepsCopy.no(question), leads: false)
    }

    private func pill(_ title: String, leads: Bool) -> some View {
        Button { onAnswer(leads) } label: {
            Text(title).font(.system(.subheadline, weight: .bold))
                .foregroundColor(leads ? PermStyle.ink : PermStyle.text)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(minWidth: 72, minHeight: 44)
                .background {
                    if leads { Capsule().fill(PermStyle.gradient) } else { Capsule().fill(PermStyle.fill) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PermPress(scale: 0.95))
        .accessibilityIdentifier(leads ? "guide.yes" : "guide.no")
    }
}

/// Where the first night's card will be: its outline, then the night itself for a moment.
struct FirstNightSpot: View {
    let lit: Bool
    let title: String
    let breathes: Bool
    var detail = FirstStepsCopy.nightDetail
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(lit ? AnyShapeStyle(PermStyle.gradient) : AnyShapeStyle(PermStyle.fill.opacity(0.45)))
                    if lit {
                        FirstStarShape().fill(PermStyle.ink).frame(width: 34, height: 34)
                    } else {
                        FirstStar(size: 34).modifier(Breathing(on: breathes))
                    }
                }
                .frame(height: 132)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(lit && !title.isEmpty ? title : FirstStepsCopy.nightTitle)
                        .font(Facelift.Fonts.card(18, relativeTo: .headline)).foregroundColor(PermStyle.text)
                    Text(lit ? FirstStepsCopy.nightLit : detail)
                        .font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text2)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(PermStyle.bg))
            .overlay {
                if lit {
                    shape.strokeBorder(PermStyle.gradient, lineWidth: 2)
                } else {
                    shape.strokeBorder(PermStyle.text2.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 5]))
                }
            }
            .shadow(color: PermStyle.g1.opacity(lit ? 0.55 : 0), radius: 20)
            .contentShape(shape)
        }
        .buttonStyle(PermPress(scale: 0.98))
        .disabled(lit)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("firstNight")
    }
}

// MARK: - People

/// Your People before any night together: you, with five stars around you. Someone you follow takes
/// one and it lights; a dim one adds someone. The button over them says the one thing to do next.
struct FirstPeopleSky: View {
    let owner: CircleOwner
    let people: [PeopleRow]
    var breathes: Bool? = nil
    let onOpen: (PeopleRow) -> Void
    let onLogNight: () -> Void
    /// Back from Find friends: load who's there now.
    let onReturn: () -> Void
    @ObservedObject private var store = FirstStepsStore.shared
    @State private var lit = false

    private var hasNight: Bool { store.record.lit.contains(.night) }

    var body: some View {
        let next = FirstStepsCopy.person(hasNight: hasNight, hasSomeone: !people.isEmpty)
        let finds = FirstStepsCopy.findsFriends(hasNight: hasNight, hasSomeone: !people.isEmpty)
        VStack(alignment: .leading, spacing: 0) {
            WebSectionHeading(title: PeopleListCopy.heading(isOwn: true, firstName: owner.firstName), top: 6)
            // Over the stars: under them, the button sat behind the nav bar on the first page anyone sees.
            Text(next.line)
                .font(Theme.body).foregroundColor(Facelift.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .padding(.horizontal, Theme.pageEdge).padding(.top, 4)
            PrimaryButton(title: next.action) {
                if finds { findFriends() } else { onLogNight() }
            }
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceMD)
            .accessibilityIdentifier("firstPerson")
            PeopleStarRing(owner: owner, people: people, lit: lit, breathes: breathes ?? (store.breathing == .person),
                           starIsSpoken: !finds, onOpen: onOpen, onStar: findFriends)
        }
        .modifier(LightsUp(piece: .person, lit: $lit))
        .onChange(of: store.sheet) { old, new in
            if old == .people, new == nil { onReturn() }
        }
    }

    private func findFriends() {
        FaceliftHaptics.play(.open)
        store.sheet = .people
    }
}

/// Someone with five places around them: a face, or an empty star. Yours before any night together,
/// on the People tab, with a star for each place still to fill.
struct PeopleStarRing: View {
    let owner: CircleOwner
    let people: [PeopleRow]
    /// The faces glow, just lit.
    var lit = false
    /// The next star breathes.
    var breathes = false
    /// VoiceOver reads the next star. Not when a button under the ring does the same.
    var starIsSpoken = false
    let onOpen: (PeopleRow) -> Void
    let onStar: () -> Void

    /// Degrees clockwise from three o'clock, and how far out: a loose ring that fits a 320 pt phone.
    private static let spots: [(angle: Double, radius: CGFloat)] = [(-96, 104), (-24, 118), (44, 112), (130, 116), (202, 112)]

    var body: some View {
        ZStack {
            PeopleMatteFace(id: owner.id, name: owner.firstName, initial: owner.initial, photo: owner.avatarURL, size: 58)
                .overlay(Circle().strokeBorder(PermStyle.gradient, lineWidth: 2.5).padding(-6))
                .accessibilityHidden(true)
            ForEach(Self.spots.indices, id: \.self) { i in
                spot(i).offset(Self.place(i))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 300)
        // The names keep to the ring; what's under it grows with the text.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private static func place(_ i: Int) -> CGSize {
        let a = spots[i].angle * .pi / 180
        return CGSize(width: CGFloat(cos(a)) * spots[i].radius, height: CGFloat(sin(a)) * spots[i].radius)
    }

    @ViewBuilder private func spot(_ i: Int) -> some View {
        if i < people.count {
            let row = people[i]
            Button { onOpen(row) } label: {
                PeopleMatteFace(id: row.userId ?? row.id, name: row.name, initial: row.initial, photo: row.avatarUrl, size: 46)
                    .overlay(Circle().strokeBorder(PermStyle.gradient, lineWidth: 2).padding(-4.5))
                    .shadow(color: PermStyle.g1.opacity(lit ? 0.95 : 0), radius: 14)
                    .scaleEffect(lit ? 1.1 : 1)
                    .overlay(alignment: .bottom) {
                        Text(row.firstName).font(.system(.caption, weight: .semibold))
                            .foregroundColor(Facelift.Colors.text)
                            .lineLimit(1).fixedSize()
                            .offset(y: 24)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(PermPress(scale: 0.95))
            .accessibilityLabel(row.name)
        } else {
            let next = i == people.count
            Button(action: onStar) {
                FirstStar(size: next ? 30 : 24)
                    .modifier(Breathing(on: next && breathes))
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .buttonStyle(PermPress(scale: 0.92))
            // "Find friends" in words.
            .accessibilityLabel(FirstStepsCopy.yes(.people))
            .accessibilityHidden(!next || !starIsSpoken)
        }
    }
}

#if DEBUG
// MARK: - Screenshots (`guide-…`, light and dark)

/// `guide-feed`: the first question over the unlit night. `guide-people`: after a no, with faces.
/// `guide-plan`: after another. `guide-lit`: the night filled in.
/// `guide-sky`: People with one star lit. `guide-sky-new`: nobody yet.
/// `guide-build`: last weekend's night, with the people picked at sign-up.
/// `guide-log`: "Out last night?" over a friend's night. `guide-log-first`: the same with no night yet.
struct FirstStepsShot: View {
    static let bases = ["guide-feed", "guide-nophotos", "guide-plan", "guide-people", "guide-lit", "guide-sky", "guide-sky-new",
                        "guide-log", "guide-log-first", "guide-build"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String

    private var base: String { name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name }

    private var isSky: Bool { base.hasPrefix("guide-sky") }

    private static let faces: [SBProfile] = PermissionStepsShot.people.compactMap { p in
        p.2.map { SBProfile(id: $0, username: p.1, phone: nil, displayName: p.0, bio: nil, avatarUrl: nil,
                            tasteTags: nil, inviteCode: nil, matchedHash: nil) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HeaderView(tab: isSky ? .profile : .feed, followRequests: 0)
            ScrollView {
                VStack(spacing: Theme.spaceMD) { page }
                    .padding(.horizontal, isSky ? 0 : Theme.pageEdge)
                    .padding(.top, Theme.spaceSM).padding(.bottom, 90)
            }
            TabBarView(tab: isSky ? .profile : .feed, onTab: { _ in }, onAdd: {})
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    @ViewBuilder private var page: some View {
        switch base {
        case "guide-feed":
            GuideCard(card: .init(question: .lastNight("2026-12-19"), reply: nil), onAnswer: { _ in })
            FirstNightSpot(lit: false, title: "", breathes: true, action: {})
        case "guide-nophotos":
            FirstNightSpot(lit: false, title: "", breathes: true, detail: FirstStepsCopy.nightDetailWithoutPhotos, action: {})
        case "guide-build":
            GuideCard(card: .init(question: .build(with: "Sam and Ava", nights: ["2026-12-18", "2026-12-19"]), reply: nil),
                      onAnswer: { _ in })
            FirstNightSpot(lit: false, title: "", breathes: true, action: {})
        case "guide-plan":
            GuideCard(card: .init(question: .plan(.weekend), reply: FirstStepsCopy.replyToNo(.people)),
                      onAnswer: { _ in })
            FirstNightSpot(lit: false, title: "", breathes: false, action: {})
        case "guide-people":
            GuideCard(card: .init(question: .people, reply: FirstStepsCopy.replyToNo(.lastNight(""))),
                      faces: Self.faces, onAnswer: { _ in })
            FirstNightSpot(lit: false, title: "", breathes: false, action: {})
        case "guide-log", "guide-log-first":
            LogNightCardView(card: base == "guide-log" ? .lastNight("2026-12-19") : .firstNight,
                             onLog: {}, onClose: {})
            FeedPostCard(post: .constant(WeekShots.satRecent[2]), showScore: true)
        case "guide-lit":
            FirstNightSpot(lit: true, title: "WV Holiday Bar Crawl", breathes: false, action: {})
        default:
            FirstPeopleSky(owner: CircleOwner(id: "0de00000-0000-4000-8000-0000000000a1", firstName: "Maya",
                                              initial: "M", avatarURL: nil),
                           people: base == "guide-sky-new" ? [] : [PeopleRow(id: "0de00000-0000-4000-8000-0000000000e3",
                                              userId: "0de00000-0000-4000-8000-0000000000e3", username: "sam.k",
                                              name: "Sam Park", kind: .lore, nightsTogether: 0)],
                           breathes: true, onOpen: { _ in }, onLogNight: {}, onReturn: {})
        }
    }
}
#endif
