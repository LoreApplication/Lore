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
    let onOpenMember: (CircleMember) -> Void
    let onOpenPair: (CirclePair) -> Void

    @State private var showsPrivateNote = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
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
            Image(systemName: "person.3").font(Theme.display).foregroundColor(Theme.accent)
                .accessibilityHidden(true)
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

    private func label(for member: CircleMember) -> String {
        member.userId.lowercased() == myId?.lowercased() ? "You" : member.firstName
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
                                                     memberNames: circle.members.map(label(for:)),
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
        let isMe = member.userId.lowercased() == myId?.lowercased()
        let avatar = AvatarView(url: member.avatarUrl, initial: String(member.shownName.prefix(1)).uppercased(),
                                size: side, bg: personFaceColor("u:" + member.userId.lowercased()))
            .overlay(Circle().stroke(isMe ? Theme.accent : Color.clear, lineWidth: 1.5).padding(-3))
            .frame(width: max(side, Theme.minTarget), height: max(side, Theme.minTarget))
            .contentShape(Circle())
        return ZStack {
            // You, in someone else's circle: shown, but not a way back into your own profile.
            if isMe {
                avatar
                    .position(point(placement.center))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(faceLabel(member, isMe: true))
            } else {
                Button { onOpenMember(member) } label: { avatar }
                    .buttonStyle(.plain)
                    .position(point(placement.center))
                    .accessibilityLabel(faceLabel(member, isMe: false))
                    .accessibilityHint("Opens their circle")
            }
            // The names would crowd the faces at accessibility sizes; the list below has them.
            if !typeSize.isAccessibilitySize {
                Text(label(for: member))
                    .font(Theme.caption.weight(isMe ? .semibold : .medium))
                    .foregroundColor(isMe ? Theme.accent : Theme.text)
                    .lineLimit(1)
                    .frame(width: CircleLayout.labelHalfWidth * 2)
                    .position(x: placement.center.x, y: placement.center.y + placement.radius + 9)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// What VoiceOver reads for a face or a row. No "mutual" on your own profile (the server
    /// never marks anyone mutual there).
    private func faceLabel(_ member: CircleMember, isMe: Bool) -> String {
        circleFaceLabel(member, isMe: isMe, showsMutual: !isOwn)
    }

    private func privateBubble(_ placement: CircleNodePlacement) -> some View {
        let side = CGFloat(placement.radius * 2)
        return Button { withAnimation { showsPrivateNote.toggle() } } label: {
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
                CircleMemberRow(member: member, isMe: member.userId.lowercased() == myId?.lowercased(),
                                showsMutual: !isOwn,
                                onOpen: { onOpenMember(member) },
                                onNights: { onOpenPair(pair(CircleLayout.centerId, member.userId)) })
                Rectangle().fill(Theme.border).frame(height: 1)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }
}

/// What VoiceOver reads for a face or a row: "Ben Wilson, 7 nights together, mutual", or
/// "You, 7 nights together".
func circleFaceLabel(_ member: CircleMember, isMe: Bool, showsMutual: Bool) -> String {
    if isMe { return "You, \(ProfileV2Copy.nightsTogether(member.nightsTogether))" }
    if showsMutual { return ProfileV2Copy.faceLabel(member) }
    return "\(member.shownName), \(ProfileV2Copy.nightsTogether(member.nightsTogether))"
}

/// One person under the web. You (in someone else's circle) aren't a button; the "Nights
/// together" action is there either way.
struct CircleMemberRow: View {
    let member: CircleMember
    let isMe: Bool
    /// False on your own profile, where nobody is marked mutual.
    var showsMutual: Bool = true
    let onOpen: () -> Void
    let onNights: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var face: CGFloat = 36

    private var mutual: Bool { showsMutual && member.isMutual && !isMe }

    var body: some View {
        if isMe {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(circleFaceLabel(member, isMe: true, showsMutual: showsMutual))
                .accessibilityAction(named: "Nights together", onNights)
        } else {
            Button(action: onOpen) { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(circleFaceLabel(member, isMe: false, showsMutual: showsMutual))
                .accessibilityHint("Opens their circle")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Nights together", onNights)
        }
    }

    private var content: some View {
        HStack(spacing: Theme.spaceMD) {
            AvatarView(url: member.avatarUrl, initial: String(member.shownName.prefix(1)).uppercased(),
                       size: min(face, 64), bg: personFaceColor("u:" + member.userId.lowercased()))
            VStack(alignment: .leading, spacing: 2) {
                Text(isMe ? "You" : member.shownName)
                    .font(Theme.body.weight(.semibold)).foregroundColor(isMe ? Theme.accent : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ProfileV2Copy.nightsTogether(member.nightsTogether))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if mutual && typeSize.isAccessibilitySize { mutualTag }
            }
            Spacer(minLength: 0)
            if mutual && !typeSize.isAccessibilitySize { mutualTag }
        }
        .padding(.vertical, Theme.spaceSM)
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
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

/// A tap on a line: the nights both people are on that you can see, newest first. A tap on one
/// opens it.
struct CircleNightsSheet: View {
    let pair: CirclePair
    /// Screenshot screens: the rows, given up front.
    var fixture: [SBNightBrief]? = nil

    private enum Phase: Equatable {
        case loading
        case loaded([SBNightBrief])
        case failed
    }

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var openNight: ProfileV2NightID?

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceLG)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
        .sheet(item: $openNight) { item in
            NightView(nightId: item.value)
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXXL)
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
            VStack(alignment: .leading, spacing: 0) {
                ForEach(nights) { night in
                    Button { openNight = ProfileV2NightID(value: night.id) } label: {
                        HStack(spacing: Theme.spaceMD) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(night.title.isEmpty ? "A night out" : night.title)
                                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !night.date.isEmpty {
                                    Text(formatShareCardDate(night.date))
                                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, Theme.spaceMD)
                        .frame(minHeight: Theme.minTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the night")
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
    }

    private func load() async {
        if let fixture {
            phase = .loaded(fixture)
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
            phase = .loaded(try await SupabaseAPI.shared.fetchNightBriefs(ids: ids))
        } catch {
            phase = .failed
        }
    }
}
