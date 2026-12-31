import SwiftUI
import LoreCore

/// The reveal's "Great night · 8.6" under the night's rank. When the pair doesn't fit on one line
/// (accessibility sizes), the score goes on its own line without the dot: wrapped, the line
/// started with "· 8.6".
struct RevealScoreLine: View {
    let label: String
    let color: Color
    /// "8.6", or nil when the night's score isn't shown.
    let score: String?

    private var labelText: Text {
        Text(label).foregroundColor(color).fontWeight(.semibold)
    }

    var body: some View {
        if let score {
            ViewThatFits(in: .horizontal) {
                (labelText + Text(RankFunCopy.dot + score).foregroundColor(Theme.textSecondary))
                    .font(Theme.body)
                VStack(alignment: .leading, spacing: 2) {
                    labelText.font(Theme.body)
                    Text(score).font(Theme.body).foregroundColor(Theme.textSecondary)
                }
            }
        } else {
            labelText.font(Theme.body)
        }
    }
}

struct RankStepView: View {
    @Binding var flow: FlowState
    @ObservedObject var model: AppModel
    /// Shows a close button. Nothing is saved until ranking finishes, so closing loses nothing.
    var onClose: (() -> Void)? = nil
    /// Back to the night's page, on the first question of a new night. Undo is there after an answer.
    var onBack: (() -> Void)? = nil
    /// Made by the add flow (which keeps it) only once the library has loaded, so the night is
    /// ranked against every night you have (`AppModel.newNightRankSession`).
    @ObservedObject private var session: RankSession

    init(flow: Binding<FlowState>, session: RankSession, model: AppModel,
         onClose: (() -> Void)? = nil, onBack: (() -> Void)? = nil) {
        _flow = flow
        self.model = model
        self.onClose = onClose
        self.onBack = onBack
        _session = ObservedObject(wrappedValue: session)
    }

    /// Drops the second half of a double tap, which would answer the next question.
    @State private var tapGate = AnswerTapGate()

    var body: some View {
        Group {
            if session.ranker != nil {
                RankFunFlowView(session: session, onClose: session.canLeave ? onClose : nil,
                                onBack: session.canLeave ? onBack : nil, guesses: guesses,
                                onChangePlace: { venueId, place in changePlace(venueId, to: place) })
            } else {
                // A suggested past night (#231): one take for the night, on the bucket-then-compare UI.
                VStack(alignment: .leading, spacing: 0) {
                    StepHeader(
                        title: "How did it stack up?",
                        sub: session.stage == "venue"
                            ? "Stop \(session.stopIdx + 1) of \(session.newStops.count) · \(session.curCategory?.label ?? "")"
                            : session.oneTake ? "The night as a whole" : "Now the night as a whole",
                        onClose: session.canLeave ? onClose : nil
                    )
                    // One take is one step, so there is no progress to show.
                    if !session.oneTake {
                        ProgressDots(done: session.progress.done, total: session.progress.total).padding(.bottom, Theme.spaceLG)
                    }

                    if session.mode == "triage" || session.mode == "eveningTriage" {
                        TriageCardView(
                            name: session.mode == "triage" ? session.curName : session.flowTitle,
                            isEvening: session.mode == "eveningTriage",
                            person: session.flowPerson,
                            hint: triageHint,
                            // One take suggests nothing. In the full ranking, a take picked on the card is
                            // marked on its stop.
                            seed: session.oneTake ? nil
                                : session.mode == "eveningTriage" ? session.seedBucket : session.curStopTake,
                            seedLabel: session.mode == "eveningTriage" ? "suggested" : "your pick",
                            linkTitle: session.canRankEveryStop ? Self.rankEveryStopAction : nil,
                            onLink: { session.rankEveryStop() },
                            onPick: { b in
                                guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                                FaceliftHaptics.answer()
                                session.beginSearch(b)
                            }
                        )
                    }

                    if let cards = session.faceOff() {
                        // The same two photos to tap as on a night you log yourself.
                        RankCompareView(newCard: cards.new, oppCard: cards.other, chip: nil,
                                        question: session.stage == "venue" ? RankFunCopy.compareQuestion : RankFunCopy.nightQuestion,
                                        nightChip: nil, canUndo: session.canUndo, newTag: nil,
                                        onPick: { session.answerCompare(newIsBetter: $0) },
                                        onSkip: { session.skipCompare() }, onTooTough: { session.tooTough() },
                                        onUndo: { session.undoCompare() })
                            .id("\(session.curId)-\(session.revision)")
                            // It has its own edges.
                            .padding(.horizontal, -LN.edge)
                    } else if session.mode == "compare", let cards = session.compareCards() {
                        CompareCardView(newCard: cards.newCard, oppCard: cards.oppCard,
                                        canUndo: session.canUndo,
                                        onUndo: { session.undoCompare() },
                                        onSkip: {
                                            guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                                            FaceliftHaptics.selection()
                                            session.skipCompare()
                                        },
                                        onTooTough: {
                                            guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                                            FaceliftHaptics.selection()
                                            session.tooTough()
                                        }) { newWins in
                            guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                            FaceliftHaptics.answer()
                            session.answerCompare(newIsBetter: newWins)
                        }
                    }
                }
                .task { await session.loadPhotos() }
            }
        }
        // The session ranks a copy of model.db; a library load waits until this closes.
        .onAppear {
            model.rankingSessionStarted()
            session.giveKnownTake()
            // Encoded while the night is ranked, so saving it at the end has only bytes to write.
            UploadJPEGs.warm(uploadPhotos)
        }
        .onDisappear { model.rankingSessionEnded() }
        .onChange(of: session.finished) { _, finished in
            if finished { saveRankedNight() }
        }
        // Rating a best guess confirms it (`BestGuess.standing`).
        .onChange(of: session.ranker?.bands) { _, bands in
            guard let bands else { return }
            let rated = Set(bands.keys)
            for m in Self.matchedStops(session, drafts: flow.stops) where m.draft.bestGuess && rated.contains(m.venue.id) {
                if let i = flow.stops.firstIndex(where: { $0.tmpId == m.draft.tmpId }) { flow.stops[i].bestGuess = false }
            }
        }
    }

