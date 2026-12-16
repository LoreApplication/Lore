import SwiftUI
import UIKit
import LoreCore

// The #1 night at the top of a profile (approved redesign, Dec 12): the night's main photo
// full-bleed under a scrim and film grain, a "#1 night of 24" chip, the title in serif with
// who it was with, the route, two tilted polaroids, and the score on a rose ticket.
//
// The ticket, polaroids and grain follow the idea of the Night mode share card (#185) without
// depending on it. This is the one place in app chrome with a gradient and shadows.

/// The ticket's rose. Fixed, like the share card's ticket (`Theme.accent`'s light value), so it
/// stays the same rose in dark mode.
enum HeroInk {
    static let rose = Color(hex: "C23B56")
}

/// Film grain: a small tile of noise, made once.
enum HeroGrain {
    static let image: UIImage = {
        let side = 96
        var state: UInt64 = 0x5EED_C0FF_EE
        var bytes = [UInt8](repeating: 0, count: side * side)
        for i in bytes.indices {
            // Four uniforms summed: roughly normal around mid-grey.
            var sum = 0.0
            for _ in 0..<4 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                sum += Double(state >> 11) / Double(1 << 53)
            }
            bytes[i] = UInt8(max(0, min(255, 128 + (sum - 2) * 69)))
        }
        let space = CGColorSpaceCreateDeviceGray()
        let made: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                      bytesPerRow: side, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        return made.map { UIImage(cgImage: $0, scale: 2, orientation: .up) } ?? UIImage()
    }()
}

