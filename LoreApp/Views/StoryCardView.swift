import SwiftUI
import UIKit
import LoreCore

/// The share card (Dec 23): the night's photo, full screen, under the night's own sky, with a big
/// "lore.", then the name, the score of a night you loved, who was there, the stops, and two small
/// prints of its other photos. The rules (what it says, what fits, where it all sits, the scrim)
/// are LoreCore's `StoryCardSpec`, `StoryCardLayout` and `StoryCardContent`. An exported image, so
/// its type and colours are fixed. Nothing here needs the network.
struct StoryCardView: View {
    let data: ShareCardData
    /// The photo, already on the phone. Nil (or an empty image) draws the night sky.
    let photo: UIImage?
    /// The small prints, already on the phone (`ShareCardData.storyPrints`).
    var prints: [UIImage] = []

    private static let size = ShareCardCanvas.size
    private static let ink = skyInk(StoryCardSpec.ink)
    private static let peopleFont = UIFont.systemFont(ofSize: CGFloat(StoryCardSpec.peoplePoints), weight: .semibold)

    private var picture: UIImage? { photo.flatMap { $0.isDrawable ? $0 : nil } }

    var body: some View {
        let content = data.storyContent
        let title = Self.fittedTitle(content.title)
        let people = Self.fittedPeople(content)
        let small = picture == nil ? [] : Array(prints.filter(\.isDrawable).prefix(StoryCardPrints.most))
        let layout = StoryCardLayout(titleHeight: title.height, hasRow: content.hasRow, rows: content.rows.count,
                                     prints: small.count)
        ZStack(alignment: .topLeading) {
            ground(content, layout: layout)
            top(content)
                .offset(x: CGFloat(StoryCardSpec.edge), y: CGFloat(StoryCardSpec.topY))
            words(content, title: title, people: people, small: small, layout: layout)
                .offset(x: CGFloat(StoryCardSpec.edge), y: CGFloat(layout.wordsTop))
        }
        .foregroundStyle(Self.ink)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipped()
        // `.clipped()` cuts what's seen, not what takes taps: a wide photo reaches past the card and
        // would take them from the buttons around it (`ShareCardCanvas`, #385).
        .allowsHitTesting(ShareCardCanvas.takesTaps)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(content.spoken(people: people?.words, prints: small.count))
    }

    // MARK: The photo and the sky

    /// The photo with the night's sky melting into it from the top, or the sky alone.
    @ViewBuilder
    private func ground(_ content: StoryCardContent, layout: StoryCardLayout) -> some View {
        let moment = data.storySky
        if let picture {
            Self.filling(picture, Self.size)
            topSky(moment, pockets: Self.topPockets(content))
            shade(CardInk.shade, layout.scrim)
        } else if let moment {
            NightSkyView(sky: NightSkyCache.sky(moment), slot: StoryCardSpec.bigMoonSlot(wordsTop: layout.wordsTop),
                         pockets: Self.topPockets(content),
                         moonRadius: StoryCardSpec.bigMoonRadius)
                .frame(width: Self.size.width, height: Self.size.height)
            shade(skyInk(NightSkyInk.base), layout.skyShade)
        } else {
            StoryCardSky()
            shade(skyInk(NightSkyInk.base), layout.scrim)
        }
    }

    /// The top of the card's sky over a photo: the real one, or the plain one when nothing says
    /// where the night was (never a moon that may not have been up).
    private func topSky(_ moment: NightSkyMoment?, pockets: [NightSkyPocket]) -> some View {
        let height = CGFloat(StoryCardSpec.skyHeight)
        let fade = StoryCardSpec.sky.map {
            Gradient.Stop(color: Color.black.opacity($0.opacity), location: CGFloat($0.location))
        }
        return Group {
            if let moment {
                NightSkyView(sky: NightSkyCache.sky(moment), slot: StoryCardSpec.moonSlot, pockets: pockets,
                             moonRadius: StoryCardSpec.moonRadius)
            } else {
                StoryCardSky()
            }
        }
        .frame(width: Self.size.width, height: height, alignment: .top)
        .clipped()
        .mask(LinearGradient(stops: fade, startPoint: .top, endPoint: .bottom))
    }

    /// Behind the words: fading in above the name, darker from the score down.
    private func shade(_ color: Color, _ shade: StoryCardLayout.Shade) -> some View {
        let stops = shade.stops.map {
            Gradient.Stop(color: color.opacity($0.opacity), location: CGFloat($0.location))
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            .frame(width: Self.size.width, height: CGFloat(shade.height))
            .frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)
    }

