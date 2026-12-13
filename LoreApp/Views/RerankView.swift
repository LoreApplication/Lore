import SwiftUI
import LoreCore

/// Re-ranks a night the user already ranked: the Loved / Fine / Meh step (pre-selected with
/// its current bucket), then the usual comparisons against the other nights in that bucket.
/// Runs on a copy of the database; nothing is saved until the comparison finishes, so closing
/// at any point keeps the original order. Stops are never ranked here (or anywhere): their
/// star is the only per-stop signal.
struct RerankView: View {
    let target: RerankTarget
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    @StateObject private var session: RankSession

    init(target: RerankTarget, model: AppModel, isPresented: Binding<Bool>) {
        self.target = target
        self.model = model
        _isPresented = isPresented
        _session = StateObject(wrappedValue: RankSession(rerank: target, db: model.db))
    }

    /// No bucket yet: ranked for the first time.
    private var isFirstRank: Bool { session.isValid && session.originalBucket == nil }

    private var copy: RerankCopy {
        RerankCopy(firstRank: isFirstRank, position: session.currentPositionText)
    }

    var body: some View {
        let copy = self.copy
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: copy.title,
                       sub: copy.subtitle,
                       onClose: { isPresented = false })

            if !session.isValid {
                Text("This night isn't in your rankings anymore.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                Spacer()
            } else {
                if session.mode == "eveningTriage" {
                    TriageCardView(
                        name: session.flowTitle,
                        person: session.flowPerson,
                        hint: copy.hint,
                        seed: session.originalBucket,
                        seedLabel: "current",
                        onPick: { b in session.beginSearch(b) }
                    )
                }

                if session.mode == "compare", let cards = session.compareCards() {
                    CompareCardView(newCard: cards.newCard, oppCard: cards.oppCard,
                                    canUndo: session.canUndo,
                                    onUndo: { session.undoCompare() },
                                    onSkip: { session.skipCompare() },
                                    onTooTough: { session.tooTough() },
                                    newTag: copy.newTag) { newWins in
                        session.answerCompare(newIsBetter: newWins)
                    }
                }
            }
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        // The session ranks a copy of model.db; a library load waits until this closes.
        .onAppear { model.rankingSessionStarted() }
        .onDisappear { model.rankingSessionEnded() }
        .onChange(of: session.finished) { _, finished in
            guard finished else { return }
            model.applyRerank(session.work)
            isPresented = false
        }
    }
}
