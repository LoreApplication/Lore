import SwiftUI

/// Re-ranks a night or stop the user already ranked: the Loved / Fine / Meh step
/// (pre-selected with its current bucket), then the usual comparisons against the
/// other items in that bucket. Runs on a copy of the database; nothing is saved
/// until the comparison finishes, so closing at any point keeps the original order.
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

    private var isNight: Bool {
        if case .night = target { return true }
        return false
    }

    /// No bucket yet: a stop just added in Edit Night, ranked for the first time.
    private var isFirstRank: Bool { session.isValid && session.originalBucket == nil }

    private var subtitle: String {
        let place = session.currentPositionText.map { "Now \($0)" }
        if isNight { return place ?? "Rank this night again" }
        let parts = [place, session.flowTitle.isEmpty ? nil : "from \(session.flowTitle)"].compactMap { $0 }
        return parts.isEmpty ? "Rank this stop again" : parts.joined(separator: " · ")
    }

    private var title: String {
        if isNight { return isFirstRank ? "Rank this night" : "Re-rank this night" }
        return isFirstRank ? "Rank this stop" : "Re-rank this stop"
    }

    private var hint: String {
        isFirstRank
            ? "Pick a bucket, then compare it with the others in it. Close to leave it unranked."
            : "Pick a bucket, then compare it with the others in it. Close to keep it where it is."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: title,
                       sub: subtitle,
                       onClose: { isPresented = false })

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
                        hint: hint,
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
                                    newTag: "re-rank") { newWins in
                        session.answerCompare(newIsBetter: newWins)
                    }
                }
            }
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        .onChange(of: session.finished) { _, finished in
            guard finished else { return }
            model.applyRerank(session.work)
            isPresented = false
        }
    }
}
