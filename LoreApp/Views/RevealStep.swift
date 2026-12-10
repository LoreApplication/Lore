import SwiftUI
import LoreCore

struct RankStepView: View {
    @Binding var flow: FlowState
    /// Lore accounts tagged in the add flow, staged on the night as it commits.
    let tags: TagDraft
    @ObservedObject var model: AppModel
    /// Shows a close button. Nothing is saved until ranking finishes, so closing loses nothing.
    var onClose: (() -> Void)? = nil
    @StateObject private var session: RankSession

    init(flow: Binding<FlowState>, tags: TagDraft, model: AppModel, onClose: (() -> Void)? = nil) {
        _flow = flow
        self.tags = tags
        self.model = model
        self.onClose = onClose
        _session = StateObject(wrappedValue: RankSession(flow: flow.wrappedValue, db: model.db))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(
                title: "How did it stack up?",
                sub: session.stage == "venue"
                    ? "Stop \(session.stopIdx + 1) of \(session.newStops.count) · \(session.curCategory?.label ?? "")"
                    : "Now the night as a whole",
                onClose: onClose
            )
            ProgressDots(done: session.progress.done, total: session.progress.total).padding(.bottom, Theme.spaceLG)

            if session.mode == "triage" || session.mode == "eveningTriage" {
                TriageCardView(
                    name: session.mode == "triage" ? session.curName : session.flowTitle,
                    isEvening: session.mode == "eveningTriage",
                    person: session.flowPerson,
                    hint: session.mode == "eveningTriage" && !session.newStops.isEmpty
                        ? (session.stopScoresVisible
                            ? "Its stops average \(String(format: "%.1f", session.agg)) — but a night is more than its parts."
                            : "You've ranked the stops — but a night is more than its parts.")
                        : nil,
                    seed: session.mode == "eveningTriage" ? session.seedBucket : nil,
                    onPick: { b in session.beginSearch(b) }
                )
            }

            if session.mode == "compare", let cards = session.compareCards() {
                CompareCardView(newCard: cards.newCard, oppCard: cards.oppCard,
                                canUndo: session.canUndo,
                                onUndo: { session.undoCompare() },
                                onSkip: { session.skipCompare() },
                                onTooTough: { session.tooTough() }) { newWins in
                    session.answerCompare(newIsBetter: newWins)
                }
            }
        }
        // The session ranks a copy of model.db; a library load waits until this closes.
        .onAppear { model.rankingSessionStarted() }
        .onDisappear { model.rankingSessionEnded() }
        .onChange(of: session.finished) { _, finished in
            if finished, let result = session.result {
                stageTags()
                // Before commit: commit starts syncNight, which claims these once stop ids exist.
                stageStopPhotos()
                model.commit(session.work, addedId: session.eveningId, pendingPhotos: flow.photos,
                             taggedFromNightId: flow.taggedFromNightId)
                flow.result = result
                flow.phase = "reveal"
            }
        }
    }

    /// Puts the add flow's tags on the night before it commits: on the local
    /// night (inside `session.work`, which commit makes the app's db), and in
    /// the queue `syncNight` inserts from once the night is on the server.
    private func stageTags() {
        guard !tags.isEmpty else { return }
        let nightId = session.eveningId
        let staged = tags.resolve(drafts: flow.stops, nightId: nightId, in: session.work)
        session.work.nightTags[nightId] = staged.local
        NightTagQueue.shared.stage(staged.pending, nightId: nightId)
    }

    /// Queues each stop's photos as JPEG for the new night, in `stopIds` order (= `sort_order`).
    /// RankSession built the venues from the drafts without keeping `tmpId`, so each venue is
    /// matched back to its draft by name + time. A draft is used once, so two identical stops
    /// don't share photos.
    @MainActor
    private func stageStopPhotos() {
        let work = session.work
        guard let ev = work.evenings[session.eveningId] else { return }
        var drafts = flow.stops
        var groups: [StopPhotoGroup] = []
        // Same list commit sends to syncNight, so the offset is the stop's sort_order.
        let venues = ev.stopIds.compactMap { work.items[$0] }
        for (order, v) in venues.enumerated() {
            let same = drafts.indices.filter { drafts[$0].name == v.name && drafts[$0].timeMinutes == v.timeMinutes }
            let starred = work.highlights.contains(v.id)
            guard let pick = same.first(where: { drafts[$0].category == v.category && drafts[$0].highlight == starred })
                    ?? same.first else { continue }
            let draft = drafts.remove(at: pick)
            let jpegs = draft.photos.compactMap { $0.uploadJPEG() }
            if !jpegs.isEmpty {
                groups.append(StopPhotoGroup(localStopId: v.id, stopName: v.name, sortOrder: order, jpegs: jpegs))
            }
        }
        if !groups.isEmpty { StopPhotoUploads.shared.stage(groups, nightId: session.eveningId) }
    }
}