    /// Tonight's best guesses by venue id, with the other places nearby for "Where were you?".
    private var guesses: [String: [DraftPlaceCandidate]] {
        var out: [String: [DraftPlaceCandidate]] = [:]
        for m in Self.matchedStops(session, drafts: flow.stops) where m.draft.bestGuess {
            out[m.venue.id] = BestGuess.offered(m.draft.guessAlternatives, kind: m.venue.category, of: { $0.category })
        }
        return out
    }

    /// "Change" on a gut card: the stop becomes the place picked, on the night and in the ranking.
    private func changePlace(_ venueId: String, to place: ImportPlace) {
        // Found before the session changes: a stop is matched to its draft by its name.
        let matched = Self.matchedStops(session, drafts: flow.stops).first { $0.venue.id == venueId }
        session.changePlace(of: venueId, to: place)
        guard let m = matched, let v = session.work.items[venueId],
              let i = flow.stops.firstIndex(where: { $0.tmpId == m.draft.tmpId }) else { return }
        flow.stops[i].name = v.name
        flow.stops[i].category = v.category
        flow.stops[i].subtype = v.subtype
        flow.stops[i].area = v.area
        flow.stops[i].price = v.price
        flow.stops[i].latitude = v.latitude
        flow.stops[i].longitude = v.longitude
        flow.stops[i].bestGuess = false
        flow.stops[i].fill = nil
    }

    /// Every photo that goes up with the night: its stops' and its own.
    private var uploadPhotos: [UIImage] { flow.stops.flatMap(\.photos) + flow.photos }

    /// Ranking finished: the night is saved, at once when its photos are encoded already and it
    /// has none of its own. Otherwise the encoding, and writing the night's photos to disk, happen
    /// off the main thread first. A library load is held back meanwhile (`rankingSessionStarted`),
    /// so the night isn't saved over one.
    @MainActor
    private func saveRankedNight() {
        guard session.result != nil else { return }
        let photos = uploadPhotos
        let nightPhotos = flow.photos
        guard !nightPhotos.isEmpty || !UploadJPEGs.missing(photos).isEmpty else {
            commitRankedNight()
            return
        }
        model.rankingSessionStarted()
        Task { @MainActor in
            await UploadJPEGs.encode(photos)
            let written = await model.writeNightPhotos(nightPhotos)
            commitRankedNight(writtenPhotos: written)
            model.rankingSessionEnded()
        }
    }

    @MainActor
    private func commitRankedNight(writtenPhotos: WrittenPhotos? = nil) {
        guard var result = session.result else { return }
        let matched = Self.matchedStops(session, drafts: flow.stops)
        // Before commit: commit starts syncNight, which claims these once stop ids exist.
        stageStopPhotos(matched)
        model.commit(session.work, addedId: session.eveningId, pendingPhotos: flow.photos,
                     writtenPhotos: writtenPhotos, taggedFromNightId: flow.taggedFromNightId)
        // The share card on the reveal uses the photos on the phone: they upload a moment
        // after the night saves, so the server doesn't have them yet (BB-40).
        // On your side of a friend's night, the ones you just added to it.
        let added = NightAddFinder.shared.known(flow.taggedFromNightId)?.lastAdded ?? []
        result.photos = revealPhotos(matched, nightPhotos: flow.photos + added)
        flow.result = result
        flow.phase = "reveal"
    }

    /// On a suggested past night: ranks its stops one by one instead.
    static let rankEveryStopAction = "Rank every stop"

    private var triageHint: String? {
        if session.oneTake { return session.stage == "venue" ? nil : session.sameTakeNote }
        guard session.mode == "eveningTriage", !session.newStops.isEmpty else { return nil }
        return session.stopScoresVisible
            ? "Its stops average \(String(format: "%.1f", session.agg)) — but a night is more than its parts."
            : "You've ranked the stops — but a night is more than its parts."
    }

    /// The new night's stops, each with the draft it was logged from (`draftsForStops`).
    static func matchedStops(_ session: RankSession, drafts: [StopDraft]) -> [DraftedStop] {
        matchedStops(work: session.work, eveningId: session.eveningId, drafts: drafts)
    }

    /// The stops of night `eveningId` in `work`, each with the draft it was logged from.
    static func matchedStops(work: AppDatabase, eveningId: String, drafts: [StopDraft]) -> [DraftedStop] {
        guard let ev = work.evenings[eveningId] else { return [] }
        // Same list commit sends to syncNight, so the offset is the stop's sort_order.
        let venues = ev.stopIds.compactMap { work.items[$0] }
        return draftsForStops(venues: venues, drafts: drafts, highlights: work.highlights)
    }

