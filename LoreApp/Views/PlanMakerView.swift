import SwiftUI
import LoreCore

// Making a night people can join: a name, when it starts, up to six stops and a sky, then the link.
// "Plan a night" on Explore opens it empty; "Try this night" and Explore's own plans open it with
// their stops in. The rules are LoreCore's `PlanDraft`.

/// "Plan a night", the last row of Your plans on Explore.
struct PlanMakeRow: View {
    @State private var making = false

    var body: some View {
        Button {
            FaceliftHaptics.play(.open)
            making = true
        } label: {
            HStack(spacing: 12) {
                PlanBackdrop(look: .midnight, stars: 14)
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundColor(.white))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .environment(\.colorScheme, .dark)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(PlanInviteCopy.make).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                    Text(PlanInviteCopy.makeLine).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .weekCard(26)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.make")
        .fullScreenCover(isPresented: $making) {
            PlanMakerView(draft: PlanDraft(startsAt: PlanDraft.usualStart(now: Date(), calendar: .current)),
                          onClose: { making = false })
        }
    }
}

struct PlanMakerView: View {
    @State var draft: PlanDraft
    /// Set when it's one of yours being changed.
    var changing: String?
    var onChanged: (PlanInvite) -> Void = { _ in }
    let onClose: () -> Void

    private enum Panel: Identifiable {
        case start, search, stop(String)
        var id: String {
            switch self {
            case .start: return "start"
            case .search: return "search"
            case .stop(let id): return id
            }
        }
    }

    @State private var panel: Panel?
    @State private var working = false
    @State private var problem: String?
    /// Made: its text goes out, and this screen becomes your invite.
    @State private var made: PlanInvite?
    @State private var sharing: IdentifiableStr?
    @FocusState private var naming: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack {
            if let made {
                PlanInviteView(invite: made, token: made.token, onClose: onClose).transition(.opacity)
            } else {
                maker
            }
        }
        .sheet(item: $sharing) { ShareSheet(items: [$0.value]) }
    }