struct TriageCardView: View {
    let name: String
    let isEvening: Bool
    let person: String
    let hint: String?
    let seed: Bucket?
    /// Tag shown beside the `seed` bucket ("current" when re-ranking).
    var seedLabel: String = "suggested"
    let onPick: (Bucket) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
        VStack(spacing: 0) {
            VStack(spacing: Theme.spaceXS) {
                if isEvening {
                    HStack(spacing: Theme.spaceXS) {
                        Image(systemName: "sparkles").foregroundColor(Theme.accent).font(Theme.caption)
                            .accessibilityHidden(true)
                        Text("The whole night").font(Theme.caption).bold().foregroundColor(Theme.accent)
                    }.padding(.bottom, Theme.spaceSM)
                }
                Text(name)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                if isEvening, let line = withLine(person) {
                    Text(line).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.spaceXL)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusLG)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(isEvening ? Theme.accent : Theme.border, lineWidth: 1))

            if let hint = hint, !TriageCardView.hintBelowOptions(at: typeSize) {
                hintView(hint).padding(.top, Theme.spaceMD)
            }

            Spacer(minLength: Theme.spaceXL)

            Text(isEvening ? "Overall, how did it feel?" : "Your gut take?")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .padding(.bottom, Theme.spaceMD)

            VStack(spacing: Theme.spaceSM) {
                ForEach([Bucket.loved, .fine, .meh], id: \.self) { b in
                    let info = band(for: b)
                    Button(action: { onPick(b) }) {
                        // The label ("Loved it") stays on one line. When it and the tag don't fit
                        // side by side (large text), the tag moves under it and the row grows.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Theme.spaceMD) {
                                bucketLabel(info)
                                Spacer(minLength: Theme.spaceSM)
                                if seed == b { seedTag(info) }
                            }
                            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                                HStack(spacing: Theme.spaceMD) {
                                    bucketLabel(info)
                                    Spacer(minLength: 0)
                                }
                                if seed == b { seedTag(info) }
                            }
                        }
                        .padding(Theme.spaceLG)
                        .background(seed == b ? info.color.opacity(0.08) : Theme.surface)
                        .cornerRadius(Theme.radiusMD)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(info.color, lineWidth: 1))
                    }
                }
            }

            if let hint = hint, TriageCardView.hintBelowOptions(at: typeSize) {
                hintView(hint).padding(.top, Theme.spaceLG)
            }
        }
        }
    }

    /// At accessibility text sizes the tip ("…a night is more than its parts.") goes under the
    /// options: above them it pushed the first option off the first screen.
    static func hintBelowOptions(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private func hintView(_ hint: String) -> some View {
        Text(hint)
            .font(Theme.caption).foregroundColor(Theme.accent)
            .padding(Theme.spaceMD).frame(maxWidth: .infinity)
            .background(Theme.accentWash).cornerRadius(Theme.radiusMD)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bucketLabel(_ info: Band) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Circle().fill(info.color).frame(width: 9, height: 9)
            Text(info.label).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func seedTag(_ info: Band) -> some View {
        Text(seedLabel).font(Theme.caption).fontWeight(.semibold).foregroundColor(info.color)
            .lineLimit(1).minimumScaleFactor(0.8)
    }
}

struct CompareCardView: View {
    let newCard: CardData
    let oppCard: CardData
    var canUndo: Bool = false
    var onUndo: () -> Void = {}
    var onSkip: () -> Void = {}
    var onTooTough: () -> Void = {}
    /// Tag on the card being ranked ("new", or "re-rank" for an existing item).
    var newTag: String = "new"
    let onChoose: (Bool) -> Void
    /// The taller of the two cards, so both are the same shape.
    @State private var cardHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    private var undoButton: some View {
        Button(action: onUndo) {
            Text("Undo").foregroundColor(canUndo ? Theme.accent : Theme.textSecondary.opacity(0.5))
        }
        .disabled(!canUndo)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Which was better?")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, compact ? Theme.spaceSM : Theme.spaceMD)
            // The cards scroll when they don't both fit (large text); Undo / Skip / Too tough stay
            // under them, always in view.
            ScrollView {
                VStack(spacing: compact ? Theme.spaceSM : Theme.spaceMD) {
                    ChoiceCardView(data: newCard, isNew: true, tag: newTag, minHeight: matchedHeight,
                                   compact: compact) { onChoose(true) }
                    if !compact {
                        Text("vs").font(Theme.caption).italic().foregroundColor(Theme.textSecondary)
                    }
                    ChoiceCardView(data: oppCard, isNew: false, minHeight: matchedHeight,
                                   compact: compact) { onChoose(false) }
                }
                .onPreferenceChange(ChoiceCardHeightKey.self) { cardHeight = $0 }
            }
            // Undo / Skip / Too tough sit on one row when they fit, and stack when they don't.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceXL) {
                    undoButton
                    Button(action: onSkip) { Text("Skip").foregroundColor(Theme.accent) }
                    Button(action: onTooTough) { Text("Too tough").foregroundColor(Theme.accent) }
                }
                VStack(spacing: Theme.spaceSM) {
                    undoButton
                    Button(action: onSkip) { Text("Skip").foregroundColor(Theme.accent) }
                    Button(action: onTooTough) { Text("Too tough").foregroundColor(Theme.accent) }
                }
            }
            .font(Theme.caption)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.top, compact ? Theme.spaceSM : Theme.spaceMD)
        }
    }

    /// At accessibility text sizes the cards are compact (title and date line, no stop chips, no
    /// "vs"), so both options fit on one phone screen with the header and Undo / Skip / Too tough.
    static func compactCards(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private var compact: Bool { CompareCardView.compactCards(at: typeSize) }

    /// Both cards take the taller one's height, so they're the same shape. Not at accessibility
    /// text sizes: there the shorter card stays short, so more of both fits on the screen.
    private var matchedHeight: CGFloat {
        typeSize.isAccessibilitySize ? 0 : cardHeight
    }
}

