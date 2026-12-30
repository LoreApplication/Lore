import SwiftUI
import Photos
import CoreLocation
import LoreCore

struct MorningDebriefView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var isPresented: Bool
    var onEditNight: (String) -> Void
    /// Overlapping nights (flag on): "Sam logged Bar Pisellino. You too? [Add]" under last night.
    @StateObject private var suggestions = MorningSuggestionsModel()
    /// "The night writes itself": last night drafted from the phone's visits and photos. When
    /// set, the debrief shows the draft instead of a recap.
    var draft: AutoDraftModel? = nil
    /// "Rank it →" (the flow opens on ranking) or "Log another night" (New night out, empty).
    var onOpenDraft: (FlowState) -> Void = { _ in }
    /// The draft came to nothing: the debrief has closed.
    var onNothing: () -> Void = {}

    /// The time now. Screenshots pass a morning, so they come out the same at any hour.
    var now: () -> Date = { Date() }

    /// Evening, when the greeting says so, as last checked on coming back to Lore. A debrief can be
    /// opened, or left up, until then. Nil: not left since it opened.
    @State private var eveningOnReturn: Bool?
    @Environment(\.scenePhase) private var scenePhase

    var isEvening: Bool { eveningOnReturn ?? MorningRecap.isEvening(now: now(), calendar: .current) }

    private var recentNight: Evening? {
        let last = MorningRecap.lastNight(now: now(), calendar: .current)
        let ranked = model.db.eveningRank.compactMap { model.db.evenings[$0] }.first { $0.date == last }
        return ranked ?? model.db.evenings.values.first { $0.date == last }
    }

    var body: some View {
        ZStack {
            Theme.background
                .ignoresSafeArea()
            // Scrolls, so at large text sizes the copy gets the height it needs instead of
            // being squeezed into the screen and cut off with "…".
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button(action: { isPresented = false }) {
                            // The circle grows with the text and the X is sized from it, so at
                            // XL the X stays inside (it overflowed a fixed 36 pt circle).
                            IconInCircle(systemName: "xmark", base: 36, cap: 56, fill: Theme.surface,
                                         tint: Theme.textSecondary, weight: .semibold)
                        }
                        .accessibilityLabel("Close")
                    }
                    .padding(.top, Theme.spaceSM)

                    greeting
                        .padding(.top, 20)

                    if let draft {
                        NightDraftCard(draft: draft,
                                       onReview: { flow in isPresented = false; onOpenDraft(flow) },
                                       onNotANightOut: { draft.notANightOut(); isPresented = false },
                                       onNothing: { isPresented = false; onNothing() })
                    } else if let night = recentNight {
                        recap(night)
                    } else {
                        // The night was deleted meanwhile: nothing to say, and nothing to ask here.
                        Color.clear.frame(height: 1).onAppear { isPresented = false }
                    }
                }
                .padding(Theme.spaceXL)
            }
        }
        .onChange(of: scenePhase) { _, _ in
            eveningOnReturn = MorningRecap.isEvening(now: now(), calendar: .current)
        }
    }

    /// What VoiceOver reads for the greeting, however it's laid out.
    static func greetingLabel(name: String, evening: Bool = false) -> String {
        let hello = evening ? "Good evening" : "Good morning"
        return name.isEmpty ? hello : "\(hello), \(name)"
    }

    /// The greeting's font. At the accessibility sizes the display face is so large that even
    /// "Good morning," splits into one word per line, so it steps down to the title face there,
    /// which is still the largest text on the screen.
    static func greetingUsesTitleFont(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }
    private var greetingFont: Font {
        MorningDebriefView.greetingUsesTitleFont(at: typeSize) ? Theme.title : Theme.display
    }

    static let greetingFirstLine = "Good morning,"
    static let greetingShortFirstLine = "Morning,"
    static let eveningFirstLine = "Good evening,"
    static let eveningShortFirstLine = "Evening,"

    private func twoLineGreeting(_ firstLine: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(firstLine)
                .fixedSize(horizontal: false, vertical: true)
            Text(name)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(greetingFont).foregroundColor(Theme.text)
        // One spoken label. `.combine` would join the two lines with its own ", ",
        // reading "Good morning,, maya_f".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MorningDebriefView.greetingLabel(name: name, evening: isEvening))
        .accessibilityAddTraits(.isHeader)
    }

    /// "Good morning, maya_f" on one line when it fits. Otherwise the name gets its own line,
    /// so a long name wraps by itself instead of cutting the greeting off.
    @ViewBuilder
    private var greeting: some View {
        let name = auth.currentUsername
        if name.isEmpty {
            ViewThatFits(in: .horizontal) {
                Text(isEvening ? "Good evening" : "Good morning")
                Text(isEvening ? "Evening" : "Morning")
            }
            .font(greetingFont).foregroundColor(Theme.text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MorningDebriefView.greetingLabel(name: "", evening: isEvening))
            .accessibilityAddTraits(.isHeader)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(MorningDebriefView.greetingLabel(name: name, evening: isEvening))
                    .font(greetingFont).foregroundColor(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                twoLineGreeting(isEvening ? MorningDebriefView.eveningFirstLine
                                : MorningDebriefView.greetingFirstLine, name: name)
                // At the largest sizes even "Good morning," is wider than the screen, which split
                // it one word per line; "Morning," keeps the greeting to two lines.
                twoLineGreeting(isEvening ? MorningDebriefView.eveningShortFirstLine
                                : MorningDebriefView.greetingShortFirstLine, name: name)
            }
        }
    }

    @ViewBuilder
    private func recap(_ night: Evening) -> some View {
        let score = model.eveningScores[night.id]
        let showScore = model.nightScoresVisible
        let band = displayBand(bucket: model.db.eveningBucket[night.id], score: score, scoresVisible: showScore)
        let rank = model.db.eveningRank.firstIndex(of: night.id).map { $0 + 1 }
        Text("Here's last night.")
            .font(Theme.body).foregroundColor(Theme.textSecondary).padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(night.title).font(Theme.title).foregroundColor(Theme.text)
                Spacer()
                // Until night scores unlock, show the night's rank instead of its number.
                Text(showScore ? (score != nil ? String(format: "%.1f", score!) : "—")
                               : (rank != nil ? "#\(rank!)" : "—"))
                    .font(Theme.score).foregroundColor(Theme.text)
            }
            (withLine(night.person) == nil
                ? Text(band.label).foregroundColor(Theme.textSecondary)
                : Text("with ").foregroundColor(Theme.textSecondary) +
                  Text(night.person).foregroundColor(Theme.text).fontWeight(.semibold) +
                  Text(" · \(band.label)").foregroundColor(Theme.textSecondary))
                .font(Theme.caption)
            let stopNames = night.stopIds.compactMap { model.db.items[$0]?.name }
            if !stopNames.isEmpty {
                RouteLine(names: stopNames)
            }
        }
        .padding(18).background(Theme.surface).cornerRadius(Theme.radiusLG).padding(.top, Theme.spaceXL)
        if OverlapUI.showsMorningSuggestions() {
            MorningSuggestionList(model: suggestions, meName: auth.currentUsername)
                .padding(.top, Theme.spaceLG)
                .task {
                    await suggestions.load(myNightId: night.id,
                                           myStopNames: night.stopIds.compactMap { model.db.items[$0]?.name },
                                           meId: SupabaseAPI.shared.userId)
                }
        }
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onEditNight(night.id) }) {
                Text("Add or edit details")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Theme.accent).cornerRadius(Theme.radiusLG)
            }
            Button(action: { isPresented = false }) {
                Text("Looks good")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(.top, Theme.spaceXL)
    }

    // MARK: - Last night's route

    /// A stop name for display, with each number kept on the same line as the word before it:
    /// "Los Tacos No. 1" becomes "Los Tacos No.\u{00A0}1". Also "Pier 57", "Bar #1". "2nd Ave"
    /// is left alone. Local copy of LoreCore's `keepingNumbersWithLabels` from #126, which this
    /// branch doesn't have yet. Display only: never store the result.
    static func keepingNumbersWithLabels(_ name: String) -> String {
        guard name.contains(" ") else { return name }
        let range = NSRange(name.startIndex..., in: name)
        return numberGap.stringByReplacingMatches(in: name, range: range, withTemplate: "\u{00A0}")
    }

    private static let numberGap = try! NSRegularExpression(
        pattern: "(?<=\\S) +(?=#? *\\d+(?![\\p{L}\\d]))|(?<=#) +(?=\\d)")

    /// The route's parts, one per stop, in order.
    static func routeParts(_ names: [String]) -> [String] {
        names.map { Self.keepingNumbersWithLabels($0) }
    }

    /// How each stop joins the one before it: an arrow (the first entry is unused).
    static func routeJoins(_ count: Int) -> [RouteFlow.Join] {
        (0..<count).map { $0 == 0 ? .glue : .arrow }
    }

    /// What VoiceOver reads for the route: "Dante, then Bar Pisellino, then Los Tacos No. 1."
    static func routeSpokenLabel(_ names: [String]) -> String {
        names.isEmpty ? "" : names.joined(separator: ", then ") + "."
    }

    /// Last night's stops: "Dante → Bar Pisellino → Los Tacos No. 1". As one wrapped Text it
    /// could end a row with "→" and split a stop name across rows. It flows stop by stop
    /// (`RouteFlow`), so it wraps only between stops, an arrow leads the row after a wrap, and a
    /// stop name stays on one row whenever it fits beside its arrow:
    ///
    ///     Dante → Bar Pisellino
    ///     → Los Tacos No. 1
    ///
    /// Every stop shows at every text size (no line limit, so no "…" mid-name). VoiceOver reads
    /// it once, as "Dante, then Bar Pisellino, then Los Tacos No. 1.", without the arrows.
    struct RouteLine: View {
        let names: [String]
        /// One space at caption size, scaled with the text: the room between parts, and twice
        /// that on each side of an arrow (the old line's "  →  ").
        @ScaledMetric(relativeTo: .caption) private var gap: CGFloat = 3.5

        init(names: [String]) { self.names = names }

        var body: some View {
            let parts = MorningDebriefView.routeParts(names)
            let joins = MorningDebriefView.routeJoins(parts.count)
            RouteFlow(joins: joins, gap: gap) {
                ForEach(parts.indices, id: \.self) { i in
                    if i > 0 { arrow }
                    Text(parts[i]).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MorningDebriefView.routeSpokenLabel(names))
        }

        private var arrow: some View {
            Text("→").fixedSize()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipped()
                .accessibilityHidden(true)
        }
    }

    // Copied from `ItineraryLine.RouteFlow` in FeedView.swift on #126 (not merged yet). Keep the
    // two identical; once #126 lands, delete this copy and use that one (or move it to a shared
    // file). The morning route only uses `arrow` joins.

    /// A flow layout for the route, after `SpotRow.MetaFlow`. Its subviews alternate part,
    /// separator, part. Parts go left to right and wrap only between parts; a part wider than a
    /// whole row wraps inside itself. Each part's join to the one before it decides the wrap:
    /// - `glue`: never wraps (the icon and the time).
    /// - `space`: a gap on the same row; dropped at a wrap.
    /// - `arrow`: drawn between two parts on one row; at a wrap it leads the next row, so no row
    ///   ends with "→".
    /// - `dot`: drawn only between two parts on one row; dropped at a wrap, so no row starts or
    ///   ends with "·".
    /// Rows align on their first baselines, and the flow reports its first and last baselines.
    struct RouteFlow: Layout {
        enum Join: Equatable { case glue, space, arrow, dot }

        var joins: [Join]
        var gap: CGFloat
        var rowSpacing: CGFloat = 0

        enum Item: Equatable {
            case part(Int)
            /// The arrow or dot before part `n`.
            case separator(Int)
        }

        /// An item on a row: where it starts and how wide it may be (a part narrower than its
        /// natural width wraps inside itself).
        struct Placed: Equatable {
            var item: Item
            var x: CGFloat
            var width: CGFloat
        }

        /// The room on each side of a separator.
        static func padding(_ join: Join, gap: CGFloat) -> CGFloat { join == .arrow ? 2 * gap : gap }

        /// Breaks parts of the given natural widths into rows no wider than `maxWidth`. Pure, so
        /// it can be tested without drawing.
        static func rows(widths: [CGFloat], joins: [Join], arrowWidth: CGFloat, dotWidth: CGFloat,
                         gap: CGFloat, maxWidth: CGFloat) -> [[Placed]] {
            var rows: [[Placed]] = []
            var row: [Placed] = []
            var x: CGFloat = 0
            // A part that fits where it goes keeps its full width, even if it runs up to half a point
            // past the row (rounding): narrowing it by a fraction would wrap its last word. Only a
            // part starting a row (or glued) is narrowed to the room left, and wraps inside itself.
            func place(_ i: Int, at start: CGFloat, fitted: Bool = false) {
                let width = fitted ? widths[i] : min(widths[i], max(maxWidth - start, 0))
                row.append(Placed(item: .part(i), x: start, width: width))
                x = start + width
            }
            func fits(_ end: CGFloat) -> Bool { end <= maxWidth + 0.5 }
            for i in widths.indices {
                guard i > 0, !row.isEmpty else { place(i, at: 0); continue }
                let join = i < joins.count ? joins[i] : .space
                let pad = padding(join, gap: gap)
                switch join {
                case .glue:
                    place(i, at: x + gap)
                case .space:
                    if fits(x + gap + widths[i]) {
                        place(i, at: x + gap, fitted: true)
                    } else {
                        rows.append(row); row = []
                        place(i, at: 0)
                    }
                case .arrow, .dot:
                    let glyph = join == .arrow ? arrowWidth : dotWidth
                    if fits(x + pad + glyph + pad + widths[i]) {
                        row.append(Placed(item: .separator(i), x: x + pad, width: glyph))
                        place(i, at: x + pad + glyph + pad, fitted: true)
                    } else {
                        rows.append(row); row = []
                        if join == .arrow {
                            row.append(Placed(item: .separator(i), x: 0, width: glyph))
                            place(i, at: glyph + pad)
                        } else {
                            place(i, at: 0)
                        }
                    }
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
            case .part(let i): return 2 * i
            case .separator(let i): return 2 * i - 1
            }
        }

        private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> Arrangement {
            let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
            let partCount = (subviews.count + 1) / 2
            let widths = (0..<partCount).map { ideal[2 * $0].width }
            func glyphWidth(_ kind: Join) -> CGFloat {
                (1..<max(partCount, 1)).first { $0 < joins.count && joins[$0] == kind }
                    .map { ideal[2 * $0 - 1].width } ?? 0
            }
            var result = Arrangement()
            var y: CGFloat = 0
            for row in Self.rows(widths: widths, joins: joins, arrowWidth: glyphWidth(.arrow),
                                 dotWidth: glyphWidth(.dot), gap: gap, maxWidth: maxWidth) {
                // Each item's size at the width it is given on the row, and its first baseline.
                let measured: [(index: Int, x: CGFloat, size: CGSize, baseline: CGFloat)] = row.map { placed in
                    let i = subviewIndex(placed.item)
                    let proposal: ProposedViewSize
                    if case .part = placed.item {
                        proposal = ProposedViewSize(width: placed.width, height: nil)
                    } else {
                        proposal = ProposedViewSize(ideal[i])
                    }
                    let size = subviews[i].sizeThatFits(proposal)
                    return (i, placed.x, size, subviews[i].dimensions(in: proposal)[.firstTextBaseline])
                }
                let ascent = measured.map { $0.baseline }.max() ?? 0
                let descent = measured.map { $0.size.height - $0.baseline }.max() ?? 0
                for m in measured {
                    result.frames[m.index] = CGRect(x: m.x, y: y + ascent - m.baseline,
                                                    width: m.size.width, height: m.size.height)
                    result.size.width = max(result.size.width, m.x + m.size.width)
                }
                if result.firstBaseline == nil { result.firstBaseline = y + ascent }
                result.lastBaseline = y + ascent
                y += ascent + descent + rowSpacing
            }
            result.size.height = max(0, y - rowSpacing)
            return result
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            arrange(subviews, maxWidth: proposal.width ?? .infinity).size
        }

        /// Reports the text baselines, so the line lines up with text beside it.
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
                    // A dot left off at a wrap (or a glue/space slot): no room, so nothing is drawn.
                    sub.place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
                }
            }
        }
    }
}

