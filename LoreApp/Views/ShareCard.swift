import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LoreCore

// MARK: - Card data

/// Everything the share card needs, decoupled from FeedPost / Evening so it can
/// be built from either the user's own nights or a feed post.
struct ShareCardData {
    let title: String
    let person: String
    let score: Double?
    let dateLabel: String
    /// The night's stops in timeline order. `timeMinutes` is the stop's time on the night, nil
    /// when it was logged without one (the card then shows the name alone).
    var venues: [(name: String, category: Category, timeMinutes: Int?)]
    var photoURLs: [String]
    /// The stop each photo in `photoURLs` was taken at, as an index into `venues`. Night-level
    /// photos (and every photo while `night_photos.stop_id` is missing) aren't in here.
    var photoStops: [String: Int] = [:]
    /// Shown instead of the number while night scores are still locked (score is nil then).
    var bandLabel: String? = nil
    /// Photos already on the phone, keyed by their entry in `photoURLs`. The editor uses these
    /// as they are instead of downloading them: the reveal's photos were just picked and may
    /// still be uploading (BB-40).
    var localImages: [String: UIImage] = [:]
    /// The night's stored date ("yyyy-MM-dd"), for the weekday line and the main photo's date
    /// stamp. Empty when unknown: the card then shows `dateLabel` and no stamp.
    var nightDate: String = ""
    /// The night's cover (`NightCover`), one of `photoURLs`: the card opens with it as Main.
    /// Nil keeps the usual starting picks.
    var coverURL: String? = nil
    /// The night is in its owner's Hall of Fame: the ticket's stub carries the orb and "Hall of
    /// Fame" in place of "Admit two". Only the owner's own mark; a friend's never changes your card.
    var hallOfFame: Bool = false
    /// Where each of `venues` is, when known: the sky card's sky is over the last one with a place.
    var venuePlaces: [NightSkyPlace?] = []
    /// The night's neighborhood ("West Village"), for the share card's top and the invite card's date line.
    var area: String? = nil
    /// Which of `venues` are someone's place (`hidingPrivatePlaces`).
    var privateStops: Set<Int> = []

    /// The stops as the route and the receipt see them.
    var stops: [ShareCardStop] { venues.map { ShareCardStop(name: $0.name, timeMinutes: $0.timeMinutes) } }
    /// The number, or the band label while scores are locked.
    var scoreDisplay: ShareCardScore { ShareCardScore(score: score, bandLabel: bandLabel) }
    /// "Sun, Dec 6, 2026", or `dateLabel` when the stored date isn't known.
    var dayLine: String { formatShareCardDay(nightDate) ?? dateLabel }
    /// The ticket's "Admit three": you and everyone in the card's "with" line.
    var admitLine: String { shareAdmitLine(partySize: sharePartySize(person: person)) }
}

// MARK: - Fixed inks

/// The share card's own palette. The card is an exported image, so it never follows the phone's
/// light or dark mode: these are Lore's colours (Theme's light and dark values) fixed in place.
enum CardInk {
    /// Theme.background (dark): the card with no photos.
    static let night = Color(hex: "12100E")
    /// Theme.text (dark): wordmark, title, route.
    static let cream = Color(hex: "F3EEE6")
    /// Theme.textSecondary (dark): the date line, "The route".
    static let creamMuted = Color(hex: "A69C92")
    /// Theme.accent (dark): "with Sam", route times and arrows, sparkles.
    static let roseLight = Color(hex: "F2A8B4")
    /// Theme.accent (light): the score ticket, the receipt's score.
    static let rose = Color(hex: "C23B56")
    /// Theme.onAccent (light): words on the ticket.
    static let onRose = Color(hex: "FFF8F6")
    /// Theme.surface (light): polaroid and receipt paper.
    static let paper = Color(hex: "FBF8F4")
    /// Theme.text (light): words on paper.
    static let ink = Color(hex: "1A1614")
    /// Theme.textSecondary (light): times on paper.
    static let inkMuted = Color(hex: "6F675F")
    /// Theme.fieldBorder (light): the receipt's dashed rules.
    static let rule = Color(hex: "8F8882")
    /// The orange of a film camera's date stamp.
    static let stamp = Color(hex: "FFA24A")
    /// The near-black of the vignette and scrims (rgb 10,6,5).
    static let shade = Color(red: 10 / 255, green: 6 / 255, blue: 5 / 255)
}

// MARK: - Maps link

/// A Google Maps search link for a venue name. Tappable in the live SwiftUI
/// card; in an exported image it renders as styled text (images can't carry links).
/// `area`: the stop's neighbourhood, so "Dante" opens the one in the West Village and not the nearest.
func mapsURL(_ name: String, area: String? = nil) -> URL {
    let place = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    // `.urlQueryAllowed` leaves "&", "+" and "=" as they are, so "Death & Co" searched for "Death ".
    let q = SupabaseAPI.queryEncoded(place.isEmpty ? name : "\(name), \(place)")
    return URL(string: "https://www.google.com/maps/search/?api=1&query=\(q)")
        ?? URL(string: "https://maps.google.com")!
}

/// Tiny deterministic PRNG (xorshift64), so the tape's torn edges and the grain are the same on
/// every render.
struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    /// A Double in [0, 1).
    mutating func nextUnit() -> Double { Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0) }
}

// MARK: - The photo background

