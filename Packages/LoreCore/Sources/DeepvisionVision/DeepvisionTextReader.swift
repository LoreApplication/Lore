import CoreGraphics
import Foundation
import ImageIO
import LoreCore
import Vision

// MARK: - Deepvision's eyes: words
//
// Reads the words in one photo, on the device (Apple's Vision, `VNRecognizeTextRequest`), so a
// sign or a menu can name the place (`PlaceText` in LoreCore does the matching). The words go back
// to the caller and nowhere else: nothing here keeps, logs or sends them, and nothing is asked of
// a server, so a read costs nothing.
//
// Two depths. Every stop gets the standard read of its sharpest photos. A stop the guess is still
// unsure of gets one closer read of the same photos (`DeepvisionCloserRead` in LoreCore decides):
// bigger, looking for smaller letters, and once more the other way round when the words so far
// look mirrored (a selfie in a lift's mirror, a front camera that flips).

public enum DeepvisionTextReader {
    /// How hard to look.
    public enum Depth: Sendable {
        /// Every stop: the photo shrunk to `longSide`, letters from 2% of its height.
        case standard
        /// A stop the first guess left unsure: twice the size, letters from under 1% of its
        /// height. About four times the work, so only ever for a couple of photos.
        case closer
    }

    /// The long side photos are shrunk to before reading. A sign's letters are often 2% of a
    /// photo's height: about 25 pixels tall here, which reads well. At 400 pixels they'd be 8, too
    /// small to read, and a full 12-megapixel photo has ten times the pixels to go through.
    public static let longSide = 1280
    /// The smallest text to look for, as a share of the photo's height.
    public static let minTextHeight: Float = 0.02
    /// The closer read's long side: an awning across the room, the name at the top of a menu.
    public static let closerLongSide = 2560
    /// The smallest text the closer read looks for: about 20 pixels tall at `closerLongSide`.
    public static let closerMinTextHeight: Float = 0.008
    /// Below this, Vision is guessing at the letters.
    public static let minConfidence: Float = 0.3

    /// The long side a photo is shrunk to for a read at `depth`.
    public static func longSide(_ depth: Depth) -> Int {
        depth == .closer ? closerLongSide : longSide
    }

    /// A request set up the one way Deepvision reads photos at `depth`: Vision's accurate
    /// recognizer both times (the fast one misreads the stylised letters signs are made of).
    public static func request(_ depth: Depth = .standard) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // It turns names into dictionary words.
        request.usesLanguageCorrection = false
        request.minimumTextHeight = depth == .closer ? closerMinTextHeight : minTextHeight
        return request
    }

    /// What a finished request read: the lines from the top down, guesses left out.
    public static func lines(from request: VNRecognizeTextRequest) -> [String] {
        (request.results ?? [])
            // Vision measures from the bottom up.
            .sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
            .compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence >= minConfidence }
            .map(\.string)
    }

    /// The lines in `image`, from the top down. Empty when there are none. Throws when Vision
    /// can't read text here at all.
    public static func lines(in image: CGImage, orientation: CGImagePropertyOrientation = .up,
                             depth: Depth = .standard) throws -> [String] {
        let request = request(depth)
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        return lines(from: request)
    }

    /// The closer read of `image`: its lines at `Depth.closer`, and, when `alreadyRead` (what the
    /// standard read found) or those lines look mirrored (`PlaceText.looksMirrored`), its lines
    /// read the other way round as well. Each line once, in the order read.
    public static func closerLines(in image: CGImage, orientation: CGImagePropertyOrientation = .up,
                                   alreadyRead: [String] = []) throws -> [String] {
        var lines = try self.lines(in: image, orientation: orientation, depth: .closer)
        if PlaceText.looksMirrored(alreadyRead + lines) {
            for line in try self.lines(in: image, orientation: mirrored(orientation), depth: .closer)
            where !lines.contains(line) {
                lines.append(line)
            }
        }
        return lines
    }

    /// `orientation` flipped left to right: how to hand Vision a picture of a mirror.
    public static func mirrored(_ orientation: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .upMirrored
        case .upMirrored: return .up
        case .down: return .downMirrored
        case .downMirrored: return .down
        // A turned picture flipped left to right is the other turn, mirrored (EXIF 6 and 5, 8 and 7).
        case .right: return .leftMirrored
        case .leftMirrored: return .right
        case .left: return .rightMirrored
        case .rightMirrored: return .left
        }
    }
}