    /// A photo filling `box`, cropped a little above its middle, where faces usually are.
    fileprivate static func filling(_ image: UIImage, _ box: CGSize) -> some View {
        let crop = PolaroidSpec.cropRect(imageSize: image.size, box: box, anchorY: 0.4)
        return Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: crop.width, height: crop.height)
            .offset(x: crop.minX, y: crop.minY)
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .clipped()
    }

    /// Where the mark and the date are on the sky: it is dimmed behind them, as on the night's page.
    private static func topPockets(_ content: StoryCardContent) -> [NightSkyPocket] {
        let height = StoryCardSpec.wordmarkHeight
        var pockets = [NightSkyPocket(x: StoryCardSpec.edge, y: StoryCardSpec.topY,
                                      width: StoryCardSpec.wordmarkWidth, height: height)]
        let lines = [content.day, content.area].compactMap { $0 }
        for (i, line) in lines.enumerated() {
            let width = min(StoryCardSpec.whenWidth,
                            Double(line.count) * StoryCardSpec.whenPoints * StoryCardSpec.monoLetter)
            let up = Double(lines.count - i) * StoryCardSpec.whenLine
            pockets.append(NightSkyPocket(x: StoryCardSpec.edge + StoryCardSpec.width - width,
                                          y: StoryCardSpec.topY + height - up,
                                          width: width, height: StoryCardSpec.whenLine))
        }
        return pockets
    }

    // MARK: The top

    /// "lore.", with "Sat, Dec 19" over "West Village" on the right.
    private func top(_ content: StoryCardContent) -> some View {
        let height = CGFloat(StoryCardSpec.wordmarkHeight)
        return HStack(alignment: .bottom, spacing: 0) {
            Image(LoreWordmark.imageName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: CGFloat(StoryCardSpec.wordmarkWidth), height: height)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                if let day = content.day { whenLine(day) }
                if let area = content.area { whenLine(area) }
            }
            .frame(width: CGFloat(StoryCardSpec.whenWidth), alignment: .trailing)
        }
        .frame(width: CGFloat(StoryCardSpec.width), height: height, alignment: .bottom)
    }

    private func whenLine(_ text: String) -> some View {
        Text(text)
            .font(NightSkyType.mono(CGFloat(StoryCardSpec.whenPoints)))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(height: CGFloat(StoryCardSpec.whenLine))
    }

    // MARK: The words

    private func words(_ content: StoryCardContent, title: StoryCardTitle, people: (words: String, faces: Int)?,
                       small: [UIImage], layout: StoryCardLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            name(title)
            if content.hasRow {
                row(content, people: people)
                    .padding(.top, CGFloat(StoryCardSpec.rowGap))
            }
            if layout.listHeight > 0 {
                HStack(alignment: .top, spacing: 0) {
                    StoryRoute(rows: content.rows, timed: content.hasTimes)
                        .frame(width: CGFloat(layout.listWidth), alignment: .leading)
                    Spacer(minLength: 0)
                    StoryPrints(images: small)
                }
                .frame(height: CGFloat(layout.listHeight), alignment: .top)
                .padding(.top, CGFloat(StoryCardSpec.listGap))
            }
        }
        .frame(width: CGFloat(StoryCardSpec.width), alignment: .leading)
    }

    /// The name, one line at a time: the lines are already broken to fit, and set closer than the
    /// font's own spacing.
    private func name(_ fitted: StoryCardTitle) -> some View {
        let size = CGFloat(fitted.size)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(fitted.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(NightSkyType.title(size))
                    .tracking(-0.015 * size)
                    .fixedSize()
                    .frame(height: size * CGFloat(StoryCardSpec.titleLine))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
    }

    /// The night page's row: the score, a hairline, faces, "with Sam and Ava".
    private func row(_ content: StoryCardContent, people: (words: String, faces: Int)?) -> some View {
        HStack(spacing: CGFloat(StoryCardSpec.rowSpace)) {
            if let score = content.score {
                Text(score)
                    .font(NightSkyType.score(CGFloat(StoryCardSpec.scorePoints)))
                    .foregroundStyle(NightSkyScore.gradient)
                    .fixedSize()
                if people != nil {
                    Rectangle().fill(Color.white.opacity(0.33)).frame(width: 1, height: 24)
                }
            }
            if let people {
                if people.faces > 0, let who = content.people {
                    faces(Array(who.faces.prefix(people.faces)))
                }
                Text(people.words)
                    .font(.system(size: CGFloat(StoryCardSpec.peoplePoints), weight: .semibold))
                    .lineLimit(1)
            }
        }
        .frame(width: CGFloat(StoryCardSpec.width), height: CGFloat(StoryCardSpec.rowHeight), alignment: .leading)
    }

    private func faces(_ names: [String]) -> some View {
        HStack(spacing: -CGFloat(StoryCardSpec.faceOverlap)) {
            ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                PastelFaceView(key: name, name: name, size: CGFloat(StoryCardSpec.face))
                    .padding(CGFloat(StoryCardSpec.faceRing))
                    .background(Circle().fill(skyInk(NightSkyInk.base)))
            }
        }
    }

    // MARK: What fits

    /// The name measured in the card's own font.
    static func fittedTitle(_ title: String) -> StoryCardTitle { StoryCardTitle(title, em: titleEm) }

    /// A line of the name's width as a multiple of its type size.
    private static func titleEm(_ text: String) -> Double {
        let font = UIFont(name: Facelift.FontName.serifSemiBoldItalic, size: 100)
            ?? UIFont.systemFont(ofSize: 100, weight: .semibold)
        return width(of: text, in: font) / 100
    }

    /// Who was there, in what the score leaves of the row. Nil with nobody else there.
    static func fittedPeople(_ content: StoryCardContent) -> (words: String, faces: Int)? {
        guard let people = content.people else { return nil }
        var room = StoryCardSpec.width
        if let score = content.score {
            let points = CGFloat(StoryCardSpec.scorePoints)
            let font = UIFont(name: Facelift.FontName.serifSemiBold, size: points)
                ?? UIFont.systemFont(ofSize: points, weight: .semibold)
            room -= width(of: score, in: font) + StoryCardSpec.rowSpace * 2 + 1
        }
        return people.fitting(room) { width(of: $0, in: peopleFont).rounded(.up) }
    }

    private static func width(of text: String, in font: UIFont) -> Double {
        Double((text as NSString).size(withAttributes: [.font: font]).width)
    }

    // MARK: Export

    /// The card as a 1080x1920 image.
    @MainActor
    static func render(data: ShareCardData, photo: UIImage?, prints: [UIImage] = []) -> UIImage? {
        let renderer = ImageRenderer(content: StoryCardView(data: data, photo: photo, prints: prints))
        renderer.scale = 3
        return renderer.uiImage
    }
}

