import SwiftUI
import LoreCore

struct RankStepView: View {
    @Binding var flow: FlowState
    /// Lore accounts tagged in the add flow, staged on the night as it commits.
    let tags: TagDraft
    @ObservedObject var model: AppModel
    @StateObject private var session: RankSession

    init(flow: Binding<FlowState>, tags: TagDraft, model: AppModel) {
        _flow = flow
        self.tags = tags
        self.model = model
        _session = StateObject(wrappedValue: RankSession(flow: flow.wrappedValue, db: model.db))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(
                title: "How did it stack up?",
                sub: session.stage == "venue"
                    ? "Stop \(session.stopIdx + 1) of \(session.newStops.count) · \(session.curCategory?.label ?? "")"
                    : "Now the night as a whole"
            )
            ProgressDots(done: session.progress.done, total: session.progress.total).padding(.bottom, 18)

            if session.mode == "triage" || session.mode == "eveningTriage" {
                TriageCardView(
                    name: session.mode == "triage" ? session.curName : session.flowTitle,
                    isEvening: session.mode == "eveningTriage",
                    person: session.flowPerson,
                    hint: session.mode == "eveningTriage"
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
        .onChange(of: session.finished) { _, finished in
            if finished, let result = session.result {
                stageTags()
                // Before commit: commit starts syncNight, which claims these once stop ids exist.
                stageStopPhotos()
                model.commit(session.work, addedId: session.eveningId, pendingPhotos: flow.photos)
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

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Theme.spaceXS) {
                if isEvening {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles").foregroundColor(Theme.accent).font(Theme.caption)
                        Text("The whole night").font(Theme.caption).bold().foregroundColor(Theme.accent)
                    }.padding(.bottom, 6)
                }
                Text(name)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                if isEvening {
                    Text("with \(person)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(26)
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(isEvening ? Theme.accent : Theme.border, lineWidth: 2))
            .cornerRadius(Theme.radiusLG)

            if let hint = hint {
                Text(hint)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .padding(Theme.spaceMD).frame(maxWidth: .infinity)
                    .background(Theme.accentWash).cornerRadius(Theme.radiusMD)
                    .padding(.top, Theme.spaceMD)
            }

            Spacer(minLength: 24)

            Text(isEvening ? "Overall, how did it feel?" : "Your gut take?")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .padding(.bottom, Theme.spaceMD)

            VStack(spacing: 9) {
                ForEach([Bucket.loved, .fine, .meh], id: \.self) { b in
                    let info = band(for: b)
                    Button(action: { onPick(b) }) {
                        HStack(spacing: 10) {
                            Circle().fill(info.color).frame(width: 9, height: 9)
                            Text(info.label).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            Spacer()
                            if seed == b {
                                Text(seedLabel).font(Theme.caption).fontWeight(.semibold).foregroundColor(info.color)
                            }
                        }
                        .padding(14)
                        .background(seed == b ? info.color.opacity(0.08) : Theme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(info.color, lineWidth: 1.5))
                        .cornerRadius(Theme.radiusMD)
                    }
                }
            }
        }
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

    var body: some View {
        VStack(spacing: 0) {
            Text("Which was better?")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .padding(.bottom, 14)
            Spacer()
            VStack(spacing: Theme.spaceMD) {
                ChoiceCardView(data: newCard, isNew: true, tag: newTag) { onChoose(true) }
                Text("vs").font(Theme.caption).italic().foregroundColor(Theme.textSecondary)
                ChoiceCardView(data: oppCard, isNew: false) { onChoose(false) }
            }
            HStack(spacing: 28) {
                Button(action: onUndo) {
                    Text("Undo").foregroundColor(canUndo ? Theme.accent : Theme.textSecondary.opacity(0.5))
                }
                .disabled(!canUndo)
                Button(action: onSkip) { Text("Skip").foregroundColor(Theme.accent) }
                Button(action: onTooTough) { Text("Too tough").foregroundColor(Theme.accent) }
            }
            .font(.system(size: 12.5))
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            Spacer()
        }
    }
}

struct ChoiceCardView: View {
    let data: CardData
    let isNew: Bool
    var tag: String = "new"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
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
                Text(data.sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
                if data.isNight, !data.stops.isEmpty {
                    WrapHStack(spacing: 5) {
                        ForEach(Array(data.stops.enumerated()), id: \.offset) { _, s in
                            Chip(name: s.name, icon: s.category.icon, highlight: s.highlight)
                        }
                    }.padding(.top, 9)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1.5))
            .cornerRadius(Theme.radiusLG)
        }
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
            let sub = revealSubtitle(dateLabel: result.date.isEmpty ? "" : formatDateLabel(result.date),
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