// MARK: - The night writes itself

/// Photo library access, as the morning draft sees it.
enum DraftPhotoAccess: Equatable {
    /// Never asked: a row asks where they'd help (`PermissionNudgeRule`).
    case notAsked
    /// All photos or a limited selection.
    case allowed
    /// Denied or restricted: the draft works from visits alone, and the row opens Settings.
    case denied

    /// The same, as the permission row reads it.
    var answer: PermissionAnswer {
        switch self {
        case .notAsked: return .notAsked
        case .allowed: return .allowed
        case .denied: return .denied
        }
    }
}

/// Where the morning draft reads the phone: visits, photos and nearby places. The app uses
/// `DeviceNightDraftSources`; tests and screenshots pass fixtures, so nothing touches Core
/// Location, PhotoKit or MapKit.
@MainActor
protocol NightDraftSources: AnyObject {
    /// The phone's recent visits (`LocationManager.visitLog`), or none without location.
    func visits() -> [DraftVisit]
    var photoAccess: DraftPhotoAccess { get }
    /// Lore only sees the photos picked for it (iOS's Limited Access), so a day with none may have
    /// some. A requirement, so a call through the protocol reaches the device's own answer.
    var photosLimited: Bool { get }
    /// The photos and video clips taken in `window` (time and place only), or none without access.
    /// A clip says where the night went exactly as a photo does (`DraftPhoto.isVideo`); it's read,
    /// never carried into the log flow.
    func photos(in window: DateInterval) -> [DraftPhoto]
    /// Shows iOS's photo prompt (only ever from the draft, in context).
    func requestPhotoAccess() async -> DraftPhotoAccess
    /// What the night's permission row reads and asks (`PermissionNudgeRule`). A requirement, so a
    /// call through the protocol reaches the device's own location and motion.
    var nudges: PermissionNudgeServices { get }
    /// Places around a stop (`nearbyPlaces`).
    func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate]
    /// The same within `radius` meters (`NightDraftRules.lookupRadius`: wider for a vague photo
    /// stop). A requirement, so a call through the protocol reaches the device's own version.
    func places(near latitude: Double, _ longitude: Double, radius: Double) async -> [DraftPlaceCandidate]
    /// The same for a stop that started at `hour` (local, 0 to 23): late at night Apple Maps is also
    /// asked which restaurants are bars too (`DeepvisionWordSearch`). A requirement, as above.
    func places(near latitude: Double, _ longitude: Double, radius: Double, hour: Int?) async -> [DraftPlaceCandidate]
    /// A street name for a stop no place matched ("W 13th St"), or nil.
    func streetName(near latitude: Double, _ longitude: Double) async -> String?
    /// A small square of the photo for the card.
    func thumbnail(for photoId: String) async -> UIImage?
    /// The photo, shrunk for upload, for the log flow.
    func image(for photoId: String) async -> UIImage?
    /// The words in a few of a stop's photos and clips (`PhotoTextReader`), read on the phone.
    func text(inPhotos photoIds: [String]) async -> [[String]]
    /// A closer read of the same photos, for a stop the first guess left unsure
    /// (`PhotoTextReader.closerText`, `DeepvisionCloserRead`): on the phone too. `alreadyRead` is
    /// what `text(inPhotos:)` found. A requirement, so a call through the protocol reaches the
    /// device's own version.
    func closerText(inPhotos photoIds: [String], alreadyRead: [[String]]) async -> [[String]]
    /// What a few of a stop's photos and clips show (`PhotoSceneReader`), looked at on the phone.
    /// `alone`: they might be a stop all by themselves, so they're looked at past the faces in
    /// them. A requirement, so a call through the protocol reaches the device's own version.
    func scenes(ofMedia mediaIds: [String], alone: Bool) async -> [PhotoScene]
    /// What's known about when the places a stop could be are open, and how busy
    /// (`PlaceEnrichmentProvider`). On the phone unless a source says otherwise: no key, no network.
    func enrich(_ places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment]
    /// A closer look at a stop the first guess left unsure: the listed hours of its top places
    /// (`PlaceEnrichmentProvider.closerLook`), or nothing. The device asks Lore's server, once per
    /// stop at most (`DeepvisionPlaces.shared`); stand-ins say nothing unless a test sets them to.
    /// A requirement, so a call through the protocol reaches the device's own version.
    func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment]
    /// The calendar events in `window` that have a place, or none without calendar access.
    /// Read on the phone only; never asks for access (Add past nights does that).
    func events(in window: DateInterval) -> [ImportEvent]
    /// `events(in:)` without blocking the caller. A protocol requirement (not just an extension
    /// method) so calls through `NightDraftSources` reach the device's background read: as an
    /// extension-only method it dispatched statically to the default and read on the main thread.
    func loadEvents(in window: DateInterval) async -> [ImportEvent]
    /// `photos(in:)` without blocking the caller, for the check made as Lore opens or comes back.
    /// A requirement for the same reason.
    func loadPhotos(in window: DateInterval) async -> [DraftPhoto]
    /// How the phone was moving in `window` (Core Motion), oldest first, or nothing: not asked
    /// (`LaunchFlags.deepvisionMotion`), not allowed, or a phone that doesn't keep it. Read on the
    /// phone only. A requirement, so a call through the protocol reaches the device's own version.
    func motion(in window: DateInterval) async -> [MotionSample]
    /// What Lore's crowd and your friends logged around the draft's stops (`deepvision_signals`),
    /// by each stop's key, or nothing when it isn't asked (`LaunchFlags.deepvisionCrowd`).
    func crowd(for query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd]
}

extension NightDraftSources {
    /// Photos alone: stand-ins have nothing to say about location or motion.
    var nudges: PermissionNudgeServices {
        PermissionNudgeServices(
            answers: { PermissionNudgeAnswers(photos: self.photoAccess.answer) },
            ask: { permission in
                if permission == .photos { _ = await self.requestPhotoAccess() }
            })
    }
    func motion(in window: DateInterval) async -> [MotionSample] { [] }
    func crowd(for query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd] { [:] }
    var photosLimited: Bool { false }
    func text(inPhotos photoIds: [String]) async -> [[String]] { [] }
    func closerText(inPhotos photoIds: [String], alreadyRead: [[String]]) async -> [[String]] { [] }
    func scenes(ofMedia mediaIds: [String], alone: Bool) async -> [PhotoScene] { [] }
    func enrich(_ places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment] {
        await DeepvisionPlaceEnricher().enrichments(for: places, during: stay)
    }
    func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment] { [] }
    func events(in window: DateInterval) -> [ImportEvent] { [] }
    /// Stand-ins answer the same whatever the radius.
    func places(near latitude: Double, _ longitude: Double, radius: Double) async -> [DraftPlaceCandidate] {
        await places(near: latitude, longitude)
    }
    /// And whatever the hour.
    func places(near latitude: Double, _ longitude: Double, radius: Double, hour: Int?) async -> [DraftPlaceCandidate] {
        await places(near: latitude, longitude, radius: radius)
    }
    /// `events(in:)` without blocking the caller. The device reads the calendar on a background
    /// thread; stand-ins just answer.
    func loadEvents(in window: DateInterval) async -> [ImportEvent] { events(in: window) }
    func loadPhotos(in window: DateInterval) async -> [DraftPhoto] { photos(in: window) }
}

/// The morning draft for one night: it builds the stops (`NightDraftRules` in LoreCore), keeps
/// the person's edits (Yes / No, Change, Remove) and turns what's left into the log flow's
/// prefill (`makeFlow`). Everything stays on the phone until the night is posted.
@MainActor
final class AutoDraftModel: ObservableObject {
    enum Phase: Equatable {
        /// Reading visits and photos and looking up places.
        case drafting
        /// A draft to review.
        case ready
        /// Nothing sure enough to offer: the debrief doesn't come up, or closes.
        case nothing
    }

    /// One stop on the card.
    struct ReviewStop: Identifiable, Equatable {
        let id: String
        var name: String
        var category: LoreCore.Category
        var area: String?
        var latitude: Double
        var longitude: Double
        var arrival: Date
        var departure: Date
        let fromVisit: Bool
        /// The stop's photos, oldest first.
        let photoIds: [String]
        /// Solid on the card. Otherwise dashed with "Were you here?".
        let isSure: Bool
        /// "Were you here?" answered Yes, or the place was changed by hand.
        var confirmed = false
        /// Other places nearby, for "Change".
        var alternatives: [DraftPlaceCandidate] = []
        /// The top places it could be, the guess first, while Lore isn't sure which
        /// (`DraftVenueMatch.unsureOptions`): shown as one-tap choices. Empty once one is picked.
        var options: [DeepvisionOption<DraftPlaceCandidate>] = []
        /// "Someone's place": saved with no map spot (PrivatePlace).
        var isPrivatePlace = false
        /// No place was found here, only the street the phone was on. It's often a friend's home, so
        /// a stop kept like this is saved with no map spot. Picking a place clears it.
        var isUnplaced = false
        /// The title of the calendar event that named this stop, or nil: the night's title if
        /// this stop is kept.
        var eventTitle: String? = nil
        /// Where the phone was (the visit or the photos), not the place: what a Change is
        /// remembered by (`PlaceCorrectionStore`). Stays on the phone.
        var stopSpot: ImportSpot? = nil
        /// How many video clips were taken at the stop. They helped find it and name it; they
        /// aren't photos, so they're not in `photoIds` and never go on to the log flow.
        var clipCount = 0
        /// What Lore guessed here and where the phone was, for telling Lore's crowd data what the
        /// person answered (`DeepvisionFeedbackContext`). Nil for a stop with no guess to answer.
        var asked: DeepvisionFeedbackContext? = nil
        /// When the phone was there, once the person has moved the stop to another time.
        var detected: DateInterval? = nil
        /// From "Add a place": the phone has nothing from it.
        var isAdded = false
        /// Put back after Lore was closed (`NightDraftEdits`), until the draft finds the stop again.
        var restored = false

        /// Goes into the log flow: sure, or confirmed.
        var included: Bool { isSure || confirmed }
        /// Still asking "Were you here?".
        var asking: Bool { !isSure && !confirmed }

        /// The stop's `StopDraft.fill` in the log. One the person added isn't Lore's; one they said Yes
        /// to, changed or moved is theirs by now, so it stays when the night's date changes.
        func fill(night: String) -> LogStopFill? {
            isAdded ? nil : LogStopFill(night: night, checked: confirmed)
        }

        /// The map spot the stop keeps on a night. Someone's place, and a street with no place on it
        /// (often a friend's home), keep none.
        var savedSpot: (latitude: Double?, longitude: Double?) {
            guard !isUnplaced else { return (nil, nil) }
            return PrivatePlace.coordinates(subtype: isPrivatePlace ? PrivatePlace.subtype : nil,
                                            latitude: latitude, longitude: longitude)
        }

        /// The place it has now, as one to choose.
        var candidate: DraftPlaceCandidate {
            DraftPlaceCandidate(name: name, category: category, latitude: latitude, longitude: longitude, area: area,
                                subtype: isPrivatePlace ? PrivatePlace.subtype : nil)
        }

        /// Where the stop is, for the city a search stays in (`PlaceSearchCity`).
        var searchSpot: StopSearchMapModel.Spot {
            StopSearchMapModel.Spot(name: name, area: area, latitude: latitude, longitude: longitude)
        }

        /// Where and when the phone was, to find this stop again in a rebuilt draft (`DraftRebuild`).
        func spot(id: String) -> DraftRebuild.Spot {
            DraftRebuild.Spot(id: id, latitude: stopSpot?.latitude ?? latitude,
                              longitude: stopSpot?.longitude ?? longitude,
                              arrival: detected?.start ?? arrival, departure: detected?.end ?? departure,
                              hasPlace: !restored || isAdded)
        }
    }

