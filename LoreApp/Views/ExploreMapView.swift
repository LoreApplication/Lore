import SwiftUI
import MapKit
import UIKit
import LoreCore

// Explore's map (behind `LaunchFlags.exploreTab`): Apple's map in its muted style with no points
// of interest. Two modes (Explore v3, Noah Dec 18):
// - City: soft glowing areas where nights are for the window (`ExploreHighlights`), with a few
//   gently pulsing lights at the liveliest. No routes and no per-night pins.
// - Focus (a neighbourhood or a night open): the open night's route as a glowing MKPolyline with
//   numbered stops, and the area's other places as small round badges, one glyph and colour per
//   place type (`ExploreInk.place`).

/// Moves the camera once per new `id`.
struct ExploreCameraRequest: Equatable {
    let id: Int
    let region: ExploreRegion
    var animated: Bool = true
}

/// The map's palette: the mockups' night inks in dark mode, deeper ones on the light map.
enum ExploreInk {
    private static func hex(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    static func route(_ dark: Bool) -> UIColor { hex(dark ? 0xFF8FA3 : 0xC23B56) }
    static func routeSelected(_ dark: Bool) -> UIColor { hex(dark ? 0xFFD1DA : 0x8E1F3A) }
    static func pick(_ dark: Bool) -> UIColor { hex(dark ? 0xF3C969 : 0xB8862A) }
    static func crowd(_ dark: Bool) -> UIColor { hex(dark ? 0xFFB86B : 0xC9741F) }
    static func mine(_ dark: Bool) -> UIColor { dark ? .white : .black }
    static let heat = UIColor(red: 1.0, green: 0.478, blue: 0.349, alpha: 1)         // #FF7A59
    static let ink = UIColor(red: 0.102, green: 0.086, blue: 0.078, alpha: 1)        // #1A1614
    /// Label text on the sheet, 4.5:1 or better on its background in both modes.
    static func pickText(_ dark: Bool) -> UIColor { hex(dark ? 0xF3C969 : 0x7A5A12) }
    static func crowdText(_ dark: Bool) -> UIColor { hex(dark ? 0xFFB86B : 0x8A4A10) }

    /// A place type's colour: badges on the map, glyphs on cards and numbered stops.
    static func place(_ kind: LoreCore.Category, _ dark: Bool) -> UIColor {
        switch kind {
        case .dinner: return hex(dark ? 0xF2A65A : 0xB3581C)
        case .drinks: return hex(dark ? 0xFF8FA3 : 0xB8325F)
        case .club: return hex(dark ? 0xB49BFF : 0x5B3FC4)
        case .activity: return hex(dark ? 0x5CC8C2 : 0x1C7A75)
        case .coffee: return hex(dark ? 0xD9B38C : 0x7A5530)
        case .other: return hex(dark ? 0xB8B0A8 : 0x5E5852)
        }
    }

    /// A place type's SF Symbol, the same on map badges, numbered stops and cards.
    static func glyph(_ kind: LoreCore.Category) -> String {
        kind == .other ? "mappin" : kind.icon
    }

    /// The glow and the lights.
    static func glow(_ dark: Bool) -> UIColor { dark ? heat : hex(0xE2553A) }

    /// A person's fallback face color, from their id, so it stays the same everywhere.
    static func face(for id: String) -> UIColor {
        let palette: [UInt32] = [0x7A5A2E, 0x5B4A7A, 0x8A4F6B, 0x4F6B8A, 0x6B6B2E, 0x5A7A3E, 0x2E5A7A, 0x8A5A3E]
        let hex = palette[Int(ExplorePicksHash.value(id) % UInt32(palette.count))]
        return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// FNV-1a, stable across launches (Swift's `hashValue` isn't).
enum ExplorePicksHash {
    static func value(_ s: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for b in s.lowercased().utf8 { h ^= UInt32(b); h = h &* 16_777_619 }
        return h
    }
}

/// What the map shows around an open neighbourhood or night.
struct ExploreMapFocus: Equatable {
    /// The open highlight's area, if the focus came from one.
    var areaId: String?
    /// The middle of the focused area, and how far it reaches: a tap farther out goes back to
    /// the city.
    var center: ExploreCoordinate
    var radiusMeters: Double
    /// The area's places from its nights, one badge each.
    var venues: [ExploreVenue]
}

/// A place on the focused map, and the night it opens.
struct ExploreVenue: Equatable {
    let stop: ExploreStop
    let routeId: String
}

struct ExploreMapView: UIViewRepresentable {
    /// Every night Explore knows about, so the open one can be drawn.
    var routes: [ExploreRoute]
    /// City mode's glowing areas, liveliest first.
    var highlights: [ExploreHighlight] = []
    /// Set while a neighbourhood or a night is open: the map's focus mode.
    var focus: ExploreMapFocus?
    /// Follows the app's appearance: Apple's dark map in dark mode, its light map in light mode.
    var dark: Bool = true
    var selectedId: String?
    /// How many of the selected route's stops are drawn (the stop-by-stop reveal).
    var revealCount: Int
    var camera: ExploreCameraRequest?
    var showsUserLocation: Bool
    /// The pulsing lights: off at the accessibility text sizes (decoration gives way to reading).
    var showsLights: Bool = true
    /// Off with Reduce Motion: the lights stay still.
    var animatesLights: Bool = true
    /// How much of the map's bottom the sheet covers. Apple's Maps logo and its "Legal" link sit
    /// in the map's bottom margin, and Apple's terms require them to stay visible, so the margin
    /// is raised above the sheet.
    var bottomInset: CGFloat = 0
    /// A night's place was tapped (its route id).
    var onSelect: (String?) -> Void
    /// A glow or its light was tapped (the highlight's id).
    var onHighlight: (String) -> Void = { _ in }
    /// In focus mode, a tap outside the focused area: back to the city.
    var onTapOutside: () -> Void = {}
    var onCenterChange: (ExploreCoordinate) -> Void = { _ in }
    /// Each fix of the blue dot (yours only, never anyone else's), so Explore can open on you.
    var onUserLocation: (ExploreCoordinate) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.overrideUserInterfaceStyle = dark ? .dark : .light
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        config.showsTraffic = false
        map.preferredConfiguration = config
        map.showsCompass = false
        map.showsScale = false
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.delegate = context.coordinator
        map.register(ExploreStopView.self, forAnnotationViewWithReuseIdentifier: ExploreStopView.reuseId)
        map.register(ExploreVenueView.self, forAnnotationViewWithReuseIdentifier: ExploreVenueView.reuseId)
        map.register(ExploreLightView.self, forAnnotationViewWithReuseIdentifier: ExploreLightView.reuseId)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        let start = camera?.region ?? .newYork
        map.setRegion(Self.mkRegion(start), animated: false)
        context.coordinator.lastCameraId = camera?.id
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        map.overrideUserInterfaceStyle = dark ? .dark : .light
        map.showsUserLocation = showsUserLocation
        if map.layoutMargins.bottom != bottomInset {
            map.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: bottomInset, right: 8)
        }
        if let camera, camera.id != c.lastCameraId {
            c.lastCameraId = camera.id
            map.setRegion(Self.mkRegion(camera.region), animated: camera.animated)
        }
        c.apply(to: map)
    }

    static func mkRegion(_ r: ExploreRegion) -> MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: r.center.latitude, longitude: r.center.longitude),
                           span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta))
    }

    static func cl(_ c: ExploreCoordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
    }

    /// The glows' opacity: full in the city; in focus only the open area's, faintly.
    static func glowAlpha(highlight id: String, focus: ExploreMapFocus?) -> CGFloat? {
        guard let focus else { return 1 }
        return focus.areaId == id ? 0.35 : nil
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: ExploreMapView
        var lastCameraId: Int?
        private var glowSignature = ""
        private var focusSignature = ""
        /// The glows on the map now, and the ones fading out.
        private var glows: [ExploreHeatCircle] = []
        private var fadingOut: [ExploreHeatCircle] = []
        private var fadeTask: Task<Void, Never>?

        init(_ parent: ExploreMapView) { self.parent = parent }

        func apply(to map: MKMapView) {
            applyGlows(to: map)
            applyFocus(to: map)
        }

        // MARK: City: glows and lights

        /// Cross-fades the glows when the window (or the focus) changes, and puts the lights on
        /// the liveliest areas.
        private func applyGlows(to map: MKMapView) {
            let p = parent
            let shown = p.highlights.compactMap { h -> (ExploreHighlight, CGFloat)? in
                ExploreMapView.glowAlpha(highlight: h.id, focus: p.focus).map { (h, $0) }
            }
            let sig = shown.map { h, a in "\(h.id)@\(h.center.latitude),\(h.center.longitude)/\(h.level)/\(Int(h.radiusMeters))/\(a)" }
                .joined(separator: ";") + "|\(p.dark)|\(p.showsLights)|\(p.animatesLights)|\(p.focus == nil)"
            guard sig != glowSignature else { return }
            glowSignature = sig

            let fresh = shown.map { h, alpha -> ExploreHeatCircle in
                let c = ExploreHeatCircle(center: ExploreMapView.cl(h.center), radius: h.radiusMeters)
                c.strength = h.level
                c.targetAlpha = alpha
                c.alpha = 0
                return c
            }
            let old = glows
            glows = fresh
            map.addOverlays(fresh, level: .aboveRoads)
            crossFade(in: fresh, out: old, on: map)

            // Lights: the lit areas, in the city only.
            map.removeAnnotations(map.annotations.filter { $0 is ExploreLightPin })
            guard p.focus == nil, p.showsLights else { return }
            let lit = p.highlights.filter(\.isLit)
            let delays = ExploreHighlights.lightDelays(count: lit.count)
            map.addAnnotations(zip(lit, delays).map { h, d in
                ExploreLightPin(highlight: h, delay: d, animates: p.animatesLights, dark: p.dark)
            })
        }

        /// 0.45 s, in steps: new glows up to their opacity, old ones down and then off the map.
        /// A new change mid-fade drops the glows still fading out and fades from where it is.
        private func crossFade(in fresh: [ExploreHeatCircle], out old: [ExploreHeatCircle], on map: MKMapView) {
            fadeTask?.cancel()
            map.removeOverlays(fadingOut)
            fadingOut = old
            let fromAlpha = old.map(\.alpha)
            let start = Date()
            let duration = 0.45
            fadeTask = Task { @MainActor [weak self, weak map] in
                while !Task.isCancelled {
                    guard let self, let map else { return }
                    let t = CGFloat(min(1, Date().timeIntervalSince(start) / duration))
                    for c in fresh {
                        c.alpha = c.targetAlpha * t
                        (map.renderer(for: c) as? ExploreHeatRenderer)?.update(alpha: c.alpha)
                    }
                    for (c, a) in zip(old, fromAlpha) {
                        c.alpha = a * (1 - t)
                        (map.renderer(for: c) as? ExploreHeatRenderer)?.update(alpha: c.alpha)
                    }
                    if t >= 1 {
                        map.removeOverlays(self.fadingOut)
                        self.fadingOut = []
                        return
                    }
                    try? await Task.sleep(nanoseconds: 33_000_000)
                }
            }
        }

        // MARK: Focus: the open night and the area's places

        private func applyFocus(to map: MKMapView) {
            let p = parent
            let chosen = p.routes.first { $0.id == p.selectedId }
            let venues = p.focus?.venues ?? []
            let sig = [chosen?.id ?? "-", String(p.revealCount), p.dark ? "d" : "l",
                       venues.map { "\($0.routeId):\($0.stop.name)" }.joined(separator: ",")].joined(separator: "|")
            guard sig != focusSignature else { return }
            focusSignature = sig
            map.removeOverlays(map.overlays.filter { $0 is ExploreRouteLine })
            map.removeAnnotations(map.annotations.filter { $0 is ExploreStopPin || $0 is ExploreVenuePin })

            var pins: [MKAnnotation] = []
            var drawn: [ExploreCoordinate] = []
            if let chosen {
                let upTo = max(p.revealCount, 1)
                let coords = chosen.stops.prefix(upTo).map { ExploreMapView.cl($0.coordinate) }
                if coords.count >= 2 {
                    let l = ExploreRouteLine(coordinates: Array(coords), count: coords.count)
                    l.routeId = chosen.id
                    l.kind = chosen.kind
                    l.isSelected = true
                    map.addOverlay(l, level: .aboveRoads)
                }
                for (i, s) in chosen.stops.prefix(upTo).enumerated() {
                    pins.append(ExploreStopPin(routeId: chosen.id, number: i + 1, kind: chosen.kind, stop: s,
                                               dim: false, dark: p.dark))
                }
                drawn = chosen.stops.map(\.coordinate)
            }
            // The area's other places: one badge each, never on top of a numbered stop.
            for v in venues where !drawn.contains(where: { $0.distance(to: v.stop.coordinate) < ExploreRouteBuilder.samePlaceMeters }) {
                pins.append(ExploreVenuePin(venue: v, dim: chosen != nil, dark: p.dark))
            }
            map.addAnnotations(pins)
        }

        // MARK: Drawing

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let heat = overlay as? ExploreHeatCircle {
                let r = ExploreHeatRenderer(overlay: heat)
                r.dark = parent.dark
                r.alpha = heat.alpha
                return r
            }
            guard let l = overlay as? ExploreRouteLine else { return MKOverlayRenderer(overlay: overlay) }
            let r = ExploreGlowRenderer(polyline: l)
            r.lineCap = .round
            r.lineJoin = .round
            let dark = parent.dark
            switch l.kind {
            case .friend, .mine:
                r.strokeColor = ExploreInk.routeSelected(dark).withAlphaComponent(0.95)
                r.lineWidth = 4
                r.glowColor = ExploreInk.route(dark).withAlphaComponent(0.55 * (dark ? 1 : 0.6))
                r.glowWidth = 14
                r.glowBlur = 14
            case .pick:
                r.strokeColor = ExploreInk.pick(dark).withAlphaComponent(0.95)
                r.lineWidth = 4.5
                r.lineDashPattern = [0.01, 9]
                r.glowColor = ExploreInk.pick(dark).withAlphaComponent(0.35)
                r.glowWidth = 10
                r.glowBlur = 8
            case .crowd:
                r.strokeColor = ExploreInk.crowd(dark).withAlphaComponent(0.95)
                r.lineWidth = 4
                r.lineDashPattern = [0.01, 7]
                r.glowColor = ExploreInk.crowd(dark).withAlphaComponent(0.4)
                r.glowWidth = 12
                r.glowBlur = 8
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let stop = annotation as? ExploreStopPin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreStopView.reuseId, for: stop)
                (v as? ExploreStopView)?.configure(stop)
                return v
            }
            if let venue = annotation as? ExploreVenuePin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreVenueView.reuseId, for: venue)
                (v as? ExploreVenueView)?.configure(venue)
                return v
            }
            if let light = annotation as? ExploreLightPin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreLightView.reuseId, for: light)
                (v as? ExploreLightView)?.configure(light)
                return v
            }
            return nil
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            if let light = annotation as? ExploreLightPin {
                let id = light.highlightId
                DispatchQueue.main.async { self.parent.onHighlight(id) }
            } else if let venue = annotation as? ExploreVenuePin {
                let id = venue.routeId
                DispatchQueue.main.async { self.parent.onSelect(id) }
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard let loc = userLocation.location else { return }
            let c = ExploreCoordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
            guard c.isValid else { return }
            DispatchQueue.main.async { self.parent.onUserLocation(c) }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let c = mapView.region.center
            let center = ExploreCoordinate(latitude: c.latitude, longitude: c.longitude)
            DispatchQueue.main.async { self.parent.onCenterChange(center) }
        }

        // MARK: Tapping

        /// City: a tap on a glow opens its area. Focus: a tap outside the area goes back to the
        /// city. Taps on pins go to `didSelect`.
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MKMapView, g.state == .ended else { return }
            let point = g.location(in: map)
            if map.hitTest(point, with: nil)?.ancestor(of: MKAnnotationView.self) != nil { return }
            let cl = map.convert(point, toCoordinateFrom: map)
            let c = ExploreCoordinate(latitude: cl.latitude, longitude: cl.longitude)
            // About a fingertip (22 pt) in meters at this zoom.
            let metersPerPoint = map.region.span.latitudeDelta * 111_000 / Double(max(map.bounds.height, 1))
            let p = parent
            if let focus = p.focus {
                if c.distance(to: focus.center) > focus.radiusMeters + 22 * metersPerPoint {
                    DispatchQueue.main.async { self.parent.onTapOutside() }
                }
                return
            }
            if let hit = ExploreHighlights.hit(c, in: p.highlights, slackMeters: 22 * metersPerPoint) {
                let id = hit.id
                DispatchQueue.main.async { self.parent.onHighlight(id) }
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

private extension UIView {
    /// This view or the nearest superview of type `T`.
    func ancestor<T: UIView>(of type: T.Type) -> T? {
        var v: UIView? = self
        while let current = v {
            if let match = current as? T { return match }
            v = current.superview
        }
        return nil
    }
}

// MARK: - Overlays and pins

/// A glowing area (`ExploreHighlight`, or a server `heat_cells` square): a soft pool of light.
final class ExploreHeatCircle: MKCircle {
    var strength = 1
    /// The opacity it fades to, and the one it has now (the cross-fade steps it).
    var targetAlpha: CGFloat = 1
    var alpha: CGFloat = 1
}

final class ExploreHeatRenderer: MKOverlayRenderer {
    var dark = true

    func update(alpha: CGFloat) {
        self.alpha = alpha
        setNeedsDisplay()
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let r = rect(for: overlay.boundingMapRect)
        let center = CGPoint(x: r.midX, y: r.midY)
        let strength = min(max((overlay as? ExploreHeatCircle)?.strength ?? 1, 1), 3)
        let a: CGFloat = [0.30, 0.44, 0.58][strength - 1] * (dark ? 1 : 0.8)
        let ink = ExploreInk.glow(dark)
        let colors = [ink.withAlphaComponent(a).cgColor,
                      ink.withAlphaComponent(a * 0.4).cgColor,
                      ink.withAlphaComponent(0).cgColor] as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                 locations: [0, 0.55, 1]) else { return }
        context.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center,
                                   endRadius: r.width / 2, options: [])
    }
}

