import SwiftUI

struct RankStepView: View {
    @Binding var flow: FlowState
    @ObservedObject var model: AppModel
    @StateObject private var session: RankSession

    init(flow: Binding<FlowState>, model: AppModel) {
        _flow = flow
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
                model.commit(session.work, addedId: session.eveningId, pendingPhotos: flow.photos)
                flow.result = result
                flow.phase = "reveal"
            }
        }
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
            VStack(spacing: 4) {
                if isEvening {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles").foregroundColor(Theme.rose).font(.system(size: 12))
                        Text("The whole night").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.rose)
                    }.padding(.bottom, 6)
                }
                Text(name)
                    .font(.system(size: 26, weight: .semibold, design: .serif))
                    .foregroundColor(Theme.ink)
                    .multilineTextAlignment(.center)
                if isEvening {
                    Text("with \(person)").font(.system(size: 13)).foregroundColor(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(26)
            .background(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(isEvening ? Theme.rose : Theme.line, lineWidth: 2))
            .cornerRadius(18)

            if let hint = hint {
                Text(hint)
                    .font(.system(size: 12.5)).foregroundColor(Theme.wine)
                    .padding(12).frame(maxWidth: .infinity)
                    .background(Theme.blush).cornerRadius(10)
                    .padding(.top, 12)
            }

            Spacer(minLength: 24)

            Text(isEvening ? "Overall, how did it feel?" : "Your gut take?")
                .font(.system(size: 13)).foregroundColor(Theme.muted)
                .padding(.bottom, 12)

            VStack(spacing: 9) {
                ForEach([Bucket.loved, .fine, .meh], id: \.self) { b in
                    let info = band(for: b)
                    Button(action: { onPick(b) }) {
                        HStack(spacing: 10) {
                            Circle().fill(info.color).frame(width: 9, height: 9)
                            Text(info.label).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.ink)
                            Spacer()
                            if seed == b {
                                Text(seedLabel).font(.system(size: 11, weight: .semibold)).foregroundColor(info.color)
                            }
                        }
                        .padding(14)
                        .background(seed == b ? info.color.opacity(0.08) : Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(info.color, lineWidth: 1.5))
                        .cornerRadius(13)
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
                .font(.system(size: 13.5, weight: .medium)).foregroundColor(Theme.muted)
                .padding(.bottom, 14)
            Spacer()
            VStack(spacing: 12) {
                ChoiceCardView(data: newCard, isNew: true, tag: newTag) { onChoose(true) }
                Text("vs").font(.system(size: 13, design: .serif)).italic().foregroundColor(Theme.muted)
                ChoiceCardView(data: oppCard, isNew: false) { onChoose(false) }
            }
            HStack(spacing: 28) {
                Button(action: onUndo) {
                    Text("Undo").foregroundColor(canUndo ? Theme.wine : Theme.muted.opacity(0.5))
                }
                .disabled(!canUndo)
                Button(action: onSkip) { Text("Skip").foregroundColor(Theme.wine) }
                Button(action: onTooTough) { Text("Too tough").foregroundColor(Theme.wine) }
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
                        Text(tag).font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Theme.rose).clipShape(Capsule())
                    }
                }
                Text(data.title).font(.system(size: 21, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                Text(data.sub).font(.system(size: 12.5)).foregroundColor(Theme.muted)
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
            .background(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line, lineWidth: 1.5))
            .cornerRadius(18)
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
                    .font(.system(size: 13)).foregroundColor(Theme.muted)
                Text(result.title)
                    .font(.system(size: 24, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)

                VStack(spacing: 2) {
                    if result.showNightScore {
                        Text(String(format: "%.1f", result.nightScore))
                            .font(.system(size: 72, weight: .semibold, design: .serif)).foregroundColor(band.color)
                        Text("\(band.label) · ranked #\(result.position) of \(result.total)")
                            .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    } else {
                        // Scores are still locked: show the rank and the bucket, no number.
                        Text("#\(result.position)")
                            .font(.system(size: 72, weight: .semibold, design: .serif)).foregroundColor(band.color)
                        Text("\(band.label) · of \(result.total)")
                            .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    }
                }
                .padding(.vertical, 20)

                // The delta compares night and stop numbers, so it needs both unlocked.
                if delta != 0 && result.showNightScore && result.showStopScores {
                    Group {
                        if delta > 0 {
                            (Text("Your gut put it ") +
                             Text("\(abs(delta), specifier: "%.1f") above").foregroundColor(Theme.rose).fontWeight(.bold) +
                             Text(" its stop average — the night was more than its parts."))
                        } else {
                            (Text("Your gut put it ") +
                             Text("\(abs(delta), specifier: "%.1f") below").foregroundColor(Theme.muted).fontWeight(.bold) +
                             Text(" the stop average. Off night, even with good spots."))
                        }
                    }
                    .font(.system(size: 13)).foregroundColor(Theme.ink)
                    .padding(14).frame(maxWidth: .infinity)
                    .background(Color.white).cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text("THE STOPS").font(.system(size: 11.5, weight: .bold)).foregroundColor(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 8).padding(.top, 18)
                    ForEach(Array(result.stops.enumerated()), id: \.offset) { _, s in
                        let sb = displayBand(bucket: s.bucket, score: s.score,
                                             scoresVisible: result.showStopScores)
                        HStack(spacing: 10) {
                            Image(systemName: s.category.icon).foregroundColor(s.highlight ? Theme.amber : Theme.rose)
                            HStack(spacing: 4) {
                                Text(s.name).font(.system(size: 14, weight: .medium)).foregroundColor(Theme.ink)
                                if let st = s.subtype { Text("· \(st)").font(.system(size: 13)).foregroundColor(Theme.muted) }
                                if s.highlight { Image(systemName: "star.fill").font(.system(size: 10)).foregroundColor(Theme.amber) }
                            }
                            Spacer()
                            if result.showStopScores {
                                Text(s.score != nil ? String(format: "%.1f", s.score!) : "—")
                                    .font(.system(size: 15, weight: .semibold, design: .serif)).foregroundColor(sb.color)
                            } else {
                                Text(s.bucket != nil ? sb.label : "—")
                                    .font(.system(size: 12.5, weight: .semibold)).foregroundColor(sb.color)
                            }
                        }
                        .padding(.vertical, 10)
                        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
                    }
                }

                PrimaryButton(title: "See it in your rankings") { onDone() }
                    .padding(.top, 20)
            }
        }
    }
}
