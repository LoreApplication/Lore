import SwiftUI
import LoreCore

// Overlapping nights' screens (behind `FeatureFlags.overlappingNights`, off): who was at each stop
// while logging, "+ Add to my night" on a friend's night (and a private place), the shared section
// of your night page and the morning "You too?" cards. The night map and the group share card are
// in NightMapView.swift. A normal night looks exactly like today: these only show for nights with
// other people on them, and only with the flag on.

// MARK: - Colours and faces

/// Each person's colour: their face, their chip and their line on the night map. You are rose;
/// then green, blue, ochre and plum (the mockups' nightmap.py). Lighter in dark mode and on the
/// dark share card, so the lines keep their contrast.
enum OverlapPalette {
    static let pairs: [(light: String, dark: String)] = [
        ("C23B56", "F2A8B4"), ("3E6B5C", "8FD3B0"), ("2E5E8C", "8EB6E8"),
        ("A0742A", "E8C88A"), ("7A4A6A", "D3A6C6"),
    ]

    /// The line colour on the app's own page (follows light and dark).
    static func line(_ index: Int) -> Color {
        let pair = pairs[abs(index) % pairs.count]
        return Color(uiColor: UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? pair.dark : pair.light))
        })
    }

    /// A face's fill: the deeper colour, with light initials on it, in both modes.
    static func face(_ index: Int) -> Color { Color(hex: pairs[abs(index) % pairs.count].light) }

    /// The line colour on the dark share card.
    static func cardLine(_ index: Int) -> Color { Color(hex: pairs[abs(index) % pairs.count].dark) }

    /// Initials on a face.
    static let onFace = Color(hex: "FFF8F6")
}

/// A round face: the photo when there is one, else initials on the person's colour.
struct OverlapFace: View {
    let initials: String
    var avatarUrl: String? = nil
    let colorIndex: Int
    var size: CGFloat = 28
    /// Off: a grey face (not at this stop).
    var dimmed = false