/// Each compare card reports its natural height; the screen gives both the larger one.
struct ChoiceCardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct ChoiceCardView: View {
    let data: CardData
    let isNew: Bool
    var tag: String = "new"
    /// Minimum height, so two cards on one screen match.
    var minHeight: CGFloat = 0
    /// Accessibility text sizes: the title and the date line only. The tag ("new") leads the date
    /// line instead of taking a row of its own, and the stop chips are left off.
    var compact: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            if compact { compactBody } else { fullBody }
        }
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(data.title)
                .font(.system(.body, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
            subLine(tagged: isNew)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
        // A button centers wrapped lines; each line starts at the left edge instead.
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    /// "Dec 6, 2026 · with Sam", led by the tag when there is one: "new · Dec 6, 2026 · with Sam".
    private func subLine(tagged: Bool) -> Text {
        let sub = Self.separatorsLeadSegments(data.sub)
        guard tagged else { return Text(sub) }
        let tagText = Text(tag).bold().foregroundColor(Theme.accent)
        return sub.isEmpty ? tagText : tagText + Text(" \(Self.separator)\(sub)")
    }

    /// The dot between segments with a no-break space after it, so the dot is glued to the
    /// segment after it.
    static let separator = "·\u{00A0}"

    /// The " · " separators in a line, each held to the segment after it, so a line can break
    /// before a dot but never after one. At AX3 "new · Dec 6, 2026 · with Sam" broke as
    /// "new · Dec 6, 2026 ·" / "with Sam", leaving a dot dangling at a line's end.
    static func separatorsLeadSegments(_ line: String) -> String {
        line.replacingOccurrences(of: " · ", with: " \(separator)")
    }

    private var fullBody: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Spacer()
                if isNew {
                    Text(tag).font(Theme.caption).bold().foregroundColor(Theme.onAccent)
                        .padding(.horizontal, Theme.spaceSM).padding(.vertical, 2)
                        .background(Theme.accent).clipShape(Capsule())
                }
            }
            Text(data.title).font(Theme.title).foregroundColor(Theme.text)
            Text(Self.separatorsLeadSegments(data.sub)).font(Theme.caption).foregroundColor(Theme.textSecondary)
            if data.isNight, !data.stops.isEmpty {
                WrapHStack(spacing: Theme.spaceXS) {
                    ForEach(Array(data.stops.enumerated()), id: \.offset) { _, s in
                        Chip(name: s.name, icon: s.category.icon, highlight: s.highlight)
                    }
                }.padding(.top, Theme.spaceSM)
            }
        }
        // A button centers wrapped lines; each line starts at the left edge instead.
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceLG)
        .background(GeometryReader { geo in
            Color.clear.preference(key: ChoiceCardHeightKey.self, value: geo.size.height)
        })
        .frame(minHeight: minHeight, alignment: .top)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }
}

