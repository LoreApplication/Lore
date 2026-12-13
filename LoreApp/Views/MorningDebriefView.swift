import SwiftUI
import LoreCore

struct MorningDebriefView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var isPresented: Bool
    var detectedPlace: String? = nil
    var onEditNight: (String) -> Void
    var onStartNight: () -> Void
    /// Overlapping nights (flag off): "Sam logged Bar Pisellino. You too? [Add]" under last night.
    @StateObject private var suggestions = MorningSuggestionsModel()

    private var recentNight: Evening? {
        let cal = Calendar.current
        let recentDates: Set<String> = [isoString(Date()),
                                        isoString(cal.date(byAdding: .day, value: -1, to: Date()) ?? Date())]
        return model.db.eveningRank
            .compactMap { model.db.evenings[$0] }
            .first { recentDates.contains($0.date) }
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
                            Image(systemName: "xmark")
                                .font(Theme.body).fontWeight(.semibold)
                                .foregroundColor(Theme.textSecondary)
                                .frame(width: 36, height: 36)
                                .background(Theme.surface)
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Close")
                    }
                    .padding(.top, Theme.spaceSM)

                    greeting
                        .padding(.top, 20)

                    if let night = recentNight { recap(night) } else { prompt }
                }
                .padding(Theme.spaceXL)
            }
        }
    }

    /// What VoiceOver reads for the greeting, however it's laid out.
    static func greetingLabel(name: String) -> String {
        name.isEmpty ? "Good morning" : "Good morning, \(name)"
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
        .accessibilityLabel(MorningDebriefView.greetingLabel(name: name))
        .accessibilityAddTraits(.isHeader)
    }

    /// "Good morning, maya_f" on one line when it fits. Otherwise the name gets its own line,
    /// so a long name wraps by itself instead of cutting the greeting off.
    @ViewBuilder
    private var greeting: some View {
        let name = auth.currentUsername
        if name.isEmpty {
            ViewThatFits(in: .horizontal) {
                Text("Good morning")
                Text("Morning")
            }
            .font(greetingFont).foregroundColor(Theme.text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MorningDebriefView.greetingLabel(name: ""))
            .accessibilityAddTraits(.isHeader)
        } else {
            ViewThatFits(in: .horizontal) {
                Text("Good morning, \(name)")
                    .font(greetingFont).foregroundColor(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                twoLineGreeting(MorningDebriefView.greetingFirstLine, name: name)
                // At the largest sizes even "Good morning," is wider than the screen, which split
                // it one word per line; "Morning," keeps the greeting to two lines.
                twoLineGreeting(MorningDebriefView.greetingShortFirstLine, name: name)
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

    @ViewBuilder
    private var prompt: some View {
        Text(detectedPlace != nil ? "Looks like you were at \(detectedPlace!)." : "Did you go out last night?")
            .font(Theme.body).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Theme.spaceXS)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Image(systemName: "moon.stars.fill").font(Theme.display).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            Text("Log it before the details fade.")
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceXL).background(Theme.surface).cornerRadius(Theme.radiusLG).padding(.top, Theme.spaceXL)
        VStack(spacing: 10) {
            Button(action: { isPresented = false; onStartNight() }) {
                Text("Log last night")
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 15)
                    .background(Theme.accent).cornerRadius(Theme.radiusLG)
            }
            Button(action: { isPresented = false }) {
                Text("Nothing to log")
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
            let arrangement = arrange(subviews, maxWidth: bounds.width)
            switch guide {
            case .firstTextBaseline: return arrangement.firstBaseline.map { bounds.minY + $0 }
            case .lastTextBaseline: return arrangement.lastBaseline.map { bounds.minY + $0 }
            default: return nil
            }
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let arrangement = arrange(subviews, maxWidth: bounds.width)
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
