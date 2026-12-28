import SwiftUI
import LoreCore

/// The rank sheet for a stop Edit Night just added. The stop is only in `db`, a copy of the
/// user's database: the app's own database and the server get it once it is ranked.
struct NewStopRanking {
    /// The user's database plus the new stop, unranked (`EditNightNewStops.rankingDatabase`).
    let db: AppDatabase
    /// The stop is placed. `ranked` is the sheet's copy of the database with it ranked.
    let onRanked: (_ ranked: AppDatabase) -> Void
    /// "Remove this stop": the stop is dropped and nothing is saved for it.
    let onRemove: () -> Void
}

/// Re-ranks a night or stop the user already ranked: the Loved / Fine / Meh step
/// (pre-selected with its current bucket), then the usual comparisons against the
/// other items in that bucket. Runs on a copy of the database; nothing is saved
/// until the comparison finishes, so closing at any point keeps the original order.
///
/// Also ranks a stop for the first time when Edit Night opens it after Save for a stop it
/// just added (`newStop`). That sheet can't be closed or swiped away: the stop is ranked,
/// or removed with "Remove this stop".
struct RerankView: View {
    let target: RerankTarget
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    /// Set only for a stop Edit Night just added.
    let newStop: NewStopRanking?
    @StateObject private var session: RankSession
    /// Opened over the nights kept from last time: their order may be old, so it isn't changed from here.
    @State private var openedOnSaved: Bool
    /// Drops the second half of a double tap, which would answer the next question.
    @State private var tapGate = AnswerTapGate()

    init(target: RerankTarget, model: AppModel, isPresented: Binding<Bool>,
         newStop: NewStopRanking? = nil) {
        self.target = target
        self.model = model
        _isPresented = isPresented
        self.newStop = newStop
        _openedOnSaved = State(initialValue: model.isShowingSavedLibrary)
        _session = StateObject(wrappedValue: RankSession(rerank: target, db: newStop?.db ?? model.db))
    }

    private var isNight: Bool {
        if case .night = target { return true }
        return false
    }

    /// No bucket yet: ranked for the first time, e.g. a stop just added in Edit Night.
    private var isFirstRank: Bool { session.isValid && session.originalBucket == nil }

    /// No close button and no swipe-down: the new stop is ranked or removed. A stop that turns
    /// out not to exist has nothing to rank, so that sheet can still be closed (`close`).
    private var mustRank: Bool { newStop != nil && session.isValid }

    private var copy: RerankCopy {
        RerankCopy(isNight: isNight, firstRank: isFirstRank, mustRank: mustRank,
                   position: session.currentPositionText, nightTitle: session.flowTitle)
    }

    var body: some View {
        if openedOnSaved {
            NeedsConnection(title: copy.title, onClose: close)
        } else {
            ranking
        }
    }

    private var ranking: some View {
        let copy = self.copy
        return VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: copy.title,
                       sub: copy.subtitle,
                       onClose: mustRank ? nil : { close() })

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
                        onPick: { b in
                            guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                            LNHaptics.selection()
                            session.beginSearch(b)
                        }
                    )
                }

                if session.mode == "compare", let cards = session.compareCards() {
                    CompareCardView(newCard: cards.newCard, oppCard: cards.oppCard,
                                    canUndo: session.canUndo,
                                    onUndo: { LNHaptics.selection(); session.undoCompare() },
                                    onSkip: {
                                        guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                                        LNHaptics.selection()
                                        session.skipCompare()
                                    },
                                    onTooTough: {
                                        guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                                        LNHaptics.selection()
                                        session.tooTough()
                                    },
                                    newTag: copy.newTag) { newWins in
                        guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                        LNHaptics.play(.medium)
                        session.answerCompare(newIsBetter: newWins)
                    }
                }

                if mustRank, let newStop = newStop {
                    Button(action: {
                        FaceliftHaptics.answer(adds: false)
                        newStop.onRemove()
                        isPresented = false
                    }) {
                        Text("Remove this stop")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .padding(.vertical, Theme.spaceSM)
                            .minTapTarget()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.spaceSM)
                }
            }
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        // The session ranks a copy of model.db; a library load waits until this closes.
        .onAppear { model.rankingSessionStarted() }
        .onDisappear { model.rankingSessionEnded() }
        .interactiveDismissDisabled(mustRank)
        .onChange(of: session.finished) { _, finished in
            guard finished else { return }
            if let newStop = newStop {
                newStop.onRanked(session.work)
            } else {
                model.applyRerank(session.work, target: target)
            }
            isPresented = false
        }
    }

    /// The close button. A re-rank keeps the item where it was. A new stop's sheet only has
    /// one when there is nothing to rank, and then the stop is dropped, unsaved, so Edit Night
    /// doesn't open it again.
    private func close() {
        newStop?.onRemove()
        isPresented = false
    }
}