private extension UIImage {
    /// An empty image would draw a hole.
    var isDrawable: Bool { size.width > 0 && size.height > 0 }
}

/// The stops, top to bottom: a dot each on a thin line in Lore's pastels, the time, the name.
private struct StoryRoute: View {
    let rows: [StoryCardRow]
    /// Any stop has a time: the names line up after a time column.
    let timed: Bool

    var body: some View {
        let line = CGFloat(StoryCardSpec.stopLine), dot = CGFloat(StoryCardSpec.dot)
        let thin = CGFloat(StoryCardSpec.routeWidth)
        ZStack(alignment: .topLeading) {
            if rows.count > 1 {
                LinearGradient(colors: StoryCardSpec.line.map(skyInk), startPoint: .top, endPoint: .bottom)
                    .frame(width: thin, height: line * CGFloat(rows.count - 1))
                    .offset(x: (dot - thin) / 2, y: line / 2)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: CGFloat(StoryCardSpec.columnGap)) {
                        Circle().frame(width: dot, height: dot)
                        if timed {
                            Text(row.time ?? "")
                                .font(NightSkyType.mono(CGFloat(StoryCardSpec.timePoints)))
                                .opacity(StoryCardSpec.timeInk)
                                .fixedSize()
                                .frame(width: CGFloat(StoryCardSpec.timeWidth), alignment: .leading)
                        }
                        Text(row.name)
                            .font(NightSkyType.mono(CGFloat(StoryCardSpec.stopPoints)))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(height: line)
                }
            }
        }
    }
}

/// The night's other photos: small tilted prints.
private struct StoryPrints: View {
    let images: [UIImage]

    var body: some View {
        let box = StoryCardPrints.box(images.count)
        let places = StoryCardPrints.places(images.count)
        ZStack(alignment: .topLeading) {
            ForEach(Array(zip(images, places).enumerated()), id: \.offset) { _, small in
                paper(small.0)
                    .rotationEffect(.degrees(small.1.degrees))
                    .position(small.1.center)
            }
        }
        .frame(width: box.width, height: box.height)
    }