    let nightDate: String
    @Published private(set) var phase: Phase
    @Published private(set) var stops: [ReviewStop] { didSet { keepEdits() } }
    @Published private(set) var photoAccess: DraftPhotoAccess
    @Published private(set) var thumbnails: [String: UIImage]
    /// The name typed for the night. Empty: `suggestedTitle`.
    @Published var title = "" { didSet { keepEdits() } }
    /// "Only me": the night is saved private from the start.
    @Published var onlyMe = false { didSet { keepEdits() } }
    /// True while "Rank it" loads the photos for the log flow.
    @Published private(set) var opening = false
    private(set) var fromVisits = false
    private(set) var fromPhotos = false
    private(set) var fromCalendar = false

    private let sources: NightDraftSources
    private let calendar: Calendar
    private let now: () -> Date
    private var built = false
    /// Goes up with each `build`: photos allowed while one is out start another, and only the
    /// newest may land.
    private var builds = 0
    /// The stops taken off the card, so a rebuild doesn't put them back.
    private var takenOff: [DraftRebuild.Spot] = []
    /// Where "Not a night out" is kept (`notANightOut`).
    private let dismissals: NightDraftDismissalStore
    /// The places on your logged nights (`PlaceHistory.loggedPlaces`), which a guess prefers.
    private let loggedPlaces: () async -> [KnownPlace]
    /// Where a Change is remembered, so the next guess near there gets it right. Nil: nothing is
    /// remembered.
    private let corrections: PlaceCorrectionStore?
    /// Where an answer about a stop's place ("Yes", a tap on a choice, a Change) waits until the
    /// night is kept (`DeepvisionFeedback`). Nil: answers aren't held. Held and sent only while
    /// `LaunchFlags.deepvisionFeedback` is on, which it is.
    private let feedback: DeepvisionFeedbackOutbox?
    /// Where the changes made here are kept, so iOS closing Lore doesn't lose them. Nil: not kept.
    private let edits: NightDraftEditStore?
    /// Whose draft this is: nothing is kept once someone else is signed in.
    private let owner: String?

    init(nightDate: String, sources: NightDraftSources, calendar: Calendar = .current,
         now: @escaping () -> Date = Date.init, loggedPlaces: @escaping () async -> [KnownPlace] = { [] },
         corrections: PlaceCorrectionStore? = nil, feedback: DeepvisionFeedbackOutbox? = nil,
         dismissals: NightDraftDismissalStore = .shared, edits: NightDraftEditStore? = nil) {
        self.nightDate = nightDate
        self.sources = sources
        self.edits = edits
        owner = edits?.userId()
        self.calendar = NightDraftRules.nightCalendar(nightDate: nightDate, visits: sources.visits(), calendar: calendar)
        self.now = now
        self.dismissals = dismissals
        self.loggedPlaces = loggedPlaces
        self.corrections = corrections
        self.feedback = feedback
        phase = .drafting
        // Left part way through, and Lore was closed since: `build` puts these on the draft, as it does
        // when photos are allowed part way through.
        let left = edits?.load(nightDate)
        stops = left?.stops.map(\.reviewStop) ?? []
        takenOff = left?.takenOffSpots ?? []
        photoAccess = sources.photoAccess
        thumbnails = [:]
        title = left?.title ?? ""
        onlyMe = left?.onlyMe ?? false
    }

    private func keepEdits() {
        guard let edits, let owner, edits.userId() == owner else { return }
        guard isEdited else { return edits.clear(date: nightDate) }
        edits.save(NightDraftEdits(ownerId: owner, date: nightDate, title: title, onlyMe: onlyMe,
                                   stops: stops.filter(\.confirmed).map(NightDraftEdits.Stop.init),
                                   takenOff: takenOff.map { DateInterval(start: $0.arrival, end: $0.departure) }))
    }

    /// A finished draft, for screenshots and layout tests.
    init(nightDate: String, readyStops: [ReviewStop], sources: NightDraftSources,
         thumbnails: [String: UIImage] = [:], calendar: Calendar = .current,
         feedback: DeepvisionFeedbackOutbox? = nil, dismissals: NightDraftDismissalStore = .shared) {
        self.nightDate = nightDate
        self.sources = sources
        self.calendar = calendar
        self.dismissals = dismissals
        edits = nil
        owner = nil
        now = Date.init
        loggedPlaces = { [] }
        corrections = nil
        self.feedback = feedback
        phase = readyStops.isEmpty ? .nothing : .ready
        stops = readyStops
        photoAccess = sources.photoAccess
        self.thumbnails = thumbnails
        fromVisits = readyStops.contains { $0.fromVisit }
        fromPhotos = readyStops.contains { !$0.photoIds.isEmpty || $0.clipCount > 0 }
        built = true
    }

    /// True when the phone has something to draft `nightDate` from (`hasDraftMaterial`): read
    /// before the debrief comes up, without looking up any place.
    /// A night you said wasn't a night out has none, until new photos turn up in its window
    /// (`NightDraftDismissalStore`).
    static func hasMaterial(nightDate: String, sources: NightDraftSources, calendar: Calendar = .current,
                            now: Date = Date(), dismissals: NightDraftDismissalStore = .shared) -> Bool {
        let calendar = NightDraftRules.nightCalendar(nightDate: nightDate, visits: sources.visits(), calendar: calendar)
        guard let window = NightDraftRules.window(nightDate: nightDate, calendar: calendar),
              let photoWindow = NightDraftRules.photoWindow(nightDate: nightDate, calendar: calendar),
              !dismissals.isDismissed(nightDate: nightDate, sources: sources, calendar: calendar) else { return false }
        return material(events: sources.events(in: window), photos: sources.photos(in: photoWindow),
                        nightDate: nightDate, sources: sources, calendar: calendar, now: now)
    }

    /// `hasMaterial`, with the calendar and the photo library read off the main thread: what "Log
    /// last night" and the check on opening Lore use, so neither waits on EventKit or PhotoKit.
    static func hasMaterialAsync(nightDate: String, sources: NightDraftSources, calendar: Calendar = .current,
                                 now: Date = Date(), dismissals: NightDraftDismissalStore = .shared) async -> Bool {
        let calendar = NightDraftRules.nightCalendar(nightDate: nightDate, visits: sources.visits(), calendar: calendar)
        guard let window = NightDraftRules.window(nightDate: nightDate, calendar: calendar),
              let photoWindow = NightDraftRules.photoWindow(nightDate: nightDate, calendar: calendar) else { return false }
        let photos = await sources.loadPhotos(in: photoWindow)
        guard !dismissals.all.isDismissed(nightDate: nightDate, photoIds: photos.map(\.id)) else { return false }
        let events = await sources.loadEvents(in: window)
        return material(events: events, photos: photos, nightDate: nightDate,
                        sources: sources, calendar: calendar, now: now)
    }

    private static func material(events: [ImportEvent], photos: [DraftPhoto], nightDate: String,
                                 sources: NightDraftSources, calendar: Calendar, now: Date) -> Bool {
        let stops = NightDraftRules.candidateStops(visits: sources.visits(), photos: photos,
                                                   nightDate: nightDate, now: now, calendar: calendar)
        let nightEvents = NightDraftRules.nightEvents(events, nightDate: nightDate, calendar: calendar)
        return NightDraftRules.hasDraftMaterial(NightDraftRules.addingEvents(nightEvents, to: stops))
    }

    /// The draft for `night` from this phone, with what the account knows: the places on its logged
    /// nights, the ones it picked instead of a guess, and anything answered on the draft before.
    static func onThisPhone(_ night: String, model: AppModel, feedback: DeepvisionFeedbackOutbox? = nil) -> AutoDraftModel {
        AutoDraftModel(nightDate: night, sources: DeviceNightDraftSources.shared,
                       loggedPlaces: { [weak model] in
                           guard let db = model?.db else { return [] }
                           return await PlaceHistory.loadLoggedPlaces(db)
                       },
                       corrections: PlaceCorrectionStore(), feedback: feedback, edits: NightDraftEditStore())
    }

