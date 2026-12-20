import CoreGraphics
import DeepvisionVision
import Foundation
import LoreCore

// One harness run: a folder of photos in, a `DeepvisionReport` out. Every step that decides
// anything is LoreCore's (`DeepvisionNight`, which goes through `matchStop` and `Deepvision.rank`
// exactly as the app does); this file only reads files, runs Vision, asks for places and keeps time.

struct HarnessError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Values filled in from several threads at once.
final class Shelf<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Value] = [:]

    func put(_ value: Value, for key: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }

    subscript(key: String) -> Value? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }
}

@MainActor
struct HarnessRun {
    let options: DeepvisionHarnessOptions

    /// The most photos of a stop looked at for faces.
    static let maxFacePhotos = NightDraftRules.maxPhotosPerStop

    private func seconds(since start: Date) -> Double { Date().timeIntervalSince(start) }

    func report() async throws -> DeepvisionReport {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: options.folder, isDirectory: &isFolder), isFolder.boolValue else {
            throw HarnessError("there's no folder at \(options.folder)")
        }
        let started = Date()
        var notes: [String] = []
        var latency = DeepvisionReport.Latency()

        // 1. When and where each photo and video clip was taken. The order of the files doesn't
        //    matter: everything after this goes by when each was taken.
        let folder = URL(fileURLWithPath: options.folder, isDirectory: true)
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                    options: [.skipsHiddenFiles])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var photos: [ImportPhoto] = []
        var urls: [String: URL] = [:]
        /// Every file that isn't one of the harness's own, in name order, and what's known of it.
        var listed: [(name: String, kind: HarnessMediaKind, takenAt: Date?, zone: TimeZone?)] = []
        /// Files left out before Deepvision saw them, and why.
        var leftOut: [String: PhotoOutcome] = [:]
        var unreadable = 0, unplaced = 0, skipped = 0
        for url in entries {
            let name = url.lastPathComponent
            let kind = HarnessMediaKind.of(fileName: name)
            let metadata: PhotoFileMetadata?
            switch kind {
            case .photo: metadata = DeepvisionImage.metadata(url, timeZone: options.timeZone)
            case .video: metadata = await DeepvisionVideo.metadata(url, timeZone: options.timeZone)
            case .other:
                guard !HarnessMediaKind.isFixture(fileName: name) else { continue }
                skipped += 1
                listed.append((name, kind, nil, nil))
                leftOut[name] = PhotoOutcome(photoId: name, fate: .dropped, reason: .skippedFileType,
                                             note: "not a photo or a video the harness reads")
                continue
            }
            guard let metadata else {
                unreadable += 1
                listed.append((name, kind, nil, nil))
                leftOut[name] = PhotoOutcome(photoId: name, fate: .dropped, reason: .unreadable)
                continue
            }
            let zone = metadata.latitude.flatMap { lat in
                metadata.longitude.map { DeepvisionNight.timeZone(latitude: lat, longitude: $0) }
            }
            listed.append((name, kind, metadata.takenAt, zone ?? options.timeZone))
            guard let photo = metadata.importPhoto(id: name) else {
                unplaced += 1
                leftOut[name] = PhotoOutcome(photoId: name, fate: .dropped, reason: .noLocation,
                                             note: metadata.takenAt == nil ? "the file says no time" : "the file says no place")
                continue
            }
            photos.append(photo)
            urls[photo.id] = url
        }
        let videoIds = Set(photos.filter(\.isVideo).map(\.id))
        latency.metadataSeconds = seconds(since: started)
        if listed.allSatisfy({ $0.kind == .other }) {
            notes.append("No photos (JPEG, HEIC) or videos (MOV, MP4) in \(options.folder).")
        }
        if unreadable > 0 {
            notes.append("\(unreadable) " + (unreadable == 1 ? "file" : "files") + " couldn't be read as a photo or a video.")
        }
        if unplaced > 0 {
            notes.append("\(unplaced) " + (unplaced == 1 ? "file has" : "files have")
                         + " no location or no time inside, so can't say where the night went. Left out.")
        }
        if skipped > 0 {
            notes.append("\(skipped) " + (skipped == 1 ? "file isn't" : "files aren't") + " a photo or a video. Skipped.")
        }
        if !videoIds.isEmpty {
            notes.append("\(videoIds.count) video " + (videoIds.count == 1 ? "clip counts" : "clips count")
                         + " as night media: where and when it was taken, and one frame read for words.")
        }
        let zone = options.timeZone
            ?? photos.first.map { DeepvisionNight.timeZone(latitude: $0.latitude, longitude: $0.longitude) } ?? .current

        // 2. The fixtures. Each one is optional: without it, that hint is absent.
        func fixture<T>(_ given: String?, names: [String], missing: String, read: (Data) throws -> T) throws -> T? {
            guard let path = options.fixture(given, names: names, exists: { files.fileExists(atPath: $0) }) else {
                notes.append(missing)
                return nil
            }
            guard let data = files.contents(atPath: path) else { throw HarnessError("can't read \(path)") }
            return try read(data)
        }
        let events = try fixture(options.calendar, names: [DeepvisionFixtures.calendarFile],
                                 missing: "No calendar fixture: the calendar hint is absent.") {
            try DeepvisionFixtures.events($0, timeZone: zone)
        } ?? []
        let areas = try fixture(options.crowd, names: [DeepvisionFixtures.crowdFile],
                                missing: "No crowd fixture: the crowd, friends and co-location hints are absent.") {
            try DeepvisionFixtures.crowd($0)
        } ?? []
        let visits = try fixture(options.visits, names: [DeepvisionFixtures.visitsFile],
                                 missing: "No visits fixture: the phone's visits are absent.") {
            try DeepvisionFixtures.visits($0, timeZone: zone)
        } ?? []
        let motion = try fixture(options.motion, names: [DeepvisionFixtures.motionFile],
                                 missing: "No motion fixture: rides are told from the photos alone.") {
            try DeepvisionFixtures.motion($0, timeZone: zone)
        } ?? []
        var quiet: [String] = []
        let venues = try fixture(options.venues, names: [DeepvisionFixtures.venuesFile], missing: "") {
            try DeepvisionFixtures.venues($0)
        }
        let truth = try fixture(options.truth, names: DeepvisionFixtures.truthFiles, missing: "") {
            try DeepvisionTruth.parse($0, timeZone: zone)
        }
        notes.removeAll { $0.isEmpty }

        // 3. The night's stops.
        var fusionStarted = Date()
        let plan = DeepvisionNight.plan(photos: photos, events: events, visits: visits, motion: motion, timeZone: zone)
        let stops = plan.stops
        var outcomes = plan.outcomes
        latency.fusionSeconds = seconds(since: fusionStarted)
        let daytime = outcomes.filter(\.isDaytime)
        if !daytime.isEmpty {
            let kept = daytime.filter { $0.fate != .dropped }.count
            notes.append("\(daytime.count) daytime " + (daytime.count == 1 ? "photo" : "photos")
                         + " (outside 5 PM to 7 AM): \(kept) kept as the morning after a night, "
                         + "\(daytime.count - kept) left out. Each is listed under \"Photos and clips\".")
        }

        // 4. Vision: the words in each stop's sharpest photos, and the faces in a few of them.
        let visionStarted = Date()
        let images = Shelf<CGImage>()
        let sharpness = Shelf<Double>()
        let toMeasure = options.useText ? stops.flatMap { PhotoSharpness.toMeasure($0.photoIds) } : []
        let toFace = options.useFaces
            ? stops.flatMap { NightDraftRules.pickPhotos($0.photoIds, max: Self.maxFacePhotos) } : []
        let toLoad = Array(Set(toMeasure + toFace)).sorted()
        let measured = Set(toMeasure)
        let urlOf = urls
        // A clip gives one frame, from its middle, to look at like a photo.
        for id in toLoad where videoIds.contains(id) {
            guard let url = urlOf[id],
                  let frame = await DeepvisionVideo.frame(url, longSide: DeepvisionTextReader.longSide) else { continue }
            images.put(frame, for: id)
            if measured.contains(id), let sharp = DeepvisionImage.sharpness(frame) { sharpness.put(sharp, for: id) }
        }
        await Self.concurrently(toLoad.count) { i in
            let id = toLoad[i]
            guard !videoIds.contains(id), let url = urlOf[id],
                  let image = DeepvisionImage.load(url, longSide: DeepvisionTextReader.longSide) else { return }
            images.put(image, for: id)
            if measured.contains(id), let sharp = DeepvisionImage.sharpness(image) { sharpness.put(sharp, for: id) }
        }

        let toRead: [String] = !options.useText ? [] : stops.flatMap { stop in
            PhotoSharpness.sharpest(PhotoSharpness.toMeasure(stop.photoIds).map { (id: $0, sharpness: sharpness[$0]) })
        }
        let words = Shelf<[String]>()
        let faces = Shelf<[FacePrint]>()
        let trouble = Shelf<String>()
        // Vision loads its text model the first time it's asked, once per run here and once per
        // launch on the phone. Timed apart, so the reading time is what a stop really adds.
        var warmSeconds = 0.0
        if !toRead.isEmpty, let blank = Self.blank() {
            let warmStarted = Date()
            _ = try? DeepvisionTextReader.lines(in: blank)
            warmSeconds = seconds(since: warmStarted)
        }
        let readStarted = Date()
        await Self.concurrently(toRead.count) { i in
            guard let image = images[toRead[i]] else { return }
            do {
                words.put(try DeepvisionTextReader.lines(in: image), for: toRead[i])
            } catch {
                trouble.put(error.localizedDescription, for: "text")
            }
        }
        let readSeconds = seconds(since: readStarted)
        await Self.concurrently(toFace.count) { i in
            guard let image = images[toFace[i]] else { return }
            do {
                faces.put(try DeepvisionFaceReader.prints(in: image, photoId: toFace[i]), for: toFace[i])
            } catch {
                trouble.put(error.localizedDescription, for: "faces")
            }
        }
        latency.visionSeconds = seconds(since: visionStarted)
        if !options.useText {
            notes.append("Reading words was turned off (--no-ocr): the OCR hint is absent.")
        } else if let problem = trouble["text"] {
            notes.append("Vision couldn't read words on this Mac (\(problem)): the OCR hint is absent.")
        } else if !toRead.isEmpty {
            let stopsRead = stops.filter { !$0.photoIds.isEmpty }.count
            notes.append("Words: read \(toRead.count) of \(photos.count) photos (the sharpest "
                         + "\(PhotoSharpness.maxTextPhotos) per stop, all at the same time) in "
                         + String(format: "%.2f s", readSeconds) + " for \(stopsRead) "
                         + (stopsRead == 1 ? "stop" : "stops")
                         + String(format: ", after Vision's one-time start-up of %.2f s.", warmSeconds))
        }
        if !options.useFaces {
            notes.append("Grouping faces was turned off (--no-faces).")
        } else if let problem = trouble["faces"] {
            notes.append("Vision couldn't look for faces on this Mac (\(problem)): no faces were grouped.")
        } else if !toFace.isEmpty, toFace.allSatisfy({ (faces[$0] ?? []).isEmpty }) {
            notes.append("Faces: none found in the photos.")
        }

        // 5. The places each stop could be.
        let lookupStarted = Date()
        var candidates: [String: [DeepvisionVenue]] = [:]
        var mapsProblem: String?
        var asked = 0
        for stop in stops {
            let radius = DeepvisionNight.lookupRadius(for: stop)
            if let venues {
                candidates[stop.id] = DeepvisionFixtures.candidates(for: stop, in: venues, radius: radius)
            } else if options.useMaps, mapsProblem == nil {
                do {
                    var found: [DeepvisionVenue] = []
                    if let hint = stop.placeHint {
                        found += try await HarnessMaps.named(hint, city: stop.city, near: stop.near)
                    }
                    if let latitude = stop.latitude, let longitude = stop.longitude {
                        found += try await HarnessMaps.near(latitude: latitude, longitude: longitude, radius: radius)
                    }
                    candidates[stop.id] = found
                    asked += 1
                } catch {
                    mapsProblem = "\(error)"
                }
            }
        }
        latency.lookupSeconds = seconds(since: lookupStarted)
        if venues != nil {
            quiet.append("Places came from the venues fixture, not Apple Maps.")
        } else if let mapsProblem {
            notes.append("Apple Maps couldn't be asked for places (\(mapsProblem)). Stops after that have no place: "
                         + "give a \(DeepvisionFixtures.venuesFile) to run without it.")
        } else if !options.useMaps {
            notes.append("No venues fixture and Apple Maps turned off (--no-maps): no stop can be given a place.")
        } else if asked > 0 {
            quiet.append("Places came from Apple Maps (\(asked) " + (asked == 1 ? "stop" : "stops") + " looked up).")
        }

        // 6. Deepvision: every hint about each stop into the one scorer.
        fusionStarted = Date()
        let altitudes = photos.compactMap { LocatedAltitude($0) }
        var resolved: [DeepvisionNight.Resolved] = []
        for stop in stops {
            let text = stop.photoIds.compactMap { words[$0] }.filter { !$0.isEmpty }
            let prints = stop.photoIds.flatMap { faces[$0] ?? [] }
            resolved.append(DeepvisionNight.resolve(
                stop, candidates: candidates[stop.id] ?? [], events: events, altitudes: altitudes, photoText: text,
                crowd: DeepvisionFixtures.crowd(for: stop, in: areas),
                companions: FaceGroupSuggest.companions(prints).count))
        }
        resolved = DeepvisionNight.merging(resolved, outcomes: &outcomes)
        latency.fusionSeconds += seconds(since: fusionStarted)
        latency.totalSeconds = seconds(since: started)

        if truth == nil { quiet.append("No ground truth: nothing to grade against.") }
        // Every file, and what became of it.
        let outcomeOf = Dictionary(outcomes.map { ($0.photoId, $0) }, uniquingKeysWith: { first, _ in first })
        let media = listed.map { file -> DeepvisionReport.Media in
            let outcome = leftOut[file.name] ?? outcomeOf[file.name]
                ?? PhotoOutcome(photoId: file.name, fate: .dropped, note: "not accounted for")
            return DeepvisionReport.Media(file: file.name, isVideo: file.kind == .video, isMedia: file.kind != .other,
                                          takenAt: file.takenAt, timeZone: file.zone, outcome: outcome)
        }
        return DeepvisionReport(resolved, photoCount: photos.count, truth: truth, latency: latency, notes: notes + quiet,
                                media: media)
    }

    /// A small plain picture, to start Vision up on.
    private static func blank() -> CGImage? {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        context?.setFillColor(gray: 0.5, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return context?.makeImage()
    }

    /// Runs `work` for 0..<count on several threads at once, and comes back when all are done.
    private static func concurrently(_ count: Int, _ work: @escaping @Sendable (Int) -> Void) async {
        guard count > 0 else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                DispatchQueue.concurrentPerform(iterations: count, execute: work)
                continuation.resume()
            }
        }
    }
}