    /// Queues each stop's photos as JPEG for the new night, in `stopIds` order (= `sort_order`).
    @MainActor
    private func stageStopPhotos(_ matched: [DraftedStop]) {
        let groups = Self.stopPhotoGroups(matched)
        if !groups.isEmpty { StopPhotoUploads.shared.stage(groups, nightId: session.eveningId) }
    }

    /// Each stop's photos as JPEG, for the night `eveningId` in `work` (a logged or imported night).
    static func stopPhotoGroups(flow: FlowState, work: AppDatabase, eveningId: String) -> [StopPhotoGroup] {
        stopPhotoGroups(matchedStops(work: work, eveningId: eveningId, drafts: flow.stops))
    }

    /// Each matched stop's photos as JPEG; a stop with none is left out.
    static func stopPhotoGroups(_ matched: [DraftedStop]) -> [StopPhotoGroup] {
        var groups: [StopPhotoGroup] = []
        for m in matched {
            let jpegs = m.draft.photos.compactMap { $0.uploadJPEG() }
            if !jpegs.isEmpty {
                groups.append(StopPhotoGroup(localStopId: m.venue.id, stopName: m.venue.name,
                                             sortOrder: m.order, jpegs: jpegs))
            }
        }
        return groups
    }
}

/// One of a new night's stops and the draft it was logged from.
struct DraftedStop {
    /// The stop's place in `stopIds`: its `sort_order`, and its index in `RevealResult.stops`.
    let order: Int
    let venue: Venue
    let draft: StopDraft
}

/// Pairs each venue (in `stopIds` order) with the draft it was logged from. RankSession built the
/// venues from the drafts without keeping `tmpId`, so each is matched back by name + time, then
/// category and star. A draft is used once, so two identical stops don't share photos. A venue
/// with no draft left is skipped.
func draftsForStops(venues: [Venue], drafts: [StopDraft], highlights: Set<String>) -> [DraftedStop] {
    var drafts = drafts
    var out: [DraftedStop] = []
    for (order, v) in venues.enumerated() {
        let same = drafts.indices.filter { drafts[$0].name == v.name && drafts[$0].timeMinutes == v.timeMinutes }
        let starred = highlights.contains(v.id)
        guard let pick = same.first(where: { drafts[$0].category == v.category && drafts[$0].highlight == starred })
                ?? same.first else { continue }
        out.append(DraftedStop(order: order, venue: v, draft: drafts.remove(at: pick)))
    }
    return out
}

/// The photos for the reveal's share card: each stop's photos in stop order, then the night's
/// other photos (the order the Nights tab's card uses).
func revealPhotos(_ matched: [DraftedStop], nightPhotos: [UIImage]) -> [RevealPhoto] {
    matched.sorted { $0.order < $1.order }
        .flatMap { m in m.draft.photos.map { RevealPhoto(image: $0.uploadSized, stop: m.order) } }
        + nightPhotos.map { RevealPhoto(image: $0.uploadSized, stop: nil) }
}

