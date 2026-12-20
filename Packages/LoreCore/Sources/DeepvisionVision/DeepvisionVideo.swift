import AVFoundation
import CoreGraphics
import Foundation
import LoreCore

// MARK: - Deepvision's eyes: video clips
//
// A clip counts as one of a night's photos: when and where it was taken. AVFoundation reads the
// file's QuickTime metadata here, and `VideoFileMetadata` (LoreCore) turns it into values. Its
// sharpest few frames can be pulled out (`keyframes`) to read like photos, for words and for the
// scene; so can the short clip inside a Live Photo. Nothing is kept, logged or sent.
//
// No UIKit and no AppKit, so it builds for the phone and for a Mac's command line alike.

public enum DeepvisionVideo {
    /// The files a photo folder is read for as clips.
    public static let videoExtensions = HarnessMediaKind.videoExtensions

    /// When and where the clip at `url` says it was taken (its ISO 6709 location, its horizontal
    /// accuracy and its creation date). Nil when the file isn't a video AVFoundation can open.
    /// `timeZone` reads a creation date that doesn't say its own offset.
    public static func metadata(_ url: URL, timeZone: TimeZone? = nil) async -> PhotoFileMetadata? {
        let asset = AVURLAsset(url: url)
        guard let playable = try? await asset.load(.isReadable), playable else { return nil }
        var items = (try? await asset.load(.metadata)) ?? []
        items += (try? await asset.load(.commonMetadata)) ?? []

        func string(_ identifiers: [AVMetadataIdentifier]) async -> String? {
            for identifier in identifiers {
                for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                    if let text = try? await item.load(.stringValue), !text.isEmpty { return text }
                }
            }
            return nil
        }
        let location = await string([.quickTimeMetadataLocationISO6709, .commonIdentifierLocation,
                                     .quickTimeUserDataLocationISO6709])
        let created = await string([.quickTimeMetadataCreationDate, .commonIdentifierCreationDate])
        var accuracy: Any?
        let accuracyKey = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime.location.accuracy.horizontal")
        for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: accuracyKey) {
            if let number = try? await item.load(.numberValue) {
                accuracy = number.doubleValue
            } else if let text = try? await item.load(.stringValue) {
                accuracy = text
            }
        }
        var fallback: Date?
        if let creation = try? await asset.load(.creationDate) { fallback = try? await creation.load(.dateValue) }
        return VideoFileMetadata.parse(location: location, creationDate: created, fallbackDate: fallback,
                                       horizontalAccuracy: accuracy, timeZone: timeZone)
    }

    /// One frame of a clip, worth reading.
    public struct Keyframe: @unchecked Sendable {
        /// Upright, its long side at most what was asked for.
        public let image: CGImage
        /// Seconds from the clip's start.
        public let time: Double
        /// How sharp it is (`PhotoSharpness.score`). Nil when it couldn't be measured.
        public let sharpness: Double?
    }

    /// The sharpest few frames of the clip at `url`, in the order they come: several are pulled
    /// out across the clip (`VideoKeyframes.times`), measured, and the `count` sharpest that aren't
    /// the same picture twice are kept (`VideoKeyframes.sharpest`). They're read like photos, for
    /// words and for the scene. Empty when the file isn't a clip, or no frame can be made.
    public static func keyframes(_ url: URL, count: Int = VideoKeyframes.keep, longSide: Int) async -> [Keyframe] {
        await keyframes(of: AVURLAsset(url: url), count: count, longSide: longSide)
    }

    /// The same for an asset already open: the phone's photo library hands a clip over as one.
    public static func keyframes(of asset: AVAsset, count: Int = VideoKeyframes.keep, longSide: Int) async -> [Keyframe] {
        guard count > 0, let duration = try? await asset.load(.duration), duration.seconds.isFinite,
              duration.seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: longSide, height: longSide)
        // Near enough is fine, and much quicker than decoding to the exact frame.
        let tolerance = CMTime(seconds: max(0.05, duration.seconds / Double(VideoKeyframes.candidates * 2)),
                               preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var frames: [Keyframe] = []
        for seconds in VideoKeyframes.times(duration: duration.seconds) {
            guard let made = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) else { continue }
            let actual = made.actualTime.seconds.isFinite ? made.actualTime.seconds : seconds
            // Two times can land on the same frame of a short clip.
            guard !frames.contains(where: { abs($0.time - actual) < 0.01 }) else { continue }
            frames.append(Keyframe(image: made.image, time: actual, sharpness: DeepvisionImage.sharpness(made.image)))
        }
        return VideoKeyframes.sharpest(frames.map { (time: $0.time, sharpness: $0.sharpness) },
                                       duration: duration.seconds, count: count).map { frames[$0] }
    }

    /// How long the clip at `url` runs, in seconds. Nil when it isn't a clip.
    public static func duration(_ url: URL) async -> Double? {
        guard let duration = try? await AVURLAsset(url: url).load(.duration), duration.seconds.isFinite else { return nil }
        return duration.seconds
    }

    /// One upright frame from the middle of the clip, its long side at most `longSide`: something to
    /// read for words. Nil when a frame can't be made.
    public static func frame(_ url: URL, longSide: Int) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: longSide, height: longSide)
        let middle = CMTime(seconds: max(0, duration.seconds / 2), preferredTimescale: 600)
        return try? await generator.image(at: duration.seconds.isFinite ? middle : .zero).image
    }
}
