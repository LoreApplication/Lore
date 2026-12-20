import AVFoundation
import CoreGraphics
import Foundation
import LoreCore

// MARK: - Deepvision's eyes: video clips
//
// A clip counts as one of a night's photos: when and where it was taken. AVFoundation reads the
// file's QuickTime metadata here, and `VideoFileMetadata` (LoreCore) turns it into values. One
// frame can be pulled out to read for words, like a photo. Nothing is kept, logged or sent.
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