/// The rank step before your nights have loaded (`RankStepGate`). A new night is ranked
/// against all of them, so it waits here: a spinner while they load, Try again if loading failed.
/// Same header as the rank step, so the screen settles into ranking without a jump.
struct RankWaitView: View {
    let gate: RankStepGate
    let onRetry: () -> Void
    /// Back to the night's details (kept as they were).
    var onBack: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?",
                       sub: gate == .loading ? "Loading your nights…" : nil,
                       onBack: onBack, onClose: onClose)
            ScrollView {
                switch gate {
                case .loading:
                    // The header above already says what's loading.
                    ScreenStateMark(screen: .nights).frame(maxWidth: .infinity).padding(.vertical, 50)
                case .failed:
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        Text("Couldn't load your nights. A new night is ranked against them, so check your connection and try again.")
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(action: onRetry) {
                            Text("Try again")
                                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .rank:
                    // Only for the moment before the session is made: the header alone.
                    EmptyView()
                }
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
    /// A text link under the options, when there is one.
    var linkTitle: String? = nil
    var onLink: () -> Void = {}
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
                    .accessibilityIdentifier("rank.bucket.\(b.rawValue)")
                }
            }

            if let hint = hint, TriageCardView.hintBelowOptions(at: typeSize) {
                hintView(hint).padding(.top, Theme.spaceLG)
            }

            if let linkTitle {
                TextLinkButton(title: linkTitle, action: onLink).padding(.top, Theme.spaceMD)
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
        .accessibilityIdentifier(isNew ? "rank.compare.new" : "rank.compare.other")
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
    /// Laid out by `MetaFlow`, which wraps between segments only and draws a dot only between
    /// two segments on the same row, so no row starts or ends with one.
    private func subLine(tagged: Bool) -> some View {
        var segments = Self.metaSegments(data.sub).map { Text($0) }
        if tagged { segments.insert(Text(tag).bold().foregroundColor(Theme.accent), at: 0) }
        var spoken = Self.metaSegments(data.sub)
        if tagged { spoken.insert(tag, at: 0) }
        return MetaLine(segments: segments, spokenLabel: spoken.joined(separator: ", "))
    }

    /// The segments of a " · " line: "Dec 6, 2026 · with Sam" is ["Dec 6, 2026", "with Sam"].
    static func metaSegments(_ line: String) -> [String] {
        line.components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// One meta line: its segments flow left to right and wrap between segments, with a dot
    /// between two segments on the same row. VoiceOver reads the line once, without the dots.
    struct MetaLine: View {
        let segments: [Text]
        let spokenLabel: String
        /// Centers each row, for a centered header. Rows start at the left edge otherwise.
        let centered: Bool
        /// The space on each side of a dot, scaled with the text.
        @ScaledMetric(relativeTo: .caption) private var gap: CGFloat = 4

        init(segments: [Text], spokenLabel: String, centered: Bool = false) {
            self.segments = segments
            self.spokenLabel = spokenLabel
            self.centered = centered
        }

        /// A " · " line as one string: "9 PM · 3 photos".
        init(line: String, centered: Bool = false) {
            let parts = ChoiceCardView.metaSegments(line)
            self.init(segments: parts.map { Text($0) }, spokenLabel: parts.joined(separator: ", "), centered: centered)
        }

        var body: some View {
            if !segments.isEmpty {
                MetaFlow(gap: gap, centered: centered) {
                    ForEach(segments.indices, id: \.self) { i in
                        if i > 0 {
                            Text("·")
                                .fixedSize()
                                // A dot the layout leaves off (at a row's start or end) is given no
                                // room, and clipping makes sure none of it shows.
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                                .clipped()
                                .accessibilityHidden(true)
                        }
                        segments[i].fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenLabel)
            }
        }
    }

    /// A flow layout for "a · b · c" lines. Its subviews alternate segment, dot, segment, dot,
    /// segment. Segments go left to right and wrap only between segments (a segment wider than a
    /// whole row wraps inside itself, on a row of its own). A dot is drawn only between two
    /// segments on the same row: never at a row's start or end. Rows align on the first baseline.
    /// #126 has the same layout for spot rows (`SpotRow.MetaFlow`); consolidate once both merge.
    struct MetaFlow: Layout {
        var gap: CGFloat
        var rowSpacing: CGFloat = 0
        var centered = false

        enum Item: Equatable {
            case segment(Int)
            /// The dot after segment `n`, before segment `n + 1`.
            case separator(Int)
        }

        /// Breaks segments of the given widths into rows no wider than `maxWidth`. Pure, so it
        /// can be tested without drawing.
        static func rows(segmentWidths: [CGFloat], separatorWidth: CGFloat, gap: CGFloat,
                         maxWidth: CGFloat) -> [[Item]] {
            var rows: [[Item]] = []
            var row: [Item] = []
            var x: CGFloat = 0
            for (i, width) in segmentWidths.enumerated() {
                if row.isEmpty {
                    row = [.segment(i)]
                    x = min(width, maxWidth)
                    continue
                }
                let joined = x + gap + separatorWidth + gap + width
                if joined <= maxWidth + 0.5 {
                    row += [.separator(i - 1), .segment(i)]
                    x = joined
                } else {
                    rows.append(row)
                    row = [.segment(i)]
                    x = min(width, maxWidth)
                }
            }
            if !row.isEmpty { rows.append(row) }
            return rows
        }

        private struct Arrangement {
            var frames: [Int: CGRect] = [:]
            var size: CGSize = .zero
            /// Baselines of the first and last rows, from the top of the layout.
            var firstBaseline: CGFloat?
            var lastBaseline: CGFloat?
        }

        private func subviewIndex(_ item: Item) -> Int {
            switch item {
            case .segment(let i): return 2 * i
            case .separator(let i): return 2 * i + 1
            }
        }

        private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> Arrangement {
            // Each subview's size when offered at most the row's width, and its first baseline.
            let measured: [(size: CGSize, baseline: CGFloat)] = subviews.map { sub in
                let ideal = sub.sizeThatFits(.unspecified)
                let proposal = ProposedViewSize(width: min(ideal.width, maxWidth), height: nil)
                let size = sub.sizeThatFits(proposal)
                return (size, sub.dimensions(in: proposal)[.firstTextBaseline])
            }
            let segmentCount = (subviews.count + 1) / 2
            let widths = (0..<segmentCount).map { measured[2 * $0].size.width }
            let separatorWidth = subviews.count > 1 ? measured[1].size.width : 0
            var result = Arrangement()
            var placed: [(indices: [Int], width: CGFloat)] = []
            var y: CGFloat = 0
            for row in Self.rows(segmentWidths: widths, separatorWidth: separatorWidth, gap: gap,
                                 maxWidth: maxWidth) {
                let indices = row.map(subviewIndex)
                let ascent = indices.map { measured[$0].baseline }.max() ?? 0
                let descent = indices.map { measured[$0].size.height - measured[$0].baseline }.max() ?? 0
                var x: CGFloat = 0
                for item in row {
                    let i = subviewIndex(item)
                    if case .separator = item { x += gap }
                    let size = measured[i].size
                    result.frames[i] = CGRect(x: x, y: y + ascent - measured[i].baseline,
                                              width: size.width, height: size.height)
                    x += size.width
                    if case .separator = item { x += gap }
                }
                placed.append((indices, x))
                result.size.width = max(result.size.width, x)
                if result.firstBaseline == nil { result.firstBaseline = y + ascent }
                result.lastBaseline = y + ascent
                y += ascent + descent + rowSpacing
            }
            result.size.height = max(0, y - rowSpacing)
            if centered {
                for row in placed {
                    for i in row.indices { result.frames[i]?.origin.x += (result.size.width - row.width) / 2 }
                }
            }
            return result
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            arrange(subviews, maxWidth: proposal.width ?? .infinity).size
        }

        /// Reports the text baselines, so a row number beside the line (`HStack(alignment:
        /// .firstTextBaseline)`) lines up with its first row of text. Without this a custom layout
        /// has no text baseline and the number sat above the name once the line wrapped.
        func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                               subviews: Subviews, cache: inout ()) -> CGFloat? {
            let arrangement = arrange(subviews, maxWidth: flowLayoutWidth(proposal: proposal, bounds: bounds))
            switch guide {
            case .firstTextBaseline: return arrangement.firstBaseline.map { bounds.minY + $0 }
            case .lastTextBaseline: return arrangement.lastBaseline.map { bounds.minY + $0 }
            default: return nil
            }
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let arrangement = arrange(subviews, maxWidth: flowLayoutWidth(proposal: proposal, bounds: bounds))
            for (i, sub) in subviews.enumerated() {
                if let frame = arrangement.frames[i] {
                    sub.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(frame.size))
                } else {
                    // A dot left off: no room, so nothing of it is drawn.
                    sub.place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
                }
            }
        }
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
            MetaLine(line: data.sub)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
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

/// The page after ranking (Noah, Dec 29 2026: one page that waits, not a stop after every place): the
/// night's photo or its sky, where it came among your nights, each place with its rank, then Share this
/// night and Done. "Who was there?" and the Hall of Fame are on it.
struct RevealStepView: View {
    let result: RevealResult
    /// Who was there as the night has it now; the result's until "Who was there?" has saved.
    var person: String? = nil
    let onDone: () -> Void
    /// To "Who was there?". Nil leaves the row out: an Only me night, or a friend's you ranked.
    var onWho: (() -> Void)? = nil
    /// People on the night from its own page who aren't on Lore: the row sends it to them instead.
    var sendTo: [String] = []
    /// Who joined the plan you sent for this evening and isn't on the night yet, by first name.
    var joinedPlan: [String] = []
    /// The night's photos have at least two faces in them and nobody is on it: the row asks who they were (`FacesAsk`).
    var asksAboutFaces: Bool = false
    /// Faces for the row to "Who was there?", as far as they're loaded.
    var faces: [WhoFaceSuggestion] = []
    /// One more thing tonight changed: "You're up to 5 nights with Ava".
    var moment: String? = nil
    /// False for an Only me night.
    var offersShare: Bool = true
    /// Your other nights' titles, for the Hall of Fame's "Make room" sheet.
    var nightTitle: (String) -> String? = { _ in nil }
    /// Adds what only the add flow knows to the share card: where the stops are.
    var cardScene: (ShareCardData) -> ShareCardData = { $0 }
    /// Screenshots of the Reduce Motion version (the environment value can't be set).
    var reduceMotionOverride: Bool? = nil
    /// False draws the page as it ends up, with no haptic: a screenshot, or back from "Who was there?".
    var animatesIn: Bool = true

    @State private var showShareCard = false
    /// Everything is in its place.
    @State private var settled = false
    /// The night was already in your Hall of Fame when this page came up: the orb doesn't fly.
    @State private var markedOnArrival = false
    @State private var viewportHeight: CGFloat = 0
    @ObservedObject private var hallOfFame = HallOfFameStore.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme

    private static let edge: CGFloat = 22
    private var reduceMotion: Bool {
        reduceMotionOverride ?? (systemReduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    private var here: Bool { settled || !animatesIn || MotionEnv.still }
    private var people: String { person ?? result.person }
    private var headline: ShareEnding.Headline {
        ShareEnding.headline(position: result.position, total: result.total, bucket: result.bucket,
                             passed: result.climb?.title, estimated: result.positionEstimated)
    }

    var body: some View {
        LNScreen(actionsTop: 8, actionsBottom: 10, onViewportHeight: { viewportHeight = $0 }) {
            VStack(alignment: .leading, spacing: 0) {
                nightBlock
                VStack(alignment: .leading, spacing: 0) {
                    rankLine.padding(.bottom, onWho == nil ? 10 : 14)
                    if let onWho { whoRow(onWho).padding(.bottom, 6) }
                    ForEach(Array(result.spots.enumerated()), id: \.element.id) { i, spot in
                        spotRow(spot).modifier(comesIn(i + 1))
                    }
                    if result.nightOnly {
                        InvitedNightStops(stops: result.stops.map { ($0.name, nil) }).modifier(comesIn(1))
                    }
                    after.modifier(comesIn(result.spots.count + 1))
                }
                .padding(.horizontal, Self.edge).padding(.top, 14)
                // Scrolled to its end, the Hall of Fame card can be last: room for its glow.
                .padding(.bottom, CGFloat(HallOfFameSeal.revealCardGap))
            }
            .overlayPreferenceValue(HallOfFameFlightKey.self) { orbOnPhoto($0) }
        } actions: {
            actionButtons
        }
        .background(LN.bg)
        .onAppear(perform: enter)
        .sheet(isPresented: $showShareCard) {
            ShareCardEditor(data: shareData, isPresented: $showShareCard)
        }
    }

    private func enter() {
        guard !settled else { return }
        markedOnArrival = HallOfFame.isMarked(result.nightId, in: hallOfFame.marks)
        if animatesIn { LNHaptics.play(RevealTier.of(bucket: result.bucket).haptics, after: reduceMotion ? 0.05 : 0.3) }
        settled = true
    }

    private func comesIn(_ order: Int) -> RevealEntrance {
        RevealEntrance(here: here, order: order, reduceMotion: reduceMotion, animates: animatesIn && !MotionEnv.still)
    }

    // MARK: The night, over its photo or its sky

    /// Three places and the buttons fit under it on one screen.
    private var heroHeight: CGFloat { min(360, max(230, (viewportHeight > 0 ? viewportHeight : 640) * 0.4)) }
    /// The page's own ground in dark mode, so the picture runs into it; the night's in light mode.
    private var ground: Color { colorScheme == .dark ? LN.bg : LN.nightGround }

    private var nightBlock: some View {
        let corner: CGFloat = colorScheme == .dark ? 0 : 34
        return VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 60)
            LinearGradient(colors: [ground.opacity(0), ground.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
            words
                .padding(.horizontal, Self.edge).padding(.bottom, colorScheme == .dark ? 0 : 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [ground.opacity(0.82), ground], startPoint: .top, endPoint: .bottom))
        }
        .frame(maxWidth: .infinity, minHeight: heroHeight)
        .background { picture }
        .overlay(alignment: .top) {
            // Where the Hall of Fame seal lands: over the picture, clear of the words.
            Color.clear.frame(height: 120).anchorPreference(key: HallOfFameFlightKey.self, value: .bounds) { ["photo": $0] }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner, style: .continuous))
    }

    private var picture: some View {
        ZStack {
            ground
            Color.clear.overlay {
                if let photo = result.photos.first?.image {
                    Image(uiImage: photo).resizable().scaledToFill()
                } else if let url = result.coverURL.flatMap(URL.init(string:)) {
                    CachedImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else {
                            LNSkyArt(seed: result.title + result.date, category: nil, stopCount: result.stopCount)
                        }
                    }
                } else {
                    LNSkyArt(seed: result.title + result.date, category: nil, stopCount: result.stopCount)
                }
            }
            .clipped()
        }
        .accessibilityHidden(true)
    }

    /// "saved · sat, dec 19 · with ava and leo".
    private var dayLine: String {
        ["saved", RankFunCopy.savedDateLine(date: result.date, stopCount: 0).replacingOccurrences(of: "\u{00A0}", with: " "),
         withLine(people) ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ").lowercased()
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 5) {
            OnlyMeDated(nightId: result.nightId, color: LN.nightText2) {
                Text(dayLine).lnMono(12).foregroundColor(LN.nightText2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(result.title)
                .lnSerif(34).tracking(-0.5).foregroundColor(LN.nightText)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Read with commas and the full date: "Friday dinner, Dec 4, 2026, with Sam, 1 stop".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([result.title,
                             revealSubtitle(dateLabel: result.date.isEmpty ? "" : formatDateLabelLong(result.date),
                                            person: people).replacingOccurrences(of: " · ", with: ", "),
                             result.stopCount > 0 ? "\(result.stopCount) stop\(result.stopCount == 1 ? "" : "s")" : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ") + OwnNightVisibility.shared.spokenSuffix(result.nightId))
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Where it came, and each place

    /// "#2 of all your nights", then "Great night · 8.6" and "Just ahead of Dinner at Dante".
    private var rankLine: some View {
        VStack(alignment: .leading, spacing: 4) {
            (Text(headline.rank.map { $0 + " " } ?? "").foregroundColor(LN.pink).fontWeight(.bold)
                + Text(headline.words).foregroundColor(LN.text))
                .ln(19, .medium)
                .fixedSize(horizontal: false, vertical: true)
            // A meh night leads with the night, never its grade.
            if let bucket = result.bucket, bucket != .meh {
                RevealScoreLine(label: RankFunCopy.nightBand(bucket), color: LN.text,
                                score: result.showNightScore ? String(format: "%.1f", result.nightScore) : nil)
            }
            ForEach(headline.lines, id: \.self) { line in
                Text(line).ln(15).foregroundColor(LN.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        // Simulator tests read the rank from this (LoreAppUITests).
        .accessibilityIdentifier("reveal.rank")
    }

    /// "#1  Employees Only / in your bars". The rank goes over the name at accessibility sizes.
    private func spotRow(_ spot: RevealSpot) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            Text(RankFunCopy.rankText(spot.placement)).lnSerif(30)
                .foregroundColor(spot.placement.position == 1 ? LN.pink : LN.text)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: typeSize.isAccessibilitySize ? nil : 68, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(spot.name).ln(17, .semibold).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(RankFunCopy.inYourList(spot.placement)).ln(14).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(LN.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Under the places

    private var after: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let moment {
                Text(moment).ln(15).foregroundColor(LN.text).fixedSize(horizontal: false, vertical: true)
            }
            if !result.nightId.isEmpty {
                HallOfFameAskCard(nightId: result.nightId, day: result.date, titleFor: nightTitle,
                                  animates: animatesIn && !reduceMotion)
            }
            // Every night but the first until scores unlock (design/v3 First5Reveal).
            if result.total == 1 {
                Text(RankFunCopy.firstLogNext).ln(15).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if revealShowsScoreUnlock(total: result.total, scoresVisible: result.showNightScore) {
                unlockCard(ScoreUnlockProgress(rankedCount: result.rankedNights))
            }
            if result.anyEstimated {
                Label(RankFunCopy.sharpen, systemImage: "sparkle")
                    .lnMono(11.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if result.bucket != .meh, let streak = RankFunCopy.streak(weeks: result.streakWeeks) {
                let heat = StreakHeatTier(weeks: result.streakWeeks)
                Label { Text(streak) } icon: { StreakFlame(heat: heat, font: .system(.footnote, weight: .bold)) }
                    .ln(13, .semibold).foregroundColor(heat.inkColor)
                    .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func whoRow(_ open: @escaping () -> Void) -> some View {
        Button {
            FaceliftHaptics.play(.open)
            open()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sendTo.isEmpty ? ShareEnding.who(person: people, faces: asksAboutFaces) : batchInviteTitle(sendTo)).ln(16, .semibold).foregroundColor(LN.text)
                        .fixedSize(horizontal: false, vertical: true)
                    // The same height whoever turns up: names that arrive late move nothing.
                    Text(sendTo.isEmpty ? ShareEnding.whoSub(joinedPlan: joinedPlan, faces: asksAboutFaces) : ShareEnding.sendSub(sendTo)).ln(14).foregroundColor(LN.text2)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1, reservesSpace: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // Large text needs the row's width.
                if !typeSize.isAccessibilitySize, sendTo.isEmpty { rowFaces }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LN.text2)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LN.card))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(LNPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reveal.who")
    }

    /// Up to three people to add, in room of its own: a face that loads late fades in and moves nothing.
    private var rowFaces: some View {
        let size: CGFloat = 32
        return HStack(spacing: -10) {
            ForEach(faces.prefix(3)) { face in
                MatteFace(id: face.person.friend?.id, name: face.person.name,
                          photoURL: face.person.friend?.avatarUrl.flatMap(URL.init(string:)), size: size)
                    .transition(.opacity)
            }
        }
        .frame(width: size * 3 - 20, height: size, alignment: .trailing)
        .animation(MotionEnv.still ? nil : .easeOut(duration: 0.25), value: faces.prefix(3).map(\.id))
        .overlay(alignment: .trailing) {
            if faces.isEmpty {
                Image(systemName: "person.badge.plus").font(.system(size: 17, weight: .semibold))
                    .foregroundColor(LN.text)
            }
        }
        .accessibilityHidden(true)
    }

    /// Hall of Fame: once the night is in, its orb sits on the picture (flying there when you say
    /// yes on this page).
    private func orbOnPhoto(_ anchors: [String: Anchor<CGRect>]) -> some View {
        let marked = HallOfFame.isMarked(result.nightId, in: hallOfFame.marks)
        let flies = HallOfFameSeal.flies(markedOnArrival: markedOnArrival, animates: animatesIn,
                                         still: reduceMotion || MotionEnv.still)
        return GeometryReader { geo in
            if marked, let photo = anchors["photo"] {
                let slot: CGRect? = anchors["slot"].map { geo[$0] }
                HallOfFameOrbFlight(from: slot.map { CGPoint(x: $0.midX, y: $0.midY) },
                                    to: HallOfFameOrbFlight.landing(in: geo[photo]), flies: flies)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.32), value: marked)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if offersShare {
            VStack(spacing: 2) {
                LNButton(title: ShareEnding.share) {
                    FaceliftHaptics.play(.open)
                    showShareCard = true
                }
                .accessibilityIdentifier("reveal.share")
                Button {
                    LNHaptics.selection()
                    onDone()
                } label: {
                    Text(LogEnd.done).ln(17, .semibold).foregroundColor(LN.text)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LNPressStyle())
                .accessibilityIdentifier("reveal.done")
            }
        } else {
            LNButton(title: LogEnd.done, action: onDone).accessibilityIdentifier("reveal.done")
        }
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
            ProgressDots(done: progress.done, total: progress.threshold,
                         emptyColor: Theme.textSecondary.opacity(0.35))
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

    /// The card, with the Hall of Fame stub once the night is in yours.
    private var shareData: ShareCardData {
        var data = cardScene(Self.shareData(for: result, person: people))
        data.hallOfFame = hallOfFame.isMarked(result.nightId)
        return data
    }

    /// The card for the night just logged. Its photos are the ones picked while logging, still
    /// on the phone (they may not have uploaded yet), each under a "local:" key with its stop.
    /// `person` is who was there when it changed after the reveal ("Who was there?", A1's card).
    static func shareData(for result: RevealResult, person: String? = nil) -> ShareCardData {
        var keys: [String] = []
        var photoStops: [String: Int] = [:]
        var images: [String: UIImage] = [:]
        for (i, photo) in result.photos.enumerated() {
            let key = "local:\(i)"
            keys.append(key)
            images[key] = photo.image
            if let stop = photo.stop, result.stops.indices.contains(stop) { photoStops[key] = stop }
        }
        // The night's default cover (nothing is chosen yet): the starred stop's first photo, else
        // the first. It goes first, and the card opens with it as Main.
        let refs = keys.map { NightPhotoRef(id: $0, url: $0, stopId: photoStops[$0].map(String.init)) }
        let starred = result.stops.indices.filter { result.stops[$0].highlight }.map(String.init)
        // Never one from someone's place while there's another: the last page shares it as it is.
        let someonesPlace = result.stops.indices
            .filter { PrivatePlace.isPrivate(subtype: result.stops[$0].subtype) }.map(String.init)
        let cover = NightCover.sharedCover(in: refs, chosen: nil, starredStopIds: starred,
                                           privateStopIds: someonesPlace)?.url
        return ShareCardData(
            title: result.title, person: person ?? result.person,
            // Hidden until night scores unlock; a nil score hides the number on the card.
            score: result.showNightScore ? result.nightScore : nil,
            // With the year, like every other share card (#140).
            dateLabel: formatShareCardDate(result.date),
            venues: result.stops.map { (name: $0.name, category: $0.category, timeMinutes: $0.timeMinutes) },
            photoURLs: NightCover.leading(cover, in: keys), photoStops: photoStops,
            bandLabel: result.bucket.map { band(for: $0).label },
            localImages: images,
            nightDate: result.date,
            coverURL: cover
        ).hidingPrivatePlaces(result.stops.map(\.subtype))
    }
}

/// A row of the page coming in after the one before it: up a little and in, or a fade in place with
/// Reduce Motion. The rows past the first screenful don't wait their turn.
private struct RevealEntrance: ViewModifier {
    let here: Bool
    let order: Int
    let reduceMotion: Bool
    let animates: Bool

    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .offset(y: here || reduceMotion ? 0 : CGFloat(RevealRows.rise))
            .animation(animates ? .easeOut(duration: RevealRows.duration).delay(RevealRows.delay(order)) : nil, value: here)
    }
}

/// The night's rank counting up into place (`RankCountUp`): `progress` animates from 0 to 1 and
/// the number steps down to the real rank (first run's intro). VoiceOver only ever hears the real rank.
struct RankCountUpText: View, Animatable {
    let rank: Int
    let total: Int
    var progress: Double
    let size: CGFloat

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Text("#\(RankCountUp.shown(rank: rank, total: total, progress: progress))")
            .font(.system(size: size, weight: .semibold, design: .serif).italic())
            .tracking(-0.04 * size)
            .accessibilityLabel("#\(rank)")
    }
}

#if DEBUG
/// `share-end`: the page after ranking, back from "Who was there?", for WV Holiday Bar Crawl with Sam and Maya and two
/// photos on the phone. `share-end-dark` in Dark mode. `share-end-solo`: nobody added, and `share-end-faces-dark`
/// the same with faces in its photos. Made-up data, no network.
struct ShareEndShotScreen: View {
    static let screens = ["share-end", "share-end-dark", "share-end-solo", "share-end-faces-dark"]
    let name: String

    private var asksAboutFaces: Bool { name == "share-end-faces-dark" }
    private var solo: Bool { name == "share-end-solo" || asksAboutFaces }

    var body: some View {
        RevealStepView(result: Self.result, person: solo ? nil : "Sam and Maya", onDone: {}, onWho: {},
                       asksAboutFaces: asksAboutFaces, faces: solo ? ["Sam", "Ava", "Jo"].map(Self.face) : [Self.face("Ava")],
                       moment: solo ? nil : LogEnd.nightsWith("Sam", 5), animatesIn: false)
            .background(Theme.background.ignoresSafeArea())
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
    }

    static func face(_ name: String) -> WhoFaceSuggestion {
        WhoFaceSuggestion(person: WhoPastPerson(name: name, friend: nil, nights: 3, lastDate: "2026-12-05"))
    }

    static var result: RevealResult {
        let stops = [
            RevealStopInfo(name: "Dante", category: .drinks, subtype: nil, score: 9.2,
                           highlight: false, bucket: .loved, timeMinutes: 21 * 60 + 15),
            RevealStopInfo(name: "Bar Pisellino", category: .drinks, subtype: nil, score: 8.4,
                           highlight: false, bucket: .loved, timeMinutes: 22 * 60 + 45),
            RevealStopInfo(name: "Employees Only", category: .drinks, subtype: nil, score: 9.0,
                           highlight: true, bucket: .loved, timeMinutes: 15),
        ]
        var result = RevealResult(nightScore: 8.6, position: 2, total: 12, aggregate: 8.6, stops: stops,
                                  person: "", title: "WV Holiday Bar Crawl", bucket: .loved,
                                  showNightScore: true, showStopScores: true, date: "2026-12-12")
        func image(_ name: String) -> UIImage {
            ProfileShots.photos[name].flatMap(URL.init(string:)).flatMap { UIImage(contentsOfFile: $0.path) }
                ?? UIImage()
        }
        result.stopCount = 3
        result.spots = [("Employees Only", 0), ("Bar Pisellino", 2), ("Dante", 4)].map { name, index in
            RevealSpot(id: name, name: name, category: .drinks, placement: SpotPlacement(
                stopId: name, category: .drinks, bucket: .loved, index: index, total: 11, estimated: false, faceOffs: 2,
                firstInList: false))
        }
        result.photos = [RevealPhoto(image: image("neon"), stop: 2), RevealPhoto(image: image("dante"), stop: 0)]
        return result
    }

    /// Who was there was filled in on the step before.
    static var data: ShareCardData { RevealStepView.shareData(for: result, person: "Sam and Maya") }
}
#endif
