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
        .task(id: "\(uploads.landed)|\(model.db.items.count)") { await loadPhotos() }
        .sheet(item: $detailSpot) { v in
            SpotDetailView(spot: v, model: model,
                           isPresented: Binding(
                             get: { detailSpot != nil },
                             set: { if !$0 { detailSpot = nil } }
                           ))
        }
    }

    @MainActor
    private func loadPhotos() async {
        let nights = Array(model.db.evenings.values)
        let index = await SupabaseAPI.shared.photoIndex(for: nights, db: model.db, perStop: true)
        // A newer load replaced this one; its half-finished index would blank the strips.
        guard !Task.isCancelled else { return }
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
                Text("No spots yet. Every stop you log lands here, ranked against places like it.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.spaceXL)

            exampleSection

            PrimaryButton(title: "Log last night →", action: onLogLastNight)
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
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        indexLabel
                        details
                    }
                    HStack(spacing: 10) {
                        pill
                        if canSave { SaveToListButton(draft: WantToTryDraft(placeName: v.name)) }
                        Spacer(minLength: 0)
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
        Text("\(index)").font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            .lineLimit(1).fixedSize()
            .frame(minWidth: 22)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text(v.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text) +
             Text(v.subtype != nil ? " · \(v.subtype!)" : "").font(Theme.caption).foregroundColor(Theme.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            if v.area != nil || v.price != nil {
                PlaceMeta(area: v.area, price: v.price, compact: true)
            }
            if let ev = ev {
                Text([ev.title, ev.person.trimmingCharacters(in: .whitespacesAndNewlines)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !photoURLs.isEmpty {
                PhotoStrip(urls: photoURLs, size: 44).padding(.top, 4)
            }
        }
    }

    private var pill: some View {
        ScorePill(score: score,
                  band: displayBand(bucket: v.bucket, score: score, scoresVisible: showScore),
                  small: true, hidden: !showScore)
    }
}
