import SwiftUI
import UIKit
import LoreCore

// Overlapping nights' screens (behind `LaunchFlags.overlappingNights`, on). Each person's path
// comes from their own night, so the screens ask for very little: "New group from here" while
// logging, ONE add button on a friend's night, a verdict line on your night page, a one-line
// "You too?" in the morning, and a small moment when two nights link. The route with faces and
// the group share card are in SharedRouteView.swift. A normal night looks exactly like today.

// MARK: - Colours and faces

/// Each person's face colour, by their place on the night: you are rose, then green, blue,
/// ochre and plum (the mockups' palette). Light initials on it in both modes.
enum OverlapPalette {
    static let faces = ["C23B56", "3E6B5C", "2E5E8C", "A0742A", "7A4A6A"]

    static func face(_ index: Int) -> Color { Color(hex: faces[abs(index) % faces.count]) }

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
    let people: [OverlapPerson]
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
func overlapInitials(_ p: OverlapPerson) -> String {
    let name = p.name.trimmingCharacters(in: .whitespaces)
    if p.isMe && (name.isEmpty || name == "You") { return "Y" }
    return String(name.prefix(1)).uppercased()
}

/// The light success haptic for overlapping nights, through `FaceliftHaptics` (Lore's switch).
@MainActor
enum OverlapHaptics {
    static func success() { FaceliftHaptics.play(RevealHaptic.light) }
}

/// Overlapping nights' motion: fast and small, none with Reduce Motion.
enum OverlapMotion {
    static func animation(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : Facelift.Motion.quick }
}

// MARK: - Logging: "New group from here"

/// A stop of the night being logged, for "New group from here".
struct StopPeopleDraft: Identifiable, Equatable {
    /// The stop's place in the night as saved (its `sort_order`).
    let id: Int
    let name: String
    let timeMinutes: Int?
}

extension StopPeopleDraft {
    /// The flow's stops in night order, which is the order the night is saved in (`RankSession`
    /// sorts them by time), however they were added.
    static func from(_ stops: [StopDraft]) -> [StopPeopleDraft] {
        let timed = stops.enumerated().sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes), kb = nightTimelineKey(b.element.timeMinutes)
            return ka == kb ? a.offset < b.offset : ka < kb
        }
        return timed.enumerated().map { i, s in
            StopPeopleDraft(id: i, name: s.element.name, timeMinutes: s.element.timeMinutes)
        }
    }
}

/// The night's stops under "Who was there?", with a quiet divider between each pair: "New group
/// from here". The divider is the same add menu as the + circle: picking how to add someone
/// starts the new group at that stop and opens that picker for it.
struct NewGroupStops: View {
    let stops: [StopPeopleDraft]
    /// Starts a new group at stop `index`; Who was there's search then adds to it.
    let onNewGroup: (_ index: Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                if index > 0 {
                    Button { onNewGroup(index) } label: { NewGroupLine(title: "New group from here", systemImage: "plus") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New group from \(stop.name)")
                        .accessibilityHint("Adds who was there from \(stop.name) on")
                }
                NewGroupStopName(name: stop.name)
            }
        }
    }
}

/// A stop's name in the "New group from here" list: small and grey.
struct NewGroupStopName: View {
    let name: String

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Circle().strokeBorder(Theme.textSecondary, lineWidth: 1.5)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(name).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}

/// A hairline with a small accent label in the middle.
struct NewGroupLine: View {
    let title: String
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Rectangle().fill(Theme.border).frame(height: 1).frame(minWidth: 12)
            Group {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .font(Theme.caption.weight(.semibold))
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            Rectangle().fill(Theme.border).frame(height: 1).frame(minWidth: 12)
        }
        .minTapTarget()
    }
}

/// Between the two groups once split: "New group from Pacha", and Undo (no confirm).
struct NewGroupDivider: View {
    let stopName: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            NewGroupLine(title: "New group from \(stopName)")
                .accessibilityElement(children: .combine)
            Button(action: onUndo) {
                Text("Undo").font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                    .minTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo the new group")
            .accessibilityHint("One group all night again. Nobody is taken off the night.")
        }
    }
}

/// A group's heading: "At Lucien", "Pacha to Joe's Pizza".
struct NewGroupHeading: View {
    let title: String

