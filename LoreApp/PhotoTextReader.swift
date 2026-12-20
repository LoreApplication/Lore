import AVFoundation
import UIKit
import Photos
import Vision
import LoreCore
import DeepvisionVision

// Deepvision's eyes on the phone: what a stop's photos and clips say and show.
//
// Reads the words in a stop's sharpest photos, on the phone, so a sign or a menu can name the place
// (`PlaceText` in LoreCore does the matching, and Deepvision weighs it with the stop's other hints).
// Vision runs on the phone (`DeepvisionTextReader`, the same code the Deepvision test harness
// runs), only photos already on it are read, and the words are used for the guess and dropped:
// never saved, logged or uploaded. A stop the first guess leaves unsure gets one closer read of
// the same photos (`closerText`, `DeepvisionCloserRead`), also on the phone and also free.
//
// The same goes for what they show (`PhotoSceneReader`, further down: plates, glasses, a crowd, a
// hotel room, the inside of a cab), and for video: a clip is read in its sharpest frames, and a
// Live Photo in its still and its own short clip's (`PhotoFrames`), as the harness reads them. A
// clip is only ever looked at here. It is never turned into a photo to upload.

/// The text in a stop's photos, or a test's fake.
protocol PhotoTextReading: Sendable {
    /// For each photo read, its lines from the top down. Photos that can't be read, or that there
    /// was no time for, are left out.
    func text(in photoIds: [String]) async -> [[String]]
    /// A closer read of the same photos, for a stop the first guess left unsure
    /// (`DeepvisionCloserRead`): bigger, for smaller letters, and once more the other way round
    /// when the words look mirrored. `alreadyRead` is what `text(in:)` found. For each photo read,
    /// its lines. A requirement, so a call through the protocol reaches the phone's own version.
    func closerText(in photoIds: [String], alreadyRead: [[String]]) async -> [[String]]
}

extension PhotoTextReading {
    /// Stand-ins have nothing more to say.
    func closerText(in photoIds: [String], alreadyRead: [[String]]) async -> [[String]] { [] }
}

struct PhotoTextReader: PhotoTextReading {
    /// The sharpest one or two of a stop's photos are read, at the same time: reading is the slow
    /// part of a guess, and a blurry photo of a sign reads as nothing and costs just as long.
    static let maxPhotos = PhotoSharpness.maxTextPhotos
    /// The long side photos are shrunk to before reading (`DeepvisionTextReader.longSide`).
    static let longSide = CGFloat(DeepvisionTextReader.longSide)
    /// The long side photos are shrunk to before their sharpness is measured.
    static let measureSide = CGFloat(DeepvisionImage.sharpnessSide * 2)

    /// The longest a stop's photos may take, in seconds. Then the guess goes on with what was read.
    var budget: TimeInterval = 0.8
    /// How sharp a photo is, or nil when it can't say. Only asked when a stop has more photos
    /// than are read.
    var measure: @Sendable (String) -> Double? = PhotoTextReader.sharpness
    /// Reads one photo.
    var read: @Sendable (String, PhotoTextJob) -> [String] = PhotoTextReader.readPhoto
    /// The longest the closer read of a stop's photos may take, in seconds. Only a stop the first
    /// guess left unsure pays it, and a photo with no words in it is done in a fraction of that.
    var closerBudget: TimeInterval = 1.5
    /// Reads one photo closer. Its second value is what the first read of the stop found.
    var readCloser: @Sendable (String, [String], PhotoTextJob) -> [String] = PhotoTextReader.readPhotoCloser

    /// The long side photos are shrunk to for the closer read (`DeepvisionTextReader.closerLongSide`).
    static let closerLongSide = CGFloat(DeepvisionTextReader.closerLongSide)

    /// Off the main thread, a stop's photos side by side.
    private static let queue = DispatchQueue(label: "lore.photo-text", qos: .userInitiated, attributes: .concurrent)

    func text(in photoIds: [String]) async -> [[String]] {
        await run(photoIds, budget: budget, read: read)
    }

    func closerText(in photoIds: [String], alreadyRead: [[String]]) async -> [[String]] {
        let readCloser = self.readCloser
        let known = alreadyRead.flatMap { $0 }
        return await run(photoIds, budget: closerBudget) { id, job in readCloser(id, known, job) }
    }