    /// Built, for a check that waits for it (`build` goes on by itself past `seconds`): true when there
    /// is a draft to show.
    func isReady(within seconds: TimeInterval) async -> Bool {
        Task { await buildIfNeeded() }
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            // Lets the build start, and asks again after it.
            try? await Task.sleep(nanoseconds: 50_000_000)
        } while phase == .drafting && !Task.isCancelled && ProcessInfo.processInfo.systemUptime < end
        return phase == .ready
    }

    /// Something on the draft was answered or changed (a stop, the name, who sees it), so closing it
    /// mustn't lose it. Never once it was put away.
    var isEdited: Bool {
        !isPutAway && (stops.contains(where: \.confirmed) || !takenOff.isEmpty || !title.isEmpty || onlyMe)
    }
    private var isPutAway = false

    /// "Not a night out": kept on this phone for this night, with the photos its window has now,
    /// so the feed, the debrief and New night out don't offer it again (`NightDraftDismissalStore`).
    /// What was answered on the draft is forgotten too (`putAway`).
    func notANightOut() {
        putAway()
        dismissals.dismiss(nightDate: nightDate, sources: sources, calendar: calendar, now: now())
    }

    /// Builds the draft once (the card's `.task`).
    func buildIfNeeded() async {
        guard !built else { return }
        built = true
        await build()
    }

    /// Reads visits and photos, finds the stops, looks up each stop's place and decides whether
    /// the draft is sure enough to offer (`NightDraftRules.assess`).
    ///
    /// Building again (photos were allowed part way through) keeps what was already answered: the
    /// stops confirmed or changed stay as they are, and the ones taken off stay off.
    func build() async {
        builds += 1
        let build = builds
        let answered = stops.filter(\.confirmed)
        phase = .drafting
        // The draft starts over (photos were just turned on, or it was opened again): what was
        // answered on the one before no longer stands.
        feedback?.discard(nightDate: nightDate)
        photoAccess = sources.photoAccess
        // The photos are read from 2 PM, the calendar from 6 PM.
        guard let window = NightDraftRules.window(nightDate: nightDate, calendar: calendar),
              let photoWindow = NightDraftRules.photoWindow(nightDate: nightDate, calendar: calendar) else {
            phase = .nothing
            return
        }
        // How the phone was moving, when that's read: a visit it rode or walked through isn't a
        // stop, and a photo from the cab has no place of its own. With nothing to go by, the
        // visits and photos are as they were.
        let motion = await sources.motion(in: photoWindow)
        let visits = VisitMotionFilter.leavingOutPassing(sources.visits(), samples: motion)
        let photos = VisitMotionFilter.unplacingRides(await sources.loadPhotos(in: photoWindow), samples: motion)
        // The evening's calendar: an event names the stop at its time and place, or becomes a
        // "Were you here?" stop of its own.
        let calendarEvents = await sources.loadEvents(in: window)
        let events = NightDraftRules.nightEvents(calendarEvents, nightDate: nightDate, calendar: calendar)
        let found = NightDraftRules.candidateStops(visits: visits, photos: photos, nightDate: nightDate,
                                                   now: now(), calendar: calendar)
        // Every stop of the night, and not a long day of errands before it.
        let planned = NightDraftRules.addingUnlocatedPhotos(photos, toPlansIn: NightDraftRules.addingEvents(events, to: found),
                                                            nightDate: nightDate, calendar: calendar)
        let possible = NightDraftRules.lookupStops(planned, nightDate: nightDate, calendar: calendar)
        let history = PlaceHistory(logged: await loggedPlaces(), corrections: corrections?.all ?? [])
        let reader = sources
        // A lone photo from the back of a cab isn't a stop. The few photo stops that are only a
        // moment are looked at first, and the ones that plainly show a ride are left out
        // (`DeepvisionTransit`). One that only might be a ride is kept, and asked about.
        let speeds = Dictionary(photos.compactMap { p in p.speed.map { (p.id, $0) } }, uniquingKeysWith: { first, _ in first })
        var candidates: [DraftStop] = []
        var firstLooks: [[PhotoScene]?] = []
        var readings: [DeepvisionTransit.Reading] = []
        for stop in possible {
            var seen: [PhotoScene]? = nil
            var reading = DeepvisionTransit.Reading.venue
            if stop.source == .photos, (1...DeepvisionTransit.maxPhotos).contains(stop.mediaIds.count) {
                let looked = await reader.scenes(ofMedia: stop.mediaIds, alone: true)
                seen = looked
                // Every one of them has to look like a ride: one that wasn't looked at might not.
                let scene = looked.count == stop.mediaIds.count ? StopScene.pooling(looked) : nil
                reading = NightDraftRules.transitReading(for: stop, among: possible, scene: scene,
                                                         speed: stop.mediaIds.compactMap { speeds[$0] }.max())
            }
            guard reading != .transit else { continue }
            candidates.append(stop)
            firstLooks.append(seen)
            readings.append(reading)
        }
        // Every hint about a stop goes into the one scorer (`Deepvision.rank`, through
        // `pickVenue`): the words in its photos and clips and what they show, the calendar's plans
        // at its time and place, how high up its photos were, how the phone was moving, how long
        // the stay was and where it came in the night and, when asked, what Lore's crowd and your
        // friends logged there (one call for the whole night).
        let heights = photos.compactMap { LocatedAltitude($0) }
        // A long crawl has more stops than Apple Maps answers for at once: the rest are kept with no
        // place, for the person to name.
        let lookups = NightDraftRules.lookups(candidates)
        let query = NightDraftRules.crowdQuery(for: candidates, only: lookups, calendar: calendar)
        var answers: [String: DeepvisionCrowd] = [:]
        if !query.stops.isEmpty { answers = await sources.crowd(for: query) }
        var matches: [DraftVenueMatch?] = []
        // What the stops so far turned out to be: a night rarely has two dinners.
        var earlier: [StopStay.Earlier] = []
        for (i, stop) in candidates.enumerated() {
            guard lookups.contains(i) else {
                matches.append(nil)
                continue
            }
            // Read while the places are looked up, so the draft comes up no later.
            let media = stop.mediaIds
            let first = firstLooks[i]
            async let text = reader.text(inPhotos: media)
            async let looked = Self.scenes(ofMedia: media, alreadySeen: first, from: reader)
            let places = await sources.places(near: stop.latitude, stop.longitude,
                                              radius: NightDraftRules.lookupRadius(for: stop),
                                              hour: calendar.component(.hour, from: stop.arrival))
            let stay = DateInterval(start: stop.arrival, end: max(stop.arrival, stop.departure))
            let enrichments = await sources.enrich(places.map { PlaceEnrichmentRequest($0) }, during: stay)
            var clues = NightDraftRules.signals(for: stop, photoText: await text, events: calendarEvents,
                                                altitudes: heights, crowd: answers[String(i)], motion: motion,
                                                scene: StopScene.pooling(await looked),
                                                position: (i, candidates.count), earlier: earlier,
                                                enrichments: enrichments, transit: readings[i],
                                                calendar: calendar)
            var match = NightDraftRules.pickVenue(for: stop, candidates: places, calendar: calendar,
                                                  history: history, clues: clues)
            // A stop the first read left unsure gets one closer read of the same photos, on the
            // phone: bigger, for smaller letters, and mirrored when the words look it
            // (`DeepvisionCloserRead`). Before the closer look below, so a sign that settles the
            // stop means nothing is asked of the server at all.
            if let first = match, DeepvisionCloserRead.isWorthIt(verdict: first.verdict, photoCount: media.count) {
                let more = await reader.closerText(inPhotos: media, alreadyRead: clues.photoText)
                let fuller = DeepvisionCloserRead.adding(more, to: clues.photoText)
                if fuller != clues.photoText {
                    clues.photoText = fuller
                    match = NightDraftRules.pickVenue(for: stop, candidates: places, calendar: calendar,
                                                      history: history, clues: clues) ?? first
                }
            }
            // A stop the guess can't call gets one closer look: the listed hours of its top three
            // places. Never for a stop it's sure of (the ask is empty), and once per stop at most.
            // Whatever comes back goes ahead of the phone's own guess at usual hours; nothing
            // back, and the first guess stands.
            if let first = match {
                let ask = PlaceEnrichmentAsk(
                    stopKey: PlaceEnrichmentAsk.stopKey(latitude: stop.latitude, longitude: stop.longitude,
                                                        arrival: stop.arrival),
                    verdict: first.verdict, options: first.topOptions, stay: stay)
                let listed = ask.isWorthAsking ? await sources.closerLook(ask) : []
                if !listed.isEmpty {
                    clues.enrichments = listed + enrichments
                    match = NightDraftRules.pickVenue(for: stop, candidates: places, calendar: calendar,
                                                      history: history, clues: clues) ?? first
                }
            }
            if let place = match?.place { earlier.append(StopStay.Earlier(place)) }
            matches.append(match)
        }
        guard build == builds else { return }
        let assessment = NightDraftRules.assess(candidates, matches: matches, transit: readings)
        guard assessment.offers else {
            // Nothing new to offer, but the draft on the card was already answered: it stays.
            guard answered.isEmpty else {
                phase = .ready
                return
            }
            stops = []
            phase = .nothing
            return
        }
        var review: [ReviewStop] = []
        for (i, assessed) in assessment.stops.enumerated() {
            let stop = assessed.stop
            var name = assessed.match?.place.name ?? stop.eventName
            // A night at someone's place takes no name from the street it was on.
            if assessed.isSomeonesPlace { name = PrivatePlace.defaultName }
            // Nor does a late stop that could be home.
            if name == nil, !stop.maybeHome { name = await sources.streetName(near: stop.latitude, stop.longitude) }
            review.append(ReviewStop(id: "draft-\(i)", name: name ?? Self.unnamedStop,
                                     category: assessed.match?.place.category ?? .other,
                                     area: assessed.match?.place.area,
                                     latitude: assessed.match?.place.latitude ?? stop.latitude,
                                     longitude: assessed.match?.place.longitude ?? stop.longitude,
                                     arrival: stop.arrival, departure: stop.departure,
                                     fromVisit: stop.source == .visit, photoIds: stop.photoIds,
                                     isSure: assessed.isSure,
                                     alternatives: assessed.match?.alternatives ?? [],
                                     options: assessed.match?.unsureOptions ?? [],
                                     isPrivatePlace: assessed.isSomeonesPlace,
                                     isUnplaced: !assessed.isSomeonesPlace && assessed.match == nil
                                         && stop.eventName == nil,
                                     eventTitle: stop.eventTitle,
                                     stopSpot: ImportSpot(latitude: stop.latitude, longitude: stop.longitude),
                                     clipCount: stop.clipIds.count,
                                     asked: Self.asked(about: assessed, nightDate: nightDate, heights: heights,
                                                       timeZone: calendar.timeZone)))
        }
        guard build == builds else { return }
        review = Self.keepingAnswers(answered, takenOff: takenOff, in: review, build: build)
        stops = review
        fromVisits = review.contains { $0.fromVisit }
        fromPhotos = review.contains { !$0.photoIds.isEmpty || $0.clipCount > 0 }
        fromCalendar = assessment.stops.contains { $0.stop.eventName != nil }
        phase = .ready
        await loadThumbnails()
    }

    /// A rebuilt draft with the last one's answers on it. A stop you confirmed, or changed, keeps
    /// its place and takes the new draft's photos and times. One the new draft no longer has stays
    /// on. One you took off stays off.
    static func keepingAnswers(_ answered: [ReviewStop], takenOff: [DraftRebuild.Spot],
                               in fresh: [ReviewStop], build: Int) -> [ReviewStop] {
        guard !answered.isEmpty || !takenOff.isEmpty else { return fresh }
        let matches = DraftRebuild.matches(old: answered.map { $0.spot(id: $0.id) } + takenOff,
                                           new: fresh.map { $0.spot(id: $0.id) })
        let gone = Set(takenOff.compactMap { matches[$0.id] })
        var out = fresh.filter { !gone.contains($0.id) }
        for old in answered {
            if let i = out.firstIndex(where: { $0.id == matches[old.id] }) {
                // What was put back has no list of its own: the guess made again, and its others.
                let guess = out[i].isPrivatePlace || out[i].isUnplaced ? [] : [out[i].candidate]
                let choices = PlaceChoices.distinct(guess + out[i].alternatives, besides: old.candidate)
                out[i].name = old.name
                out[i].category = old.category
                out[i].area = old.area
                out[i].latitude = old.latitude
                out[i].longitude = old.longitude
                out[i].alternatives = old.restored ? choices : old.alternatives
                out[i].options = []
                out[i].isPrivatePlace = old.isPrivatePlace
                // A street with no place on it, often a home, still keeps no map spot.
                out[i].isUnplaced = old.isUnplaced
                out[i].eventTitle = old.eventTitle ?? out[i].eventTitle
                if !old.restored { out[i].asked = old.asked }
                out[i].confirmed = true
                // A time set by hand stands too.
                if old.detected != nil {
                    out[i].detected = DateInterval(start: out[i].arrival, end: max(out[i].arrival, out[i].departure))
                    out[i].arrival = old.arrival
                    out[i].departure = old.departure
                }
            } else {
                // Its photos, unless another stop has them now.
                let elsewhere = Set(out.flatMap(\.photoIds))
                out.append(ReviewStop(id: "kept-\(build)-\(old.id)", name: old.name, category: old.category,
                                      area: old.area, latitude: old.latitude, longitude: old.longitude,
                                      arrival: old.arrival, departure: old.departure, fromVisit: old.fromVisit,
                                      photoIds: old.photoIds.filter { !elsewhere.contains($0) }, isSure: old.isSure,
                                      confirmed: true, alternatives: old.alternatives,
                                      isPrivatePlace: old.isPrivatePlace, isUnplaced: old.isUnplaced,
                                      eventTitle: old.eventTitle, stopSpot: old.stopSpot, clipCount: old.clipCount, asked: old.asked,
                                      detected: old.detected, isAdded: old.isAdded, restored: old.restored))
            }
        }
        return out.sorted { $0.arrival < $1.arrival }
    }

    /// What a stop's photos and clips show: what the first look found, or a look now.
    private static func scenes(ofMedia mediaIds: [String], alreadySeen: [PhotoScene]?,
                               from sources: NightDraftSources) async -> [PhotoScene] {
        if let alreadySeen { return alreadySeen }
        guard !mediaIds.isEmpty else { return [] }
        return await sources.scenes(ofMedia: mediaIds, alone: false)
    }

    /// What an answer about a drafted stop is made from (`DeepvisionFeedbackContext`): where the
    /// phone or the photos were (how high, how vague), when, and what Lore guessed and offered.
    /// Nil when no place was guessed: there's nothing to confirm or correct.
    static func asked(about assessed: AssessedDraftStop, nightDate: String, heights: [LocatedAltitude],
                      timeZone: TimeZone) -> DeepvisionFeedbackContext? {
        guard let match = assessed.match else { return nil }
        let stop = assessed.stop
        // A plan with nothing from the phone has no spot of its own to tell anyone about.
        let pin = stop.source == .calendar ? nil : ImportSpot(latitude: stop.latitude, longitude: stop.longitude)
        return DeepvisionFeedbackContext(
            nightDate: nightDate, pin: pin,
            altitude: DeepvisionFeedback.pinAltitude(photoIds: stop.mediaIds, among: heights),
            accuracy: stop.accuracy, arrival: stop.arrival, timeZone: timeZone, guess: match.place.name,
            options: match.topOptions.map(\.place.name), onlyYours: match.onlyYours)
    }

    /// A stop no place matched and no street name was found for.
    static let unnamedStop = "A place you stopped"

    // MARK: What the card shows

    var includedStops: [ReviewStop] { stops.filter(\.included) }

    /// The photos that carry over into the log flow: each kept stop's photos up to the stop
    /// cap (`NightDraftRules.pickPhotos`). The card counts and shows only these, so it never
    /// says more than New night out will hold.
    var photoIds: [String] { includedStops.flatMap { NightDraftRules.pickPhotos($0.photoIds) } }

    /// "Le Bain 11 PM → Pacha 1:10 AM · 12 photos".
    var summary: String {
        NightDraftText.summary(stops: includedStops.map { (name: $0.name, arrival: $0.arrival) },
                               photoCount: photoIds.count, calendar: calendar)
    }

    /// "Sat, Dec 12 · from your phone's visits and photos".
    var sourceLine: String {
        let source = NightDraftText.source(fromVisits: fromVisits, fromPhotos: fromPhotos, fromCalendar: fromCalendar)
        guard let day = storedDayDate(nightDate, timeZone: calendar.timeZone) else { return source }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = storedDayCalendar(timeZone: calendar.timeZone)
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE, MMM d"
        return "\(f.string(from: day)) · \(source)"
    }

    /// A stop's time on the timeline, on the night's own clock (`NightDraftRules.nightCalendar`).
    func timelineMinutes(of stop: ReviewStop) -> Int { NightDraftRules.timelineMinutes(stop.arrival, calendar: calendar) }

    /// When the phone left it, or its last photo was taken. Nil for a place the person added.
    func leftMinutes(of stop: ReviewStop) -> Int? {
        stop.isAdded ? nil : NightEnd.minutes(lastSeen: stop.departure, arrived: stop.arrival,
                                              start: timelineMinutes(of: stop), calendar: calendar)
    }

    /// "11 PM" for a stop.
    func time(of stop: ReviewStop) -> String { NightDraftText.time(stop.arrival, calendar: calendar) }

    /// "Drinks · 1 h 55 min · 6 photos".
    func meta(of stop: ReviewStop) -> String {
        var parts: [String] = []
        if stop.category != .other { parts.append(stop.category.label) }
        if stop.fromVisit {
            let length = NightDraftText.duration(stop.departure.timeIntervalSince(stop.arrival))
            if !length.isEmpty { parts.append(length) }
        }
        let photos = NightDraftText.photoCount(NightDraftRules.carriedPhotoCount(stop.photoIds.count))
        if !photos.isEmpty { parts.append(photos) }
        return parts.joined(separator: " · ")
    }

    // MARK: Edits

    /// "Were you here?": Yes keeps the stop, No takes it off.
    func answer(_ id: String, wasThere: Bool) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        if wasThere {
            stops[i].confirmed = true
            stops[i].options = []
            holdAnswer(for: stops[i])
        } else {
            remove(id)
        }
    }

    /// The stop is off the draft, or someone's place now: a place picked for it earlier no longer
    /// stands, so what was held about it goes.
    private func forgetAnswer(for id: String) {
        guard let asked = stops.first(where: { $0.id == id })?.asked else { return }
        feedback?.forget(asked)
    }

    /// The person settled what `stop` was: the answer waits for the night to be kept
    /// (`DeepvisionFeedbackOutbox`). Never for someone's place, and nothing when feedback is off.
    /// A typed name with no pin of its own isn't told either, and whatever was held before it goes.
    private func holdAnswer(for stop: ReviewStop, fromSearch: Bool = false) {
        guard let feedback, let asked = stop.asked, !stop.isPrivatePlace else { return }
        let picked = DraftPlaceCandidate(name: stop.name, category: stop.category, latitude: stop.latitude,
                                         longitude: stop.longitude, area: stop.area)
        if let answer = asked.answer(picked: picked, fromSearch: fromSearch, others: stop.alternatives) {
            feedback.hold(answer)
        } else {
            feedback.forget(asked)
        }
    }

    /// "Not a night out": the draft is put away, and what was answered on it is forgotten.
    func putAway() {
        isPutAway = true
        keepEdits()
        feedback?.discard(nightDate: nightDate)
    }

    /// One of a stop's top choices was tapped. The guess itself: it's confirmed as it is. Another
    /// place: the stop becomes it (`change`). Either way there's nothing left to ask.
    func choose(_ id: String, _ place: DraftPlaceCandidate) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        guard Self.isCurrentPlace(place, of: stops[i]) else { return change(id, to: place) }
        stops[i].confirmed = true
        stops[i].options = []
        holdAnswer(for: stops[i])
    }

    /// `place` is the one the stop already has.
    static func isCurrentPlace(_ place: DraftPlaceCandidate, of stop: ReviewStop) -> Bool {
        place.name == stop.name && place.latitude == stop.latitude && place.longitude == stop.longitude
    }

    /// "Change": the stop becomes `place`; the old place goes back on the list, unless it was
    /// someone's place: picked from the list it would come back with a map spot.
    /// `fromSearch`: the person looked it up, so it may not be a place Lore had found nearby.
    func change(_ id: String, to place: DraftPlaceCandidate, fromSearch: Bool = false) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        let isNew = fromSearch && place.name != stops[i].name && !stops[i].alternatives.contains { $0.name == place.name }
        // A street with no place on it isn't somewhere to go back to either.
        let wasNoPlace = stops[i].isPrivatePlace || stops[i].isUnplaced
        let old = DraftPlaceCandidate(name: stops[i].name, category: stops[i].category,
                                      latitude: stops[i].latitude, longitude: stops[i].longitude, area: stops[i].area)
        stops[i].alternatives = PlaceChoices.distinct((wasNoPlace ? [] : [old]) + stops[i].alternatives, besides: place)
        stops[i].name = place.name
        stops[i].category = place.category
        stops[i].area = place.area
        stops[i].latitude = place.latitude
        stops[i].longitude = place.longitude
        stops[i].isPrivatePlace = false
        stops[i].isUnplaced = false
        stops[i].confirmed = true
        stops[i].options = []
        // The guess was wrong: remembered where the phone was, for next time.
        if let spot = stops[i].stopSpot, let corrections {
            corrections.remember(KnownPlace(place, area: place.area), atLatitude: spot.latitude,
                                 longitude: spot.longitude, now: now())
        }
        holdAnswer(for: stops[i], fromSearch: isNew)
    }

    /// "Search another place": the stop becomes the place that was found. Someone's place, added
    /// from the search, keeps the name typed for it and gets no map spot.
    func pickSearched(_ id: String, _ place: ImportPlace) {
        guard !PrivatePlace.isPrivate(subtype: place.subtype) else { return makeSomeonesPlace(id, name: place.name) }
        change(id, to: DraftPlaceCandidate(name: place.name, category: place.category, latitude: place.latitude,
                                           longitude: place.longitude, area: place.area, subtype: place.subtype),
               fromSearch: true)
    }

    func remove(_ id: String) {
        // A place the person added isn't on the phone, so there's nothing a rebuild could put back.
        if let stop = stops.first(where: { $0.id == id }), !stop.isAdded {
            takenOff.append(stop.spot(id: "off-\(takenOff.count)"))
        }
        forgetAnswer(for: id)
        stops.removeAll { $0.id == id }
    }

    /// The stop was at another time: it takes its place in the night, as long a stay as before.
    func setTime(_ id: String, _ minutes: Int) {
        guard let i = stops.firstIndex(where: { $0.id == id }),
              let moment = nightMoment(nightDate: nightDate, minutes: minutes, timeZone: calendar.timeZone) else { return }
        let stay = max(0, stops[i].departure.timeIntervalSince(stops[i].arrival))
        if stops[i].detected == nil {
            stops[i].detected = DateInterval(start: stops[i].arrival, duration: stay)
        }
        stops[i].arrival = moment
        stops[i].departure = moment.addingTimeInterval(stay)
        stops[i].confirmed = true
        stops.sort { $0.arrival < $1.arrival }
    }

    /// The night as "Add a place" sees it.
    var placesSoFar: [StopDraft] {
        stops.map { stop in
            let spot = stop.savedSpot
            return StopDraft(tmpId: stop.id, name: stop.name, category: stop.category,
                             subtype: stop.isPrivatePlace ? PrivatePlace.subtype : nil, area: stop.area,
                             timeMinutes: timelineMinutes(of: stop), latitude: spot.latitude, longitude: spot.longitude)
        }
    }

    /// "Add a place": somewhere the phone has no visit or photo from, at its time in the night.
    func add(_ place: StopDraft) {
        guard let moment = nightMoment(nightDate: nightDate, minutes: place.timeMinutes, timeZone: calendar.timeZone)
        else { return }
        // No spot on the map is 0,0, which a night never keeps (`savedSpot`).
        stops.append(ReviewStop(id: "added-\(place.tmpId)", name: place.name, category: place.category, area: place.area,
                                latitude: place.latitude ?? 0, longitude: place.longitude ?? 0,
                                arrival: moment, departure: moment, fromVisit: false, photoIds: [], isSure: true,
                                confirmed: true, isPrivatePlace: PrivatePlace.isPrivate(subtype: place.subtype),
                                isAdded: true))
        stops.sort { $0.arrival < $1.arrival }
    }

    /// "Someone's place": a friend's home or a house party. Keeps its photos and time, loses the
    /// guessed place and any map spot. The places offered stay on the card
    /// (`PlaceChoices.keptForSomeonesPlace`), so a mis-tap is one tap back.
    func makeSomeonesPlace(_ id: String, name: String? = nil) {
        guard let i = stops.firstIndex(where: { $0.id == id }) else { return }
        forgetAnswer(for: id)
        // The bar it was isn't remembered as the place here (a pick made a moment ago, or an old one).
        if let spot = stops[i].stopSpot, let corrections, !stops[i].isPrivatePlace {
            corrections.forget(KnownPlace(name: stops[i].name, category: stops[i].category, latitude: stops[i].latitude,
                                          longitude: stops[i].longitude), atLatitude: spot.latitude, longitude: spot.longitude)
        }
        if !stops[i].isPrivatePlace {
            let old = stops[i].isUnplaced ? nil : DraftPlaceCandidate(
                name: stops[i].name, category: stops[i].category, latitude: stops[i].latitude,
                longitude: stops[i].longitude, area: stops[i].area)
            let kept = PlaceChoices.keptForSomeonesPlace(options: stops[i].options, current: old,
                                                         alternatives: stops[i].alternatives)
            stops[i].options = kept.options
            stops[i].alternatives = kept.alternatives
        }
        stops[i].name = PrivatePlace.name(typed: name)
        stops[i].category = .other
        stops[i].area = nil
        stops[i].isPrivatePlace = true
        // No longer a street with no place on it: it's someone's place.
        stops[i].isUnplaced = false
        stops[i].confirmed = true
    }

    /// Continue on the card's photo row: iOS's prompt, then the draft again with photos.
    func allowPhotos() async {
        photoAccess = await sources.requestPhotoAccess()
        if photoAccess == .allowed { await build() }
    }

    /// What the card's permission row reads and asks. Photos go through the draft, which reads the
    /// night again with them.
    var nudges: PermissionNudgeServices {
        var services = sources.nudges
        let ask = services.ask
        services.ask = { permission in
            if permission == .photos { await self.allowPhotos() } else { await ask(permission) }
        }
        return services
    }

    /// The row was answered, or something was turned on in Settings. Location is for the next night:
    /// there's nothing new to read for this one.
    func permissionAnswered(_ permission: NudgePermission) async {
        switch permission {
        case .photos: await refreshPhotoAccess()
        case .motion: if sources.nudges.answers().motion.isYes { await build() }
        case .location, .notifications: break
        }
    }

    /// Back from iOS Settings ("Open Settings" on the card): photos turned on there join the draft.
    func refreshPhotoAccess() async {
        guard photoAccess == .denied, sources.photoAccess != .denied else { return }
        photoAccess = sources.photoAccess
        if photoAccess == .allowed { await build() }
    }

    private func loadThumbnails() async {
        // Every square the strip can show: four thumbnails and "+N", or five thumbnails.
        for id in photoIds.prefix(Self.stripCount + 1) where thumbnails[id] == nil {
            if let image = await sources.thumbnail(for: id) { thumbnails[id] = image }
        }
    }

    /// Thumbnails loaded for the card; the rest show as "+N".
    static let stripCount = 4

    /// The photo strip's squares: `photos` thumbnails, a "+N" square for the rest (`more`), and
    /// `blanks` empty squares so every square is the same size: five squares a row, three at
    /// accessibility text sizes.
    static func stripTiles(photoCount: Int, accessibilitySize: Bool) -> (photos: Int, more: Int, blanks: Int) {
        let slots = accessibilitySize ? 3 : stripCount + 1
        guard photoCount > slots else { return (photoCount, 0, max(0, slots - photoCount)) }
        return (slots - 1, photoCount - (slots - 1), 0)
    }

    // MARK: Into the log flow

    /// Its calendar event's name, the one name that isn't made up for you. Nil: the card asks for one.
    var eventName: String? {
        includedStops.contains { !($0.eventTitle ?? "").trimmingCharacters(in: .whitespaces).isEmpty } ? suggestedTitle : nil
    }

    /// The night's name unless one is typed: its calendar event's, else its places ("Le Bain, then
    /// Pacha"). An event names the night only through a stop that's kept (sure, or "Were you here?"
    /// answered Yes): a plan the person said No to doesn't title the night.
    var suggestedTitle: String {
        NightDraftText.title(names: includedStops.map(\.name), eventTitles: includedStops.map(\.eventTitle))
    }

    /// The night as the log flow takes it: its date, its name (`title`, or `suggestedTitle`), and each
    /// stop kept on the card with its place, time and up to 6 photos (and how many more stayed
    /// in the library, for "+2 more in your library"). Nil with no stops left.
    ///
    /// `photosWithin`: seconds the photos may take in all. One only in iCloud can take minutes on a
    /// bad connection, and the night waited for it; those left stay in the library, as if over the cap.
    func makeFlow(photosWithin: TimeInterval = DraftPhotoLoader.limit) async -> FlowState? {
        guard !includedStops.isEmpty else { return nil }
        opening = true
        defer { opening = false }
        // The card can still be edited while photos load (iCloud), so this goes on until the photos
        // of the stops as they are now are all read.
        let loader = DraftPhotoLoader(sources, within: photosWithin)
        var images: [String: UIImage] = [:]
        var tried = Set<String>()
        while let id = includedStops.lazy.flatMap({ NightDraftRules.pickPhotos($0.photoIds) })
            .first(where: { !tried.contains($0) }) {
            // The debrief was closed while the photos loaded: nothing opens.
            guard !Task.isCancelled else { return nil }
            tried.insert(id)
            images[id] = await loader.image(id)
        }
        let kept = includedStops
        guard !Task.isCancelled, !kept.isEmpty else { return nil }
        var flow = FlowState()
        flow.date = nightDate
        let typed = singleLineText(title)
        flow.title = typed.isEmpty ? suggestedTitle : typed
        flow.onlyMe = onlyMe
        // Only the name Lore made up goes if the date is changed. A typed one, and Only me, are the
        // person's: they stay on any date.
        flow.filled = typed.isEmpty ? LogNightFill(night: nightDate, title: flow.title) : nil
        for stop in kept {
            let subtype = stop.isPrivatePlace ? PrivatePlace.subtype : nil
            let spot = stop.savedSpot
            let picked = NightDraftRules.pickPhotos(stop.photoIds)
            let photos = picked.compactMap { images[$0] }
            // Late, or in iCloud with no signal: said on the stop, not dropped with nothing said.
            let unread = picked.count - photos.count
            var draft = StopDraft(tmpId: IDGen.next(), name: stop.name, category: stop.category,
                                  subtype: subtype, area: stop.area, pending: false,
                                  timeMinutes: timelineMinutes(of: stop), leftMinutes: leftMinutes(of: stop),
                                  latitude: spot.latitude, longitude: spot.longitude, photos: photos,
                                  photosInLibrary: NightDraftRules.photosLeftInLibrary(stop.photoIds.count) + unread)
            draft.fill = stop.fill(night: nightDate)
            flow.stops.append(draft)
        }
        return flow
    }
}