final class ExploreRouteLine: MKPolyline {
    var routeId = ""
    var kind: ExploreRouteKind = .friend
    var isSelected = false
    var isDimmed = false
}

/// A polyline with a soft glow under it: a wide, blurred stroke in the glow color, then the line.
final class ExploreGlowRenderer: MKPolylineRenderer {
    var glowColor: UIColor = .clear
    /// Points on screen.
    var glowWidth: CGFloat = 0
    var glowBlur: CGFloat = 0

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        if glowWidth > 0 {
            if path == nil { createPath() }
            if let path {
                context.saveGState()
                context.addPath(path)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.setLineWidth(glowWidth / zoomScale)
                context.setStrokeColor(glowColor.cgColor)
                context.setShadow(offset: .zero, blur: glowBlur, color: glowColor.cgColor)
                context.strokePath()
                context.restoreGState()
            }
        }
        super.draw(mapRect, zoomScale: zoomScale, in: context)
    }
}

final class ExploreStopPin: NSObject, MKAnnotation {
    let routeId: String
    let number: Int
    let kind: ExploreRouteKind
    let place: LoreCore.Category
    let coordinate: CLLocationCoordinate2D
    let name: String
    let dim: Bool
    let dark: Bool

    init(routeId: String, number: Int, kind: ExploreRouteKind, stop: ExploreStop, dim: Bool, dark: Bool = true) {
        self.routeId = routeId
        self.number = number
        self.kind = kind
        place = stop.placeKind
        coordinate = ExploreMapView.cl(stop.coordinate)
        name = stop.name
        self.dim = dim
        self.dark = dark
    }
}

