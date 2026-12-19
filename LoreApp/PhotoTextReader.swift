import UIKit
import Photos
import Vision
import LoreCore
import DeepvisionVision

// Reads the words in a stop's sharpest photos, on the phone, so a sign or a menu can name the place
// (`PlaceText` in LoreCore does the matching, and Deepvision weighs it with the stop's other hints).
// Vision runs on the phone (`DeepvisionTextReader`, the same code the Deepvision test harness
// runs), only photos already on it are read, and the words are used for the guess and dropped:
// never saved, logged or uploaded.

/// The text in a stop's photos, or a test's fake.
protocol PhotoTextReading: Sendable {
    /// For each photo read, its lines from the top down. Photos that can't be read, or that there
    /// was no time for, are left out.
    func text(in photoIds: [String]) async -> [[String]]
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

    /// Off the main thread, a stop's photos side by side.
    private static let queue = DispatchQueue(label: "lore.photo-text", qos: .userInitiated, attributes: .concurrent)

    func text(in photoIds: [String]) async -> [[String]] {
        // A few spread across the stay (its first, its last and some between): signs are mostly
        // photographed on the way in or out, and menus in the middle.
        let candidates = PhotoSharpness.toMeasure(photoIds)
        guard !candidates.isEmpty else { return [] }
        let job = PhotoTextJob()
        let measure = self.measure
        let read = self.read
        let budget = self.budget
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<[[String]], Never>) in
                let once = ResumeOnce()
                let finish: @Sendable () -> Void = {
                    guard once.claim() else { return }
                    cont.resume(returning: job.stop())
                }
                Self.queue.async {
                    let reading = Self.pick(candidates, job: job, measure: measure)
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

    @Sendable static func readPhoto(_ id: String, job: PhotoTextJob) -> [String] {
        guard let image = smallImage(id, side: longSide), let picture = image.cgImage, !job.isStopped else { return [] }
        let request = DeepvisionTextReader.request()
        job.perform(request, on: VNImageRequestHandler(cgImage: picture, orientation: .init(image.imageOrientation)))
        return DeepvisionTextReader.lines(from: request)
    }

    /// How sharp the photo is (`PhotoSharpness.score`), from a small copy. Nil when it's gone or
    /// only in iCloud.
    @Sendable static func sharpness(_ id: String) -> Double? {
        guard let picture = smallImage(id, side: measureSide)?.cgImage else { return nil }
        return DeepvisionImage.sharpness(picture)
    }

    /// The photo with its long side at `side`. Nil when it's only in iCloud: a guess isn't worth
    /// a download.
    private static func smallImage(_ id: String, side: CGFloat) -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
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