    private func paper(_ image: UIImage) -> some View {
        let border = CGFloat(StoryCardPrints.border)
        let size = StoryCardPrints.size
        let inside = CGSize(width: size.width - border * 2, height: size.height - border * 2)
        return StoryCardView.filling(image, inside)
            .padding(border)
            .background(skyInk(StoryCardSpec.ink))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(color: .black.opacity(0.5), radius: 7, y: 5)
    }
}

/// The sky when nothing says where the night was: the app's dark sky with its pink, peach and lilac
/// glowing in it, and the star trails from first run and the tabs, held still.
private struct StoryCardSky: View {
    private static let trails = StarTrailsSpec.trails()
    private static let pole = UnitPoint(x: 0.5, y: 0.3)

    var body: some View {
        ZStack {
            skyInk(NightSkyInk.base)
            ForEach(Array(StoryCardSpec.glows.enumerated()), id: \.offset) { _, light in
                glow(skyInk(light.hex), light.opacity, at: UnitPoint(x: light.x, y: light.y))
            }
            Canvas { context, size in Self.drawTrails(context, size: size) }
        }
        .frame(width: ShareCardCanvas.size.width, height: ShareCardCanvas.size.height)
        .clipped()
    }

    private static func drawTrails(_ context: GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width * pole.x, y: size.height * pole.y)
        let dx = size.width - center.x, dy = size.height - center.y
        let reach = (dx * dx + dy * dy).squareRoot()
        let pastels: [Color] = [LN.g1, LN.g2, LN.g3]
        for (i, trail) in trails.enumerated() {
            let tinted = i % 4 == 0
            let color: Color = tinted ? pastels[(i / 4) % pastels.count] : skyInk(StoryCardSpec.ink)
            let ink = color.opacity(trail.brightness * (tinted ? 1.0 : 0.75))
            let head = trail.start + StarTrailsSpec.stillArc * trail.share
            let radius = CGFloat(trail.radius) * reach
            var arc = Path()
            arc.addArc(center: center, radius: radius, startAngle: .degrees(trail.start), endAngle: .degrees(head),
                       clockwise: false)
            context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: CGFloat(trail.width), lineCap: .round))
            let angle = head * Double.pi / 180
            let x = center.x + radius * CGFloat(cos(angle)), y = center.y + radius * CGFloat(sin(angle))
            let r = CGFloat(trail.width) * 0.95
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(ink))
        }
    }

    private func glow(_ color: Color, _ opacity: Double, at center: UnitPoint) -> some View {
        RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: center,
                       startRadius: 0, endRadius: CGFloat(StoryCardSpec.glowReach))
    }
}

extension ShareCardData {
    /// What the photo card says. A private stop isn't on it at all.
    var storyContent: StoryCardContent {
        let stops = venues.indices.map { i -> StoryCardStop in
            StoryCardStop(name: venues[i].name, minutes: venues[i].timeMinutes, isPrivate: privateStops.contains(i))
        }
        return StoryCardContent(title: title, stops: stops, person: person, score: score,
                                loved: bandLabel == band(for: .loved).label, date: nightDate, area: area)
    }

    /// The photo card's sky: over the last stop on the map, at its time. Nil when the date or the
    /// place isn't known.
    var storySky: NightSkyMoment? {
        NightSkyMoment.known(date: nightDate, stops: venues.indices.map { i in
            let place = venuePlaces.indices.contains(i) ? venuePlaces[i] : nil
            return (name: venues[i].name, minutes: venues[i].timeMinutes, latitude: place?.latitude, longitude: place?.longitude)
        })
    }

    /// The night's other photos for the card's small prints, from `images`, the ones on the phone.
    func storyPrints(main: String?, images: [String: UIImage]) -> [UIImage] {
        let loaded = Set(images.filter { $0.value.isDrawable }.keys)
        return StoryCardPrints.pick(photos: photoURLs, stops: photoStops, main: main, privateStops: privateStops,
                                    loaded: loaded).compactMap { images[$0] }
    }

    /// The card with someone's place kept off it, whatever its style: the stop is "A private place"
    /// with no spot, and the photo card leaves it out. `subtypes` are the stops', in `venues` order.
    func hidingPrivatePlaces(_ subtypes: [String?]) -> ShareCardData {
        var out = self
        for i in venues.indices where subtypes.indices.contains(i) && PrivatePlace.isPrivate(subtype: subtypes[i]) {
            out.venues[i].name = privatePlaceLabel(area: nil)
            if out.venuePlaces.indices.contains(i) { out.venuePlaces[i] = nil }
            out.privateStops.insert(i)
        }
        // Nothing but someone's place: no neighborhood either.
        if out.privateStops.count == out.venues.count, !out.venues.isEmpty { out.area = nil }
        return out
    }