    var body: some View {
        Group {
            if !dimmed, let url = avatarUrl, URL(string: url) != nil {
                AvatarView(url: url, initial: initials, size: size, bg: OverlapPalette.face(colorIndex))
            } else {
                ZStack {
                    Circle().fill(dimmed ? Theme.border : OverlapPalette.face(colorIndex))
                    Text(initials)
                        .font(.system(size: size * 0.42, weight: .semibold, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundColor(dimmed ? Theme.textSecondary : OverlapPalette.onFace)
                }
                .frame(width: size, height: size)
            }
        }
        .overlay(Circle().stroke(Theme.background, lineWidth: dimmed ? 0 : 1.5))
        .accessibilityHidden(true)
    }
}

/// Overlapping faces, as on the night page: "R S B M".
struct OverlapFaceStack: View {
    let people: [SharedNightPerson]
    let display: SharedNightDisplay
    var size: CGFloat = 28

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(people) { p in
                OverlapFace(initials: overlapInitials(p), avatarUrl: p.avatarUrl,
                            colorIndex: display.people.firstIndex(of: p) ?? 0, size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// "R" for you (your own initial), "S" for Sam.
func overlapInitials(_ p: SharedNightPerson) -> String {
    let name = p.name.trimmingCharacters(in: .whitespaces)
    if p.isMe && (name.isEmpty || name == "You") { return "Y" }
    return String(name.prefix(1)).uppercased()
}

// MARK: - Logging: "Not everyone at every stop?"

/// A stop of the night being logged, for the per-stop rows.
struct StopPeopleDraft: Identifiable, Equatable {
    /// The stop's place in the night as saved (its `sort_order`).
    let id: Int
    let name: String
    let timeMinutes: Int?
}

extension StopPeopleDraft {
    /// The flow's stops in night order (their saved order is the flow's).
    static func from(_ stops: [StopDraft]) -> [StopPeopleDraft] {
        let drafts = stops.enumerated().map { i, s in
            StopPeopleDraft(id: i, name: s.name, timeMinutes: s.timeMinutes)
        }
        return drafts.sorted { a, b in
            let ka = nightTimelineKey(a.timeMinutes ?? 20 * 60), kb = nightTimelineKey(b.timeMinutes ?? 20 * 60)
            return ka == kb ? a.id < b.id : ka < kb
        }
    }
}

/// One quiet link under "Who was there?". Opened, each stop shows the night's faces; a tap
/// toggles one person at that stop, and the chips ("Ben left", "Maya joined") apply to that stop
/// and every later one.
struct StopPeopleSection: View {
    let stops: [StopPeopleDraft]
    let icons: [WhoIcon]
    @Binding var plan: StopPeoplePlan
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Not everyone at every stop?")
                        .font(Theme.body).fontWeight(.semibold)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(Theme.caption)
                        .accessibilityHidden(true)
                }
                .foregroundColor(Theme.accent)
                .minTapTarget(alignment: .leading)
            }
            .accessibilityLabel("Not everyone at every stop?")
            .accessibilityValue(expanded ? "Open" : "Closed")
            .accessibilityHint(expanded ? "Hides the stops" : "Shows each stop, to change who was there")

            if expanded && !icons.isEmpty {
                Text("Each stop starts with the people from the stop before. Tap a face to change one stop.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                    Divider()
                    StopPeopleRow(stop: stop, index: index, icons: icons, plan: $plan)
                }
            } else if expanded {
                Text("Add someone above first.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
    }
}

/// One stop: its time and name, the faces, then the chips.
private struct StopPeopleRow: View {
    let stop: StopPeopleDraft
    /// The stop's place in `plan`.
    let index: Int
    let icons: [WhoIcon]
    @Binding var plan: StopPeoplePlan

    /// Faces are 36pt with a 44pt tap area.
    static let faceSize: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: Theme.spaceMD) {
                    title
                    Spacer(minLength: Theme.spaceSM)
                    HStack(spacing: 0) { faceButtons }
                }
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    title
                    WrapHStack(spacing: 0) { faceButtons }
                }
            }
            chips
        }
        .padding(.vertical, Theme.spaceXS)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let t = stop.timeMinutes {
                Text(sharedNightClock(t)).font(Theme.caption).foregroundColor(Theme.accent)
            }
            Text(stop.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var faceButtons: some View {
        ForEach(Array(icons.enumerated()), id: \.element.id) { i, icon in
            faceButton(icon, colorIndex: i + 1)
        }
    }

    private func faceButton(_ icon: WhoIcon, colorIndex: Int) -> some View {
        let here = plan.isThere(icon.id, at: index)
        return Button {
            plan.toggle(icon.id, at: index)
        } label: {
            OverlapFace(initials: icon.initials, colorIndex: colorIndex, size: Self.faceSize, dimmed: !here)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.shortName)
        .accessibilityValue(here ? "At \(stop.name)" : "Not at \(stop.name)")
        .accessibilityHint("Changes whether \(icon.shortName) was at \(stop.name)")
        .accessibilityAddTraits(here ? .isSelected : [])
    }

    @ViewBuilder private var chips: some View {
        let actions = plan.quickActions(at: index)
        if !actions.isEmpty {
            WrapHStack(spacing: Theme.spaceSM) {
                ForEach(actions, id: \.self) { action in chip(action) }
            }
        }
    }

    private func chip(_ action: StopPeopleQuickAction) -> some View {
        let names = action.people.map { key in icons.first { $0.id == key }?.shortName ?? "" }
        let label = action.title(names: names)
        return Button {
            plan.apply(action, at: index)
        } label: {
            HStack(spacing: 4) {
                if action.isOn {
                    Image(systemName: "checkmark").font(Theme.caption).accessibilityHidden(true)
                }
                Text(label).font(Theme.caption).fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(action.isOn ? Theme.onAccent : Theme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(action.isOn ? Theme.accent : Theme.surface))
            .overlay(Capsule().stroke(action.isOn ? Color.clear : Theme.border, lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), from \(stop.name) on")
        .accessibilityAddTraits(action.isOn ? .isSelected : [])
    }
}

// MARK: - A friend's night: "+ Add to my night"

/// A friend's night you were tagged on, from its feed card. Each stop you were at has
/// "+ Add to my night", and one big button adds them all. Stops you weren't at have no button.
/// A private place (a house party) opens its own sheet.
struct AddToMyNightView: View {
    @StateObject private var model: AddToMyNightModel
    /// The server can't add stops yet: Rank it too takes over (the whole night).
    var onFallback: () -> Void = {}
    /// Something was added: your nights should reload.
    var onAdded: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var privateStop: SharedNightStop?

    init(model: AddToMyNightModel, openPrivateStop: SharedNightStop? = nil,
         onFallback: @escaping () -> Void = {}, onAdded: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: model)
        _privateStop = State(initialValue: openPrivateStop)
        self.onFallback = onFallback
        self.onAdded = onAdded
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    if let display = model.display {
                        content(display)
                    } else if let error = model.error {
                        Text(error).font(Theme.body).foregroundColor(Theme.textSecondary)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(model.ownerName.isEmpty ? "Night" : "\(model.ownerName)'s night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.textSecondary)
                }
            }
            .safeAreaInset(edge: .bottom) { toast }
        }
        .task { await model.load() }
        .onChange(of: model.fallbackToRankItToo) { _, on in
            if on { dismiss(); onFallback() }
        }
        .onChange(of: model.message) { _, message in
            if message != nil { onAdded() }
        }
        .sheet(item: $privateStop) { stop in
            if let display = model.display {
                PrivatePlaceSheet(stop: stop, display: display, model: model)
            }
        }
    }

    @ViewBuilder private func content(_ d: SharedNightDisplay) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(formatDateLabel(d.date).uppercased())
                .font(Theme.caption).fontWeight(.bold).tracking(1.2).foregroundColor(Theme.accent)
            Text(d.title).font(Theme.display).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        HStack(spacing: Theme.spaceMD) {
            OverlapFaceStack(people: Array(d.people.prefix(5)), display: d)
            Text(sharedNightNameList(d.people.map { $0.isMe ? "you" : $0.firstName }))
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !model.myStops.isEmpty { addAllCard }
        Text("The route").font(Theme.title).foregroundColor(Theme.text)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            ForEach(d.stops) { stop in stopRow(stop, d) }
        }
    }

    private var addAllCard: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text(model.headline)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if model.allAdded {
                Label(model.message ?? "Added to your night", systemImage: "checkmark")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
            } else {
                PrimaryButton(title: "+ " + addAllTitle(mine: model.myStops.count)) {
                    Task { await model.addAll() }
                }
                Text("With \(model.ownerName.isEmpty ? "their" : model.ownerName + "'s") times. You rank your own night.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
    }

    private func stopRow(_ stop: SharedNightStop, _ d: SharedNightDisplay) -> some View {
        let mine = stop.peopleIds.contains(d.meId)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                OverlapStopSummary(stop: stop, display: d)
                Spacer(minLength: Theme.spaceSM)
                if mine { addButton(stop) }
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                OverlapStopSummary(stop: stop, display: d)
                if mine { addButton(stop) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if stop.isPrivatePlace && mine { privateStop = stop } }
    }

    @ViewBuilder private func addButton(_ stop: SharedNightStop) -> some View {
        switch model.state(of: stop) {
        case .adding:
            ProgressView().frame(minWidth: 44, minHeight: 44)
        case .added:
            Label("Added", systemImage: "checkmark")
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .frame(minHeight: 44)
        case .idle, .failed:
            Button {
                Task { await model.add([stop]) }
            } label: {
                Text("+ Add to my night")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Theme.accentWash))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add \(stop.name) to my night")
        }
    }

    @ViewBuilder private var toast: some View {
        if let message = model.message {
            Label(message, systemImage: "checkmark")
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.background)
                .padding(.horizontal, Theme.spaceLG).padding(.vertical, Theme.spaceMD)
                .background(Capsule().fill(Theme.text))
                .padding(.bottom, Theme.spaceSM)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

/// A stop's time, name, kind, and who was there: "Sam, Ben and you".
struct OverlapStopSummary: View {
    let stop: SharedNightStop
    let display: SharedNightDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let t = stop.timeMinutes {
                Text(sharedNightClock(t)).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
            }
            HStack(spacing: 6) {
                if stop.isPrivatePlace {
                    Image(systemName: "lock").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .accessibilityLabel("Private place")
                }
                Text(stop.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label(stop.isPrivatePlace ? (stop.privateKind ?? "Private place") : stop.category.label,
                  systemImage: stop.isPrivatePlace ? "party.popper" : stop.category.icon)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            let here = display.people(at: stop)
            if !here.isEmpty {
                HStack(spacing: 6) {
                    OverlapFaceStack(people: Array(here.prefix(4)), display: display, size: 20)
                    Text(display.caption(for: stop)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A house party you were tagged at: its name, area and who was there, and one tap to add it.
/// Only the people tagged there ever see its name, area or people.
struct PrivatePlaceSheet: View {
    let stop: SharedNightStop
    let display: SharedNightDisplay
    @ObservedObject var model: AddToMyNightModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    HStack(alignment: .top, spacing: Theme.spaceMD) {
                        Image(systemName: "party.popper")
                            .font(Theme.title).foregroundColor(Theme.accent)
                            .frame(width: 56, height: 56)
                            .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(Theme.accentWash))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(stop.name).font(Theme.display).foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Label(placeLine, systemImage: "lock")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    WrapHStack(spacing: Theme.spaceSM) {
                        if let t = stop.timeMinutes { pill("From \(sharedNightClock(t))", "clock") }
                        if let area = stop.area, !area.isEmpty { pill(area, "mappin.and.ellipse") }
                    }
                    let here = display.people(at: stop)
                    HStack {
                        Text("WHO WAS HERE").font(Theme.caption).fontWeight(.bold).tracking(1)
                            .foregroundColor(Theme.textSecondary)
                        Spacer()
                        Text(here.count == 1 ? "1 person" : "\(here.count) people")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    WrapHStack(spacing: Theme.spaceMD) {
                        ForEach(here) { p in
                            VStack(spacing: 4) {
                                OverlapFace(initials: overlapInitials(p), avatarUrl: p.avatarUrl,
                                            colorIndex: display.people.firstIndex(of: p) ?? 0, size: 52)
                                Text(p.shownName).font(Theme.caption).foregroundColor(Theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minWidth: 64)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    addButton
                    Label("Only the \(here.count) people here see “\(stop.name)”. Anyone else who sees your night gets “A private place”. Lore never stores an address.",
                          systemImage: "lock")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.textSecondary)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var placeLine: String {
        let kind = stop.privateKind ?? "Private place"
        if let area = stop.area, !area.isEmpty { return "A private place in \(area) · \(kind)" }
        return "A private place · \(kind)"
    }

    @ViewBuilder private var addButton: some View {
        switch model.state(of: stop) {
        case .added:
            Label(model.message ?? "Added to your night", systemImage: "checkmark")
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
        case .adding:
            ProgressView().frame(maxWidth: .infinity, minHeight: 50)
        case .idle, .failed:
            PrimaryButton(title: "+ Add to my night") { Task { await model.add([stop]) } }
        }
    }

    private func pill(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }
}

// MARK: - Your night page: the people, their ranks, the night map row

/// On your night page when friends' nights are linked to it: the faces and names, each person's
/// rank chip (top-5 rule), "Someone else who was there" for private copies, and one "Night map"
/// row when paths differ. When everyone was together there is no map: the route is today's.
struct SharedNightSection: View {
    let display: SharedNightDisplay
    var onNightMap: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            HStack(alignment: .center, spacing: Theme.spaceMD) {
                OverlapFaceStack(people: Array(display.people.prefix(5)), display: display, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(display.peopleLine)
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(display.togetherLine)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            OverlapRankChips(display: display)
            if display.anonymousCount > 0 {
                Label(display.anonymousCount == 1 ? "Someone else who was there"
                                                   : "\(display.anonymousCount) others who were there",
                      systemImage: "person.crop.circle")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            if display.pathsDiffer {
                Button(action: onNightMap) {
                    HStack(spacing: Theme.spaceSM) {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                            .foregroundColor(Theme.accent).accessibilityHidden(true)
                        Text("Night map").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                        Spacer(minLength: Theme.spaceSM)
                        Image(systemName: "chevron.right").font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .minTapTarget(alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Night map")
                .accessibilityHint("Each person's own route through the night")
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }
}

/// "You #2 · Sam #1 · Ben Ranked": each named person's rank of this night, top 5 shown as a number.
struct OverlapRankChips: View {
    let display: SharedNightDisplay

    var body: some View {
        let ranked = display.people.filter { $0.rankChip != nil }
        if !ranked.isEmpty {
            WrapHStack(spacing: Theme.spaceSM) {
                ForEach(ranked) { p in
                    HStack(spacing: 5) {
                        OverlapFace(initials: overlapInitials(p), avatarUrl: p.avatarUrl,
                                    colorIndex: display.people.firstIndex(of: p) ?? 0, size: 20)
                        Text("\(p.shownName) \(p.rankChip ?? "")")
                            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Theme.background))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(overlapRankAccessibility(p))
                }
            }
        }
    }
}

/// "Sam, number 1 of 31 nights", "Ben, ranked".
func overlapRankAccessibility(_ p: SharedNightPerson) -> String {
    guard let chip = p.rankChip else { return p.shownName }
    if chip == "Ranked" { return "\(p.shownName), ranked" }
    let of = p.rankedNightCount.map { " of \($0) nights" } ?? ""
    return "\(p.shownName), number \(p.rankPosition ?? 0)\(of)"
}

/// The shared route as a list, each stop with who was there. The two-groups screens and the
/// together screen use it; at accessibility sizes the night map's text list stands in for lanes.
struct OverlapRouteList: View {
    let display: SharedNightDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text("The route").font(Theme.title).foregroundColor(Theme.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(display.stops) { stop in OverlapStopSummary(stop: stop, display: display) }
        }
    }
}

// MARK: - Morning: "Sam logged Pacha at 11:40 PM. You too?"

/// The morning debrief's suggestions: one card per friend's stop you were tagged at and haven't
/// logged. "+ Add to my night" adds it; "Not me" hides it.
struct MorningSuggestionList: View {
    @ObservedObject var model: MorningSuggestionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            ForEach(model.suggestions) { s in card(s) }
            if let message = model.message {
                Label(message, systemImage: "checkmark")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
            }
        }
    }

    private func card(_ s: OverlapSuggestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                OverlapFace(initials: String(s.friendName.prefix(1)).uppercased(), colorIndex: 1, size: 36)
                Text(s.text).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            WrapHStack(spacing: Theme.spaceMD) {
                Button {
                    Task { await model.accept(s) }
                } label: {
                    Text("+ Add to my night")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Capsule().fill(Theme.accentWash))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.busy.contains(s.id))
                .accessibilityLabel("Add \(s.placeName) to my night")
                Button { model.dismiss(s) } label: {
                    Text("Not me").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                        .minTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Not me, I wasn't at \(s.placeName)")
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG)
            .stroke(Theme.fieldBorder, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}