/// The card's background when it has photos: the main photo, blurred, darkened until the title
/// clears 7:1 (`NightBackdropMath`), and a little more saturated. Made once per main photo by the
/// editor and handed to `ShareCardView`, so nothing is blurred while the card renders.
enum NightBackdrop {
    /// The mockups draw the photo 160 px past each edge of the 1080x1920 card (1400x2240), then
    /// blur it 70 px. Here that canvas is drawn at 1/7 scale: 200x320, a 10 px blur, and the card's
    /// part is the middle 154x274.
    static let canvas = CGSize(width: 200, height: 320)
    static let cardRect = CGRect(x: 23, y: 23, width: 154, height: 274)
    static let blurRadius: Float = 10
    static let saturation: Float = 1.25

    /// Filters run on gamma-encoded sRGB, like the CSS filters the mockups used, so the
    /// brightness factor scales the same numbers the contrast rule measured.
    private static let context: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb])
    }()

    /// The background for `photo`, at the canvas's small size (the card stretches it; it is all
    /// blur). nil if Core Image can't draw it.
    static func make(from photo: UIImage) -> UIImage? {
        guard photo.size.width > 0, photo.size.height > 0 else { return nil }
        // 1. Down to the small canvas, filling it (UIImage.draw applies the photo's orientation).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            let s = max(canvas.width / photo.size.width, canvas.height / photo.size.height)
            let w = photo.size.width * s, h = photo.size.height * s
            photo.draw(in: CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h))
        }
        guard let smallCG = small.cgImage else { return nil }

        // 2. Blur (edges clamped, so they don't fade to clear) and saturate; keep the card's part.
        let input = CIImage(cgImage: smallCG)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = blurRadius
        let color = CIFilter.colorControls()
        color.inputImage = blur.outputImage
        color.saturation = saturation
        color.brightness = 0
        color.contrast = 1
        guard let blurred = color.outputImage,
              let blurredCG = context.createCGImage(blurred, from: cardRect) else { return nil }

        // 3. Darken by the contrast rule's factor.
        return darkened(blurredCG)
    }

    /// `image` with every channel multiplied by the contrast rule's factor, in 8-bit sRGB. A
    /// multiply, like palette.py and CSS brightness(): CIColorControls' brightness adds to every
    /// channel instead, which would flatten the shadows. Done on the bytes already read for the
    /// rule rather than in a second Core Image pass.
    static func darkened(_ image: CGImage) -> UIImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let made: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let k = NightBackdropMath.brightnessFactor(for: samples(buffer, width: w, height: h, step: 4))
            if k < 1 {
                for i in stride(from: 0, to: w * h * 4, by: 4) {
                    for c in i..<(i + 3) {
                        buffer[c] = UInt8(min(255, (Double(buffer[c]) * k).rounded()))
                    }
                }
            }
            return ctx.makeImage()
        }
        return made.map { UIImage(cgImage: $0) }
    }

    /// Every `step`th pixel of `image` in sRGB, for the contrast rule.
    static func pixels(of image: CGImage, step: Int = 4) -> [CardRGB] {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        return bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return samples(buffer, width: w, height: h, step: step)
        }
    }

    /// Every `step`th pixel each way of an RGBX buffer. The background is all blur, so every 4th
    /// (about 2,600 of the 154x274) measures it as well as all of them.
    private static func samples(_ buffer: UnsafeMutableRawBufferPointer, width w: Int, height h: Int,
                                step: Int) -> [CardRGB] {
        var out: [CardRGB] = []
        out.reserveCapacity((w / step + 1) * (h / step + 1))
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                let i = (y * w + x) * 4
                out.append(CardRGB(r: Double(buffer[i]) / 255, g: Double(buffer[i + 1]) / 255,
                                   b: Double(buffer[i + 2]) / 255))
            }
        }
        return out
    }
}

/// Film grain over the whole card: a small tile of noise, made once.
enum CardGrain {
    static let image: UIImage = {
        let side = 128
        var rng = SeededRNG(seed: 0x5EED_C0FFEE)
        var bytes = [UInt8](repeating: 0, count: side * side)
        for i in bytes.indices {
            // About normal around mid-grey (sum of four uniforms), sd about 40 like the mockups' grain.
            let u = (0..<4).reduce(0.0) { sum, _ in sum + rng.nextUnit() } - 2
            bytes[i] = UInt8(max(0, min(255, 128 + u * 69)))
        }
        let space = CGColorSpaceCreateDeviceGray()
        let made: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                      bytesPerRow: side, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        // Scale 3: one noise pixel per pixel of the 3x export.
        return made.map { UIImage(cgImage: $0, scale: 3, orientation: .up) } ?? UIImage()
    }()
}

// MARK: - Shapes

/// The four-point sparkle from the mockups (a 40x40 path).
struct SparkShape: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 40 * rect.width, y: rect.minY + y / 40 * rect.height)
        }
        var path = Path()
        path.move(to: p(20, 2))
        path.addCurve(to: p(38, 20), control1: p(21, 14), control2: p(26, 19))
        path.addCurve(to: p(20, 38), control1: p(26, 21), control2: p(21, 26))
        path.addCurve(to: p(2, 20), control1: p(19, 26), control2: p(14, 21))
        path.addCurve(to: p(20, 2), control1: p(14, 19), control2: p(19, 14))
        path.closeSubpath()
        return path
    }
}

/// A strip of tape: straight top and bottom, torn left and right ends.
struct TapeShape: Shape {
    var seed: UInt64