/// What the person changed on the morning draft, kept on this phone until the night is logged or put
/// away, so iOS closing Lore loses none of it.
struct NightDraftEdits: Codable, Equatable {
    /// A stop answered, changed, moved or added.
    struct Stop: Codable, Equatable {
        var id: String
        var name: String
        var category: LoreCore.Category
        var area: String?
        /// Nil for someone's place, or a street with none on it: where a home is isn't written down.
        var latitude: Double?
        var longitude: Double?
        var arrival: Date
        var departure: Date
        /// When the phone was there, once it was moved to another time.
        var detected: DateInterval?
        var fromVisit: Bool
        var photoIds: [String]
        var isSure: Bool
        var isPrivatePlace: Bool
        var isUnplaced: Bool
        var isAdded: Bool

        init(_ stop: AutoDraftModel.ReviewStop) {
            id = stop.id
            name = stop.name
            category = stop.category
            area = stop.area
            (latitude, longitude) = stop.savedSpot
            arrival = stop.arrival
            departure = stop.departure
            detected = stop.detected
            fromVisit = stop.fromVisit
            photoIds = stop.photoIds
            isSure = stop.isSure
            isPrivatePlace = stop.isPrivatePlace
            isUnplaced = stop.isUnplaced
            isAdded = stop.isAdded
        }

        var reviewStop: AutoDraftModel.ReviewStop {
            AutoDraftModel.ReviewStop(id: id, name: name, category: category, area: area, latitude: latitude ?? 0,
                                      longitude: longitude ?? 0, arrival: arrival, departure: departure,
                                      fromVisit: fromVisit, photoIds: photoIds, isSure: isSure, confirmed: true,
                                      isPrivatePlace: isPrivatePlace, isUnplaced: isUnplaced, detected: detected,
                                      isAdded: isAdded, restored: true)
        }
    }

    var ownerId: String
    var date: String
    var title = ""
    var onlyMe = false
    var stops: [Stop] = []
    /// When the phone was at the stops taken off.
    var takenOff: [DateInterval] = []

    var takenOffSpots: [DraftRebuild.Spot] {
        takenOff.enumerated().map { i, time in
            DraftRebuild.Spot(id: "off-\(i)", latitude: 0, longitude: 0, arrival: time.start, departure: time.end,
                              hasPlace: false)
        }
    }
}

