import SwiftUI
import LoreCore

/// A1 (Noah, Dec 17): the add flow's last screen, after "Who was there?" (or Skip). The night's
/// share card, saying who was there, with one Share button (the iPhone share sheet with the card
/// image: Instagram, Messages and Save Image are in it) and "Not now". The night is saved either
/// way; the card can still be edited and shared from the night, as before.
struct ShareEndView: View {
    /// The card: the reveal's (photos still on the phone) with who was there after "Who was there?".
    let data: ShareCardData
    /// "Saved · #2 of your nights" (`ShareEnding.savedLine`).
    let savedLine: String
    /// Closes the add flow (to Profile → Nights, on the night).
    let onClose: () -> Void
    /// False draws the card in place at once, so a screenshot never catches it midway.
    var animatesIn: Bool = true
    /// Log a night v2's one page: "Ava moved closer" and anything earned tonight, above the card.
    var moments: [LogEndMoment] = []
    /// The "Share the night" heading (the v2 page has none: the card is the page).
    var showsTitle: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var shown = false
    @State private var picks: [String] = []
    @State private var backdrop: UIImage? = nil
    @State private var sharing: SharedImage? = nil
    @State private var status: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            if typeSize.isAccessibilitySize {
                // "Not now" has the top line to itself, and stays there: always a way out.
                notNowButton.frame(maxWidth: .infinity, alignment: .trailing)
                // Accessibility text: everything else scrolls, the card at a set size, Share after it.
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spaceLG) {
                        savedLabel(Self.stackedSavedLine(savedLine))
                        if !moments.isEmpty { LogEndMomentsCard(moments: moments, animatesIn: animatesIn) }
                        if showsTitle { title }
                        card(scale: 0.72).frame(maxWidth: .infinity)
                        actions
                    }
                    .padding(.bottom, Theme.spaceXL)
                }
                .fadesAtBottom()
            } else {
                topRow
                if !moments.isEmpty { LogEndMomentsCard(moments: moments, animatesIn: animatesIn) }
                if showsTitle { title }
                // The card takes the room left between the title and the buttons.
                GeometryReader { geo in
                    let scale = min(geo.size.width / ShareCardView.size.width,
                                    geo.size.height / ShareCardView.size.height)
                    card(scale: max(scale, 0.1))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                .padding(.vertical, Theme.spaceSM)
                actions
            }
        }
        .task {
            picks = Self.startingPicks(data)
            if !animatesIn || reduceMotion || MotionEnv.still {
                shown = true
            } else {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { shown = true }
            }
            await makeBackdrop()
        }
        .sheet(item: $sharing) { shared in
            ShareSheet(items: shared.items) { sent in
                guard sent else { return }
                // Shared: the flow is done. A moment first, so the share sheet is gone before
                // the add flow closes behind it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onClose() }
            }
            .presentationDetents([.medium, .large])
        }
        .failureHaptic(status)
    }

    /// "✓ Saved · #2 of your nights", and "Not now" at the top right.
    private var topRow: some View {
        HStack(alignment: .center, spacing: Theme.spaceSM) {
            savedLabel(savedLine)
            Spacer(minLength: Theme.spaceSM)
            notNowButton
        }
    }

    private func savedLabel(_ line: String) -> some View {
        Label {
            Text(line.lowercased()).lnMono(12).foregroundColor(LN.text2)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundColor(LN.faceColor(.loved))
        }
    }

    private var notNowButton: some View {
        // The only Done in the flow (Log a night v2, `.edone`).
        Button(action: { LNHaptics.play(.success); onClose() }) {
            Text(LogEnd.done)
                .ln(16, .bold).foregroundColor(LN.bg)
                .padding(.horizontal, 20).frame(minHeight: 44)
                .background(Capsule().fill(LN.text))
                .fixedSize()
        }
        .buttonStyle(LNPressStyle())
        .accessibilityIdentifier("share.done")
    }

    /// "Saved" over "#2 of your nights", where the line is too long for one row: it breaks at the
    /// dot and drops it, rather than leaving the dot at the end of the first line.
    static func stackedSavedLine(_ line: String) -> String {
        line.replacingOccurrences(of: " · ", with: "\n")
    }

    private var title: some View {
        Text(ShareEnding.title)
            .font(Theme.display).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// The card as it will be shared, scaled to fit. Read as one image.
    private func card(scale: CGFloat) -> some View {
        ShareCardView(data: data, images: data.localImages, picked: picks, backdrop: backdrop)
            .scaleEffect(scale)
            .frame(width: ShareCardView.size.width * scale, height: ShareCardView.size.height * scale)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            .scaleEffect(shown ? 1 : 0.94)
            .opacity(shown ? 1 : 0)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(Self.cardLabel(data))
    }

    /// Share, then the line under it.
    private var actions: some View {
        VStack(spacing: Theme.spaceSM) {
            // Log a night v2's `.cta`, as on every other page of the flow.
            LNButton(title: ShareEnding.share, action: share)
                .accessibilityIdentifier("share.share")
            if let status {
                Text(status).lnMono(11.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(ShareEnding.footnote)
                .lnMono(11.5).foregroundColor(LN.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func share() {
        var background = backdrop
        if background == nil, let key = picks.first, let photo = data.localImages[key] {
            background = NightBackdrop.make(from: photo)
        }
        if let shared = SharedImage(ShareCardView.render(data: data, images: data.localImages, picked: picks,
                                                          backdrop: background)) {
            status = nil
            sharing = shared
        } else {
            ErrorReporter.shared.report(message: "Share card render returned no image", source: "share_end.render")
            status = "Couldn't build the card. Try again."
        }
    }

    /// The main photo's background, made off the main thread, as the share editor makes it.
    @MainActor
    private func makeBackdrop() async {
        guard backdrop == nil, let key = picks.first, let photo = data.localImages[key] else { return }
        let input = SendableImage(image: photo)
        backdrop = await Task.detached(priority: .userInitiated) {
            SendableImage(image: input.image.flatMap(NightBackdrop.make(from:)))
        }.value.image
    }

    /// The photos the card opens with, as the share editor would pick them: the cover first, then
    /// the others spread across the stops. The reveal's photos are all on the phone.
    static func startingPicks(_ data: ShareCardData) -> [String] {
        ShareCardEditor.startingPicks(urls: data.photoURLs, loaded: Set(data.localImages.keys),
                                      stops: data.photoStops, cover: data.coverURL,
                                      cap: ShareCardView.maxPhotos).ids
    }

    /// "Share card: WV Holiday Bar Crawl, with Ben, Jake & Sam, Sat, Dec 12, 2026".
    static func cardLabel(_ data: ShareCardData) -> String {
        ["Share card: \(data.title)", withLine(data.person), data.dayLine]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

#if DEBUG
/// `share-end`: A1, the add flow's last screen, for WV Holiday Bar Crawl with Sam and Maya and two
/// photos on the phone. `share-end-dark` in Dark mode. Made-up data, no network.
struct ShareEndShotScreen: View {
    static let screens = ["share-end", "share-end-dark"]
    let name: String

    var body: some View {
        ShareEndView(data: Self.data, savedLine: ShareEnding.savedLine(position: 2, total: 12),
                     onClose: {}, animatesIn: false)
            .padding(AddFlowView.edgePadding)
            .background(Theme.background.ignoresSafeArea())
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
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
        result.photos = [RevealPhoto(image: image("neon"), stop: 2), RevealPhoto(image: image("dante"), stop: 0)]
        return result
    }

    /// Who was there was filled in on the step before.
    static var data: ShareCardData { RevealStepView.shareData(for: result, person: "Sam and Maya") }
}
#endif
