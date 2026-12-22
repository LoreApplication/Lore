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
        /// Photos that say when but not where.
        var unlocated: [(id: String, takenAt: Date)] = []
        var unlocatedClips = Set<String>()
        var urls: [String: URL] = [:]
        /// Every file that isn't one of the harness's own, in name order, and what's known of it.
        var listed: [(name: String, kind: HarnessMediaKind, takenAt: Date?, zone: TimeZone?)] = []
        /// Files left out before Deepvision saw them, and why.
        var leftOut: [String: PhotoOutcome] = [:]
        var unreadable = 0, undated = 0, skipped = 0
        // A Live Photo copied off a phone is a photo and a short clip with one name. The clip is
        // the same moment, so it isn't media of its own: its frames are read with the photo.
        var livePhotoClips: [String: URL] = [:]
        var clipOfPhoto: [String: String] = [:]
        for (clip, photo) in LivePhotoPairs.pairs(entries.map(\.lastPathComponent)) {
            guard let url = entries.first(where: { $0.lastPathComponent == clip }),
                  let length = await DeepvisionVideo.duration(url), length <= LivePhotoPairs.maxClipSeconds else { continue }
            livePhotoClips[photo] = url
            clipOfPhoto[clip] = photo
        }
        for url in entries {
            let name = url.lastPathComponent
            let kind = HarnessMediaKind.of(fileName: name)
            if let photo = clipOfPhoto[name] {
                listed.append((name, kind, nil, nil))
                leftOut[name] = PhotoOutcome(photoId: name, fate: .merged, reason: .livePhoto,
                                             note: "the Live Photo clip of \(photo): the same moment, read with it")
                continue
            }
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
                if let takenAt = metadata.takenAt {
                    // It says when: that can still put it with a stop, or make one at someone's place.
                    unlocated.append((name, takenAt))
                    if metadata.isVideo { unlocatedClips.insert(name) }
                    urls[name] = url
                } else {
                    undated += 1
                    leftOut[name] = PhotoOutcome(photoId: name, fate: .dropped, reason: .noLocation,
                                                 note: "the file says no time")
                }
                continue
            }
            photos.append(photo)
            urls[photo.id] = url
        }
        let videoIds = unlocatedClips.union(photos.filter(\.isVideo).map(\.id))
        latency.metadataSeconds = seconds(since: started)
        if listed.allSatisfy({ $0.kind == .other }) {
            notes.append("No photos (JPEG, HEIC) or videos (MOV, MP4) in \(options.folder).")
        }
        if unreadable > 0 {
            notes.append("\(unreadable) " + (unreadable == 1 ? "file" : "files") + " couldn't be read as a photo or a video.")
        }
        if undated > 0 {
            notes.append("\(undated) " + (undated == 1 ? "file has" : "files have")
                         + " no time inside, so can't say when in the night it was. Left out.")
        }
        if !unlocated.isEmpty {
            notes.append("\(unlocated.count) " + (unlocated.count == 1 ? "file has" : "files have")
                         + " a time but no location: matched to a stop by time, or a stop at someone's place.")
        }
        if skipped > 0 {
            notes.append("\(skipped) " + (skipped == 1 ? "file isn't" : "files aren't") + " a photo or a video. Skipped.")
        }
        if !videoIds.isEmpty {
            notes.append("\(videoIds.count) video " + (videoIds.count == 1 ? "clip counts" : "clips count")
                         + " as night media: where and when it was taken, and its sharpest "
                         + "\(VideoKeyframes.keep) frames read for words and for the scene.")
        }
        if !livePhotoClips.isEmpty {
            notes.append("\(livePhotoClips.count) Live Photo " + (livePhotoClips.count == 1 ? "clip was" : "clips were")
                         + " read with " + (livePhotoClips.count == 1 ? "its photo" : "their photos")
                         + " (its sharpest frames, for words and for the scene), not counted as media of "
                         + (livePhotoClips.count == 1 ? "its" : "their") + " own.")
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
        var outcomes = plan.outcomes
        var stops = DeepvisionNight.addingUnlocatedEveningPhotos(unlocated, to: plan.stops, outcomes: &outcomes, timeZone: zone)
        latency.fusionSeconds = seconds(since: fusionStarted)
        let daytime = outcomes.filter(\.isDaytime)
        if !daytime.isEmpty {
            let kept = daytime.filter { $0.fate != .dropped }.count
            notes.append("\(daytime.count) daytime " + (daytime.count == 1 ? "photo" : "photos")
                         + " (outside 2 PM to 7 AM): \(kept) kept as the morning after a night, "
                         + "\(daytime.count - kept) left out. Each is listed under \"Photos and clips\".")
        }

        // 4. Vision: the words in each stop's sharpest photos, what they show, and the faces in a
        //    few of them. A clip gives its sharpest frames, and so does a Live Photo's own clip.
        let visionStarted = Date()
        let images = Shelf<CGImage>()
        let sharpness = Shelf<Double>()
        let looksAtPictures = options.useText || options.useScene
        let toMeasure = looksAtPictures ? stops.flatMap { PhotoSharpness.toMeasure($0.photoIds) } : []
        let toFace = options.useFaces
            ? stops.flatMap { NightDraftRules.pickPhotos($0.photoIds, max: Self.maxFacePhotos) } : []
        let toLoad = Array(Set(toMeasure + toFace)).sorted()
        let measured = Set(toMeasure)
        let urlOf = urls
        /// The frames read from a clip, or from a photo's Live Photo clip, by the photo or clip's id.
        var frames: [String: [CGImage]] = [:]
        for id in toLoad {
            let isClip = videoIds.contains(id)
            guard let clip = isClip ? urlOf[id] : (measured.contains(id) ? livePhotoClips[id] : nil) else { continue }
            let found = await DeepvisionVideo.keyframes(clip, longSide: DeepvisionTextReader.longSide)
            frames[id] = found.map(\.image)
            // A clip stands in the stop as its sharpest frame.
            guard isClip, let best = found.max(by: { ($0.sharpness ?? -1) < ($1.sharpness ?? -1) }) else { continue }
            images.put(best.image, for: id)
            if measured.contains(id), let sharp = best.sharpness { sharpness.put(sharp, for: id) }
        }
        await Self.concurrently(toLoad.count) { i in
            let id = toLoad[i]
            guard !videoIds.contains(id), let url = urlOf[id],
                  let image = DeepvisionImage.load(url, longSide: DeepvisionTextReader.longSide) else { return }
            images.put(image, for: id)
            if measured.contains(id), let sharp = DeepvisionImage.sharpness(image) { sharpness.put(sharp, for: id) }
        }
        let framesOf = frames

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
            let id = toRead[i]
            // A clip is read in each of its frames; a Live Photo in its still and its clip's frames.
            let looks = (videoIds.contains(id) ? [] : [images[id]].compactMap { $0 }) + (framesOf[id] ?? [])
            do {
                var lines: [String] = []
                for look in looks { lines += try DeepvisionTextReader.lines(in: look).filter { !lines.contains($0) } }
                words.put(lines, for: id)
            } catch {
                trouble.put(error.localizedDescription, for: "text")
            }
        }
        let readSeconds = seconds(since: readStarted)
        // What each picture shows. A clip's frames, and a Live Photo's, count as one picture.
        let scenes = Shelf<PhotoScene>()
        let toSee = options.useScene ? Array(Set(toMeasure)).sorted() : []
        // A photo that might be a stop all by itself gets a second look past the faces in it.
        let alone = Set(stops.filter { $0.photoIds.count <= DeepvisionTransit.maxPhotos }.flatMap(\.photoIds))
        // Vision loads its classifier the first time it's asked, as with words. Timed apart.
        var sceneWarmSeconds = 0.0
        if !toSee.isEmpty, let blank = Self.blank() {
            let warmStarted = Date()
            _ = try? DeepvisionSceneReader.labels(in: blank)
            sceneWarmSeconds = seconds(since: warmStarted)
        }
        let seeStarted = Date()
        await Self.concurrently(toSee.count) { i in
            let id = toSee[i]
            let looks = (videoIds.contains(id) ? [] : [images[id]].compactMap { $0 }) + (framesOf[id] ?? [])
            do {
                let seen = try looks.map {
                    try DeepvisionSceneReader.scene(of: $0, photoId: id, lookPastPeople: alone.contains(id))
                }
                if let scene = DeepvisionSceneReader.pooling(seen, photoId: id) { scenes.put(scene, for: id) }
            } catch {
                trouble.put(error.localizedDescription, for: "scene")
            }
        }
        let seeSeconds = seconds(since: seeStarted)
        var sceneOf: [String: PhotoScene] = [:]
        for id in toSee { sceneOf[id] = scenes[id] }
        var sceneStatus = DeepvisionReport.SceneStatus(state: options.useScene ? "on" : "off")
        if let problem = trouble["scene"] {
            sceneStatus = DeepvisionReport.SceneStatus(state: "unavailable", note: problem)
            sceneOf = [:]
        } else if options.useScene {
            let clips = toSee.filter { framesOf[$0] != nil }
            sceneStatus.photos = sceneOf.keys.filter { !videoIds.contains($0) }.count
            sceneStatus.clips = clips.count
            sceneStatus.frames = clips.reduce(0) { $0 + (framesOf[$1]?.count ?? 0) }
            if !toSee.isEmpty {
                notes.append("Scene: looked at \(toSee.count) of \(photos.count) photos and clips (up to "
                             + "\(PhotoSharpness.maxMeasured) per stop) in " + String(format: "%.2f s", seeSeconds)
                             + String(format: ", after Vision's one-time start-up of %.2f s.", sceneWarmSeconds))
            }
        }
        // A lone photo from the back of a cab isn't a stop: now that the pictures have been looked
        // at, the ones that plainly show a ride are left out, and the doubtful ones marked.
        let transit = DeepvisionNight.leavingOutTransit(stops, scenes: sceneOf, photos: photos, outcomes: &outcomes)
        if transit.stops.count < stops.count {
            let dropped = stops.count - transit.stops.count
            notes.append("\(dropped) " + (dropped == 1 ? "stop was" : "stops were")
                         + " a lone photo from inside a vehicle: left out as in transit.")
        }
        stops = transit.stops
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
                        let hour = storedDayCalendar(timeZone: stop.timeZone).component(.hour, from: stop.arrival)
                        found += try await HarnessMaps.near(latitude: latitude, longitude: longitude, radius: radius,
                                                            hour: hour)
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

        // 6. Deepvision: every hint about each stop into the one scorer, in the order of the night,
        //    so each stop knows what came before it.
        fusionStarted = Date()
        let altitudes = photos.compactMap { LocatedAltitude($0) }
        // Where opening hours and popularity come from. The harness's provider is on the Mac: no
        // key, no network, and no closer look (the app's asks Lore's server about a stop the
        // guess can't call; a harness run never does). The steps are the app's all the same.
        let enricher: PlaceEnrichmentProvider = DeepvisionPlaceEnricher()
        var resolved: [DeepvisionNight.Resolved] = []
        // The closer read: how many stops got one, how many photos, how long, and what it found.
        var closerStops = 0, closerPhotos = 0, closerNewWords = 0, closerSeconds = 0.0
        for (index, stop) in stops.enumerated() {
            var text = stop.photoIds.compactMap { words[$0] }.filter { !$0.isEmpty }
            let prints = stop.photoIds.flatMap { faces[$0] ?? [] }
            let nearby = candidates[stop.id] ?? []
            let ask = DeepvisionNight.enrichmentRequest(for: stop, candidates: nearby)
            let earlier = DeepvisionNight.earlier(resolved)
            func resolve(_ enrichments: [PlaceEnrichment]) -> DeepvisionNight.Resolved {
                DeepvisionNight.resolve(
                    stop, candidates: nearby, events: events, altitudes: altitudes, photoText: text,
                    crowd: DeepvisionFixtures.crowd(for: stop, in: areas),
                    companions: FaceGroupSuggest.companions(prints).count,
                    scene: StopScene.pooling(stop.photoIds.compactMap { sceneOf[$0] }),
                    position: (index, stops.count), earlier: earlier,
                    enrichments: enrichments, transit: transit.readings[stop.id] ?? .venue)
            }
            let usual = await enricher.enrichments(for: ask.places, during: ask.stay)
            var guess = resolve(usual)
            // A stop the first read left unsure gets one closer read of the same photos, on the
            // Mac as on the phone: bigger, for smaller letters, and mirrored when the words look
            // it. Before anything is asked of a server, so a sign that settles it saves the ask.
            if options.useText, trouble["text"] == nil, DeepvisionNight.isWorthACloserRead(guess) {
                let readStarted = Date()
                let ids = PhotoSharpness.sharpest(PhotoSharpness.toMeasure(stop.photoIds).map { (id: $0, sharpness: sharpness[$0]) },
                                                  count: DeepvisionCloserRead.maxPhotos)
                let more = await closerRead(ids, videoIds: videoIds, urls: urlOf, alreadyRead: words)
                closerSeconds += seconds(since: readStarted)
                closerStops += 1
                closerPhotos += ids.count
                let fuller = DeepvisionCloserRead.adding(more, to: text)
                if fuller != text {
                    closerNewWords += 1
                    text = fuller
                    guess = resolve(usual)
                }
                guess.readCloser = true
            }
            let closer = DeepvisionNight.closerLookAsk(for: guess)
            let listed = closer.isWorthAsking ? await enricher.closerLook(closer) : []
            if !listed.isEmpty {
                let read = guess.readCloser
                guess = resolve(listed + usual)
                guess.readCloser = read
            }
            resolved.append(guess)
        }
        resolved = DeepvisionNight.merging(resolved, outcomes: &outcomes)
        // The closer read is Vision's time, not the scorer's.
        latency.visionSeconds += closerSeconds
        latency.fusionSeconds += max(0, seconds(since: fusionStarted) - closerSeconds)
        latency.totalSeconds = seconds(since: started)
        if closerStops > 0 {
            let matched = resolved.filter { $0.readCloser && !$0.textMatches.isEmpty }.count
            notes.append("Closer read: \(closerStops) " + (closerStops == 1 ? "stop was" : "stops were")
                         + " still unsure after the first read, so " + (closerStops == 1 ? "its" : "their")
                         + " sharpest photos were read again, bigger (\(closerPhotos) "
                         + (closerPhotos == 1 ? "photo" : "photos") + String(format: " in %.2f s", closerSeconds)
                         + "). New words at \(closerNewWords); a place named at \(matched).")
        }

        if truth == nil { quiet.append("No ground truth: nothing to grade against.") }
        // Every file, and what became of it.
        let outcomeOf = Dictionary(outcomes.map { ($0.photoId, $0) }, uniquingKeysWith: { first, _ in first })
        let photoOfClip = Dictionary(livePhotoClips.map { ($0.value.lastPathComponent, $0.key) },
                                     uniquingKeysWith: { first, _ in first })
        let media = listed.map { file -> DeepvisionReport.Media in
            var outcome = leftOut[file.name] ?? outcomeOf[file.name]
                ?? PhotoOutcome(photoId: file.name, fate: .dropped, note: "not accounted for")
            // A Live Photo's clip goes wherever its photo went.
            if outcome.reason == .livePhoto, let photo = photoOfClip[file.name] { outcome.stopId = outcomeOf[photo]?.stopId }
            return DeepvisionReport.Media(file: file.name, isVideo: file.kind == .video, isMedia: file.kind != .other,
                                          takenAt: file.takenAt, timeZone: file.zone, outcome: outcome,
                                          scene: sceneOf[file.name], frames: framesOf[file.name]?.count ?? 0,
                                          livePhotoClip: livePhotoClips[file.name]?.lastPathComponent)
        }
        return DeepvisionReport(resolved, photoCount: photos.count, truth: truth, latency: latency, notes: notes + quiet,
                                media: media, scene: sceneStatus)
    }

    /// The closer read of a stop's sharpest photos and clips (`DeepvisionTextReader.closerLines`):
    /// each still loaded bigger, each clip's sharpest frames taken bigger, side by side. One list
    /// of lines for each photo that had any. A photo that can't be read is left out.
    private func closerRead(_ ids: [String], videoIds: Set<String>, urls: [String: URL],
                            alreadyRead: Shelf<[String]>) async -> [[String]] {
        let side = DeepvisionTextReader.longSide(.closer)
        var frames: [String: [CGImage]] = [:]
        for id in ids where videoIds.contains(id) {
            guard let clip = urls[id] else { continue }
            frames[id] = await DeepvisionVideo.keyframes(clip, longSide: side).map(\.image)
        }
        let framesOf = frames
        let read = Shelf<[String]>()
        await Self.concurrently(ids.count) { i in
            let id = ids[i]
            let looks: [CGImage] = videoIds.contains(id)
                ? (framesOf[id] ?? [])
                : [urls[id].flatMap { DeepvisionImage.load($0, longSide: side) }].compactMap { $0 }
            var lines: [String] = []
            for look in looks {
                let found = (try? DeepvisionTextReader.closerLines(in: look, alreadyRead: alreadyRead[id] ?? [])) ?? []
                lines += found.filter { !lines.contains($0) }
            }
            read.put(lines, for: id)
        }
        return ids.compactMap { read[$0] }.filter { !$0.isEmpty }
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