    func path(in rect: CGRect) -> Path {
        var rng = SeededRNG(seed: seed &* 2_654_435_761 | 1)
        let n = 7
        let depth = rect.width * 0.07
        var path = Path()
        for i in 0...n {
            let pt = CGPoint(x: rect.minX + CGFloat(rng.nextUnit()) * depth,
                             y: rect.minY + rect.height * CGFloat(i) / CGFloat(n))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        for i in stride(from: n, through: 0, by: -1) {
            path.addLine(to: CGPoint(x: rect.maxX - CGFloat(rng.nextUnit()) * depth,
                                     y: rect.minY + rect.height * CGFloat(i) / CGFloat(n)))
        }
        path.closeSubpath()
        return path
    }
}

/// The score ticket: rounded, with a half-circle notch out of each side at the perforation.
struct TicketShape: Shape {
    var notchY: CGFloat
    var notchRadius: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = RoundedRectangle(cornerRadius: cornerRadius).path(in: rect)
        let d = notchRadius * 2
        let left = Path(ellipseIn: CGRect(x: rect.minX - notchRadius, y: rect.minY + notchY - notchRadius,
                                          width: d, height: d))
        let right = Path(ellipseIn: CGRect(x: rect.maxX - notchRadius, y: rect.minY + notchY - notchRadius,
                                           width: d, height: d))
        return body.subtracting(left).subtracting(right)
    }
}

/// Receipt paper: square at the top, a torn zigzag along the bottom.
struct ReceiptShape: Shape {
    var tooth: CGFloat = 6.5
    var depth: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - depth))
        let teeth = max(1, Int((rect.width / tooth).rounded()))
        for j in 1...teeth {
            let x = rect.maxX - rect.width * CGFloat(j) / CGFloat(teeth)
            path.addLine(to: CGPoint(x: x, y: j % 2 == 1 ? rect.maxY : rect.maxY - depth))
        }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - depth))
        path.closeSubpath()
        return path
    }
}

/// A quick pen circle around the receipt's score (the mockup's 150x96 stroke, scaled to fit).
struct ScribbleCircle: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x / 150 * rect.width, y: rect.minY + y / 96 * rect.height)
        }
        var path = Path()
        path.move(to: p(80, 10))
        path.addCurve(to: p(136, 60), control1: p(130, 8), control2: p(146, 40))
        path.addCurve(to: p(28, 80), control1: p(124, 84), control2: p(60, 92))
        path.addCurve(to: p(26, 24), control1: p(4, 70), control2: p(4, 40))
        path.addCurve(to: p(120, 16), control1: p(46, 10), control2: p(90, 4))
        return path
    }
}

// MARK: - Pieces

/// Mockup pixels (the 1080x1920 export) in card points.
private func px(_ v: CGFloat) -> CGFloat { v / 3 }

/// A piece of tape, in mockup pixels relative to whatever it's stuck to.
struct TapeSpec {
    let x: CGFloat, y: CGFloat, width: CGFloat, rotation: Double
    var rose = false
}

private struct Tape: View {
    let spec: TapeSpec
    let seed: UInt64

    var body: some View {
        TapeShape(seed: seed)
            .fill(spec.rose ? CardInk.rose.opacity(0.45) : CardInk.paper.opacity(0.62))
            .shadow(color: .black.opacity(0.15), radius: 0.67, y: 0.33)
            .frame(width: px(spec.width), height: px(50))
            .rotationEffect(.degrees(spec.rotation))
            .offset(x: px(spec.x), y: px(spec.y))
    }
}

/// How a polaroid's caption is set under its photo.
enum PolaroidCaption: Equatable {
    /// The stop at the left, its time (main photo only) at the right.
    case leading
    /// The stop alone, centred in `PolaroidSpec.centeredCaptionWidth` (3 photos: the caption sits
    /// between the two photos along the main photo's bottom edge).
    case centered
    /// No caption (4 photos: the row of photos covers that edge, and the route names the stop).
    case hidden
}

/// Where a polaroid sits, in mockup pixels: its top-left corner, the photo's size, its tilt, and
/// the caption's type size.
struct PolaroidSpec {
    let x: CGFloat, y: CGFloat
    let photoWidth: CGFloat, photoHeight: CGFloat
    let rotation: Double
    let caption: CGFloat
    var tapes: [TapeSpec] = []
    var captionStyle: PolaroidCaption = .leading
    /// Where the crop sits when the photo is taller than its frame: 0 keeps the top, 0.5 the
    /// middle (CSS `background-position: center <anchor>`). The 3 and 4 photo layouts crop a
    /// portrait photo to landscape and keep its upper part, where faces and signs usually are.
    var cropAnchorY: CGFloat = 0.5

    /// The width a centred caption may take, in mockup pixels: it stays between the photos below.
    static let centeredCaptionWidth: CGFloat = 300

    /// Where an image of `imageSize` is drawn to fill `box` (scaled to fill, centred across, at
    /// `anchorY` down), relative to the box's top-left corner.
    static func cropRect(imageSize: CGSize, box: CGSize, anchorY: CGFloat) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: .zero, size: box) }
        let s = max(box.width / imageSize.width, box.height / imageSize.height)
        let w = imageSize.width * s, h = imageSize.height * s
        let a = min(max(anchorY, 0), 1)
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) * a, width: w, height: h)
    }

    /// The paper below the photo (the mockup's `cap * 1.9`).
    var bottom: CGFloat { (caption * 1.9).rounded(.down) }
    var size: CGSize { CGSize(width: px(photoWidth + 40), height: px(photoHeight + 20 + bottom)) }

    /// The paper's bounds once tilted (about its centre, as `rotationEffect` turns it), in mockup
    /// pixels on the 1080x1920 card. Tape is left out: it may stick out a little.
    var drawnBounds: CGRect {
        let w = photoWidth + 40, h = photoHeight + 20 + bottom
        let a = CGFloat(abs(rotation)) * .pi / 180
        let bw = w * cos(a) + h * sin(a), bh = w * sin(a) + h * cos(a)
        return CGRect(x: x + w / 2 - bw / 2, y: y + h / 2 - bh / 2, width: bw, height: bh)
    }
}