/// The end of the add flow: the night's rank and score, and the night it moved past.
/// Combines mockups A (score pop) and C (climb the list), per Ben's Dec 9 review.
struct RevealStepView: View {
    let result: RevealResult
    let onDone: () -> Void
    @State private var showShareCard = false
    @State private var popped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let band = displayBand(bucket: result.bucket, score: result.nightScore,
                               scoresVisible: result.showNightScore)
        // Standard text: the content scrolls above a bar with Share and Done, so the buttons never
        // cover the ranking. Accessibility text: the buttons come after the content in the same
        // scroll view, so the cards get the whole screen (see ScreenWithActions).
        ScreenWithActions {
            revealContent(band: band)
                .padding(.bottom, Theme.spaceLG)
        } actions: {
            actionButtons
        }
        .onAppear {
            guard !reduceMotion else { popped = true; return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { popped = true }
        }
        .sheet(isPresented: $showShareCard) {
            // nightId nil: the night may not be on the server yet, so the card isn't saved to it here.
            ShareCardEditor(nightId: nil, data: shareData, isPresented: $showShareCard)
        }
    }

    private func revealContent(band: Band) -> some View {
        VStack(spacing: Theme.spaceLG) {
            header
            VStack(spacing: Theme.spaceSM) {
                Text("#\(result.position)")
                    .font(Theme.display).foregroundColor(Theme.accent)
                ScorePill(score: result.nightScore, band: band, hidden: !result.showNightScore)
                Text(revealHeadline(position: result.position, total: result.total))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, Theme.spaceXL)
            .scaleEffect(popped || reduceMotion ? 1 : 0.85)
            .opacity(popped || reduceMotion ? 1 : 0)
            .accessibilityElement(children: .combine)

            // First night ever, and every night until scores unlock (design/v3 First5Reveal).
            if revealShowsScoreUnlock(total: result.total, scoresVisible: result.showNightScore) {
                unlockCard(ScoreUnlockProgress(rankedCount: result.rankedNights))
            }
            if let climb = result.climb { climbCard(climb) }
        }
        .padding(.top, Theme.spaceXL)
    }

    private var actionButtons: some View {
        VStack(spacing: Theme.spaceSM) {
            PrimaryButton(title: "Share the card") { showShareCard = true }
            Button(action: onDone) {
                Text("Done").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .padding(.vertical, 10).frame(maxWidth: .infinity)
            }
        }
    }