/// One night's changes: the morning draft is only ever last night's. Given back only to the account that
/// made them.
struct NightDraftEditStore {
    static let key = "lore.nightDraft.edits"
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    private var kept: NightDraftEdits? {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(NightDraftEdits.self, from: $0) }
    }

    func load(_ date: String) -> NightDraftEdits? {
        kept.flatMap { $0.date == date && $0.ownerId == userId() ? $0 : nil }
    }

    func save(_ edits: NightDraftEdits) {
        guard let data = try? JSONEncoder().encode(edits) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// Only me was turned off where the night is logged. The rest stays.
    func shareAgain(_ date: String) {
        guard var edits = load(date), edits.onlyMe else { return }
        edits.onlyMe = false
        save(edits)
    }

    /// The night was logged or put away. No `date`: signed out, whatever night it was.
    func clear(date: String? = nil) {
        guard date == nil || kept?.date == date else { return }
        defaults.removeObject(forKey: Self.key)
    }
}

/// Reads a draft's photos for the log flow, one after another, for at most `limit` seconds in all.
@MainActor
final class DraftPhotoLoader {
    nonisolated static let limit: TimeInterval = 20

    /// Photos that weren't in when time ran out. They stay in the library.
    private(set) var late = Set<String>()
    private let sources: NightDraftSources
    private let end: TimeInterval

    init(_ sources: NightDraftSources, within seconds: TimeInterval = DraftPhotoLoader.limit) {
        self.sources = sources
        end = ProcessInfo.processInfo.systemUptime + seconds
    }

    private final class Answer { var image: UIImage? }

    func image(_ id: String) async -> UIImage? {
        let left = end - ProcessInfo.processInfo.systemUptime
        guard left > 0 else {
            late.insert(id)
            return nil
        }
        let sources = self.sources
        let answer = Answer()
        let read = Task { @MainActor in answer.image = await sources.image(for: id) }
        guard await awaitTask(read, within: left) else {
            late.insert(id)
            return nil
        }
        return answer.image
    }
}

/// The phone's own visits, photos and places.
@MainActor
/// "Not a night out", kept on this phone (#370; `NightDraftDismissals` in LoreCore): per night,
/// with the photos its window had. Device-wide, since the photos and visits are the phone's.
final class NightDraftDismissalStore {
    static let shared = NightDraftDismissalStore()
    static let key = "lore.nightDraft.notANightOut"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var all: NightDraftDismissals { NightDraftDismissals.decoded(defaults.data(forKey: Self.key)) }

    /// The ids of the photos a draft of `nightDate` reads now, from 2 PM (none without access or a window).
    static func windowPhotoIds(nightDate: String, sources: NightDraftSources, calendar: Calendar) -> [String] {
        guard let window = NightDraftRules.photoWindow(nightDate: nightDate, calendar: calendar) else { return [] }
        return sources.photos(in: window).map(\.id)
    }

    func dismiss(nightDate: String, sources: NightDraftSources, calendar: Calendar, now: Date = Date()) {
        save(nightDate, Self.windowPhotoIds(nightDate: nightDate, sources: sources, calendar: calendar), at: now)
    }

    /// The same from a tap on the feed, with the photo library read off the main thread.
    @MainActor
    func dismissFromFeed(nightDate: String, sources: NightDraftSources, calendar: Calendar = .current,
                         now: Date = Date()) async {
        guard let window = NightDraftRules.photoWindow(nightDate: nightDate, calendar: calendar) else { return }
        let photos = await sources.loadPhotos(in: window)
        save(nightDate, photos.map(\.id), at: now)
    }

    private func save(_ nightDate: String, _ photoIds: [String], at now: Date) {
        var value = all
        value.dismiss(nightDate: nightDate, photoIds: photoIds, at: now)
        if let data = value.encoded() { defaults.set(data, forKey: Self.key) }
    }

    func isDismissed(nightDate: String, sources: NightDraftSources, calendar: Calendar) -> Bool {
        let value = all
        guard !value.byNight.isEmpty, value.byNight[nightDate] != nil else { return false }
        return value.isDismissed(nightDate: nightDate,
                                 photoIds: Self.windowPhotoIds(nightDate: nightDate, sources: sources, calendar: calendar))
    }
}

final class DeviceNightDraftSources: NightDraftSources {
    static let shared = DeviceNightDraftSources()

    func events(in window: DateInterval) -> [ImportEvent] {
        CalendarEventReader.readEvents(from: window.start, to: window.end)
    }

    /// The same read on a background thread, so the main thread never waits on EventKit.
    func loadEvents(in window: DateInterval) async -> [ImportEvent] {
        await Task.detached(priority: .userInitiated) {
            CalendarEventReader.readEvents(from: window.start, to: window.end)
        }.value
    }

    func visits() -> [DraftVisit] {
        let location = LocationManager.shared
        // A visit logged before location was turned off doesn't count.
        guard location.hasPermission else { return [] }
        return location.visitLog
    }

    var photoAccess: DraftPhotoAccess { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    var photosLimited: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited }

    static func access(_ status: PHAuthorizationStatus) -> DraftPhotoAccess {
        switch status {
        case .notDetermined: return .notAsked
        case .authorized, .limited: return .allowed
        default: return .denied
        }
    }

    /// Photos and video clips: a clip from the dance floor says where the night went as well as a
    /// photo does, and some stops have nothing else. Only when and where each was taken is read
    /// here, and how high up and how fast the phone was going.
    func photos(in window: DateInterval) -> [DraftPhoto] {
        guard photoAccess == .allowed else { return [] }
        return Self.readPhotos(in: window)
    }

    /// The same read on a background thread, so the main thread never waits on PhotoKit.
    func loadPhotos(in window: DateInterval) async -> [DraftPhoto] {
        guard photoAccess == .allowed else { return [] }
        return await Task.detached(priority: .userInitiated) { Self.readPhotos(in: window) }.value
    }

    /// Any thread: PhotoKit's fetches are safe off the main one. The afternoon and the evening are
    /// read apart (`PhotoSuggestRules.reads`): a read stops at its first 500, and an afternoon with
    /// more than that would leave the night out.
    private nonisolated static func readPhotos(in window: DateInterval) -> [DraftPhoto] {
        PhotoSuggestRules.reads(window, calendar: .current).flatMap { readPart($0) }
    }

    private nonisolated static func readPart(_ window: DateInterval) -> [DraftPhoto] {
        let options = PHFetchOptions()
        options.predicate = Self.mediaPredicate(in: window)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.fetchLimit = 500
        var photos: [DraftPhoto] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video, let taken = asset.creationDate else { return }
            let coordinate = asset.location?.coordinate
            // How high up, too: it can tell a rooftop bar from the one below it.
            let height = asset.location.map { PhotoAltitude(meters: $0.altitude, accuracy: $0.verticalAccuracy) }
            // And how fast the phone was going: a photo from a cab isn't a stop.
            let speed = asset.location.flatMap { $0.speed >= 0 ? $0.speed : nil }
            photos.append(DraftPhoto(id: asset.localIdentifier, takenAt: taken,
                                     latitude: coordinate?.latitude, longitude: coordinate?.longitude,
                                     accuracy: asset.location?.horizontalAccuracy,
                                     isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                                     altitude: height, isVideo: asset.mediaType == .video, speed: speed))
        }
        return photos
    }

    /// Photos and video clips taken in `window`.
    nonisolated static func mediaPredicate(in window: DateInterval) -> NSPredicate {
        NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
                    window.start as NSDate, window.end as NSDate,
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
    }

    func motion(in window: DateInterval) async -> [MotionSample] {
        await MotionActivityReader.samples(in: window)
    }

    func crowd(for query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd] {
        await SupabaseAPI.shared.fetchDeepvisionSignals(query)
    }

    /// The listed hours of an unsure stop's top places, from Lore's server, behind
    /// `LaunchFlags.deepvisionPlaces` (on). The one provider the whole app shares, so a stop is
    /// asked about once however often the draft is built.
    func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment] {
        guard LaunchFlags.deepvisionPlaces else { return [] }
        return await DeepvisionPlaces.shared.closerLook(ask)
    }

    var nudges: PermissionNudgeServices {
        PermissionNudgeServices(
            answers: {
                PermissionNudgeAnswers(photos: self.photoAccess.answer, location: LocationManager.shared.nudgeAccess,
                                       motion: MotionActivityReader.permission())
            },
            ask: { permission in
                switch permission {
                case .photos: _ = await self.requestPhotoAccess()
                case .location: LocationManager.shared.askFromNudge()
                case .motion: _ = await MotionActivityReader.ask()
                case .notifications: break
                }
            })
    }

    func requestPhotoAccess() async -> DraftPhotoAccess {
        Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate] {
        await nearbyPlaces(latitude: latitude, longitude: longitude)
    }

    func places(near latitude: Double, _ longitude: Double, radius: Double) async -> [DraftPlaceCandidate] {
        await nearbyPlaces(latitude: latitude, longitude: longitude, radius: radius)
    }

    func places(near latitude: Double, _ longitude: Double, radius: Double, hour: Int?) async -> [DraftPlaceCandidate] {
        await nearbyPlaces(latitude: latitude, longitude: longitude, radius: radius, hour: hour)
    }

    func text(inPhotos photoIds: [String]) async -> [[String]] {
        guard photoAccess == .allowed else { return [] }
        return await PhotoTextReader().text(in: photoIds)
    }

    func closerText(inPhotos photoIds: [String], alreadyRead: [[String]]) async -> [[String]] {
        guard photoAccess == .allowed else { return [] }
        return await PhotoTextReader().closerText(in: photoIds, alreadyRead: alreadyRead)
    }

    func scenes(ofMedia mediaIds: [String], alone: Bool) async -> [PhotoScene] {
        guard photoAccess == .allowed else { return [] }
        return await PhotoSceneReader().scenes(of: mediaIds, alone: alone)
    }

    func streetName(near latitude: Double, _ longitude: Double) async -> String? {
        let placemark = try? await CLGeocoder()
            .reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude)).first
        return placemark?.thoroughfare ?? placemark?.name
    }

    func thumbnail(for photoId: String) async -> UIImage? {
        await image(photoId, size: CGSize(width: 240, height: 240), mode: .aspectFill)
    }

    func image(for photoId: String) async -> UIImage? {
        guard let full = await image(photoId, size: CGSize(width: 1600, height: 1600), mode: .aspectFit) else { return nil }
        return await UploadJPEGs.screenCopyInBackground(of: full)
    }

    private func image(_ id: String, size: CGSize, mode: PHImageContentMode) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        // One answer (no low-quality first pass), from iCloud if need be.
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            let once = ResumeOnce()
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: mode,
                                                  options: options) { image, _ in
                guard once.claim() else { return }
                cont.resume(returning: image)
            }
        }
    }
}

/// Makes sure a continuation is resumed once, whatever calls back.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// The morning draft in the debrief: drafting, then the night to check and edit in one place: its name,
/// its stops ("Change", "Were you here?"), "Add a place", its photos, the permission row when one
/// would help (`PermissionNudgeRule`) and "Only me". Then "Rank it →" goes straight to ranking, so the
/// rank is part of the post. "Log another night" is for when last night isn't the one to log. With
/// nothing to offer it says so to `onNothing`, and never asks about the night itself.
struct NightDraftCard: View {
    @ObservedObject var draft: AutoDraftModel
    /// Opens the add flow on the draft's night (`opened`).
    let onReview: (FlowState) -> Void
    let onNotANightOut: () -> Void
    var onNothing: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    /// "Rank it", while its photos load.
    @State private var openTask: Task<Void, Never>?
    @State private var addingPlace = false
    @FocusState private var naming: Bool

    static var title: String { "Your night's ready ✨" }
    static var draftingTitle: String { "Drafting last night…" }
    static var privacyNote: String { "Drafted on your phone. Nothing is shared until you post." }
    /// A non-breaking space, so at XL the arrow never wraps onto a line of its own.
    static var rankAction: String { "Rank it\u{00A0}→" }
    static var anotherAction: String { "Log another night" }
    /// The gap between "Not a night out" and "Log another night" when they stack at accessibility
    /// sizes (it was 0, and the two read as one block).
    static var stackedActionSpacing: CGFloat { Theme.spaceMD }

