import SwiftUI
import MapKit
import UIKit
import LoreCore

// Explore's map (behind `LaunchFlags.exploreTab`): Apple's map in its dark, muted style with no
// points of interest, so the routes carry the screen. Routes are MKPolyline overlays drawn with a
// soft glow; your people's faces sit at their nights' first stops. The look takes the mockups'
// mood (sheet-fire-map.png) without the hand-drawn streets.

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

struct ExploreMapView: UIViewRepresentable {
    var friendRoutes: [ExploreRoute]
    var ownRoutes: [ExploreRoute]
    var picks: [ExploreRoute]
    /// v2: crowd routes (`hot_routes`) and lit squares (`heat_cells`). Empty until the server has them.
    var crowdRoutes: [ExploreRoute] = []
    var heat: [ExploreServerModules.HeatCell] = []
    /// Follows the app's appearance: Apple's dark map in dark mode, its light map in light mode.
    var dark: Bool = true
    var selectedId: String?
    /// How many of the selected route's stops are drawn (the stop-by-stop reveal).
    var revealCount: Int
    var camera: ExploreCameraRequest?
    var showsUserLocation: Bool
    /// How much of the map's bottom the sheet covers. Apple's Maps logo and its "Legal" link sit
    /// in the map's bottom margin, and Apple's terms require them to stay visible, so the margin
    /// is raised above the sheet.
    var bottomInset: CGFloat = 0
    var onSelect: (String?) -> Void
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
        map.register(ExploreFaceView.self, forAnnotationViewWithReuseIdentifier: ExploreFaceView.reuseId)
        map.register(ExploreStopView.self, forAnnotationViewWithReuseIdentifier: ExploreStopView.reuseId)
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

    // MARK: Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: ExploreMapView
        var lastCameraId: Int?
        private var signature = ""

        init(_ parent: ExploreMapView) { self.parent = parent }

