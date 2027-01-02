import SwiftUI
import UniformTypeIdentifiers
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): making a crawl. The route on top, then the name,
// the day and start, the bars as a list that can be dragged into order (each with its time and the
// walk to the next), "Add a bar", who hosts, a sky, then "Send it". Everything it does is
// `CrawlMakerModel`; the rules are LoreCore's `CrawlDraft`.
//
// The day and the place search are a plan's own (`PlanStartSheet`, `PlanStopSearch`), called, not
// changed. At accessibility text sizes the map gives way to the list, as `PlanMakerView`'s sky does.

struct CrawlMakerView: View {
    @StateObject private var model: CrawlMakerModel
    /// "Hosted by" and "Partner bar" (`LaunchFlags.barCrawlHosts`).
    var showsHosts: Bool
    var sketch: Bool
    var onSaved: (CrawlPlan) -> Void
    let onClose: () -> Void

    enum Panel: Identifiable, Equatable {
        case start, search, host
        case stop(String)
        var id: String {
            switch self {
            case .start: return "start"
            case .search: return "search"
            case .host: return "host"
            case .stop(let id): return "stop-" + id
            }
        }
    }

    @State private var panel: Panel?
    /// Made: its text goes out, and this screen becomes the crawl's page.
    @State private var made: CrawlSnapshot?
    @State private var sharing: CrawlShareText?
    /// The row being dragged into a new place.
    @State private var dragging: String?
    @FocusState private var naming: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: @autoclosure @escaping () -> CrawlMakerModel, showsHosts: Bool = CrawlSwitch.isOn(.hosts),
         sketch: Bool = CrawlRouteMapView.drawsSketch, opening panel: Panel? = nil,
         onSaved: @escaping (CrawlPlan) -> Void = { _ in }, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model())
        self.showsHosts = showsHosts
        self.sketch = sketch
        self.onSaved = onSaved
        self.onClose = onClose
        _panel = State(initialValue: panel)
    }

    private var draft: CrawlDraft { model.draft }
    private var calendar: Calendar { model.calendar }

    var body: some View {
        ZStack {
            if let made {
                CrawlPageView(snapshot: made, center: model.center, onClose: onClose, sketch: sketch).transition(.opacity)
            } else {
                maker
            }
        }
        .sheet(item: $sharing) { ShareSheet(items: [$0.text]) }
    }

    private var maker: some View {
        // The status bar's height is read out here: inside a view that runs under it, it reads as none.
        GeometryReader { safe in
            let bar = safe.safeAreaInsets.top
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 0) {
                        if typeSize.isAccessibilitySize {
                            // The list below is the route; the sky is only somewhere for the close button to sit.
                            PlanBackdrop(look: draft.look).frame(height: bar + 72 + 34).clipped()
                                .environment(\.colorScheme, .dark)
                        } else {
                            // The pins stay below the close button, and above the card that comes up over the sky.
                            CrawlRouteMapView(stops: draft.crawlStops, legs: draft.legs, look: draft.look, sketch: sketch,
                                              margins: EdgeInsets(top: bar + 62, leading: 0, bottom: 34 + 10, trailing: 0),
                                              spoken: draft.route(), onStop: { panel = .stop($0) })
                                .frame(height: max(300, geo.size.height * 0.40) + 34)
                        }
                        form
                            .frame(minHeight: geo.size.height * 0.5, alignment: .top)
                            .padding(.top, -34)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(Facelift.Colors.card.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            Button(action: onClose) { PlanSkyButton(systemImage: "xmark") }
                .buttonStyle(WeekPressStyle(scale: 0.92))
                .accessibilityLabel(CrawlCopy.close)
                .accessibilityIdentifier("crawl.make.close")
                .padding(.leading, 16).padding(.top, 8)
        }
        .sheet(item: $panel) { which in panelView(which) }
        .task { await model.load() }
    }

    // MARK: The form

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(draft.usualName(calendar: calendar), text: Binding(get: { draft.name }, set: named), axis: .vertical)
                .font(WeekType.serif(34, .largeTitle))
                .foregroundColor(Facelift.Colors.text)
                .lineLimit(1...3)
                .focused($naming)
                .submitLabel(.done)
                .accessibilityLabel(CrawlCopy.nameLabel)
                .accessibilityIdentifier("crawl.name")
            WrapHStack(spacing: 9) {
                pill(PlanTime.day(draft.startsAt, calendar))
                pill(PlanTime.label(draft.startsAt, calendar))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Starts \(PlanTime.day(draft.startsAt, calendar)), \(PlanTime.label(draft.startsAt, calendar))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { panel = .start }
            .padding(.top, 14)

            route.padding(.top, 22)

            if showsHosts && model.showsHostPicker { host.padding(.top, 20) }

            kicker(CrawlCopy.theSky).padding(.top, 20).padding(.bottom, 9)
            looks

            if let line = model.line ?? model.standingProblem {
                Text(line).scaledFont(size: 14, weight: .semibold).foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                    .accessibilityIdentifier("crawl.problem")
            }
            WeekCTA(title: model.isSaving ? (model.isChanging ? CrawlCopy.saving : CrawlCopy.sending)
                    : model.isChanging ? CrawlCopy.save : CrawlCopy.send, action: send)
                .disabled(model.isSaving).opacity(model.isSaving ? 0.6 : 1)
                .accessibilityIdentifier("crawl.send")
                .padding(.top, 22)
        }
        .padding(.horizontal, 24).padding(.top, 26).padding(.bottom, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Facelift.Colors.card, in: UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous))
    }

    /// A line break in the name is Done.
    private func named(_ new: String) {
        guard new.contains(where: \.isNewline) else { return model.setName(new) }
        model.setName(new.filter { !$0.isNewline })
        naming = false
    }

    private func kicker(_ text: String) -> some View {
        Text(text).font(WeekType.mono(13)).foregroundColor(Facelift.Colors.textSecondary)
    }

    private func pill(_ text: String) -> some View {
        Button { panel = .start } label: {
            Text(text).scaledFont(size: 15.5).foregroundColor(Facelift.Colors.text)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .overlay(Capsule().strokeBorder(Facelift.Colors.textSecondary.opacity(0.5), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(WeekPressStyle(scale: 0.96))
    }

    // MARK: The bars

    private var route: some View {
        VStack(alignment: .leading, spacing: 0) {
            WeekType.row(typeSize, spacing: 8) {
                kicker(CrawlCopy.theRoute)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if model.isRouting {
                    kicker(CrawlCopy.findingWalk)
                } else if let distance = draft.distance {
                    kicker(distance)
                }
            }
            .padding(.bottom, 10)
            let lines = model.lines
            ForEach(lines) { line in
                CrawlStopRow(line: line, isTroubled: model.troubled.contains(line.id), onTap: { panel = .stop(line.id) })
                    .opacity(dragging == line.id ? 0.55 : 1)
                    // Hold a row and drag it to its new place. VoiceOver and Switch Control get the same as two actions.
                    .onDrag {
                        dragging = line.id
                        return NSItemProvider(object: line.id as NSString)
                    }
                    .onDrop(of: [UTType.text], delegate: CrawlStopDrop(id: line.id, dragging: $dragging) { moved, onto in
                        withAnimation(Facelift.Motion.resolved(Facelift.Motion.settle, reduceMotion: reduceMotion)) { model.move(moved, onto: onto) }
                    })
                    .accessibilityAction(named: CrawlCopy.moveUp) { model.moveUp(line.id) }
                    .accessibilityAction(named: CrawlCopy.moveDown) { model.moveDown(line.id) }
            }
            if draft.isFull {
                Text(CrawlCopy.routeFull).scaledFont(size: 13.5).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            } else {
                Button {
                    FaceliftHaptics.play(.open)
                    naming = false
                    panel = .search
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Facelift.Colors.textSecondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 4])))
                            .accessibilityHidden(true)
                        Text(CrawlCopy.addBar).scaledFont(size: 17, weight: .semibold)
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundColor(Facelift.Colors.text)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WeekPressStyle(scale: 0.98))
                .accessibilityIdentifier("crawl.addBar")
                .padding(.top, lines.isEmpty ? 0 : 4)
            }
            if let hint = model.hint {
                Text(hint).scaledFont(size: 13.5).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
        }
    }

    // MARK: Who hosts

    private var host: some View {
        VStack(alignment: .leading, spacing: 9) {
            kicker(CrawlCopy.hostKicker)
            Button {
                FaceliftHaptics.play(.open)
                naming = false
                panel = .host
            } label: {
                HStack(spacing: 10) {
                    Text(CrawlCopy.hosted(draft.host)).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Facelift.Colors.textSecondary).accessibilityHidden(true)
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
                .background(Facelift.Colors.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(WeekPressStyle(scale: 0.985))
            .accessibilityIdentifier("crawl.host")
        }
    }

    // MARK: The sky

    private var looks: some View {
        HStack(spacing: 11) {
            ForEach(PlanLook.allCases, id: \.self) { look in
                let picked = draft.look == look, shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                Button {
                    FaceliftHaptics.selection()
                    withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { model.setLook(look) }
                } label: {
                    LinearGradient(stops: look.stops.map { .init(color: faceliftRGB($0.hex), location: $0.at) },
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 52)
                        .clipShape(shape)
                        .overlay {
                            if picked {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .strokeBorder(Facelift.Gradients.pastel, lineWidth: 2.5).padding(-5)
                            }
                        }
                        .contentShape(shape)
                }
                .buttonStyle(WeekPressStyle(scale: 0.96))
                .accessibilityLabel("\(look.name) sky")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }

    // MARK: Its sheets

    @ViewBuilder private func panelView(_ which: Panel) -> some View {
        switch which {
        case .start:
            PlanStartSheet(startsAt: draft.startsAt, onPick: { model.start(at: $0) }, onDone: { panel = nil })
                .environment(\.timeZone, calendar.timeZone)
        case .search:
            PlanStopSearch(near: draft.stops.map { $0.place.inviteStop(at: $0.arrivesAt) }) { found in
                // Someone's place is refused with one line, which shows on the form once the search has closed.
                if model.add(found) { FaceliftHaptics.answer() } else { FaceliftHaptics.error() }
                panel = nil
            }
        case .host:
            CrawlHostPicker(choices: model.hostChoices, picked: draft.host, onPick: { picked in
                FaceliftHaptics.selection()
                model.pick(picked)
            }, onDone: { panel = nil })
        case .stop(let id):
            if let at = draft.stops.firstIndex(where: { $0.id == id }), let line = model.lines.first(where: { $0.id == id }) {
                let stop = draft.stops[at]
                CrawlStopSheet(line: line, arrivesAt: stop.arrivesAt, isFirst: at == 0, calendar: calendar,
                               partner: showsHosts ? CrawlStopSheet.Partner(stop: stop, venue: model.partnerVenue(at: id)) : nil,
                               onTime: { model.setArrival(id, to: $0) },
                               onPartner: { model.setPartner($0, at: id) },
                               onRemove: {
                                   FaceliftHaptics.answer(adds: false)
                                   model.remove(id)
                                   panel = nil
                               }, onDone: { panel = nil })
            }
        }
    }

    // MARK: Sending it

    private func send() {
        naming = false
        FaceliftHaptics.answer()
        Task { @MainActor in
            guard let saved = await model.save() else {
                if let line = model.line {
                    FaceliftHaptics.error()
                    UIAccessibility.post(notification: .announcement, argument: line)
                }
                return
            }
            onSaved(saved)
            if model.isChanging { onClose(); return }
            // A new one: this screen becomes its page, and its text goes out with the link.
            guard let snapshot = model.center.open(saved.id) else { onClose(); return }
            withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { made = snapshot }
            sharing = CrawlPageContent(snapshot, now: CrawlServices.now()).shareText.map(CrawlShareText.init)
        }
    }
}

/// The text that goes out with a crawl's link, for the share sheet.
struct CrawlShareText: Identifiable {
    let text: String
    var id: String { text }
}

/// Dragging one stop's row over another's puts it there.
struct CrawlStopDrop: DropDelegate {
    let id: String
    @Binding var dragging: String?
    let move: (_ moved: String, _ onto: String) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != id else { return }
        move(dragging, id)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