    var body: some View {
        Group {
            switch draft.phase {
            // With nothing, it's closing: no change on the way out.
            case .drafting, .nothing: drafting
            case .ready: ready
            }
        }
        .onChange(of: draft.phase, initial: true) { _, phase in
            if phase == .nothing { onNothing() }
        }
        // By draft: a second one put in this card's place has to be built too, or it says
        // "Drafting last night…" for good.
        .task(id: ObjectIdentifier(draft)) { await draft.buildIfNeeded() }
        // Back from iOS Settings, where photo access may have been turned on.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await draft.refreshPhotoAccess() }
        }
        // Closed while the photos were loading: the add flow used to open anyway.
        .onDisappear { openTask?.cancel() }
    }

    private var drafting: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            LineLoader().accessibilityHidden(true)
            Text(Self.draftingTitle)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.privacyNote)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceXL).background(Theme.surface).cornerRadius(Theme.radiusLG)
        .padding(.top, Theme.spaceXL)
    }

    @ViewBuilder
    private var ready: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(Self.title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !draft.summary.isEmpty {
                Text(NightDraftText.unbroken(draft.summary))
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(draft.summary)
            }
            Text(NightDraftText.unbroken(draft.sourceLine))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(draft.sourceLine)
        }
        .padding(.top, Theme.spaceMD)

        NightNameField(title: $draft.title, givenName: draft.eventName, focused: $naming)
            .padding(.top, Theme.spaceSM)

        VStack(spacing: Theme.spaceSM) {
            ForEach(draft.stops) { stop in
                DraftStopRow(draft: draft, stop: stop)
            }
            LNAddStopButton(title: AddPlaceSheet.action) { addingPlace = true }
        }
        .padding(.top, Theme.spaceLG)
        .sheet(isPresented: $addingPlace) {
            AddPlaceSheet(night: draft.placesSoFar) { draft.add($0) }
        }

        if !draft.photoIds.isEmpty { photoStrip.padding(.top, Theme.spaceLG) }
        permissionRow(hasStops: true)
        OnlyMeRow(isOn: $draft.onlyMe).padding(.top, Theme.spaceLG)

        VStack(spacing: Theme.spaceXS) {
            PrimaryButton(title: draft.opening ? "Getting your photos…" : Self.rankAction,
                          disabled: draft.includedStops.isEmpty || draft.opening) {
                rank()
            }
            secondaryActions
        }
        .padding(.top, Theme.spaceXL)

        Label {
            Text(Self.privacyNote).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "lock.fill")
        }
        .font(Theme.caption).foregroundColor(Theme.textSecondary)
        .padding(.top, Theme.spaceSM)
    }

    private var secondaryActions: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Self.stackedActionSpacing))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        return layout {
            secondary("Not a night out", action: {
                openTask?.cancel()
                onNotANightOut()
            })
            secondary(Self.anotherAction, action: {
                openTask?.cancel()
                onReview(FlowState())
            })
        }
    }

    /// The add flow for the draft, on ranking.
    private func rank() {
        guard !draft.opening else { return }
        // Named by you, or by your own calendar: it's what you'll know the night by in the ranking.
        guard draft.eventName != nil || NightNameField.isNamed(draft.title) else {
            FaceliftHaptics.selection()
            naming = true
            return
        }
        openTask = Task {
            guard let made = await draft.makeFlow(), !Task.isCancelled else { return }
            onReview(Self.ranked(made))
        }
    }

    /// The draft's flow as the add flow opens it: straight on ranking.
    static func ranked(_ flow: FlowState) -> FlowState {
        var opened = flow
        opened.phase = "rank"
        return opened
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, typeSize.isAccessibilitySize ? Theme.spaceXS : 0)
                .contentShape(Rectangle())
        }
    }

    /// The first photos, then "+N", as equal squares that share the row's width: fixed tiles were
    /// wider than the screen (and pushed the whole card off both edges at large text sizes).
    /// Fewer, bigger tiles at accessibility sizes.
    private var photoStrip: some View {
        let ids = draft.photoIds
        let tiles = AutoDraftModel.stripTiles(photoCount: ids.count, accessibilitySize: typeSize.isAccessibilitySize)
        let shown = Array(ids.prefix(tiles.photos))
        return HStack(spacing: Theme.spaceSM) {
            ForEach(shown, id: \.self) { id in
                square {
                    if let image = draft.thumbnails[id] {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Theme.surface
                    }
                }
            }
            if tiles.more > 0 {
                square {
                    Text("+\(tiles.more)")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .minimumScaleFactor(0.5).lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.surface)
                }
            }
            // Empty squares keep the tiles the same size when there are only a few photos.
            ForEach(0..<tiles.blanks, id: \.self) { _ in
                Color.clear.aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NightDraftText.photoCount(ids.count))
    }

    /// A square that takes an equal share of the row.
    private func square<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay(content())
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
    }

    /// The one permission that would have helped this draft, if any.
    private func permissionRow(hasStops: Bool) -> some View {
        PermissionNudgeSlot(moment: .morningDraft(hasStops: hasStops,
                                                  unsureVisit: draft.stops.contains { $0.fromVisit && $0.asking }),
                            services: draft.nudges, topSpacing: Theme.spaceLG,
                            onAnswered: { permission in Task { await draft.permissionAnswered(permission) } })
    }
}

/// One stop on the draft: its time, place and photos, and "Change" (its place, its time, or off). A
/// stop the draft isn't sure
/// of is dashed and asks "Were you here?".
struct DraftStopRow: View {
    @ObservedObject var draft: AutoDraftModel
    let stop: AutoDraftModel.ReviewStop
    @State private var searching = false
    /// "Change the time" was picked.
    @State private var editingTime = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Its time is a dot dragged sideways: no swipe while that's open.
        SwipeToRemove(name: stop.name, enabled: !editingTime, onRemove: {
            FaceliftHaptics.answer(adds: false)
            draft.remove(stop.id)
        }) { row }
    }

    private var row: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.spaceMD))
        return layout {
            Text(draft.time(of: stop))
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(stop.name)
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.spaceSM)
                    if !typeSize.isAccessibilitySize { changeMenu }
                }
                let meta = draft.meta(of: stop)
                if !meta.isEmpty {
                    Text(NightDraftText.unbroken(meta))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(meta)
                }
                if editingTime {
                    TimeStepper(minutes: Binding(get: { draft.timelineMinutes(of: stop) },
                                                 set: { draft.setTime(stop.id, $0) }), stopName: stop.name,
                                others: draft.stops.filter { $0.id != stop.id }.map { draft.timelineMinutes(of: $0) })
                        .padding(.top, Theme.spaceXS)
                }
                if !stop.options.isEmpty {
                    // Deepvision's top choices take the place of the yes/no question.
                    topChoices.padding(.top, Theme.spaceXS)
                } else if stop.asking {
                    wereYouHere
                        .padding(.top, typeSize.isAccessibilitySize ? Theme.spaceSM : Theme.spaceXS)
                }
                if stop.asking { otherAnswers.padding(.top, Theme.spaceXS) }
                // On its own line at accessibility sizes: beside the name it left room for a word a
                // row, and broke long ones.
                if typeSize.isAccessibilitySize { changeMenu.padding(.top, Theme.spaceXS) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceMD)
        .background(stop.asking ? Color.clear : Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusMD)
                .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: stop.asking ? [5, 4] : []))
        )
        .sheet(isPresented: $searching) {
            ImportPlaceSearchSheet(placeName: stop.name, time: draft.time(of: stop), latitude: stop.latitude,
                                   longitude: stop.longitude, isPrivate: stop.isPrivatePlace || stop.isUnplaced,
                                   city: PlaceSearchCity.ofNight(draft.stops.map(\.searchSpot), replacing: stop.searchSpot),
                                   onPick: { place in draft.pickSearched(stop.id, place) })
        }
    }

    /// The stop's number on the card, for its buttons' identifiers.
    private var number: Int { (draft.stops.firstIndex { $0.id == stop.id } ?? 0) + 1 }

    /// The place the stop has now, as "Change" would list it.
    private var current: DraftPlaceCandidate {
        DraftPlaceCandidate(name: stop.name, category: stop.category, latitude: stop.latitude, longitude: stop.longitude,
                            area: stop.area, subtype: stop.isPrivatePlace ? PrivatePlace.subtype : nil)
    }

    /// None of the places offered: a house party, or one to look up. On the card while it's still
    /// asking; after that they're under "Change".
    private var otherAnswers: some View {
        ChipFlow(spacing: Theme.spaceSM) {
            if !stop.isPrivatePlace {
                ImportPill(title: PrivatePlace.defaultName, icon: PrivatePlace.icon, accent: true,
                           label: ImportCardView.housePartyLabel(for: stop.name)) { draft.makeSomeonesPlace(stop.id) }
                    .accessibilityIdentifier(ImportCardView.housePartyId(stop: number))
            }
            ImportPill(title: ImportCardView.searchAnotherAction, icon: "magnifyingglass", accent: true,
                       label: ImportCardView.searchLabel(for: stop.name)) { searching = true }
                .accessibilityIdentifier(ImportCardView.searchId(stop: number))
        }
    }

    static let timeAction = "Change the time"

    /// The other places nearby, a house party, Search, the time, and Remove.
    private var changeMenu: some View {
        Menu {
            // By position: two branches can share a name.
            ForEach(Array(PlaceChoices.distinct(stop.alternatives, besides: current).enumerated()), id: \.offset) { _, place in
                Button(place.name) { draft.change(stop.id, to: place) }
            }
            if !stop.isPrivatePlace {
                Button {
                    draft.makeSomeonesPlace(stop.id)
                } label: {
                    Label(PrivatePlace.defaultName, systemImage: PrivatePlace.icon)
                }
            }
            Button {
                searching = true
            } label: {
                Label(ImportCardView.searchAnotherAction, systemImage: "magnifyingglass")
            }
            // Once it's a stop: moving one that's still asking would answer "Were you here?" too.
            if !stop.asking {
                Button { editingTime = true } label: { Label(Self.timeAction, systemImage: "clock") }
            }
            Divider()
            Button("Remove stop", role: .destructive) { draft.remove(stop.id) }
        } label: {
            Text("Change")
                .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                .fixedSize()
                .minTapTarget(alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
                // Beside the name, the 44pt tap area reaches into the row's padding instead of
                // pushing the line under the name down.
                .padding(.vertical, typeSize.isAccessibilitySize ? 0 : -Theme.spaceMD)
        }
        .accessibilityLabel("Change \(stop.name)")
    }

    /// Over a stop's top choices, when Lore can't tell which place it was.
    static let unsurePrompt = ImportCardView.unsurePrompt
    /// Over the choices a stop keeps once it's someone's place.
    static let switchBackPrompt = "Or was it one of these?"

    /// What VoiceOver says for a choice: "Choose Dante, Drinks, 150 ft away", and for the guess
    /// itself "Keep Dante, Drinks, 150 ft away".
    static func choiceLabel(_ option: DeepvisionOption<DraftPlaceCandidate>, for stop: AutoDraftModel.ReviewStop) -> String {
        "\(AutoDraftModel.isCurrentPlace(option.place, of: stop) ? "Keep" : "Choose") \(option.spokenLabel())"
    }

    /// The stop's top places while Lore isn't sure which it was, the guess first: one tap picks
    /// one (tapping the guess keeps it). "Change" still has the rest, and Remove.
    private var topChoices: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(stop.isPrivatePlace ? Self.switchBackPrompt : Self.unsurePrompt)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(stop.options.enumerated()), id: \.offset) { i, option in
                ImportChoiceRow(name: option.place.name, detail: option.detail(),
                                isGuess: AutoDraftModel.isCurrentPlace(option.place, of: stop),
                                label: Self.choiceLabel(option, for: stop)) { draft.choose(stop.id, option.place) }
                    .accessibilityIdentifier(ImportCardView.choiceId(stop: number, rank: i + 1))
            }
        }
    }

    /// The question, then Yes and No; at accessibility sizes the buttons go under the question.
    private var wereYouHere: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        return layout {
            Text("Were you here?")
                .font(Theme.caption).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.spaceSM) { yesNo }
        }
    }

    @ViewBuilder
    private var yesNo: some View {
            // Neither answer is pre-selected: both look the same until one is tapped (a filled
            // Yes read as already answered). Tapping either answers at once (`answer`).
            answerButton("Yes", selected: Self.selectedAnswer(stop) == true) { draft.answer(stop.id, wasThere: true) }
                .accessibilityLabel("Yes, I was at \(stop.name)")
            answerButton("No", selected: Self.selectedAnswer(stop) == false) { draft.answer(stop.id, wasThere: false) }
                .accessibilityLabel("No, I wasn't at \(stop.name)")
    }

    /// The answer shown as chosen on "Were you here?": none while the stop is still asking.
    static func selectedAnswer(_ stop: AutoDraftModel.ReviewStop) -> Bool? {
        stop.asking ? nil : true
    }

    private func answerButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(selected ? Theme.onAccent : Theme.text)
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, 6)
                .background(selected ? Theme.accent : Color.clear).clipShape(Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Theme.fieldBorder, lineWidth: 1))
                .minTapTarget()
        }
    }
}

#if DEBUG
// MARK: - Screenshots (made-up night)

/// Fixed visits, photos and places: nothing is read from the phone. Screenshots and tests.
@MainActor
final class FixtureNightDraftSources: NightDraftSources {
    var visitList: [DraftVisit]
    var photoList: [DraftPhoto]
    var photoAccess: DraftPhotoAccess
    var photosLimited = false
    /// What the photo row's Continue grants.
    var grants: DraftPhotoAccess
    /// Location and motion, as the permission row reads them. Asking for one turns it on.
    var locationAccess: NudgeLocationAccess = .always
    var motionAccess: PermissionAnswer = .allowed
    /// What the row asked iOS for, and how often it opened Settings.
    private(set) var nudgeAsks: [NudgePermission] = []
    private(set) var settingsOpened = 0
    /// Where the row's answers are kept (nowhere unless a test says), and its clock.
    var nudgeStore = PermissionNudgeStore(userId: { nil })
    var clock: Date?
    /// Places by the stop they're near (any place within 250 m of the stop counts).
    var placeList: [DraftPlaceCandidate]
    var images: [String: UIImage]
    /// What the photos say, by photo id (nothing unless a test sets it).
    var photoTexts: [String: [String]] = [:]
    /// What a closer read of the photos adds, by photo id (nothing unless a test sets it).
    var closerPhotoTexts: [String: [String]] = [:]
    /// The ids each closer read asked about, so a test can see which stops got one.
    private(set) var closerTextAsks: [[String]] = []
    /// What the photos and clips show, by id (nothing unless a test sets it).
    var photoScenes: [String: PhotoScene] = [:]
    /// What a provider says about the places nearby. Nil: the phone's own guess at usual hours.
    var enrichments: [PlaceEnrichment]? = nil
    /// What a closer look at an unsure stop says (nothing unless a test sets it).
    var closerLooks: [PlaceEnrichment] = []
    /// Each closer look that was asked for, so a test can see what would leave the phone.
    private(set) var closerLookAsks: [PlaceEnrichmentAsk] = []
    /// The ids each look at the photos asked about, so a test can see that clips are looked at too.
    private(set) var sceneAsks: [[String]] = []
    /// The evening's calendar events (none unless a test sets them).
    var eventList: [ImportEvent] = []
    /// How the phone was moving (nothing unless a test sets it).
    var motionSamples: [MotionSample] = []
    /// What Lore's server says about the draft's stops, by key (nothing unless a test sets it).
    var crowdAnswers: [String: DeepvisionCrowd] = [:]
    /// What the server was asked, so a test can see what would leave the phone.
    private(set) var crowdQueries: [DeepvisionCrowdQuery] = []
    private(set) var photoAsks = 0
    /// How many times the calendar was read the blocking way (`events(in:)`) and the off-main
    /// way (`loadEvents(in:)`), so a test can tell which one a caller used.
    private(set) var blockingEventReads = 0
    private(set) var backgroundEventReads = 0
    /// The same for the photo library.
    private(set) var blockingPhotoReads = 0
    private(set) var backgroundPhotoReads = 0