/// A numbered stop on the open night: rose on nights people posted, gold on Picks, amber on
/// crowd routes, with the place type's glyph in a small badge at its corner.
final class ExploreStopView: MKAnnotationView {
    static let reuseId = "explore.stop"
    private let disc = UIView()
    private let label = UILabel()
    private let badge = UIView()
    private let glyph = UIImageView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // 44 pt to tap; the disc is 28.
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        disc.frame = CGRect(x: 8, y: 8, width: 28, height: 28)
        disc.layer.cornerRadius = 14
        disc.layer.borderWidth = 1.5
        disc.layer.shadowColor = UIColor.black.cgColor
        disc.layer.shadowOpacity = 0.35
        disc.layer.shadowRadius = 4
        disc.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(disc)
        label.frame = disc.bounds
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 13, weight: .bold)
        disc.addSubview(label)
        badge.frame = CGRect(x: 26, y: 2, width: 16, height: 16)
        badge.layer.cornerRadius = 8
        badge.layer.borderWidth = 1
        addSubview(badge)
        glyph.frame = badge.bounds.insetBy(dx: 3, dy: 3)
        glyph.contentMode = .scaleAspectFit
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 8, weight: .bold)
        badge.addSubview(glyph)
        collisionMode = .circle
        displayPriority = .required
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreStopPin) {
        annotation = pin
        label.text = String(pin.number)
        let fill: UIColor
        switch pin.kind {
        case .friend: fill = ExploreInk.route(pin.dark)
        case .pick: fill = ExploreInk.pick(pin.dark)
        case .mine: fill = pin.dark ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.25, alpha: 1)
        case .crowd: fill = ExploreInk.crowd(pin.dark)
        }
        disc.backgroundColor = fill
        // Dark ink on the night map's light dots; white on the light map's deeper ones.
        label.textColor = pin.dark ? ExploreInk.ink : .white
        disc.layer.borderColor = (pin.dark ? UIColor(white: 0.07, alpha: 0.9) : UIColor.white).cgColor
        badge.backgroundColor = ExploreInk.place(pin.place, pin.dark)
        badge.layer.borderColor = (pin.dark ? UIColor(white: 0.07, alpha: 0.9) : UIColor.white).cgColor
        glyph.image = UIImage(systemName: ExploreInk.glyph(pin.place))
        glyph.tintColor = pin.dark ? ExploreInk.ink : .white
        alpha = pin.dim ? 0.35 : 1
        zPriority = .max
        accessibilityLabel = "Stop \(pin.number): \(pin.name), \(pin.place.label)"
    }
}