    /// For a card that goes straight to the share sheet, with nobody looking its photos over: it
    /// leads with a photo from a public stop, not one from someone's place (or one tied to no stop,
    /// which could be from there). A cover its owner chose stays, and so does the order when there's
    /// no such photo.
    func sentAsItIs(coverChosen: Bool) -> ShareCardData {
        func isOpen(_ url: String) -> Bool { photoStops[url].map { !privateStops.contains($0) } ?? false }
        guard !privateStops.isEmpty, !coverChosen, let first = photoURLs.first, !isOpen(first),
              let lead = photoURLs.first(where: isOpen) else { return self }
        var out = self
        out.photoURLs = NightCover.leading(lead, in: photoURLs)
        out.coverURL = lead
        return out
    }
}

#if DEBUG
/// `story-card…`: the share card full size, made-up data. `story-card` (a dark photo, a moon, two
/// small prints), `-bright` (a white photo), `-none` (no photo), `-many` (eight stops, six people, no
/// score), `-long` and `-solo` (two stops, nobody tagged, no score). The card is one image, the same
/// in Light and Dark mode.
struct StoryCardShotScreen: View {
    static let screens = ["story-card", "story-card-bright", "story-card-none", "story-card-many", "story-card-long",
                          "story-card-solo"]
    let name: String

    var body: some View {
        let data = Self.data(name), photos = Self.photos(name)
        GeometryReader { geo in
            let scale = min(geo.size.width / ShareCardCanvas.size.width, geo.size.height / ShareCardCanvas.size.height)
            StoryCardView(data: data, photo: photos["main"], prints: data.storyPrints(main: "main", images: photos))
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black.ignoresSafeArea())
    }

    static func data(_ name: String) -> ShareCardData {
        var title = "WV Holiday Bar Crawl", person = "Sam and Ava"
        var score: Double? = 9.1
        var stops: [(String, Int)] = [("Dante", 1215), ("Smalls", 1320), ("Bar Pisellino", 1410),
                                      ("Employees Only", 65)]
        switch name {
        case "story-card-many":
            title = "Ade's 30th"
            person = "Ade, Jess, Tom, Ben, Jake and Sam"
            score = nil
            // Minutes on the night's clock.
            let more: [(String, Int)] = [("The Up & Up", 1450), ("Joe's Pub", 1480), ("Bar Goto", 80), ("Joe's Pizza", 130)]
            stops = [("Katana Kitten", 1170), ("Little Branch", 1300), stops[0], stops[1]]
            stops += more
        case "story-card-long":
            title = "The night we started at Dante and somehow ended up on a rooftop until the sun came up"
            person = "Christopher, Alexandria, Ben, Jake and Sam"
            stops[1].0 = "The Back Room at the Old Rabbit Club"
        case "story-card-solo":
            title = "Last call at Smalls"
            person = ""
            score = nil
            stops = [("Dante", 1260), ("Smalls", 1425)]
        default:
            break
        }
        var data = ShareCardData(title: title, person: person, score: score, dateLabel: "Dec 19, 2026",
                                 venues: stops.map { (name: $0.0, category: Category.drinks, timeMinutes: Int?.some($0.1)) },
                                 photoURLs: ["main", "one", "two"], photoStops: ["main": 0, "one": 1, "two": 0],
                                 bandLabel: band(for: .loved).label, nightDate: "2026-12-19")
        data.venuePlaces = stops.map { _ in NightSkyPlace(latitude: 40.7335, longitude: -74.0027) }
        data.area = name == "story-card-long" ? "Bedford-Stuyvesant" : "West Village"
        return data
    }

    static func photos(_ name: String) -> [String: UIImage] {
        func shot(_ photo: String) -> UIImage? {
            ProfileShots.photos[photo].flatMap(URL.init(string:)).flatMap { UIImage(contentsOfFile: $0.path) }
        }
        var out: [String: UIImage] = [:]
        if name == "story-card-bright" {
            out["main"] = whitePhoto
        } else if name != "story-card-none" {
            out["main"] = shot("neon")
        }
        out["one"] = shot("dante")
        out["two"] = shot("pisellino")
        return out
    }

    /// The hardest photo for the words: snow, all but white.
    private static var whitePhoto: UIImage {
        let size = CGSize(width: 540, height: 960)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.93, alpha: 1).setFill()
            for i in 0..<9 {
                context.cgContext.fillEllipse(in: CGRect(x: CGFloat(i) * 53, y: CGFloat(i) * 104, width: 150, height: 150))
            }
        }
    }
}
#endif
