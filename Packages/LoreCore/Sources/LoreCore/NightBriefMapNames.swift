import Foundation

/// The places' names on the feed card's map (`LaunchFlags.feedCardMap`). All of them or none: when every
/// stop is on the map and every name fits whole, they take the place of the route in words under the card;
/// else the map keeps its numbered pins and the words stay. Worked out from the card's width alone, so the
/// card is as tall before the map comes as after.
public struct NightBriefMapNames: Equatable {
    /// A name's box on the map.
    public struct Label: Equatable {
        public let name: String
        public let left: Double
        public let top: Double
        public let width: Double
        public let height: Double

        var right: Double { left + width }
        var bottom: Double { top + height }

        func meets(_ o: Label) -> Bool { left < o.right && o.left < right && top < o.bottom && o.top < bottom }

        func contains(_ p: NightSkyPoint) -> Bool { p.x > left && p.x < right && p.y > top && p.y < bottom }
    }

    /// Past this many the map is too busy to read, whatever fits.
    public static let most = 4
    /// From a pin's middle to its name.
    static let reach = 16.0
    /// Kept clear around another stop's pin.
    static let pin = 15.0
    static let edge = 5.0
    static let air = 3.0
    /// Apple's mark, at the map's bottom left.
    static let mark = (width: 64.0, height: 22.0)

    public let pins: [NightBriefPin]
    let names: [String]
    let sizes: [(width: Double, height: Double)]

    /// `measure` is a name's whole box at the text size in use. Nil (the largest text): never on the map.
    public init(_ night: NightBrief, measure: ((String) -> (width: Double, height: Double))?) {
        pins = night.pins
        names = night.stops.map(\.name)
        let fit = pins.count == names.count && names.count <= Self.most
        sizes = fit ? names.compactMap { measure?($0) } : []
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.pins == b.pins && a.names == b.names && a.sizes.elementsEqual(b.sizes) { $0 == $1 }
    }

    /// Every name in its place, in the night's order, or nil. Under its pin first, then over it or beside it;
    /// clear of the dots between the stops when they all can be.
    public func labels(width: Double, height: Double = NightBriefLayout.stripHeight) -> [Label]? {
        guard !pins.isEmpty, sizes.count == pins.count, width.isFinite, width > 0 else { return nil }
        // The card and its map ask separately: a hair's difference between them never splits the answer.
        let width = width.rounded()
        let at = NightBriefMap.points(pins, width: width, height: height)
        let route = Self.dots(at)
        let choices = at.indices.map { i in
            spots(i, at: at[i]).filter { label in
                label.left >= Self.edge && label.right <= width - Self.edge && label.top >= 2 && label.bottom <= height - 2
                    && !(label.left < Self.mark.width && label.bottom > height - Self.mark.height)
                    && !at.indices.contains { $0 != i && label.meets(Self.box(at[$0])) }
            }
        }
        return place(choices.map { $0.filter { label in !route.contains(where: label.contains) } }) ?? place(choices)
    }

    private func spots(_ i: Int, at p: NightSkyPoint) -> [Label] {
        let (w, h) = sizes[i]
        func label(_ left: Double, _ top: Double) -> Label { Label(name: names[i], left: left, top: top, width: w, height: h) }
        return [label(p.x - w / 2, p.y + Self.reach), label(p.x - w / 2, p.y - Self.reach - h),
                label(p.x + Self.reach, p.y - h / 2), label(p.x - Self.reach - w, p.y - h / 2)]
    }

    private static func box(_ p: NightSkyPoint) -> Label {
        Label(name: "", left: p.x - pin, top: p.y - pin, width: pin * 2, height: pin * 2)
    }

    /// The first way to give each one a spot with no two touching. At most four names of four spots.
    private func place(_ choices: [[Label]], _ taken: [Label] = []) -> [Label]? {
        guard taken.count < choices.count else { return taken }
        for label in choices[taken.count] {
            let roomy = Label(name: "", left: label.left - Self.air, top: label.top - Self.air,
                              width: label.width + 2 * Self.air, height: label.height + 2 * Self.air)
            guard !taken.contains(where: roomy.meets) else { continue }
            if let all = place(choices, taken + [label]) { return all }
        }
        return nil
    }

    /// Points a few apart along the route.
    private static func dots(_ at: [NightSkyPoint]) -> [NightSkyPoint] {
        zip(at, at.dropFirst()).flatMap { a, b -> [NightSkyPoint] in
            let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 4))
            return (0...steps).map {
                let t = Double($0) / Double(steps)
                return NightSkyPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
    }
}
