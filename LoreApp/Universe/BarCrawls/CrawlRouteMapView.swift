import SwiftUI
import MapKit
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the route, drawn. On a phone it's Apple's map with
// the walk as a line and a numbered pin at each bar. Screenshots and tests draw the sketch instead
// (`CrawlRouteSketchView`, from LoreCore's `CrawlRouteSketch`), so they never wait for map tiles.
// docs/universe/bar-crawls.md, section 5.3.

struct CrawlRouteMapView: View {
    let stops: [CrawlStop]
    let legs: [CrawlLeg]
    var look: PlanLook = .midnight
    /// The sketch in place of the map.
    var sketch: Bool = CrawlRouteMapView.drawsSketch
    /// The room the pins keep clear: the buttons over the top, whatever covers the bottom.
    var margins = EdgeInsets()
    /// For VoiceOver: the whole route in one line.
    var spoken: String = ""
    /// While making a crawl: a tap on a bar's pin.
    var onStop: ((String) -> Void)?

    /// Under tests and the screenshot harness there's no map: the sketch is the same every time.
    static let drawsSketch: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || UserDefaults.standard.string(forKey: "LoreShotScreen") != nil

    @State private var position: MapCameraPosition = .automatic

    private struct Pin: Identifiable {
        let id: String
        let number: Int
        let name: String
        let coordinate: CLLocationCoordinate2D
    }

    private struct Line: Identifiable {
        let id: String
        let coordinates: [CLLocationCoordinate2D]
    }

    private var pins: [Pin] {
        stops.enumerated().compactMap { i, stop in
            stop.place.coordinate.map {
                Pin(id: stop.id, number: i + 1, name: stop.place.name,
                    coordinate: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))
            }
        }
    }

    /// The walk between each stop and the next: the way the map gave, or a straight line until it has.
    private var lines: [Line] {
        zip(stops, stops.dropFirst()).compactMap { a, b in
            let known = legs.first { $0.fromStopId == a.id && $0.toStopId == b.id }?.path ?? []
            let path = known.count > 1 ? known : [a.place.coordinate, b.place.coordinate].compactMap { $0 }
            guard path.count > 1 else { return nil }
            return Line(id: a.id + ">" + b.id, coordinates: path.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
        }
    }

    /// A map needs every stop to have a spot, and at least one stop.
    private var canMap: Bool { !stops.isEmpty && stops.allSatisfy { $0.place.coordinate != nil } }

    var body: some View {
        if sketch || !canMap {
            CrawlRouteSketchView(stops: stops, look: look, margins: margins, spoken: spoken, onStop: onStop)
        } else {
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                ForEach(lines) { line in
                    MapPolyline(coordinates: line.coordinates)
                        .stroke(CrawlPinView.line, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                ForEach(pins) { pin in
                    Annotation(pin.name, coordinate: pin.coordinate, anchor: .center) {
                        CrawlPinView(number: pin.number)
                            .onTapGesture { onStop?(pin.id) }
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            // The route is framed in the room that's left, so no pin sits under a button.
            .safeAreaPadding(margins)
            // The map follows the route as bars are added, taken off and moved.
            .onChange(of: stops.map(\.id)) { _, _ in position = .automatic }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityHidden(spoken.isEmpty)
        }
    }
}

/// The route with no map under it: the crawl's sky, the walk as a dotted line, a numbered pin at
/// each bar. The shape is the route's own (north is up), as `CrawlRouteSketch` lays it out.
struct CrawlRouteSketchView: View {
    let stops: [CrawlStop]
    var look: PlanLook = .midnight
    /// The room the pins keep clear. The sky still fills all of it.
    var margins = EdgeInsets()
    var spoken: String = ""
    var onStop: ((String) -> Void)?

    /// Where a pin's middle goes. With no margins it's the sketch's own place in the picture; a
    /// margin that asks for more than the sketch's own inset moves the whole route in from that edge.
    static func spot(_ p: CrawlRouteSketch.Point, in size: CGSize, margins: EdgeInsets = EdgeInsets()) -> CGPoint {
        let inset = CrawlRouteSketch.inset, room = 1 - 2 * inset, half = CrawlPinView.usualSize / 2
        let left = max(inset * size.width, margins.leading + half)
        let right = max(left, min((1 - inset) * size.width, size.width - margins.trailing - half))
        let top = max(inset * size.height, margins.top + half)
        let bottom = max(top, min((1 - inset) * size.height, size.height - margins.bottom - half))
        return CGPoint(x: left + (p.x - inset) / room * (right - left), y: top + (p.y - inset) / room * (bottom - top))
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let points = CrawlRouteSketch.points(for: stops)
            ZStack(alignment: .topLeading) {
                PlanBackdrop(look: look)
                Path { path in
                    for (i, p) in points.enumerated() {
                        let at = Self.spot(p, in: size, margins: margins)
                        if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
                    }
                }
                .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [1, 7]))
                ForEach(points, id: \.stopId) { p in
                    CrawlPinView(number: p.number)
                        .onTapGesture { onStop?(p.stopId) }
                        .position(Self.spot(p, in: size, margins: margins))
                }
            }
        }
        .clipped()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHidden(spoken.isEmpty)
    }
}

/// A bar's pin: its number on the route, the same number its row has in the list.
struct CrawlPinView: View {
    static let usualSize: CGFloat = 30

    let number: Int
    var size: CGFloat = CrawlPinView.usualSize

    static let cream = Color(red: 1, green: 0.91, blue: 0.82)
    static let ink = Color(red: 0x1A / 255, green: 0x16 / 255, blue: 0x14 / 255)
    /// The walk, on the map.
    static let line = Color(red: 0xF9 / 255, green: 0xA8 / 255, blue: 0xC9 / 255)

    var body: some View {
        Text("\(number)")
            // Drawn on a picture, where the pin sets the room: the row beside it is what grows with the text size.
            .font(WeekType.sans(size * 0.5, .bold))
            .monospacedDigit()
            .foregroundColor(Self.ink)
            .frame(width: size, height: size)
            .background(Circle().fill(Self.cream))
            .overlay(Circle().strokeBorder(Self.ink.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            .contentShape(Circle())
            .accessibilityHidden(true)
    }
}