/// One of the focused area's places, from its nights: tapping it opens that night.
final class ExploreVenuePin: NSObject, MKAnnotation {
    let routeId: String
    let place: LoreCore.Category
    let coordinate: CLLocationCoordinate2D
    let name: String
    let dim: Bool
    let dark: Bool

    init(venue: ExploreVenue, dim: Bool, dark: Bool) {
        routeId = venue.routeId
        place = venue.stop.placeKind
        coordinate = ExploreMapView.cl(venue.stop.coordinate)
        name = venue.stop.name
        self.dim = dim
        self.dark = dark
    }
}

/// A small round badge with the place type's glyph, in its colour. 44 pt to tap, 26 pt drawn.
final class ExploreVenueView: MKAnnotationView {
    static let reuseId = "explore.venue"
    private let disc = UIView()
    private let glyph = UIImageView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        disc.frame = CGRect(x: 9, y: 9, width: 26, height: 26)
        disc.layer.cornerRadius = 13
        disc.layer.borderWidth = 1.5
        disc.layer.shadowColor = UIColor.black.cgColor
        disc.layer.shadowOpacity = 0.3
        disc.layer.shadowRadius = 3
        disc.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(disc)
        glyph.frame = disc.bounds.insetBy(dx: 6, dy: 6)
        glyph.contentMode = .scaleAspectFit
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        disc.addSubview(glyph)
        collisionMode = .circle
        displayPriority = .defaultHigh
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreVenuePin) {
        annotation = pin
        disc.backgroundColor = ExploreInk.place(pin.place, pin.dark)
        disc.layer.borderColor = (pin.dark ? UIColor(white: 0.07, alpha: 0.9) : UIColor.white).cgColor
        glyph.image = UIImage(systemName: ExploreInk.glyph(pin.place))
        glyph.tintColor = pin.dark ? ExploreInk.ink : .white
        alpha = pin.dim ? 0.6 : 1
        accessibilityLabel = "\(pin.name), \(pin.place.label)"
        accessibilityHint = "Opens a night that went there"
    }
}

