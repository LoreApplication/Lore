import CoreGraphics
import Foundation
import ImageIO
import Vision

// MARK: - Deepvision's eyes: words
//
// Reads the words in one photo, on the device, so a sign or a menu can name the place
// (`PlaceText` in LoreCore does the matching). The words go back to the caller and nowhere else.

public enum DeepvisionTextReader {
    /// The long side photos are shrunk to before reading. A sign's letters are often 2% of a
    /// photo's height: about 25 pixels tall here, which reads well. At 400 pixels they'd be 8, too
    /// small to read, and a full 12-megapixel photo has ten times the pixels to go through.
    public static let longSide = 1280
    /// The smallest text to look for, as a share of the photo's height.
    public static let minTextHeight: Float = 0.02
    /// Below this, Vision is guessing at the letters.
    public static let minConfidence: Float = 0.3

    /// A request set up the one way Deepvision reads photos.
    public static func request() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // It turns names into dictionary words.
        request.usesLanguageCorrection = false
        request.minimumTextHeight = minTextHeight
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
    public static func lines(in image: CGImage, orientation: CGImagePropertyOrientation = .up) throws -> [String] {
        let request = request()
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        return lines(from: request)
    }
}
