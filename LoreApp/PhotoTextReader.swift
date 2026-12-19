import UIKit
import Photos
import Vision
import LoreCore

// Reads the words in a few of a stop's photos, on the phone, so a sign or a menu can name the place
// (`PlaceText` in LoreCore does the matching). Vision runs on the phone, only photos already on it
// are read, and the words are used for the guess and dropped: never saved, logged or uploaded.

/// The text in a stop's photos, or a test's fake.
protocol PhotoTextReading: Sendable {
    /// For each photo read, its lines from the top down. Photos that can't be read, or that there
    /// was no time for, are left out.
    func text(in photoIds: [String]) async -> [[String]]
}

struct PhotoTextReader: PhotoTextReading {
    /// A stop's first photo, its last and one between: signs are mostly photographed on the way in
    /// or out, and menus in the middle.
    static let maxPhotos = 3
    /// The long side photos are shrunk to before reading. A sign's letters are often 2% of a
    /// photo's height: about 25 pixels tall here, which reads well. At 400 pixels they'd be 8, too
    /// small to read, and a full 12-megapixel photo has ten times the pixels to go through.
    static let longSide: CGFloat = 1280
    /// The smallest text to look for, as a share of the photo's height.
    static let minTextHeight: Float = 0.02
    /// Below this, Vision is guessing at the letters.
    static let minConfidence: Float = 0.3

    /// The longest a stop's photos may take, in seconds. Then the guess goes on with what was read.
    var budget: TimeInterval = 1.5
    /// Reads one photo, on `queue`.
    var read: @Sendable (String, PhotoTextJob) -> [String] = PhotoTextReader.readPhoto

    /// One photo at a time, off the main thread, however many stops ask.
    private static let queue = DispatchQueue(label: "lore.photo-text", qos: .userInitiated)

    func text(in photoIds: [String]) async -> [[String]] {
        let picked = NightDraftRules.pickPhotos(photoIds, max: Self.maxPhotos)
        guard !picked.isEmpty else { return [] }
        let job = PhotoTextJob()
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
                    for id in picked where !job.isStopped {
                        autoreleasepool { job.add(read(id, job)) }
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

    // MARK: One photo

    @Sendable static func readPhoto(_ id: String, job: PhotoTextJob) -> [String] {
        guard let image = smallImage(id), let picture = image.cgImage, !job.isStopped else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // It turns names into dictionary words.
        request.usesLanguageCorrection = false
        request.minimumTextHeight = minTextHeight
        job.perform(request, on: VNImageRequestHandler(cgImage: picture, orientation: .init(image.imageOrientation)))
        return (request.results ?? [])
            // Vision measures from the bottom up.
            .sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
            .compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence >= minConfidence }
            .map(\.string)
    }

    /// The photo at `longSide`. Nil when it's only in iCloud: a guess isn't worth a download.
    private static func smallImage(_ id: String) -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        var found: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: longSide, height: longSide),
                                              contentMode: .aspectFit, options: options) { image, _ in found = image }
        return found
    }
}

/// One stop's reading: the lines so far, and a way to stop it from another thread.
final class PhotoTextJob: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [[String]] = []
    private var stopped = false
    private var current: VNRequest?

    var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    /// Keeps a photo's lines, unless the reading has stopped.
    func add(_ photo: [String]) {
        lock.lock(); defer { lock.unlock() }
        if !stopped, !photo.isEmpty { lines.append(photo) }
    }

    /// Ends the reading, cancelling the photo in progress. Returns the lines read until now.
    @discardableResult
    func stop() -> [[String]] {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        current?.cancel()
        current = nil
        return lines
    }

    /// Runs `request` unless the reading has stopped. A photo Vision can't read has no results.
    func perform(_ request: VNRequest, on handler: VNImageRequestHandler) {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        current = request
        lock.unlock()
        try? handler.perform([request])
        lock.lock()
        current = nil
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
