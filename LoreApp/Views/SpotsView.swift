import SwiftUI
import LoreCore

struct SpotsView: View {
    @ObservedObject var model: AppModel
    /// "Log last night →" on the empty state: the add flow, dated yesterday.
    var onLogLastNight: () -> Void = {}
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Saved photos of each stop, by local venue id. Empty until night_photos.stop_id exists.
    @State private var photosByStop: [String: [String]] = [:]
    @State private var detailSpot: Venue? = nil
    var body: some View {
        let showScores = model.stopScoresVisible
        let scores = model.venueScores
        VStack(alignment: .leading, spacing: 22) {
            if spotsShowsFirstRun(catRanks: model.db.catRanks) {
                // No unlock hint until there's a spot (design/v3 First5Spots).
                SpotsFirstRun(onLogLastNight: onLogLastNight)
            } else if !showScores {
                ScoreUnlockHint(remaining: model.stopsToUnlockScores, unit: "spots")
            }
            ForEach(Category.allCases) { cat in
                let ids = model.db.catRanks[cat] ?? []
                if !ids.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Image(systemName: cat.icon).font(Theme.body).foregroundColor(Theme.accent)
                            Text(cat.label.uppercased())
                                .font(Theme.caption).bold()
                                .foregroundColor(Theme.text)
                            Text("· \(ids.count)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                        ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                            if let v = model.db.items[id] {
                                SpotRow(index: i + 1, v: v, ev: model.db.evenings[v.eveningId],
                                        score: scores[id], showScore: showScores,
                                        photoURLs: photosByStop[id] ?? [])
                                    .contentShape(Rectangle())
                                    .onTapGesture { detailSpot = v }
                                    .accessibilityAddTraits(.isButton)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        .signedPhotoReload(id: "\(uploads.landed)|\(model.db.items.count)") { await loadPhotos() }
        .sheet(item: $detailSpot) { v in
            PlaceSheet(place: v.placeRef, model: model, isPresented: Binding(
                get: { detailSpot != nil }, set: { if !$0 { detailSpot = nil } }))
        }
    }

    @MainActor
    private func loadPhotos() async {
        let nights = Array(model.db.evenings.values)
        let index = await SupabaseAPI.shared.photoIndex(for: nights, db: model.db, perStop: true)
        // A newer load replaced this one; its half-finished index would blank the strips. A failed
        // reload (offline, or only the stops fetch failed, which empties `byStop`) keeps the
        // strips already showing.
        guard !Task.isCancelled, index.photosLoaded, index.stopsLoaded else { return }
        photosByStop = index.byStop
    }
}

/// Spots with no spots: where spots come from, a two-row example of one category, and
/// "Log last night →".
private struct SpotsFirstRun: View {
    let onLogLastNight: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXL) {
            VStack(spacing: Theme.spaceSM) {
                Image(systemName: "mappin").font(Theme.display).foregroundColor(Theme.border)
                    .accessibilityHidden(true)
                Text("No spots yet. Every stop you add lands here, ranked against places like it.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.spaceXL)

            exampleSection

            PrimaryButton(title: EmptyStateAction.logNight.buttonTitle, action: onLogLastNight)
        }
    }

    private var exampleSection: some View {
        let cat = FirstRunExamples.spotsCategory
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: cat.icon).font(Theme.body).foregroundColor(Theme.accent)
                    .accessibilityHidden(true)
                Text(cat.label.uppercased())
                    .font(Theme.caption).bold()
                    .foregroundColor(Theme.text)
                ExampleTag()
            }
            ForEach(Array(FirstRunExamples.spots.enumerated()), id: \.offset) { i, spot in
                // Scores are always hidden with no spots, so the pill shows the band label.
                // The score is only there so the pill draws that label instead of "—".
                SpotRow(index: i + 1, v: spot.venue(id: "example-spot-\(i)", eveningId: ""),
                        ev: nil, score: 0, showScore: false, canSave: false)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SpotRow: View {
    let index: Int
    let v: Venue
    let ev: Evening?
    let score: Double?
    /// False until stop scores unlock: the pill shows Loved / Fine / Meh instead of a number.
    var showScore: Bool = true
    var photoURLs: [String] = []
    /// False on example rows, which can't be saved to a list.
    var canSave: Bool = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility text sizes the save button and pill go under the name, so the name and
        // its area and price get the row's full width.
        Group {
            if typeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    indexLabel
                    // The pill starts where the name does, not under the rank.
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        details
                        HStack(spacing: 10) {
                            pill
                            if canSave { SaveToListButton(draft: WantToTryDraft(placeName: v.name)) }
                            Spacer(minLength: 0)
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    indexLabel
                    details
                    Spacer(minLength: 0)
                    if canSave {
                        SaveToListButton(draft: WantToTryDraft(placeName: v.name))
                    }
                    pill
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    private var indexLabel: some View {
        // A place you haven't ranked has no number.
        Text(v.bucket == nil ? "" : "\(index)").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            .lineLimit(1).fixedSize()
            .frame(minWidth: 22)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            // "Bar Pisellino · Wine bar" and "West Village · $$" wrap between their parts, and a
            // dot shows only between two parts on the same line: never at a line's start or end.
            MetaLine(segments: nameSegments, spokenLabel: Self.spoken(nameParts), gapBase: 3.5)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            if !areaParts.isEmpty {
                MetaLine(segments: areaParts.map { Text($0) }, spokenLabel: Self.spoken(areaParts), gapBase: 3.5)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            if !nightParts.isEmpty {
                MetaLine(segments: nightParts.map { Text($0) }, spokenLabel: Self.spoken(nightParts), gapBase: 3.5)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            if !photoURLs.isEmpty {
                PhotoStrip(urls: photoURLs, size: 44).padding(.top, 4)
            }
        }
    }

    /// The name and its kind: ["Bar Pisellino", "Wine bar"].
    var nameParts: [String] {
        [v.name, v.subtype ?? ""].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The neighborhood and price: ["West Village", "$$"].
    var areaParts: [String] {
        [v.area ?? "", priceStr(v.price)].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The night it was on and who with: ["WV Holiday Bar Crawl", "Sam"].
    var nightParts: [String] {
        guard let ev else { return [] }
        return [ev.title, ev.person].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var nameSegments: [Text] {
        nameParts.enumerated().map { i, part in
            i == 0 ? Text(part).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text) : Text(part)
        }
    }

    /// What VoiceOver reads for a line: its parts, without the dots.
    static func spoken(_ parts: [String]) -> String { parts.joined(separator: ", ") }

    /// One "a · b" line: its segments flow left to right and wrap between segments, with a dot
    /// between two segments on the same row. VoiceOver reads the line once, without the dots.
    struct MetaLine: View {
        let segments: [Text]
        let spokenLabel: String
        /// The space on each side of a dot, scaled with the text.
        @ScaledMetric private var gap: CGFloat

        init(segments: [Text], spokenLabel: String, gapBase: CGFloat = 4) {
            self.segments = segments
            self.spokenLabel = spokenLabel
            _gap = ScaledMetric(wrappedValue: gapBase, relativeTo: .caption)
        }

        var body: some View {
            if !segments.isEmpty {
                MetaFlow(gap: gap) {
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
    /// #107 has the same layout for the compare cards (`ChoiceCardView.MetaFlow`); consolidate
    /// the two into one shared type once both PRs merge.
    struct MetaFlow: Layout {
        var gap: CGFloat
        var rowSpacing: CGFloat = 0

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
                result.size.width = max(result.size.width, x)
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

    private var pill: some View {
        ScorePill(ScorePillContent.stop(score: score, bucket: v.bucket, scoresVisible: showScore),
                  small: true)
    }
}