    var body: some View {
        Text(title).font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - A friend's night: one action

/// A friend's night you were tagged on, from its feed card. ONE action: "Add the 2 stops I was
/// at" adds just the stops you were tagged at. Stops you weren't at show no control. The tap shows
/// "Added to your Friday night · Undo" and the moment at once; the write follows.
struct AddToMyNightView: View {
    @StateObject private var model: AddToMyNightModel
    /// The server can't add stops yet: Rank it too takes over (the whole night).
    var onFallback: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Screenshots draw the moment's burst mid-way.
    var frozenBurst: Double? = nil

    /// `onAdded` runs once the stops are on your night (your nights reload).
    init(model: AddToMyNightModel, frozenBurst: Double? = nil,
         onFallback: @escaping () -> Void = {}, onAdded: @escaping () -> Void = {}) {
        model.onCommitted = onAdded
        _model = StateObject(wrappedValue: model)
        self.onFallback = onFallback
        self.frozenBurst = frozenBurst
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    if let display = model.display {
                        content(display)
                    } else if let error = model.error {
                        // No dead end: one obvious next action.
                        Text(error).font(Theme.body).foregroundColor(Theme.textSecondary)
                        PrimaryButton(title: "Try again") { Task { await model.load() } }
                    } else {
                        ScreenLoading(screen: .night, padding: 40)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .loaderFades(model.display == nil && model.error == nil)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(model.ownerName.isEmpty ? "Night" : "\(model.ownerName)'s night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.textSecondary)
                }
            }
        }
        .task { await model.load() }
        .onChange(of: model.fallbackToRankItToo) { _, on in
            if on { dismiss(); onFallback() }
        }
        .onChange(of: model.phase) { old, new in
            // The moment brings its own haptic; without one, the add still gets a light tap.
            if old == .ready, new == .added, model.moment == nil { OverlapHaptics.success() }
        }
        .animation(OverlapMotion.animation(reduceMotion), value: model.phase)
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
            Text(d.peopleLine)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        if !model.myStops.isEmpty { actionCard }
        Text("The route").font(Theme.title).foregroundColor(Theme.text)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            ForEach(d.stops) { stop in OverlapStopSummary(stop: stop, display: d) }
        }
    }