    private var maker: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    PlanSkyView(look: draft.look, stops: draft.stops.map(\.place),
                                onStop: { panel = .stop(draft.stops[$0].id) }, onAdd: { panel = .search })
                        .frame(height: max(340, geo.size.height * 0.50) + 34)
                    form
                        .frame(minHeight: geo.size.height * 0.50, alignment: .top)
                        .padding(.top, -34)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Facelift.Colors.card.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .topLeading) {
            Button(action: onClose) { PlanSkyButton(systemImage: "xmark") }
                .buttonStyle(WeekPressStyle(scale: 0.92))
                .accessibilityLabel("Close")
                .padding(.leading, 16).padding(.top, 8)
        }
        .sheet(item: $panel) { which in panelView(which) }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(draft.usualName(calendar: .current), text: $draft.name, axis: .vertical)
                .font(WeekType.serif(34, .largeTitle))
                .foregroundColor(Facelift.Colors.text)
                .lineLimit(1...3)
                .focused($naming)
                .submitLabel(.done)
                .onChange(of: draft.name) { _, new in
                    // A line break is Done.
                    guard new.contains(where: \.isNewline) else { return }
                    draft.name = new.filter { !$0.isNewline }
                    naming = false
                }
                .accessibilityLabel("Name")
                .accessibilityIdentifier("plan.name")
            WrapHStack(spacing: 9) {
                pill(PlanTime.day(draft.startsAt, .current))
                pill(PlanTime.label(draft.startsAt, .current))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Starts \(PlanTime.day(draft.startsAt, .current)), \(PlanTime.label(draft.startsAt, .current))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { panel = .start }
            .padding(.top, 14)
            if typeSize.isAccessibilitySize {
                PlanStopList(stops: draft.stops.map(\.place), onStop: { panel = .stop(draft.stops[$0].id) }).padding(.top, 14)
            }
            Text(PlanInviteCopy.theSky).font(WeekType.mono(13)).foregroundColor(Facelift.Colors.textSecondary)
                .padding(.top, 20).padding(.bottom, 9)
            looks
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            }
            WeekCTA(title: working ? PlanInviteCopy.sending : changing == nil ? PlanInviteCopy.send : PlanInviteCopy.save, action: send)
                .disabled(working).opacity(working ? 0.6 : 1)
                .accessibilityIdentifier("plan.send")
                .padding(.top, 22)
        }
        .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Facelift.Colors.card, in: UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous))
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

    private var looks: some View {
        HStack(spacing: 11) {
            ForEach(PlanLook.allCases, id: \.self) { look in
                let picked = draft.look == look, shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                Button {
                    FaceliftHaptics.selection()
                    withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { draft.look = look }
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

    @ViewBuilder private func panelView(_ which: Panel) -> some View {
        switch which {
        case .start:
            PlanStartSheet(startsAt: draft.startsAt, onPick: { draft.start(at: $0) }, onDone: { panel = nil })
        case .search:
            PlanStopSearch(near: draft.stops.map(\.place)) { place in
                FaceliftHaptics.answer()
                draft.add(place)
                panel = nil
            }
        case .stop(let id):
            if let stop = draft.stops.first(where: { $0.id == id }) {
                PlanStopTimeSheet(stop: stop, onTime: { draft.setTime(id, to: $0, calendar: .current) }, onRemove: {
                    FaceliftHaptics.answer(adds: false)
                    draft.remove(id)
                    panel = nil
                }, onDone: { panel = nil })
            }
        }
    }

    private func send() {
        naming = false
        problem = nil
        working = true
        FaceliftHaptics.answer()
        let draft = self.draft
        Task { @MainActor in
            defer { working = false }
            do {
                let saved = try await WeekPlans.shared.save(draft, planId: changing)
                if changing != nil { onChanged(saved); onClose(); return }
                withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { made = saved }
                sharing = saved.shareText(calendar: .current).map { IdentifiableStr(value: $0) }
            } catch {
                let line = (error as? PlanProblem)?.line ?? PlanInviteCopy.sendFailed
                FaceliftHaptics.error()
                problem = line
                UIAccessibility.post(notification: .announcement, argument: line)
            }
        }
    }
}

// MARK: - Its sheets

/// The day and the time the night starts.
struct PlanStartSheet: View {
    @State var startsAt: Date
    let onPick: (Date) -> Void
    let onDone: () -> Void

    private var range: ClosedRange<Date> {
        let now = Date()
        return now...now.addingTimeInterval(Double(PlanDraft.daysAhead) * 86_400)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LNSheetHeader(kicker: "the night", title: PlanInviteCopy.theNight)
                DatePicker("Starts", selection: $startsAt, in: range, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical).labelsHidden()
                    .onChange(of: startsAt) { _, new in onPick(new) }
                LNButton(title: "Done", disabled: false, glow: false, action: onDone)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}

/// One stop: when, and taking it off.
struct PlanStopTimeSheet: View {
    let stop: PlanDraft.Stop
    let onTime: (Date) -> Void
    let onRemove: () -> Void
    let onDone: () -> Void
    @State private var time: Date?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LNSheetHeader(kicker: "be there at", title: stop.place.name)
                DatePicker("Time", selection: Binding(get: { time ?? stop.at }, set: { time = $0; onTime($0) }),
                           displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden()
                    .frame(maxWidth: .infinity)
                WeekType.row(typeSize, spacing: 10) {
                    WeekPill(title: PlanInviteCopy.takeOffStop, height: 54, horizontal: 20, action: onRemove)
                    LNButton(title: "Done", disabled: false, glow: false, action: onDone)
                }
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}

/// The log's own place search, for a plan's next stop.
struct PlanStopSearch: View {
    let near: [InviteStop]
    let onFound: (InviteStop) -> Void
    @State private var found: [StopDraft] = []

    private var city: PlaceSearchCity? {
        PlaceSearchCity.ofNight(near.map { StopSearchMapModel.Spot(name: $0.name, area: $0.area, latitude: $0.latitude, longitude: $0.longitude) },
                                replacing: nil)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: "add a stop", title: near.isEmpty ? "Where first?" : "Where next?")
                StopSearchField(stops: $found, city: city, wantsFocus: true)
                if let looking = found.first, looking.pending {
                    Text("Finding \(looking.name)…").scaledFont(size: 14).foregroundColor(LN.text2).padding(.top, 12)
                }
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        // Its place on the map can still be on its way: the plan gets it whole.
        .onChange(of: found.first.map { !$0.pending } ?? false) { _, ready in
            if ready, let stop = found.first { onFound(InviteStop(stop)) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }
}

extension InviteStop {
    init(_ stop: StopDraft) {
        self.init(name: stop.name, area: stop.area, latitude: stop.latitude, longitude: stop.longitude,
                  category: stop.category, isPrivate: PrivatePlace.isPrivate(subtype: stop.subtype))
    }
}

// MARK: - The morning after

extension FlowState {
    /// Your plan as last night's log: its name and stops, there to change. Lore filled them in, so they
    /// go with the night's date like anything else it fills in (`LogDateChange`). Who was in is
    /// on "Who was there?", the ones you follow picked (`PlanJoinPreselection`), and nobody is on the night until you save it.
    mutating func fill(from plan: SentPlan, calendar: Calendar = .current) {
        title = plan.title
        filled = LogNightFill(night: date, title: plan.title)
        let start = plan.startsAt.map(Self.minutes(calendar)) ?? 20 * 60
        stops = plan.places.enumerated().map { i, place in
            var stop = StopDraft(tmpId: IDGen.next(), name: place.name, category: place.category,
                                 subtype: place.isPrivate ? PrivatePlace.subtype : nil, area: place.area, pending: false,
                                 timeMinutes: place.at.map(Self.minutes(calendar)) ?? steppedTime(start, by: i * 75),
                                 latitude: place.latitude, longitude: place.longitude)
            stop.fill = LogStopFill(night: date)
            return stop
        }
    }

    private static func minutes(_ calendar: Calendar) -> (Date) -> Int {
        { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }
    }
}
