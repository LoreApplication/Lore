import SwiftUI
import LoreCore

/// Re-ranks a night or stop the user already ranked: the Loved / Fine / Meh step
/// (pre-selected with its current bucket), then the usual comparisons against the
/// other items in that bucket. Runs on a copy of the database; nothing is saved
/// until the comparison finishes, so closing at any point keeps the original order.
///
/// Also ranks a stop for the first time when Edit Night opens it after Save for a stop it
/// just added. That sheet passes `onRemove`, and can't be closed or swiped away.
struct RerankView: View {
    let target: RerankTarget
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    /// Set only for a stop Edit Night just added. Its only way out without ranking:
    /// takes the stop off the night again, then the sheet closes.
    let onRemove: (() -> Void)?
    @StateObject private var session: RankSession

    init(target: RerankTarget, model: AppModel, isPresented: Binding<Bool>,
         onRemove: (() -> Void)? = nil) {
        self.target = target
        self.model = model
        _isPresented = isPresented
        self.onRemove = onRemove
        _session = StateObject(wrappedValue: RankSession(rerank: target, db: model.db))
    }

    private var isNight: Bool {
        if case .night = target { return true }
        return false
    }

    /// No bucket yet: ranked for the first time, e.g. a stop just added in Edit Night.
    private var isFirstRank: Bool { session.isValid && session.originalBucket == nil }

    /// No close button and no swipe-down: the stop is ranked or removed. A stop that turns
    /// out not to exist has nothing to rank, so that sheet can still be closed.
    private var mustRank: Bool { onRemove != nil && session.isValid }

    private var copy: RerankCopy {
        RerankCopy(isNight: isNight, firstRank: isFirstRank, mustRank: mustRank,
                   position: session.currentPositionText, nightTitle: session.flowTitle)
    }

    var body: some View {
        let copy = self.copy
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: copy.title,
                       sub: copy.subtitle,
                       onClose: mustRank ? nil : { isPresented = false })

            if !session.isValid {
                Text("This item isn't in your rankings anymore.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                Spacer()
            } else {
                if session.mode == "triage" || session.mode == "eveningTriage" {
                    TriageCardView(
                        name: isNight ? session.flowTitle : session.curName,
                        isEvening: isNight,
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

                if mustRank, let onRemove = onRemove {
                    Button(action: {
                        onRemove()
                        isPresented = false
                    }) {
                        Text("Remove this stop")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .padding(.vertical, Theme.spaceSM)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.spaceSM)
                }
            }
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        .interactiveDismissDisabled(mustRank)
        .onChange(of: session.finished) { _, finished in
            guard finished else { return }
            model.applyRerank(session.work)
            isPresented = false
        }
    }
}