    @ViewBuilder private var actionCard: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            switch model.phase {
            case .ready:
                PrimaryButton(title: model.buttonTitle) { Task { await model.addAll() } }
                Text("With \(model.ownerName.isEmpty ? "their" : model.ownerName + "'s") times. You rank your own night.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .added:
                if let moment = model.moment {
                    OverlapMomentCard(moment: moment, frozenBurst: frozenBurst)
                }
                WrapHStack(spacing: Theme.spaceMD) {
                    Label(model.message ?? "Added to your night", systemImage: "checkmark")
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        // As tall as Undo's tap target, so the two read as one line (WrapHStack
                        // top-aligns a row; Undo's text sat ~12pt low).
                        .frame(minHeight: 44, alignment: .leading)
                    if model.canUndo {
                        Button("Undo") { model.undo() }
                            .font(Theme.body.weight(.semibold)).foregroundColor(Theme.textSecondary)
                            .minTapTarget()
                            .accessibilityHint("Takes the stops back off your night")
                    }
                }
                if let app = OnlyMeHost.model, let date = model.display?.date {
                    RankYourSideButton(model: app, nightDate: date,
                                       copyId: { model.myNightId ?? RankedCopies.copy(of: model.sourceNightId) },
                                       getReady: { await model.addNow() })
                }
            case .failed:
                Text(model.error ?? "Couldn't add them yet.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: "Try again") { Task { await model.addAll() } }
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
        .transition(.opacity)
    }
}

/// "Rank it" where the score goes on a night of yours you haven't ranked: the same questions as Re-rank.
struct RankItChip: View {
    let action: () -> Void

    var body: some View {
        Button { FaceliftHaptics.play(.open); action() } label: {
            Text(RankYourSideButton.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundColor(Facelift.Colors.ink)
                .fixedSize()
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Facelift.Gradients.pastel, in: Capsule())
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Places this night among your nights")
        .accessibilityIdentifier("night.rankIt")
    }
}

/// The chip on a feed card of your own: there only while your nights have it with no rank, so not
/// before they load, and gone once it's ranked.
struct RankItOnCard: View {
    struct Offer {
        let nightId: String
        /// The night's id in your nights.
        let onRank: (String) -> Void
    }
    let offer: Offer
    @ObservedObject private var mine = MyNightsSnapshot.shared

    var body: some View {
        if let id = YourSide.toRank(copy: offer.nightId, in: mine.db) {
            RankItChip { offer.onRank(id) }
        }
    }
}

/// "Rank it", after adding your side of a friend's night, until your night is ranked: the same
/// questions as Re-rank on its own page. The night may still be on its way from the server, so a tap
/// waits for it.
struct RankYourSideButton: View {
    @ObservedObject var model: AppModel
    let nightDate: String
    /// Your night, once it's known. Read again while waiting.
    let copyId: () -> String?
    var getReady: () async -> Void = {}
    /// The questions closed, answered or not.
    var onClosed: () -> Void = {}

    static let title = "Rank it"
    static let failedMessage = "Your night isn't ready to rank yet. Try again."

    @State private var waiting = false
    @State private var ranking: IdentifiableStr?
    @State private var failure: String?

    var body: some View {
        if ranking != nil || YourSide.offersRank(copy: copyId(), nightDate: nightDate, in: model.db) {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                PrimaryButton(title: Self.title, disabled: waiting, busy: waiting) { Task { await rank() } }
                    .accessibilityIdentifier("overlap.rankIt")
                if let failure {
                    Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .failureHaptic(failure)
            // "Add your side" on the card behind this turns into "Compare your ranks".
            .sheet(item: $ranking, onDismiss: {
                RankedCopiesObserver.shared.changed()
                onClosed()
            }) { night in
                RerankView(target: .night(night.value), model: model,
                           isPresented: Binding(get: { ranking != nil }, set: { if !$0 { ranking = nil } }))
            }
        }
    }

    @MainActor
    private func rank() async {
        guard !waiting, ranking == nil else { return }
        FaceliftHaptics.play(.open)
        failure = nil
        waiting = true
        defer { waiting = false }
        await getReady()
        if model.db.ownNightId(copyId()) == nil { model.reloadAfterServerAdd() }
        let until = Date().addingTimeInterval(8)
        while model.db.ownNightId(copyId()) == nil, Date() < until, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if let id = YourSide.toRank(copy: copyId(), in: model.db) {
            ranking = IdentifiableStr(value: id)
        } else if model.db.ownNightId(copyId()) == nil {
            failure = Self.failedMessage
        }
    }
}

/// A stop's time, name, kind, and who was there: "Sam, Ben and you".
struct OverlapStopSummary: View {
    let stop: OverlapStop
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
            if let kind = stop.kindLine {
                Label(kind, systemImage: stop.isPrivatePlace ? "party.popper" : stop.category.icon)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            let here = display.people(at: stop)
            if !here.isEmpty {
                HStack(spacing: 6) {
                    OverlapFaceStack(people: Array(here.prefix(4)), display: display, size: 20)
                    Text(display.caption(for: stop)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // A house party you were at: its name is only for the people tagged there.
                if stop.isPrivatePlace {
                    Label(here.count <= 1 ? "Only you see its name" : "Only the \(here.count) people here see its name",
                          systemImage: "lock")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Your night page: the verdict line

/// On your night page when friends' nights are linked to it: one plain verdict sentence ("Sam's
/// #1. Your #2."; tap it for everyone's rank), then the faces and "You, Sam, Ben and Maya",
/// "Someone else who was there" for private copies, and the group share card. When paths
/// differ, the page's route becomes the route with faces (`SharedRouteList`).
struct SharedNightSection: View {
    let display: SharedNightDisplay
    /// Leave (Ben's pick, Dec 13): one tap, no confirm; the page shows Undo. Nil hides it.
    var onLeave: (() -> Void)? = nil
    @State private var card: ShareImage?
    @State private var showRanks: Bool

    init(display: SharedNightDisplay, showRanks: Bool = false, onLeave: (() -> Void)? = nil) {
        self.display = display
        self.onLeave = onLeave
        _showRanks = State(initialValue: showRanks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            if let verdict = display.verdict {
                Button { showRanks = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verdict).font(Theme.title).foregroundColor(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right").font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .minTapTarget(alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(display.verdictSpoken ?? verdict)
                .accessibilityHint("Shows everyone's rank")
            }
            HStack(alignment: .center, spacing: Theme.spaceMD) {
                OverlapFaceStack(people: Array(display.people.prefix(5)), display: display, size: 30)
                Text(display.peopleLine)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if display.anonymousCount > 0 {
                Label(display.anonymousCount == 1 ? "Someone else who was there"
                                                   : "\(display.anonymousCount) others who were there",
                      systemImage: "person.crop.circle")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            // Share, then Leave at the end of the same line; stacked (no gap between the two 44pt
            // tap targets) when they don't fit side by side.
            if showsShare || onLeave != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: Theme.spaceMD) {
                        shareLink
                        Spacer(minLength: 0)
                        leaveButton
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        shareLink
                        leaveButton
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showRanks) { SharedRanksSheet(display: display) }
        .sheet(item: $card) { item in ShareSheet(items: [item.image]) }
    }

    private var showsShare: Bool { display.people.count > 1 }

    @ViewBuilder private var shareLink: some View {
        if showsShare {
            TextLinkButton(title: "Share the night, from all of us") {
                card = GroupShareCard.render(display)
            }
        }
    }

    /// Quiet, secondary: the share link stays the one accent action.
    @ViewBuilder private var leaveButton: some View {
        if let onLeave {
            Button(action: onLeave) {
                Text(AutoLinkNightsCopy.leave)
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(Theme.textSecondary)
                    .minTapTarget(alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Leave this shared night")
            .accessibilityHint(AutoLinkNightsCopy.leaveHint)
        }
    }
}

/// Everyone's rank, behind the verdict line: a face, a name and "#1", "Ranked" or "Not ranked yet".
struct SharedRanksSheet: View {
    let display: SharedNightDisplay
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    ForEach(display.rankList) { row in
                        HStack(spacing: Theme.spaceMD) {
                            OverlapFace(initials: overlapInitials(row.person), avatarUrl: row.person.avatarUrl,
                                        colorIndex: display.people.firstIndex(of: row.person) ?? 0, size: 36)
                            Text(row.person.shownName).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: Theme.spaceSM)
                            Text(row.rank)
                                .font(row.rank.hasPrefix("#") ? Theme.title : Theme.caption)
                                .foregroundColor(row.person.isMe ? Theme.accent : (row.rank.hasPrefix("#") ? Theme.text : Theme.textSecondary))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(overlapRankAccessibility(row.person))
                    }
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Everyone's rank")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.textSecondary)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// "Sam, number 1 of 31 nights", "Ben, ranked", "Mom, not ranked yet".
func overlapRankAccessibility(_ p: OverlapPerson) -> String {
    guard let chip = p.rankChip else { return "\(p.shownName), not ranked yet" }
    if chip == "Ranked" { return "\(p.shownName), ranked" }
    let of = p.rankedNightCount.map { " of \($0) \($0 == 1 ? "night" : "nights")" } ?? ""
    return "\(p.shownName), number \(p.rankPosition ?? 0)\(of)"
}

// MARK: - The moment two nights link

/// "You and Sam were both at Le Bain": a face pair, the line, a small confetti burst (none with
/// Reduce Motion) and a light haptic. Shown once (see `OverlapSeen`).
struct OverlapMomentCard: View {
    let moment: OverlapMoment
    var compact = false
    /// Screenshots draw the burst at this point instead of playing it.
    var frozenBurst: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var burst = 0.0

    private var faceSize: CGFloat { compact ? 30 : 40 }

    var body: some View {
        // At accessibility sizes the faces sit above the line, so the words get the full width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: compact ? 10 : 14))
        layout {
            faces
            Text(moment.text)
                .font(compact ? Theme.body.weight(.semibold) : Theme.title)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(moment.text)
        .onAppear {
            guard frozenBurst == nil else { return }
            OverlapHaptics.success()
            UIAccessibility.post(notification: .announcement, argument: moment.text)
            if !reduceMotion { withAnimation(.easeOut(duration: 0.25)) { burst = 1 } }
        }
    }

    /// The pair, with the confetti popping out from behind them (never over the words).
    private var faces: some View {
        HStack(spacing: -faceSize * 0.3) {
            OverlapFace(initials: overlapInitials(moment.me), avatarUrl: moment.me.avatarUrl,
                        colorIndex: 0, size: faceSize)
            OverlapFace(initials: overlapInitials(moment.friend), avatarUrl: moment.friend.avatarUrl,
                        colorIndex: 1, size: faceSize)
        }
        .background {
            if !reduceMotion {
                ConfettiBurst(progress: frozenBurst ?? burst)
                    .frame(width: faceSize * 4, height: faceSize * 2.6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A small confetti pop from the middle: 18 bits in the faces' colours, out and gone in 250 ms.
struct ConfettiBurst: View, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private static let colors = OverlapPalette.faces.map { Color(hex: $0) } + [Theme.accent]

    var body: some View {
        Canvas { context, size in
            guard progress > 0, progress < 1 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let fade = progress < 0.6 ? 1 : max(0, (1 - progress) / 0.4)
            for i in 0..<18 {
                let angle = Double(i) / 18 * 2 * .pi + Double(i % 3) * 0.35
                let reach = (size.height * 0.3 + Double((i * 37) % 20)) * progress
                let x = center.x + CGFloat(cos(angle) * reach * 1.6)
                let y = center.y + CGFloat(sin(angle) * reach) + CGFloat(progress * progress * 14)
                var piece = context
                piece.opacity = fade
                piece.translateBy(x: x, y: y)
                piece.rotate(by: .radians(angle + progress * 4))
                piece.fill(Path(roundedRect: CGRect(x: -3, y: -1.5, width: 6, height: 3), cornerRadius: 1),
                           with: .color(Self.colors[i % Self.colors.count]))
            }
        }
    }
}

/// The moment after a new night links, over the app once the add flow is closed: a tap or four
/// seconds puts it away.
struct OverlapMomentToast: View {
    let moment: OverlapMoment
    var frozenBurst: Double? = nil
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onDone) {
            OverlapMomentCard(moment: moment, compact: true, frozenBurst: frozenBurst)
                .padding(Theme.spaceLG)
                .background(RoundedRectangle(cornerRadius: Theme.radiusLG).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Closes")
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .task {
            guard frozenBurst == nil else { return }
            // Taken off screen early (the add flow opened): its four seconds aren't up, so it comes
            // back afterwards.
            do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
            onDone()
        }
    }
}

// MARK: - Morning: "Sam logged Bar Pisellino. You too? [Add]"

/// The morning debrief's suggestions: one line each, with [Add] and a small "Not me". Add shows
/// the moment at once with Undo; "Not me" never comes back for that stop.
struct MorningSuggestionList: View {
    @ObservedObject var model: MorningSuggestionsModel
    /// Your name, for your face in the moment.
    var meName: String = ""
    var frozenBurst: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            ForEach(model.suggestions) { s in line(s) }
            if let done = model.done { doneLine(done) }
            if let note = model.note {
                Text(note).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(OverlapMotion.animation(reduceMotion), value: model.suggestions)
        .animation(OverlapMotion.animation(reduceMotion), value: model.done)
    }

    /// One line: the words wrap beside [Add]. At accessibility sizes the buttons go underneath.
    @ViewBuilder private func line(_ s: OverlapSuggestion) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                HStack(alignment: .top, spacing: 10) { face(s); text(s) }
                HStack(spacing: Theme.spaceSM) { addButton(s); notMe(s) }
            }
        } else {
            HStack(spacing: 10) {
                face(s)
                text(s)
                Spacer(minLength: Theme.spaceSM)
                addButton(s)
                notMe(s)
            }
        }
    }

    private func face(_ s: OverlapSuggestion) -> some View {
        OverlapFace(initials: String(s.friendName.prefix(1)).uppercased(), colorIndex: 1, size: 30)
    }

    private func text(_ s: OverlapSuggestion) -> some View {
        Text(s.text).font(Theme.body).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func addButton(_ s: OverlapSuggestion) -> some View {
        Button { Task { await model.accept(s) } } label: {
            Text("Add").font(Theme.body.weight(.semibold)).foregroundColor(Theme.onAccent)
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(Capsule().fill(Theme.accent))
                .minTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(s.placeName) to my night")
    }

    private func notMe(_ s: OverlapSuggestion) -> some View {
        Button { model.dismiss(s) } label: {
            Image(systemName: "xmark").font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .minTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Not me")
        .accessibilityHint("I wasn't at \(s.placeName). It won't ask again.")
    }

    @ViewBuilder private func doneLine(_ d: MorningSuggestionsModel.Done) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            if d.kind == .added {
                OverlapMomentCard(moment: OverlapMoment(me: OverlapPerson(id: "me", name: meName, isMe: true),
                                                        friend: OverlapPerson(id: d.suggestion.stopId,
                                                                              name: d.suggestion.friendName),
                                                        place: d.suggestion.placeName),
                                  compact: true, frozenBurst: frozenBurst)
            }
            WrapHStack(spacing: Theme.spaceSM) {
                Label(d.message, systemImage: d.kind == .added ? "checkmark" : "eye.slash")
                    .font(Theme.caption.weight(.semibold))
                    .foregroundColor(d.kind == .added ? Theme.accent : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    // As tall as Undo's tap target, so the two read as one line.
                    .frame(minHeight: 44, alignment: .leading)
                if d.canUndo {
                    Button("Undo") { model.undo() }
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                        .minTapTarget()
                }
            }
        }
    }
}

/// After Leave on the shared night page: "You left this shared night · Undo" while Undo lasts, or
/// the quiet line when the Leave didn't go out (the shared night is back above it).
struct SharedNightLeaveLine: View {
    @ObservedObject var model: SharedNightModel

    var body: some View {
        if let message = model.leftMessage {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                Text(message).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.canUndoLeave {
                    Button("Undo") { model.undoLeave() }
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                        .minTapTarget(alignment: .leading)
                }
            }
            .accessibilityElement(children: .contain)
        } else if let note = model.note {
            Text(note).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
