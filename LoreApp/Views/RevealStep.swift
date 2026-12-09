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
        // The session ranks a copy of model.db; a library load waits until this closes.
        .onAppear { model.rankingSessionStarted() }
        .onDisappear { model.rankingSessionEnded() }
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

struct RevealStepView: View {
    let result: RevealResult
    let onDone: () -> Void
    var body: some View {
        let band = displayBand(bucket: result.bucket, score: result.nightScore,
                               scoresVisible: result.showNightScore)
        let delta = RankingEngine.roundScore(result.nightScore - result.aggregate)
        ScrollView {
            VStack(spacing: 0) {
                Text("YOUR NIGHT WITH \(result.person.uppercased())")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                Text(result.title)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                    .padding(.top, Theme.spaceXS)

                VStack(spacing: 2) {
                    if result.showNightScore {
                        Text(String(format: "%.1f", result.nightScore))
                            .font(Theme.display).foregroundColor(band.color)
                        Text("\(band.label) · ranked #\(result.position) of \(result.total)")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    } else {
                        // Scores are still locked: show the rank and the bucket, no number.
                        Text("#\(result.position)")
                            .font(Theme.display).foregroundColor(band.color)
                        Text("\(band.label) · of \(result.total)")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                }
                .padding(.vertical, 20)

                // The delta compares night and stop numbers, so it needs both unlocked.
                if delta != 0 && result.showNightScore && result.showStopScores {
                    Group {
                        if delta > 0 {
                            (Text("Your gut put it ") +
                             Text("\(abs(delta), specifier: "%.1f") above").foregroundColor(Theme.accent).fontWeight(.bold) +
                             Text(" its stop average — the night was more than its parts."))
                        } else {
                            (Text("Your gut put it ") +
                             Text("\(abs(delta), specifier: "%.1f") below").foregroundColor(Theme.textSecondary).fontWeight(.bold) +
                             Text(" the stop average. Off night, even with good spots."))
                        }
                    }
                    .font(Theme.body).foregroundColor(Theme.text)
                    .padding(14).frame(maxWidth: .infinity)
                    .background(Theme.surface).cornerRadius(Theme.radiusMD)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text("THE STOPS").font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, Theme.spaceSM).padding(.top, 18)
                    ForEach(Array(result.stops.enumerated()), id: \.offset) { _, s in
                        let sb = displayBand(bucket: s.bucket, score: s.score,
                                             scoresVisible: result.showStopScores)
                        HStack(spacing: 10) {
                            Image(systemName: s.category.icon).foregroundColor(s.highlight ? Theme.accent : Theme.accent)
                            HStack(spacing: Theme.spaceXS) {
                                Text(s.name).font(Theme.body).foregroundColor(Theme.text)
                                if let st = s.subtype { Text("· \(st)").font(Theme.caption).foregroundColor(Theme.textSecondary) }
                                if s.highlight { Image(systemName: "star.fill").font(Theme.caption).foregroundColor(Theme.accent) }
                            }
                            Spacer()
                            if result.showStopScores {
                                Text(s.score != nil ? String(format: "%.1f", s.score!) : "—")
                                    .font(Theme.score).foregroundColor(sb.color)
                            } else {
                                Text(s.bucket != nil ? sb.label : "—")
                                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(sb.color)
                            }
                        }
                        .padding(.vertical, 10)
                        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                    }
                }

                PrimaryButton(title: "See it in your rankings") { onDone() }
                    .padding(.top, 20)
            }
        }
    }
}
