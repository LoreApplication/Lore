import SwiftUI
import LoreCore

/// The add flow's last screen, after "Who was there?": the night's rank and what moved, its share
/// card, a small "Anyone else?" and Share, and one big Done (Noah, Dec 23: most people keep their
/// nights in Lore, so Done leads). The night is saved already; the card can still be edited and
/// shared from the night.
struct ShareEndView: View {
    /// The card: the reveal's (photos still on the phone) with who was there after "Who was there?".
    let data: ShareCardData
    let headline: ShareEnding.Headline
    /// Closes the add flow (to Profile → Nights, on the night).
    let onClose: () -> Void
    /// Back to "Who was there?". Nil leaves the button out.
    var onWho: (() -> Void)? = nil
    /// False draws everything in place at once, with no haptic: a screenshot, or the second look
    /// after "Anyone else?".
    var animatesIn: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var shown = false
    @State private var sharing: SharedImage? = nil
    @State private var status: String? = nil

    private var mainPhoto: String? { Self.startingPicks(data).first }
    private var photo: UIImage? { mainPhoto.flatMap { data.localImages[$0] } }
    private var prints: [UIImage] { data.storyPrints(main: mainPhoto, images: data.localImages) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            if typeSize.isAccessibilitySize {
                // Accessibility text: the page scrolls and Done stays under it, always a way out.
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spaceLG) {
                        headlineView
                        card(scale: 0.72).frame(maxWidth: .infinity)
                        smallButtons
                    }
                    .padding(.bottom, Theme.spaceXL)
                }
                .fadesAtBottom()
            } else {
                headlineView
                // The card takes the room left between the words and the buttons.
                GeometryReader { geo in
                    let scale = min(geo.size.width / ShareCardCanvas.size.width,
                                    geo.size.height / ShareCardCanvas.size.height)
                    card(scale: max(scale, 0.1))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                .padding(.vertical, Theme.spaceSM)
                smallButtons
            }
            // The night is saved already: Done answers like the plus, as the finger lands.
            LNButton(title: LogEnd.done, answersOnTouch: true, action: onClose)
            .accessibilityIdentifier("share.done")
        }
        .task { celebrate() }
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

    /// The rank and the card spring in with the reveal's own taps: medium then light for a rank,
    /// one soft tap without one.
    private func celebrate() {
        guard !shown else { return }
        guard animatesIn else { shown = true; return }
        LNHaptics.play((headline.rank == nil ? RevealTier.meh : .good).haptics)
        if reduceMotion || MotionEnv.still {
            shown = true
        } else {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { shown = true }
        }
    }

    // MARK: The words

    /// "#2 of your nights", then "Just ahead of Dinner at Dante".
    private var headlineView: some View {
        let stacked = typeSize.isAccessibilitySize
        let row = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return VStack(alignment: .leading, spacing: 4) {
            row {
                if let rank = headline.rank {
                    Text(rank).lnSerif(stacked ? 40 : 54)
                        .foregroundStyle(LN.gradient)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        // The italic's last letter leans past its width.
                        .padding(.trailing, 4)
                        .scaleEffect(shown ? 1 : 0.6, anchor: .bottomLeading)
                }
                Text(headline.words).lnSerif(headline.rank == nil ? 30 : 23).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(headline.lines, id: \.self) { line in
                Text(line).ln(15).foregroundColor(LN.text2)
                    .lineLimit(stacked ? nil : 1)
            }
        }
        .opacity(shown ? 1 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headline.spoken)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("share.headline")
    }

    // MARK: The card

    /// The card as it will be shared, scaled to fit. Read as one image.
    private func card(scale: CGFloat) -> some View {
        StoryCardView(data: data, photo: photo, prints: prints)
            .scaleEffect(scale)
            .frame(width: ShareCardCanvas.size.width * scale, height: ShareCardCanvas.size.height * scale)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            .scaleEffect(shown ? 1 : 0.94)
            .opacity(shown ? 1 : 0)
            // What the clip shape cuts off would still take taps from the buttons (#385).
            .allowsHitTesting(ShareCardCanvas.takesTaps)
    }

    // MARK: The buttons

    /// "Who was there?" (or "Anyone else?") and Share, side by side, or one over the other when they don't fit.
    private var smallButtons: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if let status {
                Text(status).lnMono(11.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) {
                    whoButton
                    Spacer(minLength: 0)
                    shareButton
                }
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    whoButton
                    shareButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var whoButton: some View {
        if let onWho {
            smallButton(ShareEnding.who(person: data.person), icon: "person.badge.plus") {
                FaceliftHaptics.play(.open)
                onWho()
            }
                .accessibilityIdentifier("share.who")
        }
    }

    private var shareButton: some View {
        smallButton(ShareEnding.share, icon: "square.and.arrow.up", action: share)
            .accessibilityIdentifier("share.share")
    }

    private func smallButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).accessibilityHidden(true)
                Text(title).lineLimit(1)
            }
            .ln(15, .semibold)
            .foregroundColor(LN.text)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Capsule().fill(LN.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(LNPressStyle())
    }

    private func share() {
        FaceliftHaptics.answer()
        if let shared = SharedImage(StoryCardView.render(data: data, photo: photo, prints: prints)) {
            status = nil
            sharing = shared
        } else {
            ErrorReporter.shared.report(message: "Share card render returned no image", source: "share_end.render")
            status = "Couldn't build the card. Try again."
        }
    }

    /// The photos the card opens with, as the share editor would pick them: the cover first, then
    /// the others spread across the stops. The reveal's photos are all on the phone.
    static func startingPicks(_ data: ShareCardData) -> [String] {
        ShareCardEditor.startingPicks(urls: data.photoURLs, loaded: Set(data.localImages.keys),
                                      stops: data.photoStops, cover: data.coverURL,
                                      cap: ShareCardView.maxPhotos).ids
    }
}

#if DEBUG
/// `share-end`: A1, the add flow's last screen, for WV Holiday Bar Crawl with Sam and Maya and two
/// photos on the phone. `share-end-dark` in Dark mode. `share-end-solo`: nobody added. Made-up data, no network.
struct ShareEndShotScreen: View {
    static let screens = ["share-end", "share-end-dark", "share-end-solo"]
    let name: String

    private var solo: Bool { name == "share-end-solo" }

    var body: some View {
        ShareEndView(data: solo ? RevealStepView.shareData(for: Self.result) : Self.data,
                     headline: ShareEnding.headline(position: 2, total: 12, bucket: .loved, passed: "Dinner at Dante",
                                                    moment: solo ? nil : LogEnd.nightsWith("Sam", 5)),
                     onClose: {}, onWho: {}, animatesIn: false)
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
