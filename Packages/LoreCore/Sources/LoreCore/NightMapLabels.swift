import Foundation

/// Which side of its pin each stop's name goes on the night's map, so a name never covers another
/// stop's pin or number, or another name. Worked out once from where the pins come to rest: nothing
/// moves while the night draws itself, and the map itself doesn't pan.
public enum NightMapLabels {
    public enum Side: Equatable { case below, above, hidden }

    /// The label's height, and how far its middle sits from the pin's.
    public static let height = 20.0
    public static let offset = 40.0
    /// Air around a pin, for the map landing a point or two away from where it was worked out.
    static let gap = 3.0

    struct Box {
        let left, top, right, bottom: Double
        func meets(_ o: Box) -> Bool { left < o.right && o.left < right && top < o.bottom && o.top < bottom }
    }

    /// The pin, its photo and the number on its edge.
    private static func pin(_ p: CirclePoint) -> Box {
        Box(left: p.x - 17 - gap, top: p.y - 20 - gap, right: p.x + 21 + gap, bottom: p.y + 17 + gap)
    }

    /// Below when there's room, else above, else hidden: the list under the map names every stop.
    /// Earlier stops choose first. `widths` are the labels'; the replay button's corner is kept clear.
    public static func sides(pins: [CirclePoint], widths: [Double], width: Double, height cardHeight: Double) -> [Side] {
        guard pins.count == widths.count else { return pins.map { _ in .hidden } }
        let boxes = pins.map(pin)
        let button = Box(left: width - 36, top: 8, right: width - 8, bottom: 36)
        var taken: [Box] = []
        return pins.indices.map { i in
            for side in [Side.below, .above] {
                let y = pins[i].y + (side == .below ? offset : -offset)
                let label = Box(left: pins[i].x - widths[i] / 2, top: y - height / 2,
                                right: pins[i].x + widths[i] / 2, bottom: y + height / 2)
                guard label.top >= 0, label.bottom <= cardHeight, !(pins.count > 1 && label.meets(button)),
                      !boxes.indices.contains(where: { $0 != i && label.meets(boxes[$0]) }),
                      !taken.contains(where: label.meets) else { continue }
                taken.append(label)
                return side
            }
            return .hidden
        }
    }

    /// Where the pins are on the card: the region fitted whole into it, as MapKit does.
    public static func points(_ places: [(latitude: Double, longitude: Double)],
                              center: (latitude: Double, longitude: Double), latitudeSpan: Double, longitudeSpan: Double,
                              width: Double, height: Double) -> [CirclePoint] {
        let a = NightBriefMap.mercator(latitude: center.latitude + latitudeSpan / 2, longitude: center.longitude - longitudeSpan / 2)
        let b = NightBriefMap.mercator(latitude: center.latitude - latitudeSpan / 2, longitude: center.longitude + longitudeSpan / 2)
        guard b.x > a.x, b.y > a.y else { return places.map { _ in CirclePoint(x: width / 2, y: height / 2) } }
        let scale = min(width / (b.x - a.x), height / (b.y - a.y))
        return places.map { place in
            let p = NightBriefMap.mercator(latitude: place.latitude, longitude: place.longitude)
            return CirclePoint(x: width / 2 + (p.x - (a.x + b.x) / 2) * scale, y: height / 2 + (p.y - (a.y + b.y) / 2) * scale)
        }
    }
}