    private var header: some View {
        VStack(spacing: Theme.spaceSM) {
            let sub = revealSubtitle(dateLabel: result.date.isEmpty ? "" : formatDateLabelLong(result.date),
                                     person: result.person)
            if !sub.isEmpty {
                Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            Text(result.title)
                .font(Theme.display).foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Why there's no number yet: the threshold, how far along, and how ranks become scores.
    /// The title and the count share a row when the title fits on one line; otherwise (large
    /// text) the count goes under the title, so the title keeps the card's full width.
    private func unlockCard(_ progress: ScoreUnlockProgress) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                    unlockTitle(progress).fixedSize()
                    Spacer(minLength: Theme.spaceSM)
                    unlockCount(progress)
                }
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    unlockTitle(progress)
                    unlockCount(progress)
                }
            }
            ProgressDots(done: progress.done, total: progress.threshold)
                .accessibilityHidden(true)
            Text(progress.explanation)
                .font(Theme.caption).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceLG)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
        .accessibilityElement(children: .combine)
    }

    private func unlockTitle(_ progress: ScoreUnlockProgress) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
            Image(systemName: "lock").font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            Text(progress.title)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func unlockCount(_ progress: ScoreUnlockProgress) -> some View {
        Text(progress.countLabel)
            .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
            .monospacedDigit()
            // One line at its own width, never cut short ("4 of 10" is short at any text size).
            .fixedSize()
    }

    private func climbCard(_ climb: RevealClimb) -> some View {
        RevealClimbCard(position: result.position, title: result.title, climb: climb)
    }

    private var shareData: ShareCardData {
        ShareCardData(
            title: result.title, person: result.person,
            // Hidden until night scores unlock; a nil score hides the number on the card.
            score: result.showNightScore ? result.nightScore : nil,
            dateLabel: result.date.isEmpty ? "" : formatDateLabel(result.date),
            venues: result.stops.map { (name: $0.name, category: $0.category) },
            photoURLs: [],
            bandLabel: result.bucket.map { band(for: $0).label }
        )
    }
}

/// The two-row ranking on the reveal: the new night with an up arrow, and the night it moved past.
/// At accessibility text sizes each row's rank (and the arrow) sits on a line above the title, so
/// the title gets the row's full width: "#3 | Noah's / Friday / night | ↑" stacked one word per
/// line at AX3. Standard sizes keep rank, title and arrow on one line.
struct RevealClimbCard: View {
    let position: Int
    let title: String
    let climb: RevealClimb
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Whether the rank and arrow go on their own line above the title.
    static func ranksAboveTitle(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            row(rank: Text("#\(position)").fontWeight(.semibold).foregroundColor(Theme.accent),
                title: Text(title).fontWeight(.semibold),
                sub: "New", arrow: true)
            Rectangle().fill(Theme.border).frame(height: 1)
            row(rank: Text("#\(climb.nowPosition)").foregroundColor(Theme.textSecondary),
                title: Text(climb.title),
                sub: "Was #\(climb.wasPosition)", arrow: false)
        }
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func row(rank: Text, title: Text, sub: String, arrow: Bool) -> some View {
        let titleAndSub = VStack(alignment: .leading, spacing: 2) {
            title.font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        let arrowImage = Image(systemName: "arrow.up").foregroundColor(Theme.accent).accessibilityHidden(true)
        Group {
            if Self.ranksAboveTitle(at: typeSize) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.spaceMD) {
                        rank.font(Theme.body)
                        Spacer(minLength: 0)
                        if arrow { arrowImage }
                    }
                    titleAndSub
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Theme.spaceMD) {
                    rank.font(Theme.body)
                        .frame(minWidth: 36, alignment: .leading)
                    titleAndSub
                    Spacer(minLength: 0)
                    if arrow { arrowImage }
                }
            }
        }
        .padding(Theme.spaceMD)
    }
}