    /// Reads a stop's sharpest photos with `read`, side by side, for `budget` seconds at most.
    private func run(_ photoIds: [String], budget: TimeInterval,
                     read: @escaping @Sendable (String, PhotoTextJob) -> [String]) async -> [[String]] {
        // A few spread across the stay (its first, its last and some between): signs are mostly
        // photographed on the way in or out, and menus in the middle.
        let candidates = PhotoSharpness.toMeasure(photoIds)
        guard !candidates.isEmpty else { return [] }
        let job = PhotoTextJob()
        let measure = self.measure
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<[[String]], Never>) in
                let once = ResumeOnce()
                let finish: @Sendable () -> Void = {
                    guard once.claim() else { return }
                    cont.resume(returning: job.stop())
                }
                Self.queue.async {
                    let reading = Self.pick(candidates, job: job, measure: measure)
                    job.expect(reading)
                    DispatchQueue.concurrentPerform(iterations: reading.count) { i in
                        guard !job.isStopped else { return }
                        autoreleasepool { job.add(read(reading[i], job), at: i) }
                    }
                    finish()
                }
                // Out of time, even if a photo is still being read.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + budget, execute: finish)
            }
        } onCancel: {
            job.stop()
        }
    }

    /// The photos to read: all of `candidates` when there are no more than `maxPhotos`, otherwise
    /// the sharpest, measured side by side.
    private static func pick(_ candidates: [String], job: PhotoTextJob,
                             measure: @escaping @Sendable (String) -> Double?) -> [String] {
        guard candidates.count > maxPhotos else { return candidates }
        let scores = PhotoScores()
        DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
            guard !job.isStopped else { return }
            autoreleasepool { scores.set(measure(candidates[i]), for: candidates[i]) }
        }
        var scored: [(id: String, sharpness: Double?)] = []
        for id in candidates {
            scored.append((id: id, sharpness: scores.score(for: id)))
        }
        return PhotoSharpness.sharpest(scored, count: maxPhotos)
    }

    // MARK: One photo

    /// The words in one photo or clip, each line once. A photo is read as it is; a clip has no still
    /// of its own, so it's read in its sharpest frames; a Live Photo in its still and then its own
    /// clip's frames (`PhotoFrames`). The still's words are kept as soon as they're read, so
    /// running out of time among the frames loses only the frames.
    @Sendable static func readPhoto(_ id: String, job: PhotoTextJob) -> [String] {
        guard let asset = PhotoFrames.asset(id), !job.isStopped else { return [] }
        var lines: [String] = []
        func read(_ picture: CGImage, _ orientation: CGImagePropertyOrientation) {
            guard !job.isStopped else { return }
            let request = DeepvisionTextReader.request()
            job.perform(request, on: VNImageRequestHandler(cgImage: picture, orientation: orientation))
            for line in DeepvisionTextReader.lines(from: request) where !lines.contains(line) { lines.append(line) }
        }
        if asset.mediaType != .video, let image = smallImage(asset, side: longSide), let picture = image.cgImage {
            read(picture, .init(image.imageOrientation))
            job.add(lines, for: id)
        }
        let frames = PhotoFrames.keyframes(of: asset, giveUp: { job.isStopped })
        for frame in frames { read(frame, .up) }
        // A clip that couldn't be opened in time still has the one frame the library shows for it.
        if frames.isEmpty, asset.mediaType == .video, let image = smallImage(asset, side: longSide),
           let picture = image.cgImage {
            read(picture, .init(image.imageOrientation))
        }
        return lines
    }

    /// The closer read of one photo or clip (`DeepvisionTextReader.Depth.closer`): a photo's still,
    /// bigger and for smaller letters; a clip in the frames already found for it. When the words
    /// (`alreadyRead`, and what this read finds) look mirrored (`PlaceText.looksMirrored`: a selfie
    /// in a lift's mirror), each picture is read once more the other way round. What's read the
    /// first way is kept as soon as it's read, so running out of time loses only the second.
    @Sendable static func readPhotoCloser(_ id: String, alreadyRead: [String], job: PhotoTextJob) -> [String] {
        guard let asset = PhotoFrames.asset(id), !job.isStopped else { return [] }
        var lines: [String] = []
        func read(_ picture: CGImage, _ orientation: CGImagePropertyOrientation) {
            guard !job.isStopped else { return }
            let request = DeepvisionTextReader.request(.closer)
            job.perform(request, on: VNImageRequestHandler(cgImage: picture, orientation: orientation))
            for line in DeepvisionTextReader.lines(from: request) where !lines.contains(line) { lines.append(line) }
        }
        var pictures: [(picture: CGImage, orientation: CGImagePropertyOrientation)] = []
        if asset.mediaType != .video, let image = smallImage(asset, side: closerLongSide), let picture = image.cgImage {
            pictures.append((picture, CGImagePropertyOrientation(image.imageOrientation)))
        } else if asset.mediaType == .video {
            for frame in PhotoFrames.keyframes(of: asset, giveUp: { job.isStopped }) {
                pictures.append((frame, CGImagePropertyOrientation.up))
            }
        }
        for look in pictures { read(look.picture, look.orientation) }
        job.add(lines, for: id)
        if PlaceText.looksMirrored(alreadyRead + lines) {
            for look in pictures { read(look.picture, DeepvisionTextReader.mirrored(look.orientation)) }
        }
        return lines
    }

    /// How sharp the photo is (`PhotoSharpness.score`), from a small copy. Nil when it's gone or
    /// only in iCloud. A clip is measured by the still frame the library shows for it.
    @Sendable static func sharpness(_ id: String) -> Double? {
        guard let asset = PhotoFrames.asset(id), let picture = smallImage(asset, side: measureSide)?.cgImage else { return nil }
        return DeepvisionImage.sharpness(picture)
    }

    /// The photo with its long side at `side`. Nil when it's only in iCloud: a guess isn't worth
    /// a download.
    static func smallImage(_ asset: PHAsset, side: CGFloat) -> UIImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        var found: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: .aspectFit, options: options) { image, _ in found = image }
        return found
    }
}

