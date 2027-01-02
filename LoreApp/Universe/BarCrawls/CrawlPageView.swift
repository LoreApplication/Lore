import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): a crawl's page, as whoever opens it sees it. It's
// drawn from a `CrawlSnapshot`, so it can only show what that viewer may see (`CrawlVisibility`),
// and every line on it is LoreCore's `CrawlPageContent`.
//
// The route on top, then the name, who hosts, when, the bars with their times and the walk between,
// and how far it is in all. Then the three mounts, which Parts 3, 4 and 5 fill in: joining
// (`CrawlRSVPMount`), the night itself (`CrawlLiveMount`) and the morning after (`CrawlRecapMount`).
// Whoever made it can change it, send it again, show a code and cancel it.
//
// Night in light mode too, like a night people can join (`PlanInviteView`).

struct CrawlPageView: View {
    @State var snapshot: CrawlSnapshot
    @ObservedObject var center: CrawlCenter
    /// Reads it again as it opens (Your crawls).
    var refreshes = false
    let onClose: () -> Void
    var now: () -> Date = { CrawlServices.now() }
    var me: () -> CrawlPerson? = { CrawlServices.me() }
    var sketch: Bool = CrawlRouteMapView.drawsSketch

    @State private var working = false
    @State private var problem: String?
    @State private var asksToCancel = false
    @State private var changing = false
    @State private var sheet: Sheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Sheet: Identifiable {
        case code, share(String)
        var id: String {
            switch self {
            case .code: return "code"
            case .share: return "share"
            }
        }
    }

    static let ground = PlanInviteView.ground

    private var plan: CrawlPlan { snapshot.plan }
    private var content: CrawlPageContent { CrawlPageContent(snapshot, now: now()) }
    private var isOpen: Bool { !plan.isCancelled && !plan.isOver(now: now()) }