    init(visits: [DraftVisit] = [], photos: [DraftPhoto] = [], photoAccess: DraftPhotoAccess = .allowed,
         grants: DraftPhotoAccess = .allowed, places: [DraftPlaceCandidate] = [], images: [String: UIImage] = [:]) {
        visitList = visits
        photoList = photos
        self.photoAccess = photoAccess
        self.grants = grants
        placeList = places
        self.images = images
    }

    func visits() -> [DraftVisit] { visitList }
    func photos(in window: DateInterval) -> [DraftPhoto] {
        blockingPhotoReads += 1
        return photosTaken(in: window)
    }
    func loadPhotos(in window: DateInterval) async -> [DraftPhoto] {
        backgroundPhotoReads += 1
        return photosTaken(in: window)
    }
    private func photosTaken(in window: DateInterval) -> [DraftPhoto] {
        photoAccess == .allowed ? photoList.filter { window.contains($0.takenAt) } : []
    }
    func events(in window: DateInterval) -> [ImportEvent] {
        blockingEventReads += 1
        return eventList.filter { window.contains($0.startsAt) }
    }
    func loadEvents(in window: DateInterval) async -> [ImportEvent] {
        backgroundEventReads += 1
        return eventList.filter { window.contains($0.startsAt) }
    }
    var nudges: PermissionNudgeServices {
        let clock = self.clock
        return PermissionNudgeServices(
            answers: {
                PermissionNudgeAnswers(photos: self.photoAccess.answer, location: self.locationAccess,
                                       motion: self.motionAccess)
            },
            ask: { permission in
                self.nudgeAsks.append(permission)
                switch permission {
                case .photos: _ = await self.requestPhotoAccess()
                case .location: self.locationAccess = .always
                case .motion: self.motionAccess = .allowed
                case .notifications: break
                }
            },
            openSettings: { self.settingsOpened += 1 },
            store: nudgeStore,
            now: { clock ?? Date() })
    }
    func requestPhotoAccess() async -> DraftPhotoAccess {
        photoAsks += 1
        photoAccess = grants
        return grants
    }
    func places(near latitude: Double, _ longitude: Double) async -> [DraftPlaceCandidate] {
        placeList.filter { draftDistanceMeters(latitude, longitude, $0.latitude, $0.longitude) <= 250 }
    }
    func streetName(near latitude: Double, _ longitude: Double) async -> String? { "W 13th St" }
    func thumbnail(for photoId: String) async -> UIImage? { images[photoId] }
    func image(for photoId: String) async -> UIImage? { images[photoId] }
    func text(inPhotos photoIds: [String]) async -> [[String]] { photoIds.compactMap { photoTexts[$0] } }
    func closerText(inPhotos photoIds: [String], alreadyRead: [[String]]) async -> [[String]] {
        closerTextAsks.append(photoIds)
        return photoIds.compactMap { closerPhotoTexts[$0] }
    }
    func scenes(ofMedia mediaIds: [String], alone: Bool) async -> [PhotoScene] {
        sceneAsks.append(mediaIds)
        return mediaIds.compactMap { photoScenes[$0] }
    }
    func enrich(_ places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment] {
        if let enrichments { return enrichments }
        return await DeepvisionPlaceEnricher().enrichments(for: places, during: stay)
    }
    func closerLook(_ ask: PlaceEnrichmentAsk) async -> [PlaceEnrichment] {
        closerLookAsks.append(ask)
        return closerLooks
    }
    func motion(in window: DateInterval) async -> [MotionSample] { motionSamples }
    func crowd(for query: DeepvisionCrowdQuery) async -> [String: DeepvisionCrowd] {
        crowdQueries.append(query)
        return crowdAnswers
    }
}

/// The made-up Saturday from the mockup (Dec 12): The Standard Grill for 18 minutes ("Were you
/// here?"), Le Bain at 11 PM with 6 photos, Pacha at 1:10 AM with 8. No real people.
@MainActor
enum AutoDraftShots {
    static let screens = ["autodraft-card", "autodraft-photo-ask", "autodraft-log",
                          "autodraft-changed", "autodraft-yes", "autodraft-no", "autodraft-photos-denied",
                          "autodraft-photos-limited"]
    static let nightDate = "2026-12-12"
    /// When the draft is looked at: 9 AM the morning after.
    static var morning: Date { at(13, 9) }
    /// The made-up account's name in the greeting ("Good morning, Riley").
    static let username = "Riley"

    private static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    static let leBain = DraftPlaceCandidate(name: "Le Bain", category: .club, latitude: 40.7410, longitude: -74.0080,
                                           area: "New York, NY")
    static let pacha = DraftPlaceCandidate(name: "Pacha", category: .club, latitude: 40.7630, longitude: -73.9970,
                                          area: "New York, NY")

    static func photoIds(_ prefix: String, _ count: Int) -> [String] { (0..<count).map { "\(prefix)-\($0)" } }

    static func stops(withPhotos: Bool = true) -> [AutoDraftModel.ReviewStop] {
        [AutoDraftModel.ReviewStop(id: "grill", name: "The Standard Grill", category: .dinner, area: "New York, NY",
                                   latitude: 40.7408, longitude: -74.0078, arrival: at(12, 22, 5),
                                   departure: at(12, 22, 23), fromVisit: true, photoIds: [], isSure: false),
         AutoDraftModel.ReviewStop(id: "bain", name: leBain.name, category: leBain.category, area: leBain.area,
                                   latitude: leBain.latitude, longitude: leBain.longitude, arrival: at(12, 23),
                                   departure: at(13, 0, 55), fromVisit: true,
                                   photoIds: withPhotos ? photoIds("bain", 6) : [], isSure: true,
                                   alternatives: [DraftPlaceCandidate(name: "The Standard, High Line", category: .drinks,
                                                                      latitude: 40.7409, longitude: -74.0081)]),
         AutoDraftModel.ReviewStop(id: "pacha", name: pacha.name, category: pacha.category, area: pacha.area,
                                   latitude: pacha.latitude, longitude: pacha.longitude, arrival: at(13, 1, 10),
                                   departure: at(13, 3, 40), fromVisit: true,
                                   photoIds: withPhotos ? photoIds("pacha", 8) : [], isSure: true)]
    }

    static var images: [String: UIImage] {
        var all: [String: UIImage] = [:]
        let warm: [(UIColor, UIColor)] = [(.systemPink, .systemPurple), (.systemOrange, .systemRed),
                                          (.systemPurple, .systemIndigo), (.systemRed, .systemBrown)]
        for (i, id) in (photoIds("bain", 6) + photoIds("pacha", 8)).enumerated() {
            all[id] = photo(warm[i % warm.count].0, warm[i % warm.count].1)
        }
        return all
    }

    private static func photo(_ top: UIColor, _ bottom: UIColor) -> UIImage {
        let size = CGSize(width: 400, height: 400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height),
                                                 options: [])
            }
            UIColor.white.withAlphaComponent(0.8).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 250, y: 60, width: 80, height: 80))
        }
    }

    /// The draft as the card shows it.
    static func draft(photoAccess: DraftPhotoAccess = .allowed, withPhotos: Bool = true,
                      motion: PermissionAnswer = .allowed) -> AutoDraftModel {
        let pictures = withPhotos ? Self.images : [:]
        let sources = FixtureNightDraftSources(photoAccess: photoAccess, images: pictures)
        sources.motionAccess = motion
        return AutoDraftModel(nightDate: nightDate, readyStops: stops(withPhotos: withPhotos),
                              sources: sources, thumbnails: pictures)
    }

    /// After "Change" on Le Bain: the other place nearby picked.
    static func changed() -> AutoDraftModel {
        let draft = Self.draft()
        if let bain = draft.stops.first(where: { $0.id == "bain" }), let other = bain.alternatives.first {
            draft.change(bain.id, to: other)
        }
        return draft
    }

    /// "Were you here?" answered for The Standard Grill: Yes keeps it, No takes it off.
    static func answered(wasThere: Bool) -> AutoDraftModel {
        let draft = Self.draft()
        draft.answer("grill", wasThere: wasThere)
        return draft
    }

    /// Limited photo access: only the few photos picked for Lore (2 at Le Bain, 1 at Pacha).
    static func limited() -> AutoDraftModel {
        let picked: Set<String> = ["bain-0", "bain-3", "pacha-2"]
        let stops = Self.stops().map { stop -> AutoDraftModel.ReviewStop in
            var s = AutoDraftModel.ReviewStop(id: stop.id, name: stop.name, category: stop.category, area: stop.area,
                                              latitude: stop.latitude, longitude: stop.longitude,
                                              arrival: stop.arrival, departure: stop.departure,
                                              fromVisit: stop.fromVisit,
                                              photoIds: stop.photoIds.filter(picked.contains), isSure: stop.isSure)
            s.alternatives = stop.alternatives
            return s
        }
        let pictures = Self.images.filter { picked.contains($0.key) }
        return AutoDraftModel(nightDate: nightDate, readyStops: stops,
                              sources: FixtureNightDraftSources(photoAccess: .allowed, images: pictures),
                              thumbnails: pictures)
    }

    /// Nothing sure enough to offer.
    static func nothing() -> AutoDraftModel {
        AutoDraftModel(nightDate: nightDate, readyStops: [],
                       sources: FixtureNightDraftSources(photoAccess: .denied))
    }

    /// New night out, filled in from the draft, as `makeFlow` builds it (closing its ranking goes there).
    static var flow: FlowState {
        var flow = FlowState()
        flow.date = nightDate
        flow.title = NightDraftText.title([leBain.name, pacha.name])
        let pictures = Self.images
        flow.stops = [
            StopDraft(tmpId: "shot-bain", name: leBain.name, category: leBain.category, area: leBain.area,
                      timeMinutes: 23 * 60, latitude: leBain.latitude, longitude: leBain.longitude,
                      photos: NightDraftRules.pickPhotos(photoIds("bain", 6)).compactMap { pictures[$0] }),
            StopDraft(tmpId: "shot-pacha", name: pacha.name, category: pacha.category, area: pacha.area,
                      timeMinutes: 70, latitude: pacha.latitude, longitude: pacha.longitude,
                      photos: NightDraftRules.pickPhotos(photoIds("pacha", 8)).compactMap { pictures[$0] },
                      photosInLibrary: NightDraftRules.photosLeftInLibrary(8)),
        ]
        return flow
    }
}

/// One auto-draft screen by name (`AutoDraftShots.screens`), on made-up data.
struct AutoDraftShotScreen: View {
    let name: String
    @StateObject private var auth: AuthModel = {
        let auth = AuthModel()
        auth.currentUsername = AutoDraftShots.username
        return auth
    }()

    var body: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "autodraft-card":
            debrief(AutoDraftShots.draft())
        case "autodraft-photo-ask":
            debrief(AutoDraftShots.draft(photoAccess: .notAsked, withPhotos: false))
        case "autodraft-changed":
            // After Change: Le Bain swapped for the other place nearby (the menu itself is a
            // system menu and doesn't draw in a snapshot).
            debrief(AutoDraftShots.changed())
        case "autodraft-yes":
            debrief(AutoDraftShots.answered(wasThere: true))
        case "autodraft-no":
            debrief(AutoDraftShots.answered(wasThere: false))
        case "autodraft-photos-denied":
            debrief(AutoDraftShots.draft(photoAccess: .denied, withPhotos: false))
        case "autodraft-photos-limited":
            debrief(AutoDraftShots.limited())
        case "autodraft-log":
            LogNightView(flow: .constant(AutoDraftShots.flow), auth: auth, onClose: {}, clock: { AutoDraftShots.morning })
                .padding(AddFlowView.edgePadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Theme.background)
        default:
            EmptyView()
        }
    }

    private func debrief(_ draft: AutoDraftModel) -> some View {
        Self.debrief(draft, auth: auth)
    }

    /// Always in the morning. By the real clock, a run after 5 PM said "Good evening" and every
    /// screen here came out changed.
    static func debrief(_ draft: AutoDraftModel, auth: AuthModel) -> MorningDebriefView {
        MorningDebriefView(model: AppModel(), auth: auth, isPresented: .constant(true),
                           onEditNight: { _ in }, draft: draft,
                           now: { AutoDraftShots.morning })
    }
}
#endif

// MARK: - An icon in a circle

/// An SF Symbol centred in a filled circle. The circle grows with the text from `base`, up to
/// `cap`, and the symbol is sized from the circle, so it never spills out at accessibility sizes
/// (a symbol set in a Dynamic Type font inside a fixed circle did: the debrief's close X, the
/// photo ask's icon, and the stop icons on New night out).
struct IconInCircle: View {
    let systemName: String
    let base: CGFloat
    let cap: CGFloat
    let fill: Color
    let tint: Color
    var weight: Font.Weight = .regular
    /// 1 at the default text size.
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let side = IconCircleMetrics.circle(base: base, scale: scale, cap: cap)
        Image(systemName: systemName)
            .font(.system(size: IconCircleMetrics.glyph(circle: side), weight: weight))
            .foregroundColor(tint)
            .frame(width: side, height: side)
            .background(fill)
            .clipShape(Circle())
    }
}

enum IconCircleMetrics {
    /// The circle: `base` at the default text size, growing with it, never past `cap`.
    static func circle(base: CGFloat, scale: CGFloat, cap: CGFloat) -> CGFloat {
        min(max(base, base * scale), cap)
    }

    /// The symbol's point size: under half the circle, so even a wide symbol stays inside it.
    static func glyph(circle: CGFloat) -> CGFloat { (circle * 0.44).rounded() }
}