/// A light at one of the liveliest areas: a warm dot with a ring that swells and fades, its
/// start staggered so the lights twinkle. Still with Reduce Motion.
final class ExploreLightPin: NSObject, MKAnnotation {
    let highlightId: String
    let coordinate: CLLocationCoordinate2D
    let label: String
    let delay: Double
    let animates: Bool
    let dark: Bool

    init(highlight: ExploreHighlight, delay: Double, animates: Bool, dark: Bool) {
        highlightId = highlight.id
        coordinate = ExploreMapView.cl(highlight.center)
        label = highlight.accessibilityLabel
        self.delay = delay
        self.animates = animates
        self.dark = dark
    }
}

final class ExploreLightView: MKAnnotationView {
    static let reuseId = "explore.light"
    static let period = 2.4
    private let ring = CALayer()
    private let halo = CALayer()
    private let dot = CALayer()
    private var pin: ExploreLightPin?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        let mid = CGPoint(x: 22, y: 22)
        for (l, size) in [(ring, 40.0), (halo, 22.0), (dot, 8.0)] {
            l.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            l.position = mid
            l.cornerRadius = size / 2
            layer.addSublayer(l)
        }
        ring.borderWidth = 1.5
        ring.opacity = 0
        dot.shadowOpacity = 1
        dot.shadowRadius = 6
        dot.shadowOffset = .zero
        collisionMode = .circle
        displayPriority = .required
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreLightPin) {
        annotation = pin
        self.pin = pin
        let ink = ExploreInk.glow(pin.dark)
        dot.backgroundColor = (pin.dark ? UIColor(red: 1, green: 0.93, blue: 0.80, alpha: 1) : ink).cgColor
        dot.shadowColor = ink.cgColor
        halo.backgroundColor = ink.withAlphaComponent(pin.dark ? 0.35 : 0.25).cgColor
        ring.borderColor = ink.withAlphaComponent(0.8).cgColor
        accessibilityLabel = pin.label
        startPulse()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Fades in with the glows' cross-fade; the pulse restarts after the app comes back.
        if window != nil {
            alpha = 0
            UIView.animate(withDuration: 0.45) { self.alpha = 1 }
            startPulse()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        ring.removeAllAnimations()
        halo.removeAllAnimations()
    }

    private func startPulse() {
        ring.removeAllAnimations()
        halo.removeAllAnimations()
        guard let pin, pin.animates else {
            ring.opacity = 0
            return
        }
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.25
        grow.toValue = 1.9
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0.9, 0]
        fade.keyTimes = [0, 0.15, 1]
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = Self.period
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.beginTime = CACurrentMediaTime() + pin.delay
        group.isRemovedOnCompletion = false
        ring.add(group, forKey: "pulse")

        // The halo breathes gently between rings.
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.9
        breathe.toValue = 1.15
        breathe.duration = Self.period / 2
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.beginTime = CACurrentMediaTime() + pin.delay
        breathe.isRemovedOnCompletion = false
        halo.add(breathe, forKey: "breathe")
    }
}
