import SwiftUI
import MapKit
import UIKit
import LoreCore

// Explore's map (behind `LaunchFlags.exploreTab`): Apple's map in its muted style with no points
// of interest. Two modes (Explore v3, Noah Dec 18):
// - City: soft glowing areas where nights are (`ExploreHighlights`), with a few
//   gently pulsing lights where you go most. No routes and no per-night pins.
// - Focus (a neighbourhood or a night open): the open night's route as a glowing MKPolyline with
//   numbered stops, and the area's other places as small round badges, one glyph and colour per
//   place type (`ExploreInk.place`).

/// Moves the camera once per new `id`. Every move takes the same time, in or out (`ExploreFlight`).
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

    /// A place type's colour on badges, numbered stops and cards: the recommendation shelves'
    /// tints (RecommendationPlaces.swift), so a type looks the same everywhere.
    static func place(_ type: ExplorePlaceType) -> UIColor {
        switch type {
        case .cocktailBar: return .systemPink
        case .wineBar: return .systemPurple
        case .pub: return .systemOrange
        case .dive: return .systemBrown
        case .club: return .systemIndigo
        case .rooftop: return .systemTeal
        case .restaurant: return .systemRed
        case .lateNight: return .systemBlue
        case .coffee: return .systemYellow
        case .activity: return .systemMint
        case .other: return .systemGray
        }
    }

    /// The glyph on a type's colour: white, or dark ink on the light yellows and mints.
    static func placeGlyph(_ type: ExplorePlaceType) -> UIColor {
        type == .coffee || type == .activity ? ink : .white
    }

    /// The glow and the lights.
    static func glow(_ dark: Bool) -> UIColor { dark ? heat : hex(0xE2553A) }

    /// A person's fallback face color, from their id: the same one as on Profile and everywhere else.
    static func face(for id: String) -> UIColor { personFaceUIColor(id) }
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
    /// City mode's glowing areas (`ExploreGlow`).
    var highlights: [ExploreHighlight] = []
    /// Set while a neighbourhood or a night is open: the map's focus mode.
    var focus: ExploreMapFocus?
    /// City mode: your people's faces at up to 4 areas (`ExploreFaceSpot`).
    var faces: [ExploreFaceSpot] = []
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
    /// The areas' names: off while the sheet leaves too little map for them (`ExploreView.showsPins`).
    var showsLabels: Bool = true
    /// What the status bar and the search bar cover at the top, so what the camera frames sits
    /// below them and never behind them.
    var topInset: CGFloat = 0
    /// How much of the map's bottom the sheet covers. Apple's Maps logo and its "Legal" link sit
    /// in the map's bottom margin, and Apple's terms require them to stay visible, so the margin
    /// is raised above the sheet.
    var bottomInset: CGFloat = 0
    /// The week's rhythm (`LaunchFlags.weekRhythm`): your saved places as small dots, every day.
    var savedDots: [SavedPlaceDot] = []
    /// A night's place was tapped (its route id).
    var onSelect: (String?) -> Void
    /// A glow, its light or its name was tapped (the highlight's id).
    var onHighlight: (String) -> Void = { _ in }
    /// A face was tapped: its area and its night.
    var onFace: (_ highlightId: String, _ routeId: String) -> Void = { _, _ in }
    /// In focus mode, a tap outside the focused area: back to the city.
    var onTapOutside: () -> Void = {}
    /// The person dragged, pinched or double-tapped the map.
    var onMovedByHand: () -> Void = {}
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
        // `topInset` already counts the status bar, so the margins are exactly what's set below.
        map.insetsLayoutMarginsFromSafeArea = false
        map.delegate = context.coordinator
        map.register(ExploreStopView.self, forAnnotationViewWithReuseIdentifier: ExploreStopView.reuseId)
        map.register(ExploreVenueView.self, forAnnotationViewWithReuseIdentifier: ExploreVenueView.reuseId)
        map.register(ExploreLightView.self, forAnnotationViewWithReuseIdentifier: ExploreLightView.reuseId)
        map.register(ExploreHoodLabelView.self, forAnnotationViewWithReuseIdentifier: ExploreHoodLabelView.reuseId)
        map.register(ExploreFaceView.self, forAnnotationViewWithReuseIdentifier: ExploreFaceView.reuseId)
        map.register(ExploreSavedDotView.self, forAnnotationViewWithReuseIdentifier: ExploreSavedDotView.reuseId)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        // These only listen (the map does the moving): a double-tap zooms and never counts as a
        // tap, and a map moved by hand is left where it is.
        let zoom = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.movedByHand(_:)))
        zoom.numberOfTapsRequired = 2
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.movedByHand(_:)))
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.movedByHand(_:)))
        for listener in [zoom, pan, pinch] as [UIGestureRecognizer] {
            listener.delegate = context.coordinator
            listener.cancelsTouchesInView = false
            map.addGestureRecognizer(listener)
        }
        tap.require(toFail: zoom)
        let start = camera?.region ?? .newYork
        map.setRegion(Self.mkRegion(start), animated: false)
        context.coordinator.lastCameraId = camera?.id
        return map
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) { coordinator.land() }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        map.overrideUserInterfaceStyle = dark ? .dark : .light
        map.showsUserLocation = showsUserLocation
        let insets = [topInset, bottomInset]
        let insetsChanged = c.lastInsets != insets
        if insetsChanged {
            c.lastInsets = insets
            c.setMargins(UIEdgeInsets(top: topInset, left: 8, bottom: bottomInset, right: 8), on: map)
        }
        if let camera, camera.id != c.lastCameraId {
            c.lastCameraId = camera.id
            c.lastCameraAt = Date()
            c.fly(map, to: camera)
        } else if insetsChanged, let camera, Self.reframes(sinceCamera: Date().timeIntervalSince(c.lastCameraAt)) {
            // The sheet is measured just after a night opens, so the camera was framed for the old
            // height: frame it again for the map that's really open, as part of the same move.
            c.fly(map, to: camera, correcting: true)
        }
        c.apply(to: map)
    }

    /// Clamped to a region MapKit can show (`ExploreRegion.clamped`): a span wider than the
    /// globe, a zero span or a number that isn't one raises "Invalid Region" and ends the app.
    static func mkRegion(_ region: ExploreRegion) -> MKCoordinateRegion {
        let r = region.clamped
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: r.center.latitude, longitude: r.center.longitude),
                                  span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta))
    }

    static func cl(_ c: ExploreCoordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
    }

    /// A change of insets moves the camera only right after it was sent somewhere, never once
    /// you've had time to move the map yourself.
    static func reframes(sinceCamera seconds: TimeInterval) -> Bool { seconds >= 0 && seconds < 1 }

    /// The most areas named on the city map.
    static let maxLabels = 5

    /// The glows' opacity: full in the city; in focus only the open area's, faintly.
    static func glowAlpha(highlight id: String, focus: ExploreMapFocus?) -> CGFloat? {
        guard let focus else { return 1 }
        return focus.areaId == id ? 0.35 : nil
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: ExploreMapView
        var lastCameraId: Int?
        /// When the camera was last sent somewhere, and the top and bottom insets it has now.
        var lastCameraAt = Date.distantPast
        var lastInsets: [CGFloat] = []
        private var glowSignature = ""
        private var focusSignature = ""
        private var savedSignature = ""
        /// The glows on the map now, and the ones fading out.
        private var glows: [ExploreHeatCircle] = []
        private var fadingOut: [ExploreHeatCircle] = []
        private var fadeTask: Task<Void, Never>?
        /// The move under way, the clock that draws it, and exactly where it ends.
        private var flight: ExploreFlight?
        private var clock: CADisplayLink?
        private var landing: ExploreRegion?
        private weak var flying: MKMapView?

        init(_ parent: ExploreMapView) { self.parent = parent }

        func apply(to map: MKMapView) {
            applyGlows(to: map)
            applyFocus(to: map)
            applySavedDots(to: map)
        }

        /// Your saved places as dots (the week's rhythm). Redrawn only when they or the mode change.
        private func applySavedDots(to map: MKMapView) {
            let p = parent
            let sig = p.savedDots.map { "\($0.name)@\($0.latitude),\($0.longitude)" }.joined(separator: ";") + "|\(p.dark)"
            guard sig != savedSignature else { return }
            savedSignature = sig
            map.removeAnnotations(map.annotations.filter { $0 is ExploreSavedDotPin })
            map.addAnnotations(p.savedDots.map { ExploreSavedDotPin(dot: $0, dark: p.dark) })
        }

        // MARK: The camera

        /// The one way the map moves by itself. `correcting`: the same place, framed again for other
        /// margins, without starting over.
        func fly(_ map: MKMapView, to request: ExploreCameraRequest, correcting: Bool = false) {
            let region = ExploreMapView.mkRegion(request.region)
            guard request.animated, map.window != nil, !map.bounds.isEmpty, let from = Self.point(of: map) else {
                land()
                map.setRegion(region, animated: false)
                return
            }
            // Where MapKit puts the camera for that region between these margins: set, read and put back
            // before anything is drawn.
            let here = map.camera.copy() as? MKMapCamera
            map.setRegion(region, animated: false)
            guard let to = Self.point(of: map), let here else { return land() }
            map.camera = here
            let now = CACurrentMediaTime()
            if var going = flight {
                if correcting { going.correct(to: to, now: now) } else { going.turn(to: to, now: now) }
                flight = going
            } else {
                flight = ExploreFlight(from: from, to: to, now: now)
            }
            landing = request.region
            flying = map
            guard clock == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            clock = link
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let map = flying, let going = flight else { return land() }
            let now = CACurrentMediaTime()
            guard going.isOver(at: now) else { return Self.show(going.point(at: now), on: map) }
            let last = landing
            land()
            if let last { map.setRegion(ExploreMapView.mkRegion(last), animated: false) }
        }

        /// Stops the move where it is.
        func land() {
            clock?.invalidate()
            clock = nil
            flight = nil
            landing = nil
        }

        /// New margins, with the streets left where they are: MapKit may slide them to the new middle.
        func setMargins(_ margins: UIEdgeInsets, on map: MKMapView) {
            let middle = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
            let measured = map.window != nil && !map.bounds.isEmpty
            let before = measured ? Self.point(at: middle, on: map) : nil
            map.layoutMargins = margins
            guard let before, let after = Self.point(at: middle, on: map), var here = Self.point(of: map) else { return }
            let (x, y) = (before.x - after.x, before.y - after.y)
            guard abs(x) > 1e-7 || abs(y) > 1e-7 else { return }
            here.x += x
            here.y += y
            Self.show(here, on: map)
            flight?.shift(x: x, y: y)
        }

        private static func point(of map: MKMapView) -> ExploreCameraPoint? {
            let c = map.camera
            let center = ExploreCoordinate(latitude: c.centerCoordinate.latitude, longitude: c.centerCoordinate.longitude)
            return ExploreCameraPoint(center: center, meters: c.centerCoordinateDistance)
        }

        private static func point(at spot: CGPoint, on map: MKMapView) -> ExploreCameraPoint? {
            let c = map.convert(spot, toCoordinateFrom: map)
            return ExploreCameraPoint(center: ExploreCoordinate(latitude: c.latitude, longitude: c.longitude), meters: 1)
        }

        private static func show(_ point: ExploreCameraPoint, on map: MKMapView) {
            map.camera = MKMapCamera(lookingAtCenter: ExploreMapView.cl(point.center), fromDistance: point.meters,
                                     pitch: 0, heading: 0)
        }

        // MARK: City: glows and lights

        /// Cross-fades the glows when the nights (or the focus) change, and puts the lights on
        /// the ones you go to most.
        private func applyGlows(to map: MKMapView) {
            let p = parent
            let shown = p.highlights.compactMap { h -> (ExploreHighlight, CGFloat)? in
                ExploreMapView.glowAlpha(highlight: h.id, focus: p.focus).map { (h, $0) }
            }
            let sig = shown.map { h, a in "\(h.id)@\(h.center.latitude),\(h.center.longitude)/\(h.isYours)/\(h.glow)/\(Int(h.radiusMeters))/\(a)" }
                .joined(separator: ";") + "|\(p.dark)|\(p.showsLights)|\(p.animatesLights)|\(p.showsLabels)|\(p.focus == nil)|"
                + p.faces.map { "\($0.routeId)/\($0.avatarURL ?? "")" }.joined(separator: ",")
            guard sig != glowSignature else { return }
            glowSignature = sig

            let fresh = shown.map { h, alpha -> ExploreHeatCircle in
                let c = ExploreHeatCircle(center: ExploreMapView.cl(h.center), radius: h.radiusMeters)
                c.strength = CGFloat(h.glow)
                c.targetAlpha = alpha
                c.alpha = 0
                return c
            }
            let old = glows
            glows = fresh
            map.addOverlays(fresh, level: .aboveRoads)
            crossFade(in: fresh, out: old, on: map)

            // The city's pins: lights on the lit areas, the areas' names, and faces.
            map.removeAnnotations(map.annotations.filter {
                $0 is ExploreLightPin || $0 is ExploreHoodLabelPin || $0 is ExploreFacePin
            })
            guard p.focus == nil else { return }
            var pins: [MKAnnotation] = []
            if p.showsLights {
                let lit = p.highlights.filter(\.isLit)
                let delays = ExploreHighlights.lightDelays(count: lit.count)
                pins += zip(lit, delays).map { h, d -> MKAnnotation in
                    ExploreLightPin(highlight: h, delay: d, animates: p.animatesLights, dark: p.dark)
                }
            }
            if p.showsLabels {
                let named = p.highlights.filter { $0.name != nil }.prefix(ExploreMapView.maxLabels)
                for (i, h) in named.enumerated() {
                    pins.append(ExploreHoodLabelPin(highlight: h, face: p.faces.first { $0.highlightId == h.id },
                                                    rank: i, dark: p.dark))
                }
            }
            for (i, f) in p.faces.enumerated() { pins.append(ExploreFacePin(spot: f, rank: i)) }
            map.addAnnotations(pins)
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
            // Where each stop and place is counts too: without it an edited night, or two places
            // with one name, kept the old pins.
            let sig = ExploreMapSignature.focus(selected: chosen, revealCount: p.revealCount, dark: p.dark,
                                                venues: venues.map { (routeId: $0.routeId, stop: $0.stop) })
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
                    l.people = chosen.peopleCount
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
                pins.append(ExploreVenuePin(venue: v, dim: false, dark: p.dark))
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
            let look: ExploreLine
            let core: UIColor
            let light: UIColor
            switch l.kind {
            case .friend, .mine:
                look = .night(people: l.people)
                core = ExploreInk.routeSelected(dark)
                light = ExploreInk.route(dark)
            case .pick:
                look = .suggested
                core = ExploreInk.pick(dark)
                light = core
                r.lineDashPattern = [0.01, 7]
            case .crowd:
                look = .suggested
                core = ExploreInk.crowd(dark)
                light = core
                r.lineDashPattern = [0.01, 6]
            }
            r.strokeColor = core.withAlphaComponent(0.95)
            r.lineWidth = CGFloat(look.width)
            r.glowColor = light.withAlphaComponent(CGFloat(look.glowOpacity) * (dark ? 1 : 0.6))
            r.glowWidth = CGFloat(look.glowWidth)
            r.glowBlur = CGFloat(look.glowWidth)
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
            if let label = annotation as? ExploreHoodLabelPin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreHoodLabelView.reuseId, for: label)
                (v as? ExploreHoodLabelView)?.configure(label)
                return v
            }
            if let face = annotation as? ExploreFacePin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreFaceView.reuseId, for: face)
                (v as? ExploreFaceView)?.configure(face)
                return v
            }
            if let saved = annotation as? ExploreSavedDotPin {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: ExploreSavedDotView.reuseId, for: saved)
                (v as? ExploreSavedDotView)?.configure(saved)
                return v
            }
            return nil
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            if let light = annotation as? ExploreLightPin {
                let id = light.highlightId
                DispatchQueue.main.async { self.parent.onHighlight(id) }
            } else if let label = annotation as? ExploreHoodLabelPin {
                let id = label.highlightId
                DispatchQueue.main.async { self.parent.onHighlight(id) }
            } else if let face = annotation as? ExploreFacePin {
                let (h, r) = (face.highlightId, face.routeId)
                DispatchQueue.main.async { self.parent.onFace(h, r) }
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

        @objc func movedByHand(_ g: UIGestureRecognizer) {
            // A tap only ever ends; a drag or a pinch begins first.
            guard g.state == .began || (g is UITapGestureRecognizer && g.state == .ended) else { return }
            // The finger has the map now: nothing carries on under it, or frames it again.
            land()
            lastCameraAt = .distantPast
            DispatchQueue.main.async { self.parent.onMovedByHand() }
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
    /// How bright its middle is (`ExploreHighlight.glow`).
    var strength: CGFloat = 0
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
        let strength = (overlay as? ExploreHeatCircle)?.strength ?? 0
        let a: CGFloat = strength * (dark ? 1 : 0.8)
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
    /// Who was on it (`ExploreRoute.peopleCount`).
    var people = 1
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
    let place: ExplorePlaceType
    let coordinate: CLLocationCoordinate2D
    let name: String
    let dim: Bool
    let dark: Bool

    init(routeId: String, number: Int, kind: ExploreRouteKind, stop: ExploreStop, dim: Bool, dark: Bool = true) {
        self.routeId = routeId
        self.number = number
        self.kind = kind
        place = stop.placeType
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
        badge.backgroundColor = ExploreInk.place(pin.place)
        badge.layer.borderColor = (pin.dark ? UIColor(white: 0.07, alpha: 0.9) : UIColor.white).cgColor
        glyph.image = UIImage(systemName: pin.place.symbolName)
        glyph.tintColor = ExploreInk.placeGlyph(pin.place)
        alpha = pin.dim ? 0.35 : 1
        zPriority = .max
        accessibilityLabel = "Stop \(pin.number): \(pin.name), \(pin.place.label)"
    }
}

/// One of the focused area's places, from its nights: tapping it opens that night.
final class ExploreVenuePin: NSObject, MKAnnotation {
    let routeId: String
    let place: ExplorePlaceType
    let coordinate: CLLocationCoordinate2D
    let name: String
    let dim: Bool
    let dark: Bool

    init(venue: ExploreVenue, dim: Bool, dark: Bool) {
        routeId = venue.routeId
        place = venue.stop.placeType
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
        disc.backgroundColor = ExploreInk.place(pin.place)
        disc.layer.borderColor = (pin.dark ? UIColor(white: 0.07, alpha: 0.9) : UIColor.white).cgColor
        glyph.image = UIImage(systemName: pin.place.symbolName)
        glyph.tintColor = ExploreInk.placeGlyph(pin.place)
        alpha = pin.dim ? 0.6 : 1
        // The place that's open has no night behind it: a bigger pin, and nothing to tap.
        let isOpenPlace = pin.routeId.isEmpty
        disc.transform = isOpenPlace ? CGAffineTransform(scaleX: 1.4, y: 1.4) : .identity
        displayPriority = isOpenPlace ? .required : .defaultHigh
        accessibilityTraits = isOpenPlace ? .staticText : .button
        accessibilityLabel = "\(pin.name), \(pin.place.label)"
        accessibilityHint = isOpenPlace ? nil : "Opens a night that went there"
    }
}

/// A light at one of the areas you go to most: a warm dot with a ring that swells and fades, its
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
        // Never collides: a light is drawn under the faces and names and must not hide them.
        collisionMode = MKAnnotationView.CollisionMode.none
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
        // Under the faces and the names, never on top of someone's initial.
        zPriority = .min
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

/// A face on the city map: one of your people, at their posted night's first stop in one of the
/// livelier areas. Never a live location. A second ring when more people posted there (no count).
struct ExploreFaceSpot: Equatable {
    let highlightId: String
    let routeId: String
    let coordinate: ExploreCoordinate
    let ownerId: String
    let initial: String
    let avatarURL: String?
    let label: String
    let stacked: Bool

    /// Up to `limit` faces, one per area, liveliest areas first: the first of your people's nights
    /// there in `order`. A night that crosses two areas has its face in one of them only, so the
    /// same face is never drawn twice side by side for one night.
    static func make(highlights: [ExploreHighlight], order: [ExploreRoute], limit: Int = 4) -> [ExploreFaceSpot] {
        var out: [ExploreFaceSpot] = []
        for h in highlights where out.count < limit {
            let nights = ExploreHighlights.routes(in: h, from: order).filter { $0.kind == .friend }
            guard let r = nights.first(where: { n in !out.contains { $0.routeId == n.id } }) else { continue }
            let at = r.stops.first { ExploreNeighbourhoods.area(for: $0.coordinate).id == h.id } ?? r.stops.first
            guard let at else { continue }
            let name = r.ownerShortName
            let owners = Set(nights.compactMap { $0.ownerId?.lowercased() })
            out.append(ExploreFaceSpot(
                highlightId: h.id, routeId: r.id, coordinate: at.coordinate, ownerId: r.ownerId ?? r.id,
                initial: String(name.first(where: { $0.isLetter || $0.isNumber }) ?? "?").uppercased(),
                avatarURL: r.ownerAvatarURL,
                label: name.isEmpty ? r.title : "\(name)'s night: \(r.title)",
                stacked: owners.count > 1))
        }
        return out
    }
}

final class ExploreFacePin: NSObject, MKAnnotation {
    let highlightId: String
    let routeId: String
    let coordinate: CLLocationCoordinate2D
    let ownerId: String
    let initial: String
    let avatarURL: String?
    let label: String
    let stacked: Bool
    /// Its place among the faces, liveliest area first: where two would overlap, MapKit hides the
    /// later one until the map is zoomed in.
    let rank: Int

    init(spot: ExploreFaceSpot, rank: Int = 0) {
        self.rank = rank
        highlightId = spot.highlightId
        routeId = spot.routeId
        coordinate = ExploreMapView.cl(spot.coordinate)
        ownerId = spot.ownerId
        initial = spot.initial
        avatarURL = spot.avatarURL
        label = spot.label
        stacked = spot.stacked
    }
}

/// A person's face at their night's first stop: a 40 pt photo (or initial) in a white ring.
final class ExploreFaceView: MKAnnotationView {
    static let reuseId = "explore.face"
    static let diameter: CGFloat = 44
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
        // A second ring behind, when more of your people posted nights here.
        let behind = UIView(frame: bounds.offsetBy(dx: 5, dy: -4))
        behind.layer.cornerRadius = 22
        behind.layer.borderWidth = 2.5
        behind.layer.borderColor = UIColor(white: 1, alpha: 0.7).cgColor
        behind.backgroundColor = UIColor(white: 0.3, alpha: 1)
        behind.tag = 2
        addSubview(behind)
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
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreFacePin) {
        annotation = pin
        viewWithTag(1)?.backgroundColor = ExploreInk.face(for: pin.ownerId)
        initialLabel.text = pin.initial
        viewWithTag(2)?.isHidden = !pin.stacked
        accessibilityLabel = pin.label
        // Above the names (740 down) and under 1000 (`.required`), which would let faces overlap.
        displayPriority = MKFeatureDisplayPriority(rawValue: Float(900 - pin.rank))
        zPriority = .max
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

/// An area's name on the city map, in small spaced capitals above its glow. Tapping it opens it.
final class ExploreHoodLabelPin: NSObject, MKAnnotation {
    let highlightId: String
    let coordinate: CLLocationCoordinate2D
    let name: String
    let label: String
    let dark: Bool
    /// The area has a face on the map: the name sits just above it instead of behind it.
    let aboveFace: Bool
    /// Its place among the names, liveliest first: the later of two that would collide is hidden.
    let rank: Int

    init(highlight: ExploreHighlight, face: ExploreFaceSpot? = nil, rank: Int = 0, dark: Bool) {
        highlightId = highlight.id
        if let face {
            coordinate = ExploreMapView.cl(face.coordinate)
        } else {
            // Just north of the glow's middle, so the name doesn't sit on the light.
            coordinate = CLLocationCoordinate2D(latitude: highlight.center.latitude + highlight.radiusMeters * 0.5 / 111_000,
                                                longitude: highlight.center.longitude)
        }
        aboveFace = face != nil
        self.rank = rank
        name = highlight.title
        label = highlight.accessibilityLabel
        self.dark = dark
    }
}

final class ExploreHoodLabelView: MKAnnotationView {
    static let reuseId = "explore.hood"
    private let text = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        text.textAlignment = .center
        text.layer.shadowOpacity = 0.9
        text.layer.shadowRadius = 3
        text.layer.shadowOffset = .zero
        addSubview(text)
        collisionMode = .rectangle
        displayPriority = .defaultHigh
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreHoodLabelPin) {
        annotation = pin
        let color = pin.dark ? UIColor(white: 1, alpha: 0.85) : UIColor(white: 0.1, alpha: 0.85)
        text.attributedText = NSAttributedString(string: pin.name.uppercased(), attributes: [
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold), .kern: 1.6, .foregroundColor: color])
        text.layer.shadowColor = (pin.dark ? UIColor.black : UIColor.white).cgColor
        text.sizeToFit()
        // 44 pt tall to tap; shorter above a face, which opens the same area.
        let w = text.bounds.width + 16
        let h = Self.height(aboveFace: pin.aboveFace)
        bounds = CGRect(x: 0, y: 0, width: w, height: h)
        text.center = CGPoint(x: w / 2, y: h / 2)
        centerOffset = CGPoint(x: 0, y: Self.offset(aboveFace: pin.aboveFace))
        displayPriority = MKFeatureDisplayPriority(rawValue: Float(740 - pin.rank))
        accessibilityLabel = pin.label
    }

    static func height(aboveFace: Bool) -> CGFloat { aboveFace ? 24 : 44 }

    /// How far the name's middle sits from its coordinate: above a face (44 pt across, a little more
    /// with its second ring), clear of it; on its own spot otherwise.
    static func offset(aboveFace: Bool) -> CGFloat {
        aboveFace ? -(ExploreFaceView.diameter / 2 + 6 + height(aboveFace: true) / 2) : 0
    }
}