    var body: some View {
        page(content)
            .background(Self.ground.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .overlay(alignment: .top) { bar }
            // The host's "Time to move", for two minutes or until it's tapped (Part 4). Nothing with its flag off.
            .overlay(alignment: .top) { CrawlLiveMount.overPage(snapshot, now: now) }
            .task { if refreshes { await reload() } }
            .sheet(item: $sheet) { which in
                switch which {
                case .code: if let link = plan.link { CrawlCodeSheet(title: plan.name, link: link) }
                case .share(let text): ShareSheet(items: [text])
                }
            }
            .fullScreenCover(isPresented: $changing) {
                CrawlMakerView(model: .change(snapshot, center: center), onSaved: { _ in Task { @MainActor in await reload() } },
                               onClose: { changing = false })
            }
            .confirmationDialog(CrawlCopy.cancelTitle, isPresented: $asksToCancel, titleVisibility: .visible) {
                Button(CrawlCopy.cancel, role: .destructive) { cancel() }
                Button(CrawlCopy.keep, role: .cancel) {}
            } message: {
                Text(CrawlCopy.cancelMessage)
            }
    }

    // MARK: The page

    private func page(_ content: CrawlPageContent) -> some View {
        // The status bar's height is read out here: inside a view that runs under it, it reads as none.
        GeometryReader { safe in
            let bar = safe.safeAreaInsets.top
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 0) {
                        Group {
                            if typeSize.isAccessibilitySize {
                                // At the biggest text sizes the list below is the route: the picture makes room
                                // for it, and is only the sky the two buttons sit on.
                                PlanBackdrop(look: plan.look).frame(height: bar + 96).clipped()
                                    .accessibilityHidden(true)
                            } else {
                                // The pins stay below the buttons, and above where the sky fades into the page.
                                CrawlRouteMapView(stops: plan.stops, legs: plan.legs, look: plan.look, sketch: sketch,
                                                  margins: EdgeInsets(top: bar + 66, leading: 0, bottom: Self.fade, trailing: 0),
                                                  spoken: content.route)
                                    .frame(height: max(340, geo.size.height * 0.45))
                            }
                        }
                        .overlay(alignment: .bottom) {
                            LinearGradient(colors: [Self.ground.opacity(0), Self.ground], startPoint: .top, endPoint: .bottom)
                                .frame(height: typeSize.isAccessibilitySize ? 40 : Self.fade)
                                .allowsHitTesting(false)
                        }
                        words(content)
                            .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 28)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    /// How much of the picture's foot fades into the page. No pin sits in it.
    private static let fade: CGFloat = 56

    private func words(_ content: CrawlPageContent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let host = content.hostLine {
                CrawlHostBadge(text: host)
            } else {
                Text(content.kicker).font(WeekType.mono(14)).foregroundColor(Color(red: 0.96, green: 0.87, blue: 0.89))
            }
            Text(content.title)
                .font(WeekType.serif(40, .largeTitle)).tracking(-0.8).foregroundColor(WeekDark.text)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            Text(content.when).font(WeekType.mono(16)).foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(content.whenSpoken)
                .padding(.top, 10)
            CrawlStopList(lines: content.stops, ink: WeekDark.text, soft: WeekDark.body)
                .padding(.top, 20)
            if let distance = content.distance {
                Text(distance).font(WeekType.mono(13.5)).foregroundColor(WeekDark.kicker)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            if let line = content.whosIn { whosIn(line).padding(.top, 16) }
            if let status = content.status { quiet(status).padding(.top, 16) }
            // Joining, the night itself and the morning after: each part's own, empty until it lands.
            VStack(alignment: .leading, spacing: 0) {
                // A change made there shows on the rest of the page too ("who's in", the menu).
                CrawlRSVPMount(snapshot: snapshot, center: center, now: now, me: me, onChange: { snapshot = $0 })
                CrawlLiveMount(snapshot: snapshot, center: center, now: now, me: me, onChange: { snapshot = $0 })
                CrawlRecapMount(snapshot: snapshot, center: center, now: now, me: me)
            }
            .padding(.top, 14)
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            if snapshot.isHost, isOpen, let text = content.shareText {
                WeekCTA(title: CrawlCopy.sendAgain) {
                    FaceliftHaptics.play(.open)
                    sheet = .share(text)
                }
                .disabled(working).opacity(working ? 0.7 : 1)
                .accessibilityIdentifier("crawl.sendAgain")
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Faces and first names, "and others" past three. Never a number.
    private func whosIn(_ line: String) -> some View {
        HStack(spacing: 13) {
            HStack(spacing: -11) {
                ForEach(Array(snapshot.people.prefix(4).enumerated()), id: \.element.id) { i, person in
                    MatteFace(id: person.id, name: person.name, photoURL: person.avatarURL.flatMap { URL(string: $0) }, size: 36, ring: false)
                        .background { Circle().fill(Self.ground).padding(-2) }
                        .zIndex(Double(4 - i))
                }
            }
            .accessibilityHidden(true)
            Text(line).scaledFont(size: 15.5).foregroundColor(WeekDark.text)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).scaledFont(size: 13.5).foregroundColor(WeekDark.kicker)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The top

    private var bar: some View {
        HStack {
            Button(action: onClose) { PlanSkyButton(systemImage: "xmark") }
                .buttonStyle(WeekPressStyle(scale: 0.92)).accessibilityLabel(CrawlCopy.close)
                .accessibilityIdentifier("crawl.close")
            Spacer()
            if snapshot.isHost || route != nil {
                Menu {
                    if snapshot.isHost && isOpen {
                        Button { changing = true } label: { Label(CrawlCopy.change, systemImage: "pencil") }
                        if plan.link != nil {
                            Button { sheet = .code } label: { Label(CrawlCopy.showCode, systemImage: "qrcode") }
                        }
                    }
                    if let route { Button { PlanMaps.open(route) } label: { Label(CrawlCopy.openInMaps, systemImage: "map") } }
                    if snapshot.isHost && !plan.isCancelled {
                        Button(role: .destructive) { asksToCancel = true } label: { Label(CrawlCopy.cancel, systemImage: "trash") }
                    }
                } label: { PlanSkyButton(systemImage: "ellipsis") }
                .accessibilityLabel(CrawlCopy.more)
                .accessibilityIdentifier("crawl.more")
            }
        }
        .padding(.horizontal, 16).padding(.top, 14)
    }

    /// Its stops for Apple Maps, when one has a spot.
    private var route: NightPlan? {
        let places = plan.stops.filter { $0.place.coordinate != nil }
            .map { WeekPlace(name: $0.place.name, area: $0.place.area, latitude: $0.place.latitude, longitude: $0.place.longitude) }
        return places.first.map { NightPlan(start: $0, next: Array(places.dropFirst())) }
    }

    // MARK: Changes

    @MainActor private func reload() async {
        guard let fresh = await center.reread(snapshot.id) else { return }
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { snapshot = fresh }
    }

    private func cancel() {
        guard !working, let me = me() else { return }
        working = true
        problem = nil
        Task { @MainActor in
            defer { working = false }
            do {
                try await center.cancel(snapshot.id, by: me.id)
                onClose()
            } catch {
                FaceliftHaptics.error()
                problem = CrawlCopy.cancelFailed
                UIAccessibility.post(notification: .announcement, argument: CrawlCopy.cancelFailed)
            }
        }
    }
}

// MARK: - The bars, in order

/// The route as a list: each bar's number (the one on its pin), its name and mark, when, and the
/// walk on to the next. Used by the page and by the maker, which makes each row a button.
struct CrawlStopList: View {
    let lines: [CrawlPageContent.StopLine]
    var ink: Color = Facelift.Colors.text
    var soft: Color = Facelift.Colors.textSecondary
    /// The stops something's wrong with (the maker's): their time is drawn in the ink, bold.
    var troubled: Set<String> = []
    var onStop: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                CrawlStopRow(line: line, ink: ink, soft: soft, isTroubled: troubled.contains(line.id), onTap: onStop.map { tap in { tap(line.id) } })
            }
        }
    }
}

struct CrawlStopRow: View {
    let line: CrawlPageContent.StopLine
    var ink: Color = Facelift.Colors.text
    var soft: Color = Facelift.Colors.textSecondary
    var isTroubled = false
    var onTap: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let onTap {
                Button(action: onTap) { row }
                    .buttonStyle(WeekPressStyle(scale: 0.99))
                    .accessibilityHint(CrawlCopy.stopHint)
            } else {
                row
            }
            if let walk = line.walk {
                HStack(spacing: 8) {
                    Image(systemName: "figure.walk").font(.system(size: 12, weight: .semibold)).frame(width: 30)
                    Text(walk).font(WeekType.mono(12.5)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(soft)
                .padding(.vertical, 5)
                // The row before it says the walk to VoiceOver.
                .accessibilityHidden(true)
            }
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            CrawlPinView(number: line.number)
            VStack(alignment: .leading, spacing: 3) {
                WeekType.row(typeSize, spacing: 8) {
                    Text(line.name).scaledFont(size: 17, weight: .semibold).foregroundColor(ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let mark = line.mark { CrawlStopMark(text: mark) }
                }
                Text(line.time).font(WeekType.mono(13.5, medium: isTroubled)).foregroundColor(isTroubled ? ink : soft)
            }
            .padding(.top, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
    }
}

// MARK: - The code

/// The crawl's link as a code, to hold up at the first bar. It's the same link, drawn on the phone.
struct CrawlCodeSheet: View {
    let title: String
    let link: CrawlLink

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(title).font(WeekType.serif(28, .title)).foregroundColor(Facelift.Colors.text)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let code = PlanCodeSheet.code(link.urlString) {
                    Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
                        .frame(width: 230, height: 230).padding(18)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .accessibilityLabel(CrawlCopy.codeTitle)
                }
                Text(CrawlCopy.codeTitle).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                Text(CrawlCopy.codeLine).scaledFont(size: 14).foregroundColor(Facelift.Colors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24).padding(.top, 32).padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(Facelift.Colors.background)
    }
}