/// How sharp each of a stop's photos is, filled in from several threads.
private final class PhotoScores: @unchecked Sendable {
    private let lock = NSLock()
    private var scores: [String: Double] = [:]

    func set(_ score: Double?, for id: String) {
        lock.lock(); defer { lock.unlock() }
        scores[id] = score
    }

    func score(for id: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        return scores[id]
    }
}

/// One stop's reading: the lines so far, and a way to stop it from another thread.
final class PhotoTextJob: @unchecked Sendable {
    private let lock = NSLock()
    /// By the photo's place among the ones read, so they come back in the order taken.
    private var lines: [Int: [String]] = [:]
    /// Each photo's place among the ones being read, by its id (`expect`).
    private var places: [String: Int] = [:]
    private var stopped = false
    /// The photos being read right now.
    private var current: [VNRequest] = []

    var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    /// Keeps a photo's lines, unless the reading has stopped.
    func add(_ photo: [String], at index: Int = 0) {
        lock.lock(); defer { lock.unlock() }
        if !stopped, !photo.isEmpty { lines[index] = photo }
    }

    /// The photos about to be read, in the order they were taken, so a photo's words can be kept
    /// by its id while it's still being read (`add(_:for:)`).
    func expect(_ photoIds: [String]) {
        lock.lock(); defer { lock.unlock() }
        places = Dictionary(photoIds.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Keeps what's been read of a photo so far, by its id. Nothing for a photo that wasn't expected.
    func add(_ photo: [String], for id: String) {
        lock.lock(); defer { lock.unlock() }
        if !stopped, !photo.isEmpty, let index = places[id] { lines[index] = photo }
    }

    /// Ends the reading, cancelling the photos in progress. Returns the lines read until now, in
    /// the order the photos were taken.
    @discardableResult
    func stop() -> [[String]] {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        for request in current { request.cancel() }
        current = []
        return lines.keys.sorted().compactMap { lines[$0] }
    }

    /// Runs `request` unless the reading has stopped. A photo Vision can't read has no results.
    func perform(_ request: VNRequest, on handler: VNImageRequestHandler) {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        current.append(request)
        lock.unlock()
        try? handler.perform([request])
        lock.lock()
        current.removeAll { $0 === request }
        lock.unlock()
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - Clips and Live Photos

/// The frames of a video clip, and of the short clip inside a Live Photo, that are read like
/// photos: its sharpest few (`DeepvisionVideo.keyframes`, as the harness picks them). Only a clip
/// that's on the phone is opened; one kept in iCloud isn't worth a download for a guess.
///
/// Frames are looked at and dropped. The few found last are held in memory for a moment, so the
/// words and the scene come from one look at a clip; nothing is written anywhere but the copy of a
/// Live Photo's clip that AVFoundation needs to open it, which is removed as soon as it's read.
enum PhotoFrames {
    /// The longest a clip's frames are waited for, in seconds.
    static let patience: TimeInterval = 2
    /// The long side frames are shrunk to: what words are read at, which the scene is fine with.
    static let longSide = DeepvisionTextReader.longSide

    static func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// There are frames to read in it: a video clip, or a Live Photo.
    static func hasClip(_ asset: PHAsset) -> Bool {
        asset.mediaType == .video || (asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive))
    }

    /// The sharpest frames of `asset`'s clip, in the order they come. Empty for a plain photo, for
    /// a clip that can't be opened, and when `giveUp` says so or `patience` runs out first.
    /// It waits, so it's only ever called from a queue of its own: never the main thread.
    static func keyframes(of asset: PHAsset, patience: TimeInterval = PhotoFrames.patience,
                          giveUp: () -> Bool = { false }) -> [CGImage] {
        guard hasClip(asset) else { return [] }
        let id = asset.localIdentifier
        if let found = recent.object(forKey: id as NSString) { return found.images }
        let load = begin(id)
        let deadline = Date().addingTimeInterval(patience)
        while load.done.wait(timeout: .now() + 0.05) == .timedOut {
            if giveUp() || Date() >= deadline { return [] }
        }
        return load.images
    }

    /// The picture upright, as Vision's halves need it (`DeepvisionSceneReader.scene`).
    static func upright(_ image: UIImage) -> CGImage? {
        guard image.imageOrientation != .up else { return image.cgImage }
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    // MARK: One clip at a time

    private final class Frames {
        let images: [CGImage]
        init(_ images: [CGImage]) { self.images = images }
    }

    /// One clip being opened: whoever asks for it meanwhile waits for the same frames.
    private final class Load: @unchecked Sendable {
        let done = DispatchGroup()
        private let lock = NSLock()
        private var found: [CGImage] = []
        init() { done.enter() }
        var images: [CGImage] { lock.lock(); defer { lock.unlock() }; return found }
        func finish(_ images: [CGImage]) {
            lock.lock()
            found = images
            lock.unlock()
            done.leave()
        }
    }

    private static let recent: NSCache<NSString, Frames> = {
        let cache = NSCache<NSString, Frames>()
        cache.countLimit = 12
        return cache
    }()
    private static let lock = NSLock()
    private static var loading: [String: Load] = [:]

    private static func begin(_ id: String) -> Load {
        lock.lock(); defer { lock.unlock() }
        if let running = loading[id] { return running }
        let load = Load()
        loading[id] = load
        Task.detached(priority: .userInitiated) {
            let images = await frames(id)
            finished(id, load, images)
        }
        return load
    }

    private static func finished(_ id: String, _ load: Load, _ images: [CGImage]) {
        recent.setObject(Frames(images), forKey: id as NSString)
        lock.lock()
        loading[id] = nil
        lock.unlock()
        load.finish(images)
    }

    private static func frames(_ id: String) async -> [CGImage] {
        guard let asset = asset(id) else { return [] }
        if asset.mediaType == .video {
            guard let clip = await video(asset) else { return [] }
            return await DeepvisionVideo.keyframes(of: clip, longSide: longSide).map(\.image)
        }
        // A Live Photo's clip is a resource of the photo, not a file: it's copied out to be opened,
        // and the copy removed.
        guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .pairedVideo }) else {
            return []
        }
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("lore-live-photo-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: copy) }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: copy, options: options)
        } catch {
            return []
        }
        return await DeepvisionVideo.keyframes(copy, longSide: longSide).map(\.image)
    }

    /// The clip itself, when it's on the phone.
    private static func video(_ asset: PHAsset) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.version = .current
        return await withCheckedContinuation { (cont: CheckedContinuation<AVAsset?, Never>) in
            let once = ResumeOnce()
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { clip, _, _ in
                guard once.claim() else { return }
                cont.resume(returning: clip)
            }
        }
    }
}

// MARK: - What the photos show

/// What a stop's photos and clips look like, or a test's fake.
protocol PhotoSceneReading: Sendable {
    /// One scene for each photo or clip that was looked at (a clip's frames, and a Live Photo's,
    /// count as one picture). Ones that can't be opened, or that there was no time for, are left
    /// out. `alone`: the photo might be a stop all by itself, so it's looked at past the faces in
    /// it, for the seat and the dashboard behind a cab selfie.
    func scenes(of mediaIds: [String], alone: Bool) async -> [PhotoScene]
}

/// Asks Vision what a stop's photos show (`DeepvisionSceneReader`, the same code the harness
/// runs), on the phone: a few of them, spread across the stay, side by side and within a budget.
/// LoreCore turns the labels into kinds of scene and weighs them (`DeepvisionScene`). The labels
/// are used for the guess and dropped: never saved, logged or uploaded.
struct PhotoSceneReader: PhotoSceneReading {
    /// The long side photos are shrunk to before they're looked at (`DeepvisionSceneReader.longSide`).
    static let longSide = CGFloat(DeepvisionSceneReader.longSide)