/// Grain over whatever it's put on.
private struct GrainOverlay: View {
    var opacity: Double = 0.32
    var body: some View {
        Image(uiImage: HeroGrain.image)
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - What the hero shows

/// One #1 night, from your library or a friend's loaded nights.
struct NightHeroContent {
    let nightId: String
    let title: String
    let person: String
    /// Stored yyyy-MM-dd.
    let date: String
    let start: Int?
    let stops: [RouteStop]
    let score: Double?
    let band: Band
    let scoresVisible: Bool
    /// How many nights it's #1 of, when known.
    let total: Int?
    let photoURLs: [String]

    /// Your #1 night.
    static func own(_ ev: Evening, db: AppDatabase, score: Double?, scoresVisible: Bool, total: Int,
                    photoURLs: [String]) -> NightHeroContent {
        let venues = ev.stopIds.compactMap { sid in db.items[sid].map { (id: sid, venue: $0) } }
        return NightHeroContent(
            nightId: ev.id, title: ev.title, person: ev.person, date: ev.date,
            start: venues.first?.venue.timeMinutes,
            stops: venues.map { RouteStop(name: keepingNumbersWithLabels($0.venue.name),
                                          starred: db.highlights.contains($0.id)) },
            score: score,
            band: displayBand(bucket: db.eveningBucket[ev.id], score: score, scoresVisible: scoresVisible),
            scoresVisible: scoresVisible, total: total, photoURLs: photoURLs)
    }

    /// A friend's best loaded night.
    static func friend(_ post: FeedPost, scoresVisible: Bool, total: Int?) -> NightHeroContent {
        var photos: [String] = []
        for stop in post.stops { photos += stop.photoURLs }
        photos += post.photoURLs
        return NightHeroContent(
            nightId: post.id, title: post.title, person: post.person, date: post.nightDate ?? "",
            start: post.stops.first?.timeMinutes,
            stops: post.stops.map { RouteStop(name: keepingNumbersWithLabels($0.name), starred: $0.highlight) },
            score: post.score, band: bandForScore(post.score), scoresVisible: scoresVisible,
            total: total, photoURLs: photos)
    }

    /// The whole hero as VoiceOver reads it.
    var accessibilityLabel: String {
        var parts = ["#1 night" + (heroChipTotal(total).map { " \($0)" } ?? "")]
        parts.append(title + (withLine(person).map { ", \($0)" } ?? ""))
        if !date.isEmpty { parts.append(formatShareCardDate(date)) }
        parts.append(ticketAccessibilityLabel(score: score, scoresVisible: scoresVisible, bandLabel: band.label))
        let route = routeSpokenLabel(start: start.map(routeStartTime), stops: stops)
        if !route.isEmpty { parts.append(route) }
        return parts.joined(separator: ". ")
    }
}

// MARK: - Ticket

/// "Night score / 9.4 / Dec 6 2026" on a rose ticket with a notch out of each side at the
/// perforation. It grows with the text size (`@ScaledMetric`), up to `maxWidth`.
struct HeroTicket: View {
    let main: String
    let lower: (String, String?)
    var label: String = "Night score"
    /// The main line is a word, not a number (the band label while scores are locked).
    var mainIsWords = false
    var maxWidth: CGFloat = HeroTicket.cornerMaxWidth
    @ScaledMetric(relativeTo: .title) private var scaledWidth: CGFloat = 92

    /// The cap in the hero's corner, at standard sizes.
    static let cornerMaxWidth: CGFloat = 150
    /// The cap where it sits in the flow under the title (accessibility sizes).
    static let inlineMaxWidth: CGFloat = 132

    var body: some View {
        let width = min(scaledWidth, maxWidth)
        let height = width * 132 / 92
        let perforation: CGFloat = 0.70
        let shape = TicketNotchShape(notchFraction: perforation, notchRadius: width * 0.08, cornerRadius: width * 0.1)
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(label)
                    .font(Theme.caption).fontWeight(.semibold)
                    .opacity(0.92)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(main)
                    .font(mainIsWords ? Theme.body.weight(.semibold) : Theme.display)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .lineLimit(mainIsWords ? 2 : 1).minimumScaleFactor(0.5)
            }
            .padding(.horizontal, width * 0.1)
            .frame(width: width, height: height * perforation)
            VStack(spacing: 0) {
                Text(lower.0).font(Theme.caption).fontWeight(.semibold)
                if let second = lower.1 {
                    Text(second).font(Theme.caption).opacity(0.78)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, width * 0.1)
            .frame(width: width, height: height * (1 - perforation))
        }
        .foregroundColor(Theme.onScrim)
        .background(
            ZStack {
                shape.fill(HeroInk.rose)
                shape.fill(LinearGradient(colors: [Theme.onScrim.opacity(0.12), Theme.scrim.opacity(0.3)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                GrainOverlay(opacity: 0.4).clipShape(shape)
                Path { p in
                    p.move(to: CGPoint(x: width * 0.11, y: height * perforation))
                    p.addLine(to: CGPoint(x: width * 0.89, y: height * perforation))
                }
                .stroke(Theme.onScrim.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0, 4]))
            }
            .shadow(color: Theme.scrim, radius: 10, y: 8)
        )
        .frame(width: width, height: height)
    }
}

// MARK: - Where the ticket goes

/// At standard sizes the ticket sits tilted in the hero's top-right corner. At accessibility
/// sizes it grew taller than the room the corner had and covered the chip, the title, the
/// lock and the photo frames, so it moves into the hero's column, under the title, upright.
func heroTicketInFlow(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

private extension View {
    /// A hero ticket in the hero's corner: tilted, nudged up and in.
    func inCorner(inset: CGFloat) -> some View {
        rotationEffect(.degrees(5)).offset(x: -inset, y: -Theme.spaceMD)
    }
}

// MARK: - Polaroid

/// A photo on white polaroid paper, a little tilted, with a shadow.
private struct HeroPolaroid: View {
    let url: String?
    let rotation: Double
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 54

    var body: some View {
        ProfilePhoto(url: url)
            .frame(width: side, height: side)
            .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 15)
            .background(Theme.onScrim)
            .shadow(color: Theme.scrim, radius: 8, y: 6)
            .rotationEffect(.degrees(rotation))
            .accessibilityHidden(true)
    }
}

/// A blank polaroid for the empty #1 frame.
struct BlankPolaroid: View {
    let rotation: Double
    var showsIcon = false
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 74
    @Environment(\.colorScheme) private var scheme

    /// The paper. In light mode, the frame's own surface, lifted by the shadow. In dark mode the
    /// shadow doesn't show, and paper the color of the frame made the second polaroid (no icon)
    /// nearly invisible, so the paper is `fieldBorder`: 3:1 on `surface`.
    static func paper(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Theme.fieldBorder : Theme.surface
    }

    /// Where the photo would be: `border` in both modes, darker than the dark paper.
    static let photo = Theme.border

    var body: some View {
        ZStack {
            Self.photo
            if showsIcon {
                Image(systemName: "photo").font(Theme.title).foregroundColor(Theme.textSecondary)
            }
        }
        .frame(width: side, height: side)
        .padding(.horizontal, 5).padding(.top, 5).padding(.bottom, 18)
        .background(Self.paper(scheme))
        .shadow(color: Theme.scrim.opacity(0.35), radius: 6, y: 4)
        .rotationEffect(.degrees(rotation))
        .accessibilityHidden(true)
    }
}

// MARK: - Backdrop

/// The hero's ground: the photo (or the rose, with none), the scrim and the grain.
private struct HeroBackdrop: View {
    let url: String?

    var body: some View {
        ZStack {
            HeroInk.rose
            if url != nil { ProfilePhoto(url: url) }
            LinearGradient(stops: [
                .init(color: Theme.scrim, location: 0),
                .init(color: .clear, location: 0.26),
                .init(color: .clear, location: 0.42),
                .init(color: Theme.scrim, location: 0.68),
                .init(color: Theme.scrim, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [
                .init(color: .clear, location: 0.5),
                .init(color: Theme.scrim, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            GrainOverlay()
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Hero

/// The #1 night. A tap opens it. At accessibility sizes the polaroids go and the ticket moves
/// out of the corner into the column, under the title (`heroTicketInFlow`).
struct NightHero: View {
    let content: NightHeroContent
    var fresh: Bool = false
    var onOpen: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 236
    @ScaledMetric(relativeTo: .title) private var ticketWidth: CGFloat = 92

    /// The polaroids: the night's second and third photos.
    private var polaroidURLs: [String] { Array(content.photoURLs.dropFirst().prefix(2)) }

    var body: some View {
        let showsPolaroids = !heroHidesPolaroids(at: typeSize) && !polaroidURLs.isEmpty
        let inFlow = heroTicketInFlow(at: typeSize)
        VStack(alignment: .leading, spacing: 0) {
            chip
                // Clear of the corner ticket, which overlaps the hero's top-right.
                .padding(.trailing, inFlow ? 0 : min(ticketWidth, HeroTicket.cornerMaxWidth))
            Spacer(minLength: Theme.spaceXL)
            Text(content.title)
                .font(Theme.display)
                .foregroundColor(Theme.onScrim)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: Theme.scrim, radius: 8)
                .padding(.trailing, showsPolaroids ? 110 : 0)
            if let with = withLine(content.person) {
                Text(with)
                    .font(Theme.body).fontWeight(.semibold)
                    .foregroundColor(Theme.accent)
                    .padding(.top, 2)
                    .padding(.trailing, showsPolaroids ? 110 : 0)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if inFlow {
                ticket(maxWidth: HeroTicket.inlineMaxWidth)
                    .padding(.top, Theme.spaceMD)
            }
            if !content.stops.isEmpty {
                RouteLine(start: content.start, stops: content.stops, onPhoto: true)
                    .padding(.top, Theme.spaceSM)
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottomLeading)
        .background(HeroBackdrop(url: content.photoURLs.first))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.accent, lineWidth: fresh ? 2 : 0))
        .overlay(alignment: .bottomTrailing) {
            if showsPolaroids {
                ZStack(alignment: .bottomTrailing) {
                    if polaroidURLs.count > 1 {
                        HeroPolaroid(url: polaroidURLs[1], rotation: -8).offset(x: -46, y: -6)
                    }
                    HeroPolaroid(url: polaroidURLs[0], rotation: 7)
                }
                .padding(.trailing, Theme.spaceLG).padding(.bottom, 44)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !inFlow {
                ticket(maxWidth: HeroTicket.cornerMaxWidth).inCorner(inset: Theme.spaceMD)
            }
        }
        // Light rose for "with Sam" and the route's time: the accent as dark mode draws it, on
        // the photo in either mode.
        .environment(\.colorScheme, .dark)
        .padding(.top, Theme.spaceMD)
        .contentShape(Rectangle())
        .onTapGesture { onOpen?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.accessibilityLabel)
        .accessibilityAddTraits(onOpen == nil ? [] : .isButton)
        .accessibilityHint(onOpen == nil ? "" : "Opens the night")
    }

    private var ticketLower: (String, String?) {
        let date = heroTicketDate(content.date)
        return (date.day, date.year)
    }

    private func ticket(maxWidth: CGFloat) -> HeroTicket {
        let number = ticketScoreText(content.score, scoresVisible: content.scoresVisible)
        return HeroTicket(main: number ?? content.band.label, lower: ticketLower, mainIsWords: number == nil,
                          maxWidth: maxWidth)
    }

    /// "🏆 #1 night  of 24" on a dark glass chip.
    private var chip: some View {
        HStack(spacing: 6) {
            Image(systemName: "trophy.fill").foregroundColor(Theme.accent)
            Text("#1 night").fontWeight(.semibold)
            if let total = heroChipTotal(content.total) {
                Text(total).opacity(0.72)
            }
        }
        .font(Theme.caption)
        .foregroundColor(Theme.onScrim)
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Theme.scrim)
        .clipShape(Capsule())
    }
}

/// The hero drops its polaroids at accessibility sizes, where they'd cover the title.
func heroHidesPolaroids(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

// MARK: - Empty and locked

/// The dashed frame where a #1 night will go: your own ("Your #1 night goes here", "Log last
/// night →") or a friend's with none yet ("No nights from Lee yet", "Log a night with Lee →").
struct HeroPlaceholder: View {
    enum Kind {
        case own
        case friend(name: String)
    }

    let kind: Kind
    let onAction: () -> Void
    /// "Add past nights" under "Log last night →" on your own empty frame (main's #231 put it
    /// under the empty Nights list, which this page replaces). Hidden when nil.
    var onAddPastNights: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let inFlow = heroTicketInFlow(at: typeSize)
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if !heroHidesPolaroids(at: typeSize) {
                HStack(spacing: -Theme.spaceSM) {
                    BlankPolaroid(rotation: -4, showsIcon: true)
                    BlankPolaroid(rotation: 3).offset(y: Theme.spaceSM)
                }
                .padding(.bottom, Theme.spaceXL)
            }
            Text(title)
                .font(Theme.score).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if inFlow {
                ticket(maxWidth: HeroTicket.inlineMaxWidth)
                    .padding(.vertical, Theme.spaceXS)
            }
            Text(subtitle)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            switch kind {
            case .own:
                PrimaryButton(title: "Log last night →", action: onAction)
                    .padding(.top, Theme.spaceSM)
                if let onAddPastNights {
                    TextLinkButton(title: ImportSourcesView.title, action: onAddPastNights)
                        .frame(maxWidth: .infinity)
                }
            case .friend(let name):
                TextLinkButton(title: "Log a night with \(name) →", action: onAction)
            }
        }
        .padding(Theme.spaceXL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22)
            .stroke(Theme.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .overlay(alignment: .topTrailing) {
            if !inFlow {
                ticket(maxWidth: HeroTicket.cornerMaxWidth).inCorner(inset: Theme.spaceLG)
            }
        }
        .padding(.top, Theme.spaceMD)
    }

    private func ticket(maxWidth: CGFloat) -> some View {
        HeroTicket(main: "?.?", lower: ticketLower, maxWidth: maxWidth)
            .accessibilityHidden(true)
    }

    private var title: String {
        switch kind {
        case .own: return "Your #1 night goes here"
        case .friend(let name): return "No nights from \(name) yet"
        }
    }

    private var subtitle: String {
        switch kind {
        case .own: return "Log last night and it starts your rankings."
        case .friend(let name): return "When \(name) logs one, their #1 shows up here and in your feed."
        }
    }

    private var ticketLower: (String, String?) {
        switch kind {
        case .own: return ("Your", "#1")
        case .friend: return ("Their", "#1")
        }
    }
}

/// A private account you don't follow: a frosted stand-in (never their photo), a lock, a "?.?"
/// ticket, and what happens when you follow.
struct LockedHero: View {
    let name: String
    /// You've asked to follow and they haven't answered.
    var requested: Bool = false
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 250
    @ScaledMetric(relativeTo: .title) private var lockSize: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let inFlow = heroTicketInFlow(at: typeSize)
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: "lock")
                .font(Theme.title)
                .foregroundColor(Theme.onScrim)
                .frame(width: lockSize, height: lockSize)
                .background(Theme.onScrim.opacity(0.16))
                .clipShape(Circle())
                .padding(.bottom, Theme.spaceSM)
            Text("\(name)’s nights are private")
                .font(Theme.score).foregroundColor(Theme.onScrim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if inFlow {
                ticket(maxWidth: HeroTicket.inlineMaxWidth)
                    .padding(.vertical, Theme.spaceXS)
            }
            Text(requested
                 ? "Request sent. Their #1 night and the rest show up here once they accept."
                 : "Follow to ask. Their #1 night and the rest show up here once they accept.")
                .font(Theme.body).foregroundColor(Theme.onScrim.opacity(0.88))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.spaceXL)
        // Room for the corner ticket at standard sizes.
        .padding(.top, inFlow ? Theme.spaceXL : 70).padding(.bottom, Theme.spaceXL)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(HeroBackdrop(url: nil))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(alignment: .topTrailing) {
            if !inFlow {
                ticket(maxWidth: HeroTicket.cornerMaxWidth).inCorner(inset: Theme.spaceMD)
            }
        }
        .padding(.top, Theme.spaceMD)
        .accessibilityElement(children: .combine)
    }

    private func ticket(maxWidth: CGFloat) -> some View {
        HeroTicket(main: "?.?", lower: ("#1", "night"), maxWidth: maxWidth)
            .accessibilityHidden(true)
    }
}