/// A photo on polaroid paper with its stop under it, tape, and a shadow.
private struct Polaroid: View {
    let spec: PolaroidSpec
    let image: UIImage
    let name: String
    var time: String? = nil
    var stamp: String? = nil
    let seed: UInt64

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            photo
            switch spec.captionStyle {
            case .leading:
                HStack(alignment: .firstTextBaseline, spacing: px(10)) {
                    captionText
                    Spacer(minLength: 0)
                    if let time {
                        Text(time)
                            .font(.system(size: px(spec.caption * 0.5), weight: .medium))
                            .monospacedDigit()
                            .foregroundColor(CardInk.inkMuted)
                            .fixedSize()
                    }
                }
                .padding(.top, px(12)).padding(.leading, px(6)).padding(.trailing, px(4))
            case .centered:
                captionText
                    .frame(width: px(PolaroidSpec.centeredCaptionWidth))
                    .frame(maxWidth: .infinity)
                    .padding(.top, px(12))
            case .hidden:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .padding([.top, .horizontal], px(20))
        .frame(width: spec.size.width, height: spec.size.height, alignment: .topLeading)
        .background(
            Rectangle().fill(CardInk.paper)
                .shadow(color: .black.opacity(0.35), radius: 1, y: px(2))
                .shadow(color: .black.opacity(0.55), radius: px(22), y: px(26))
        )
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(spec.tapes.enumerated()), id: \.offset) { i, tape in
                    Tape(spec: tape, seed: seed &+ UInt64(i) &* 31)
                }
            }
        }
        .rotationEffect(.degrees(spec.rotation))
        .offset(x: px(spec.x), y: px(spec.y))
    }

    private var captionText: some View {
        Text(name)
            .font(.system(size: px(spec.caption), weight: .medium, design: .serif)).italic()
            .foregroundColor(CardInk.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var photo: some View {
        let box = CGSize(width: px(spec.photoWidth), height: px(spec.photoHeight))
        let crop = PolaroidSpec.cropRect(imageSize: image.size, box: box, anchorY: spec.cropAnchorY)
        return Image(uiImage: image)
            .resizable()
            .frame(width: crop.width, height: crop.height)
            .offset(x: crop.minX, y: crop.minY)
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .clipped()
            .contrast(1.06)
            .saturation(1.08)
            // A warm flash glow, then the lens' darker corners.
            .overlay(
                EllipticalGradient(colors: [Color(red: 1, green: 247 / 255, blue: 232 / 255).opacity(0.42), .clear],
                                   center: UnitPoint(x: 0.48, y: 0.4), startRadiusFraction: 0,
                                   endRadiusFraction: 0.45)
                    // Xcode 27 treats EllipticalGradient as both View and ShapeStyle, so blendMode is ambiguous.
                    .compositingGroup()
                    .blendMode(.screen)
            )
            .overlay(
                EllipticalGradient(stops: [.init(color: .clear, location: 0.5),
                                           .init(color: .black.opacity(0.5), location: 1)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: 0.72)
            )
            .overlay(alignment: .bottomTrailing) {
                if let stamp {
                    Text(stamp)
                        .font(.system(size: px(24), weight: .semibold))
                        .monospacedDigit()
                        .tracking(px(24) * 0.06)
                        .foregroundColor(CardInk.stamp)
                        .shadow(color: Color(red: 1, green: 120 / 255, blue: 30 / 255).opacity(0.95), radius: px(6))
                        .shadow(color: Color(red: 1, green: 90 / 255, blue: 20 / 255).opacity(0.6), radius: px(14))
                        .padding(.trailing, px(16)).padding(.bottom, px(12))
                }
            }
    }
}

private struct Sparkle: View {
    let x: CGFloat, y: CGFloat, size: CGFloat

    var body: some View {
        SparkShape()
            .fill(CardInk.roseLight)
            .frame(width: px(size), height: px(size))
            .offset(x: px(x), y: px(y))
    }
}

/// "Night score / 9.4 / out of 10 / Admit three", on a rose ticket with notches and a perforation.
/// While scores are locked the band label takes the number's place, with no "out of 10".
struct ScoreTicket: View {
    let score: ShareCardScore
    let dateLabel: String
    /// "Admit one", "Admit three": everyone who was there, you included (`shareAdmitLine`).
    let admitLine: String
    /// Hall of Fame: the orb and "HALL OF FAME" on the stub in the admit line's place.
    var hallOfFame: Bool = false

    /// The room across the ticket for the two lines under the perforation.
    static let stubWidth = px(270) - px(28)
    static let admitFont = Font.system(size: px(22), weight: .semibold)

    /// The ticket in mockup pixels (before its tilt).
    static let mockupSize = CGSize(width: 270, height: 420)
    let size = CGSize(width: px(ScoreTicket.mockupSize.width), height: px(ScoreTicket.mockupSize.height))
    let perforation = px(300)

    var body: some View {
        let shape = TicketShape(notchY: perforation, notchRadius: px(20), cornerRadius: px(10))
        ZStack(alignment: .top) {
            shape.fill(CardInk.rose)
                .shadow(color: .black.opacity(0.6), radius: px(26), y: px(18))
                .shadow(color: .black.opacity(0.4), radius: px(2), y: px(2))
            shape.fill(LinearGradient(colors: [.white.opacity(0.10), .black.opacity(0.12)],
                                      startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)))
            Text("Night score")
                .font(.system(size: px(24), weight: .semibold))
                .opacity(0.9)
                .padding(.top, px(36))
            scoreText
            Path { p in
                p.move(to: CGPoint(x: px(26), y: perforation))
                p.addLine(to: CGPoint(x: size.width - px(26), y: perforation))
            }
            .stroke(CardInk.onRose.opacity(0.55),
                    style: StrokeStyle(lineWidth: px(4), lineCap: .round, dash: [0, px(9)]))
            if hallOfFame {
                HallOfFameStub(dateLabel: dateLabel)
                    .padding(.top, px(312))
                    .padding(.horizontal, px(14))
            } else {
                VStack(spacing: px(4)) {
                    Text(admitLine).font(Self.admitFont)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(dateLabel).font(.system(size: px(22), weight: .medium)).opacity(0.75)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(.top, px(326))
                .padding(.horizontal, px(14))
            }
        }
        .foregroundColor(CardInk.onRose)
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private var scoreText: some View {
        if score.showsOutOfTen {
            Text(score.text)
                .font(.system(size: px(146), weight: .semibold, design: .serif))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: size.width - px(24), height: px(150))
                .padding(.top, px(76))
            Text("out of 10")
                .font(.system(size: px(26), weight: .medium))
                .opacity(0.9)
                .padding(.top, px(236))
        } else {
            TicketBandLabel(text: score.text)
                .frame(width: TicketBandLabel.width, height: px(190))
                .padding(.top, px(80))
        }
    }
}

/// The band label ("Loved it", "It was fine", "Not great") that takes the number's place on the
/// ticket while scores are locked. Always one line: a label too wide for the ticket shrinks
/// rather than breaking as "Loved / it".
struct TicketBandLabel: View {
    let text: String

    /// The room across the ticket for the label, with air at both sides.
    static let width = px(270) - px(64)

    var body: some View {
        Text(text)
            .font(.system(size: px(64), weight: .semibold, design: .serif))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}

/// The card with no photos: the tilted receipt with "Seven stops, one night" under it. The line
/// follows the receipt's height, so a long receipt pushes it down instead of running into the
/// torn edge.
struct ReceiptWithCaption: View {
    let receipt: ShareReceipt
    let dayLine: String

    /// The receipt's tilt.
    static let tilt: Double = -2.5
    /// Space between the receipt's straight bottom and the caption. It covers the tilted corner
    /// (half the receipt's width times sin 2.5°, about 6 pt) with room to spare.
    static let captionGap = px(48)
    /// Where the block sits on the card, in mockup pixels. The caption (940 wide) is centred under
    /// the receipt (780 wide, from x 150).
    static let origin = CGPoint(x: 70, y: 720)

    var body: some View {
        VStack(spacing: Self.captionGap) {
            NightReceipt(receipt: receipt, dayLine: dayLine)
                .rotationEffect(.degrees(Self.tilt))
            if let line = receipt.footer {
                Text(line)
                    .font(.system(size: px(44), weight: .medium, design: .serif)).italic()
                    .foregroundColor(CardInk.creamMuted)
                    .lineLimit(1)
                    .frame(width: px(940))
            }
        }
    }
}

/// A paper receipt of the night.
struct NightReceipt: View {
    let receipt: ShareReceipt
    let dayLine: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Lore")
                .font(.system(size: px(56), weight: .semibold, design: .serif))
                .frame(maxWidth: .infinity)
            Text("Night receipt · \(dayLine)")
                .font(.system(size: px(24), weight: .medium))
                .foregroundColor(CardInk.inkMuted)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.top, px(10))
            rule.padding(.top, px(26)).padding(.bottom, px(10))
            ForEach(Array(receipt.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(row.time ?? "")
                        .foregroundColor(CardInk.inkMuted)
                        .frame(width: px(170), alignment: .leading)
                    Text(row.name).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, px(7))
            }
            if let more = receipt.moreLabel {
                Text(more).foregroundColor(CardInk.inkMuted).padding(.vertical, px(7))
            }
            rule.padding(.top, px(12)).padding(.bottom, px(14))
            line("Stops", "\(receipt.stopCount)")
            if let with = receipt.with {
                line("With", with).padding(.top, px(14))
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Night score").font(.system(size: px(40), weight: .semibold, design: .serif))
                Spacer(minLength: px(20))
                Text(receipt.score.text)
                    .font(.system(size: px(receipt.score.showsOutOfTen ? 52 : 36), weight: .semibold, design: .serif))
                    .foregroundColor(CardInk.rose)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .overlay(
                        ScribbleCircle()
                            .stroke(CardInk.rose, style: StrokeStyle(lineWidth: px(4), lineCap: .round))
                            .padding(.horizontal, -px(34)).padding(.vertical, -px(16))
                    )
                    .padding(.trailing, px(12))
            }
            .padding(.top, px(22))
            Text(ShareReceipt.thanks)
                .font(.system(size: px(22), weight: .medium))
                .foregroundColor(CardInk.inkMuted)
                .frame(maxWidth: .infinity)
                .padding(.top, px(34))
        }
        .font(.system(size: px(30), weight: .medium))
        .monospacedDigit()
        .foregroundColor(CardInk.ink)
        .padding(.top, px(52)).padding(.horizontal, px(54)).padding(.bottom, px(90))
        .frame(width: Self.width)
        .background(
            ReceiptShape()
                .fill(CardInk.paper)
                .shadow(color: .black.opacity(0.6), radius: px(18), y: px(26))
        )
        .overlay(alignment: .topLeading) {
            Tape(spec: TapeSpec(x: 300, y: -30, width: 190, rotation: -2), seed: 41)
        }
    }

    /// The paper's width.
    static let width = px(780)

    private var rule: some View {
        Path { p in
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: px(672), y: 0))
        }
        .stroke(CardInk.rule, style: StrokeStyle(lineWidth: px(3), dash: [px(9), px(6)]))
        .frame(height: px(3))
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: px(20))
            Text(value).lineLimit(1)
        }
    }
}