    /// The longest a stop's photos may take, in seconds. Then the guess goes on with what was seen.
    var budget: TimeInterval = 0.8
    /// Looks at one photo or clip.
    var look: @Sendable (String, Bool, PhotoSceneJob) -> PhotoScene? = PhotoSceneReader.lookAt

    private static let queue = DispatchQueue(label: "lore.photo-scene", qos: .userInitiated, attributes: .concurrent)

    func scenes(of mediaIds: [String], alone: Bool) async -> [PhotoScene] {
        let candidates = PhotoSharpness.toMeasure(mediaIds)
        guard !candidates.isEmpty else { return [] }
        let job = PhotoSceneJob(order: candidates)
        let look = self.look
        let budget = self.budget
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<[PhotoScene], Never>) in
                let once = ResumeOnce()
                let finish: @Sendable () -> Void = {
                    guard once.claim() else { return }
                    cont.resume(returning: job.stop())
                }
                Self.queue.async {
                    DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
                        guard !job.isStopped else { return }
                        autoreleasepool { job.keep(look(candidates[i], alone, job)) }
                    }
                    finish()
                }
                // Out of time, even if a photo is still being looked at.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + budget, execute: finish)
            }
        } onCancel: {
            job.stop()
        }
    }

    /// One photo or clip's scene: a photo's still, then the frames of its clip, pooled. The still's
    /// scene is kept as soon as it's seen, so running out of time among the frames loses only them.
    @Sendable static func lookAt(_ id: String, alone: Bool, job: PhotoSceneJob) -> PhotoScene? {
        guard let asset = PhotoFrames.asset(id), !job.isStopped else { return nil }
        var seen: [PhotoScene] = []
        func look(_ picture: CGImage) {
            guard !job.isStopped,
                  let scene = try? DeepvisionSceneReader.scene(of: picture, photoId: id, lookPastPeople: alone) else { return }
            seen.append(scene)
        }
        if asset.mediaType != .video, let image = PhotoTextReader.smallImage(asset, side: longSide),
           let picture = PhotoFrames.upright(image) {
            look(picture)
            job.keep(DeepvisionSceneReader.pooling(seen, photoId: id))
        }
        let frames = PhotoFrames.keyframes(of: asset, giveUp: { job.isStopped })
        for frame in frames { look(frame) }
        // A clip that couldn't be opened in time still has the one frame the library shows for it.
        if frames.isEmpty, asset.mediaType == .video, let image = PhotoTextReader.smallImage(asset, side: longSide),
           let picture = PhotoFrames.upright(image) {
            look(picture)
        }
        return DeepvisionSceneReader.pooling(seen, photoId: id)
    }
}

/// One stop's looking: the scenes so far, and a way to stop it from another thread.
final class PhotoSceneJob: @unchecked Sendable {
    private let lock = NSLock()
    private let order: [String]
    private var scenes: [String: PhotoScene] = [:]
    private var stopped = false

    /// `order`: the photos being looked at, in the order they were taken.
    init(order: [String] = []) { self.order = order }

    var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    /// Keeps a photo's scene (the latest replaces an earlier one), unless the looking has stopped.
    func keep(_ scene: PhotoScene?) {
        lock.lock(); defer { lock.unlock() }
        if !stopped, let scene { scenes[scene.photoId] = scene }
    }

    /// Ends the looking. Returns the scenes seen until now, in the order the photos were taken.
    @discardableResult
    func stop() -> [PhotoScene] {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        return order.compactMap { scenes[$0] }
    }
}