        /// Rebuilds the overlays and pins when what's drawn changed.
        func apply(to map: MKMapView) {
            let p = parent
            let sig = [p.friendRoutes.map(\.id).joined(separator: ","), p.ownRoutes.map(\.id).joined(separator: ","),
                       p.picks.map(\.id).joined(separator: ","), p.crowdRoutes.map(\.id).joined(separator: ","),
                       p.heat.map { "\($0.coordinate.latitude),\($0.coordinate.longitude),\($0.strength)" }.joined(separator: ";"),
                       p.selectedId ?? "-", String(p.revealCount), p.dark ? "d" : "l"]
                .joined(separator: "|")
            guard sig != signature else { return }
            signature = sig
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) })

            let selected = p.selectedId
            let anySelected = selected != nil
            // Bottom to top: your faint nights, Picks, your people's nights, then the selected one.
            // Heat first, under everything: light pooling where people go.
            let glows = p.heat.map { cell -> ExploreHeatCircle in
                let c = ExploreHeatCircle(center: ExploreMapView.cl(cell.coordinate), radius: 420)
                c.strength = cell.strength
                return c
            }
            map.addOverlays(glows, level: .aboveRoads)
            var lines: [ExploreRouteLine] = []
            for r in p.ownRoutes where r.id != selected { lines += line(r, dim: anySelected) }
            for r in p.crowdRoutes where r.id != selected { lines += line(r, dim: anySelected) }
            for r in p.picks where r.id != selected { lines += line(r, dim: anySelected) }
            for r in p.friendRoutes where r.id != selected { lines += line(r, dim: anySelected) }
            let all = p.friendRoutes + p.ownRoutes + p.picks + p.crowdRoutes
            let chosen = all.first { $0.id == selected }
            if let chosen {
                lines += line(chosen, dim: false, selected: true, upTo: max(p.revealCount, 1))
            }
            map.addOverlays(lines, level: .aboveRoads)

            var pins: [MKAnnotation] = []
            // Pick stops: small gold numbered dots, always (they're the Pick's whole look).
            for r in p.picks where r.id != selected {
                for (i, s) in r.stops.enumerated() {
                    pins.append(ExploreStopPin(routeId: r.id, number: i + 1, kind: .pick, stop: s, dim: anySelected,
                                               dark: p.dark))
                }
            }
            // Faces at your people's first stops.
            for r in p.friendRoutes {
                guard let start = r.start else { continue }
                pins.append(ExploreFacePin(route: r, at: start, dim: anySelected && r.id != selected))
            }
            // The selected route's stops, numbered as they're drawn. A friend's first stop is
            // their face.
            if let chosen {
                let shown = chosen.stops.prefix(max(p.revealCount, 1))
                for (i, s) in shown.enumerated() where !(chosen.kind == .friend && i == 0) {
                    pins.append(ExploreStopPin(routeId: chosen.id, number: i + 1, kind: chosen.kind, stop: s, dim: false,
                                               dark: p.dark))
                }
            }
            map.addAnnotations(pins)
        }

        private func line(_ r: ExploreRoute, dim: Bool, selected: Bool = false, upTo: Int? = nil) -> [ExploreRouteLine] {
            var coords = r.stops.map { ExploreMapView.cl($0.coordinate) }
            if let upTo { coords = Array(coords.prefix(upTo)) }
            guard coords.count >= 2 else { return [] }
            let l = ExploreRouteLine(coordinates: coords, count: coords.count)
            l.routeId = r.id
            l.kind = r.kind
            l.isSelected = selected
            l.isDimmed = dim
            return [l]
        }

        // MARK: Drawing

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let heat = overlay as? ExploreHeatCircle {
                let r = ExploreHeatRenderer(overlay: heat)
                r.alpha = parent.selectedId == nil ? 1 : 0.5
                return r
            }
            guard let l = overlay as? ExploreRouteLine else { return MKOverlayRenderer(overlay: overlay) }
            let r = ExploreGlowRenderer(polyline: l)
            r.lineCap = .round
            r.lineJoin = .round
            let fade: CGFloat = l.isDimmed ? 0.3 : 1
            let dark = parent.dark
            switch l.kind {
            case .friend:
                let ink = l.isSelected ? ExploreInk.routeSelected(dark) : ExploreInk.route(dark)
                r.strokeColor = ink.withAlphaComponent(0.95 * fade)
                r.lineWidth = l.isSelected ? 4 : 3
                r.glowColor = ExploreInk.route(dark).withAlphaComponent((l.isSelected ? 0.55 : 0.35) * (dark ? 1 : 0.6) * fade)
                r.glowWidth = l.isSelected ? 14 : 9
                r.glowBlur = l.isSelected ? 14 : 9
            case .pick:
                r.strokeColor = ExploreInk.pick(dark).withAlphaComponent(0.95 * fade)
                r.lineWidth = l.isSelected ? 4.5 : 3.5
                r.lineDashPattern = [0.01, l.isSelected ? 9 : 8]
                r.glowColor = ExploreInk.pick(dark).withAlphaComponent((l.isSelected ? 0.35 : 0.18) * fade)
                r.glowWidth = l.isSelected ? 10 : 6
                r.glowBlur = 8
            case .crowd:
                r.strokeColor = ExploreInk.crowd(dark).withAlphaComponent(0.95 * fade)
                r.lineWidth = l.isSelected ? 4 : 3
                r.lineDashPattern = [0.01, 7]
                r.glowColor = ExploreInk.crowd(dark).withAlphaComponent((l.isSelected ? 0.4 : 0.2) * fade)
                r.glowWidth = l.isSelected ? 12 : 7
                r.glowBlur = 8
            case .mine:
                r.strokeColor = l.isSelected ? ExploreInk.routeSelected(dark)
                                             : ExploreInk.mine(dark).withAlphaComponent((dark ? 0.30 : 0.28) * fade)
                r.lineWidth = l.isSelected ? 3.5 : 2
                if l.isSelected {
                    r.glowColor = ExploreInk.mine(dark).withAlphaComponent(dark ? 0.3 : 0.12)
                    r.glowWidth = 10
                    r.glowBlur = 10
                }
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let face = annotation as? ExploreFacePin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreFaceView.reuseId, for: face)
                (v as? ExploreFaceView)?.configure(face)
                return v
            }
            if let stop = annotation as? ExploreStopPin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreStopView.reuseId, for: stop)
                (v as? ExploreStopView)?.configure(stop)
                return v
            }
            return nil
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            let id = (annotation as? ExploreFacePin)?.routeId ?? (annotation as? ExploreStopPin)?.routeId
            mapView.deselectAnnotation(annotation, animated: false)
            guard let id else { return }
            DispatchQueue.main.async { self.parent.onSelect(id) }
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

        // MARK: Tapping a line

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MKMapView, g.state == .ended else { return }
            let point = g.location(in: map)
            if map.hitTest(point, with: nil)?.ancestor(of: MKAnnotationView.self) != nil { return }
            var best: (id: String, distance: CGFloat)? = nil
            for case let l as ExploreRouteLine in map.overlays {
                let pts = (0..<l.pointCount).map { map.convert(l.points()[$0].coordinate, toPointTo: map) }
                for (a, b) in zip(pts, pts.dropFirst()) {
                    let d = Self.distance(from: point, toSegment: a, b)
                    if d < (best?.distance ?? 24) { best = (l.routeId, d) }
                }
            }
            let id = best?.id
            DispatchQueue.main.async { self.parent.onSelect(id) }
        }

        static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
            let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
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

/// A lit ~500 m square (`heat_cells`), drawn as a soft pool of light.
final class ExploreHeatCircle: MKCircle {
    var strength = 1
}

final class ExploreHeatRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let r = rect(for: overlay.boundingMapRect)
        let center = CGPoint(x: r.midX, y: r.midY)
        let strength = min(max((overlay as? ExploreHeatCircle)?.strength ?? 1, 1), 3)
        let a: CGFloat = [0.34, 0.48, 0.62][strength - 1]
        let colors = [ExploreInk.heat.withAlphaComponent(a).cgColor,
                      ExploreInk.heat.withAlphaComponent(a * 0.4).cgColor,
                      ExploreInk.heat.withAlphaComponent(0).cgColor] as CFArray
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