/// "The route": each stop with its time, arrows between, wrapping between stops.
struct RouteTrail: View {
    let route: ShareRoute

    var body: some View {
        WrapHStack(spacing: px(12)) {
            ForEach(Array(route.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if let time = item.time {
                        Text(time)
                            .font(.system(size: px(26), weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(CardInk.roseLight)
                            .baselineOffset(px(4))
                            .padding(.trailing, px(10))
                            .fixedSize()
                    }
                    Text(item.name)
                        .font(.system(size: px(46), weight: .medium, design: .serif)).italic()
                        .foregroundColor(CardInk.cream)
                        .lineLimit(1)
                    if item.arrowAfter {
                        Text("→")
                            .font(.system(size: px(40), weight: .regular))
                            .foregroundColor(CardInk.roseLight)
                            .padding(.leading, px(12))
                            .fixedSize()
                    }
                }
            }
            if let more = route.moreLabel {
                Text(more)
                    .font(.system(size: px(46), weight: .medium, design: .serif)).italic()
                    .foregroundColor(CardInk.creamMuted)
                    .fixedSize()
            }
        }
    }
}

/// The card's header: the wordmark, the day, the title and "with Sam". The title takes what
/// height is left and shrinks to fit within 3 lines.
struct ShareCardHeader: View {
    let dayLine: String
    let title: String
    let withLine: String?
    /// False hides the "Lore" wordmark (main's #214: the #1 card on a profile, where the app is
    /// already Lore). Its space is kept, so nothing else on the card moves.
    var showsWordmark: Bool = true

    /// The title's type size in mockup pixels, and how far it may shrink.
    static let titleSize: CGFloat = 100
    static let minimumTitleScale: CGFloat = 0.4
    static let titleLines = 3

    /// The title's font at `size` mockup pixels.
    static func titleFont(_ size: CGFloat) -> Font { .system(size: px(size), weight: .semibold, design: .serif) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The wordmark: "Lore" in the display serif, no heart.
            Text("Lore")
                .font(.system(size: px(68), weight: .semibold, design: .serif))
                .foregroundColor(CardInk.cream)
                .fixedSize()
                .opacity(showsWordmark ? 1 : 0)
                .accessibilityHidden(!showsWordmark)
            Text(dayLine)
                .font(.system(size: px(28), weight: .medium))
                .foregroundColor(CardInk.creamMuted)
                .lineLimit(1)
                .padding(.top, px(9))
                .fixedSize(horizontal: false, vertical: true)
            Text(title)
                .font(Self.titleFont(Self.titleSize))
                .tracking(-0.33)
                .foregroundColor(CardInk.cream)
                .lineLimit(Self.titleLines)
                .minimumScaleFactor(Self.minimumTitleScale)
                .padding(.top, px(12))
                // A full line stops short of the tilted ticket beside it.
                .padding(.trailing, px(24))
                .layoutPriority(-1)
            if let withLine {
                Text(withLine)
                    .font(.system(size: px(62), weight: .medium, design: .serif)).italic()
                    .foregroundColor(CardInk.roseLight)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// "The route" and the stops, as many as fit in the box the card gives it; the rest become
/// "+N more".
struct ShareCardRoute: View {
    let stops: [ShareCardStop]

    /// The fewest stops the route shows by name before "+N more".
    static let fewestStops = 1

    var body: some View {
        VStack(alignment: .leading, spacing: px(6)) {
            Text("The route")
                .font(.system(size: px(24), weight: .semibold))
                .foregroundColor(CardInk.creamMuted)
            ViewThatFits(in: .vertical) {
                RouteTrail(route: ShareRoute(stops: stops, maxStops: 6))
                RouteTrail(route: ShareRoute(stops: stops, maxStops: 4))
                RouteTrail(route: ShareRoute(stops: stops, maxStops: 3))
                RouteTrail(route: ShareRoute(stops: stops, maxStops: 2))
                // Last resort for very long names: one stop and "+N more", two lines at most.
                RouteTrail(route: ShareRoute(stops: stops, maxStops: Self.fewestStops))
            }
        }
    }
}

// MARK: - The rendered card (9:16 for Stories, rendered at 3x)

/// Night mode (direction A, Dec 2026): a dark card whose background comes from the main photo,
/// the main photo as a big polaroid with the others around it, the score on a rose ticket, and
/// the route along the bottom. With no photos it shows a paper receipt of the night.
struct ShareCardView: View {
    let data: ShareCardData
    /// Pre-fetched images (so the renderer is synchronous): night photos keyed by URL, photos
    /// from the library by a local key.
    let images: [String: UIImage]
    /// The photos picked for the card, main photo first, as keys into `images`. nil puts the
    /// loaded `data.photoURLs` on the card in their own order.
    var picked: [String]? = nil
    /// The main photo's background from `NightBackdrop.make`, made once per main photo by the
    /// caller. nil leaves the plain night colour behind the photos.
    var backdrop: UIImage? = nil
    /// False hides the "Lore" wordmark: the card on a profile, where the app is already Lore
    /// (main's #214). The exported card always has it.
    var showsWordmark: Bool = true

    /// The most photos a card holds.
    static let maxPhotos = CardLayout.maxPhotos
    /// The card in points; the export renders it at 3x (1080x1920).
    static let size = ShareCardCanvas.size

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            photosOrReceipt
            header
            ScoreTicket(score: data.scoreDisplay, dateLabel: data.dateLabel, admitLine: data.admitLine,
                        hallOfFame: data.hallOfFame)
                .rotationEffect(.degrees(Self.ticketRotation))
                .offset(x: px(Self.ticketOrigin.x), y: px(Self.ticketOrigin.y))
            Sparkle(x: 1000, y: 210, size: 40)
            footer
            Image(uiImage: CardGrain.image)
                .resizable(resizingMode: .tile)
                .frame(width: Self.size.width, height: Self.size.height)
                .blendMode(.overlay)
                .opacity(0.32)
                .allowsHitTesting(false)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipped()
        // `.clipped()` hides what's drawn past the card, but that still took taps: the vignette lay
        // over Done at the top of the add flow's last page (`ShareCardCanvas`).
        .allowsHitTesting(ShareCardCanvas.takesTaps)
    }

    /// The layout for the photos on the card.
    var layout: CardLayout { CardLayout.forPhotoCount(shown.count) }

    // MARK: Photos

    /// The photos on the card, main photo first (at most `maxPhotos`), each with its stop when
    /// known. A key whose image isn't loaded is skipped.
    var shown: [(image: UIImage, stop: Int?)] {
        let keys = picked ?? data.photoURLs
        var out: [(image: UIImage, stop: Int?)] = []
        for key in keys where out.count < Self.maxPhotos {
            if let image = images[key] { out.append((image: image, stop: data.photoStops[key])) }
        }
        return out
    }

    /// The stop under photo `i`: the photo's own stop when it has one, otherwise the stop at that
    /// position. nil when there's no such stop.
    func captionVenue(_ i: Int, stop: Int?) -> (name: String, category: Category, timeMinutes: Int?)? {
        if let stop, data.venues.indices.contains(stop) { return data.venues[stop] }
        return data.venues.indices.contains(i) ? data.venues[i] : nil
    }

    /// How far in from the card's left and right edges every polaroid stays, tilt included, in
    /// mockup pixels. Instagram crops the sides of a story on some phones, so nothing that matters
    /// goes right to the edge.
    static let photoSafeInset: CGFloat = 48

    /// How far the main photo's top tape starts above its paper (negative is up). Any higher and it
    /// runs over the "with Sam and Maya" line, which can sit at the very bottom of the header.
    static let mainTapeY: CGFloat = -4

    /// The polaroids for `layout` and the sparkles around them, in mockup pixels: share card v2
    /// ("bigger photos", mockups/cards-v2/src/r4.py), with every photo pulled in to
    /// `photoSafeInset`. The main photo is drawn first and the others on top of it: with 2 photos
    /// the second overlaps the main photo's right edge, with 3 or 4 the others sit in a row along
    /// its bottom edge. The ticket overlaps the main photo's top-right corner.
    static func specs(_ layout: CardLayout) -> (main: PolaroidSpec?, others: [PolaroidSpec],
                                                         sparkles: [(CGFloat, CGFloat, CGFloat)]) {
        let plain = false, rose = true
        switch layout {
        case .receipt:
            return (nil, [], [(960, 900, 40)])
        case .single:
            return (PolaroidSpec(x: 110, y: 632, photoWidth: 820, photoHeight: 750, rotation: -2.5, caption: 56,
                                 tapes: [TapeSpec(x: 320, y: mainTapeY, width: 200, rotation: -3, rose: plain),
                                         TapeSpec(x: -36, y: 690, width: 130, rotation: -40, rose: rose)]),
                    [], [(52, 1240, 40)])
        case .pair:
            // The mockup's x 56 and 700 ran past the side margins once tilted: the main photo moves
            // in to x 68 and the second (a little smaller, 290x330) to x 680.
            return (PolaroidSpec(x: 68, y: 636, photoWidth: 720, photoHeight: 740, rotation: -2.5, caption: 52,
                                 tapes: [TapeSpec(x: 270, y: mainTapeY, width: 190, rotation: -3, rose: plain)]),
                    [PolaroidSpec(x: 680, y: 880, photoWidth: 290, photoHeight: 330, rotation: 6, caption: 36,
                                  tapes: [TapeSpec(x: 100, y: -22, width: 120, rotation: 6, rose: rose)])],
                    [(960, 1350, 40)])
        case .trio:
            return (stripMain(caption: 42, style: .centered), [stripLeft, stripRight], [(990, 1130, 36)])
        case .quad:
            return (stripMain(caption: 50, style: .hidden), [stripLeft, stripMiddle, stripRight], [(990, 1130, 36)])
        }
    }

    /// The main photo with a row of photos along its bottom edge (3 and 4 photos): landscape,
    /// cropped from the top.
    private static func stripMain(caption: CGFloat, style: PolaroidCaption) -> PolaroidSpec {
        PolaroidSpec(x: 90, y: 636, photoWidth: 820, photoHeight: 540, rotation: -2, caption: caption,
                     tapes: [TapeSpec(x: 320, y: mainTapeY, width: 190, rotation: -2)],
                     captionStyle: style, cropAnchorY: 0.3)
    }

    /// The row along the main photo's bottom edge. The outer two sit at x 64 and 720 (the
    /// mockup's 60 and 722) so their tilt stays inside the side margins.
    private static let stripLeft = PolaroidSpec(
        x: 64, y: 1214, photoWidth: 260, photoHeight: 220, rotation: -6, caption: 34,
        tapes: [TapeSpec(x: 80, y: -22, width: 110, rotation: -5)])
    private static let stripMiddle = PolaroidSpec(
        x: 396, y: 1228, photoWidth: 260, photoHeight: 220, rotation: 2.5, caption: 34,
        tapes: [TapeSpec(x: 80, y: -22, width: 110, rotation: 3, rose: true)])
    private static let stripRight = PolaroidSpec(
        x: 720, y: 1212, photoWidth: 260, photoHeight: 220, rotation: -4, caption: 34,
        tapes: [TapeSpec(x: 80, y: -22, width: 110, rotation: -3)])

    /// The score ticket's top-left corner and tilt (about its centre), in mockup pixels.
    static let ticketOrigin = CGPoint(x: 772, y: 250)
    static let ticketRotation: Double = 6

    @ViewBuilder
    private var photosOrReceipt: some View {
        let photos = shown
        let specs = Self.specs(layout)
        if photos.isEmpty {
            ReceiptWithCaption(receipt: ShareReceipt(stops: data.stops, person: data.person, score: data.scoreDisplay),
                               dayLine: data.dayLine)
                .offset(x: px(ReceiptWithCaption.origin.x), y: px(ReceiptWithCaption.origin.y))
        } else {
            // The main photo first, so the others overlap its edge.
            if let main = specs.main {
                let venue = captionVenue(0, stop: photos[0].stop)
                Polaroid(spec: main, image: photos[0].image, name: venue?.name ?? "",
                         time: main.captionStyle == .leading ? venue?.timeMinutes.map(clockLabel) : nil,
                         stamp: shareCardStamp(data.nightDate), seed: 17)
            }
            ForEach(Array(specs.others.enumerated()), id: \.offset) { j, spec in
                let i = j + 1
                if i < photos.count {
                    Polaroid(spec: spec, image: photos[i].image,
                             name: captionVenue(i, stop: photos[i].stop)?.name ?? "",
                             seed: UInt64(i * 101 + 17))
                }
            }
        }
        ForEach(Array(specs.sparkles.enumerated()), id: \.offset) { _, s in
            Sparkle(x: s.0, y: s.1, size: s.2)
        }
    }

    // MARK: Background

    @ViewBuilder
    private var background: some View {
        if shown.isEmpty {
            // No photo to take colours from: the night colour with rose glows (A-0).
            ZStack(alignment: .topLeading) {
                CardInk.night
                glow(CardInk.rose.opacity(0.22), center: CGPoint(x: 108, y: 154), radii: CGSize(width: 900, height: 700))
                glow(CardInk.rose.opacity(0.30), center: CGPoint(x: 1080, y: 1344), radii: CGSize(width: 800, height: 900))
                glow(CardInk.roseLight.opacity(0.10), center: CGPoint(x: 324, y: 1920), radii: CGSize(width: 700, height: 500))
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipped()
        } else {
            ZStack {
                CardInk.night
                if let backdrop {
                    Image(uiImage: backdrop)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: Self.size.width, height: Self.size.height)
                }
                // Vignette.
                EllipticalGradient(stops: [.init(color: .clear, location: 0.4),
                                           .init(color: Color(red: 8 / 255, green: 5 / 255, blue: 4 / 255).opacity(0.65),
                                                 location: 1)],
                                   center: UnitPoint(x: 0.5, y: 0.55), startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(width: ShareCardCanvas.vignette.width, height: ShareCardCanvas.vignette.height)
                    .position(x: ShareCardCanvas.vignette.midX, y: ShareCardCanvas.vignette.midY)
                // Top scrim behind the header, and a lighter one behind the route.
                LinearGradient(stops: [.init(color: CardInk.shade.opacity(0.55), location: 0),
                                       .init(color: CardInk.shade.opacity(0.15), location: 0.36),
                                       .init(color: CardInk.shade.opacity(0), location: 0.6),
                                       .init(color: CardInk.shade.opacity(0.55), location: 0.88)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipped()
        }
    }

    /// A soft elliptical glow, in mockup pixels: colour at the centre fading out by 70% of the radii.
    private func glow(_ color: Color, center: CGPoint, radii: CGSize) -> some View {
        EllipticalGradient(stops: [.init(color: color, location: 0), .init(color: color.opacity(0), location: 0.7)],
                           center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: px(radii.width * 2), height: px(radii.height * 2))
            .position(x: px(center.x), y: px(center.y))
    }

    // MARK: Header

    /// The header's box, in mockup pixels: 440 tall (550 before v2) so the photos start higher,
    /// and 680 wide so it ends left of the tilted ticket.
    static let headerFrame = CGRect(x: 70, y: 186, width: 680, height: 440)

    private var header: some View {
        ShareCardHeader(dayLine: data.dayLine, title: data.title, withLine: withLine(data.person),
                        showsWordmark: showsWordmark)
            .frame(width: px(Self.headerFrame.width), height: px(Self.headerFrame.height), alignment: .topLeading)
            .offset(x: px(Self.headerFrame.minX), y: px(Self.headerFrame.minY))
    }

    // MARK: Footer

    /// The route's box, in mockup pixels: under the photos, two lines at most, ending well above
    /// Instagram's reply bar at the bottom of a story.
    static let routeFrame = CGRect(x: 70, y: 1556, width: 960, height: 172)

    /// The route under the photos. (With no photos, the receipt's caption is drawn with the
    /// receipt: `ReceiptWithCaption`.)
    @ViewBuilder
    private var footer: some View {
        if !shown.isEmpty && !ShareRoute(stops: data.stops).isEmpty {
            ShareCardRoute(stops: data.stops)
                .frame(width: px(Self.routeFrame.width), height: px(Self.routeFrame.height), alignment: .topLeading)
                .offset(x: px(Self.routeFrame.minX), y: px(Self.routeFrame.minY))
        }
    }

    // MARK: Export

    /// The card as a 1080x1920 image (ImageRenderer at scale 3). Pass the main photo's
    /// `backdrop` already made: nothing is blurred here.
    @MainActor
    static func render(data: ShareCardData, images: [String: UIImage], picked: [String]?,
                       backdrop: UIImage?) -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardView(data: data, images: images, picked: picked,
                                                            backdrop: backdrop))
        renderer.scale = 3
        return renderer.uiImage
    }
}