final class ExploreFacePin: NSObject, MKAnnotation {
    let routeId: String
    let coordinate: CLLocationCoordinate2D
    let ownerId: String
    let initial: String
    let avatarURL: String?
    let dim: Bool
    let label: String

    init(route: ExploreRoute, at start: ExploreCoordinate, dim: Bool) {
        routeId = route.id
        coordinate = ExploreMapView.cl(start)
        ownerId = route.ownerId ?? route.id
        let name = route.ownerShortName
        initial = String(name.first(where: { $0.isLetter || $0.isNumber }) ?? "?").uppercased()
        avatarURL = route.ownerAvatarURL
        self.dim = dim
        label = name.isEmpty ? route.title : "\(name)'s night: \(route.title)"
    }
}

final class ExploreStopPin: NSObject, MKAnnotation {
    let routeId: String
    let number: Int
    let kind: ExploreRouteKind
    let coordinate: CLLocationCoordinate2D
    let name: String
    let dim: Bool
    let dark: Bool

    init(routeId: String, number: Int, kind: ExploreRouteKind, stop: ExploreStop, dim: Bool, dark: Bool = true) {
        self.routeId = routeId
        self.number = number
        self.kind = kind
        coordinate = ExploreMapView.cl(stop.coordinate)
        name = stop.name
        self.dim = dim
        self.dark = dark
    }
}

/// A person's face at their night's first stop: a 40 pt photo (or initial) in a white ring.
final class ExploreFaceView: MKAnnotationView {
    static let reuseId = "explore.face"
    private let photo = UIImageView()
    private let initialLabel = UILabel()
    private var loadingURL: String?
    private static let cache = NSCache<NSString, UIImage>()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        let disc = UIView(frame: bounds)
        disc.layer.cornerRadius = 22
        disc.layer.borderWidth = 2.5
        disc.layer.borderColor = UIColor(white: 1, alpha: 0.95).cgColor
        disc.clipsToBounds = true
        disc.tag = 1
        addSubview(disc)
        initialLabel.frame = disc.bounds
        initialLabel.textAlignment = .center
        initialLabel.textColor = .white
        initialLabel.font = UIFont(descriptor: UIFont.systemFont(ofSize: 17, weight: .semibold).fontDescriptor
            .withDesign(.serif) ?? UIFont.systemFont(ofSize: 17).fontDescriptor, size: 17)
        disc.addSubview(initialLabel)
        photo.frame = disc.bounds
        photo.contentMode = .scaleAspectFill
        disc.addSubview(photo)
        collisionMode = .circle
        displayPriority = .required
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreFacePin) {
        annotation = pin
        viewWithTag(1)?.backgroundColor = ExploreInk.face(for: pin.ownerId)
        initialLabel.text = pin.initial
        alpha = pin.dim ? 0.45 : 1
        accessibilityLabel = pin.label
        photo.image = nil
        loadingURL = pin.avatarURL
        guard let s = pin.avatarURL, let url = URL(string: s) else { return }
        if let hit = Self.cache.object(forKey: s as NSString) { photo.image = hit; return }
        Task { [weak self] in
            guard let loaded = try? await URLSession.shared.data(from: url), let image = UIImage(data: loaded.0) else { return }
            Self.cache.setObject(image, forKey: s as NSString)
            await MainActor.run {
                guard let self, self.loadingURL == s else { return }
                self.photo.image = image
            }
        }
    }
}

/// A numbered stop: rose on your people's nights, gold on Picks, white on your own.
final class ExploreStopView: MKAnnotationView {
    static let reuseId = "explore.stop"
    private let label = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 24, height: 24)
        layer.cornerRadius = 12
        layer.borderWidth = 1.5
        layer.borderColor = UIColor(white: 0.07, alpha: 0.9).cgColor
        label.frame = bounds
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 12, weight: .bold)
        label.textColor = ExploreInk.ink
        addSubview(label)
        collisionMode = .circle
        displayPriority = .defaultHigh
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreStopPin) {
        annotation = pin
        label.text = String(pin.number)
        switch pin.kind {
        case .friend: backgroundColor = ExploreInk.route(pin.dark)
        case .pick: backgroundColor = ExploreInk.pick(pin.dark)
        case .mine: backgroundColor = pin.dark ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.25, alpha: 1)
        case .crowd: backgroundColor = ExploreInk.crowd(pin.dark)
        }
        // Dark ink on the night map's light dots; white on the light map's deeper ones.
        label.textColor = pin.dark ? ExploreInk.ink : .white
        layer.borderColor = (pin.dark ? UIColor(white: 0.07, alpha: 0.9) : UIColor.white).cgColor
        let small = pin.kind == .pick
        transform = small ? CGAffineTransform(scaleX: 0.85, y: 0.85) : .identity
        alpha = pin.dim ? 0.35 : 1
        accessibilityLabel = "Stop \(pin.number): \(pin.name)"
    }
}
