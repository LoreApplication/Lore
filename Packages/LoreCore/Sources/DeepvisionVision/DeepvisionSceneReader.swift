import CoreGraphics
import Foundation
import ImageIO
import LoreCore
import Vision

// MARK: - Deepvision's eyes: what a picture is of
//
// Asks Vision what one photo (or one frame of a clip) shows, on the device: "plate", "cocktail",
// "nightclub", "bedroom", "tower", "dashboard" (`VNClassifyImageRequest`). LoreCore turns those
// labels into six general kinds of scene and weighs them (`DeepvisionScene`). The app
// (PhotoSceneReader) and the test harness both call this, so a harness run sees a photo exactly as
// the phone would.
//
// The labels go back to the caller and nowhere else: never stored, logged or sent.

public enum DeepvisionSceneReader {
    /// The long side pictures are shrunk to before they're looked at. Vision's classifier works on
    /// a small picture anyway; this keeps the halves of a selfie big enough to see a dashboard in.
    public static let longSide = 768

    /// What Vision says `image` shows, surest first, guesses left out
    /// (`DeepvisionScene.minConfidence`). Throws when Vision can't classify pictures here at all.
    public static func labels(in image: CGImage, orientation: CGImagePropertyOrientation = .up) throws -> [SceneLabel] {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        return labels(from: request)
    }

    /// What a finished request found.
    public static func labels(from request: VNClassifyImageRequest) -> [SceneLabel] {
        (request.results ?? [])
            .filter { Double($0.confidence) >= DeepvisionScene.minConfidence }
            .sorted { $0.confidence > $1.confidence }
            .map { SceneLabel($0.identifier, Double($0.confidence)) }
    }

    /// One picture's scene. With `lookPastPeople`, a picture that's mostly people is looked at
    /// again in halves, for what's behind them: only "inside a vehicle" is taken from those
    /// (`DeepvisionScene.lookingPastPeople`). That's four more looks, so it's only asked for a photo
    /// that might be a stop all by itself, where "was this a ride?" is the question.
    /// Only an upright picture is cut in halves; every caller hands one over.
    public static func scene(of image: CGImage, photoId: String, lookPastPeople: Bool = false,
                             orientation: CGImagePropertyOrientation = .up) throws -> PhotoScene {
        let whole = try labels(in: image, orientation: orientation)
        guard lookPastPeople, orientation == .up, DeepvisionScene.isMostlyPeople(whole) else {
            return PhotoScene(photoId: photoId, labels: whole)
        }
        let parts = halves(of: image).compactMap { try? labels(in: $0) }
        return PhotoScene(photoId: photoId, scores: DeepvisionScene.lookingPastPeople(whole: whole, parts: parts))
    }

    /// The top, bottom, left and right halves of a picture. None for one too small to cut.
    static func halves(of image: CGImage) -> [CGImage] {
        let w = image.width, h = image.height
        guard w >= 64, h >= 64 else { return [] }
        return [CGRect(x: 0, y: 0, width: w, height: h / 2), CGRect(x: 0, y: h / 2, width: w, height: h - h / 2),
                CGRect(x: 0, y: 0, width: w / 2, height: h), CGRect(x: w / 2, y: 0, width: w - w / 2, height: h)]
            .compactMap { image.cropping(to: $0) }
    }

    /// Several frames of one clip as one picture's scene: the surest sighting of each kind.
    public static func pooling(_ frames: [PhotoScene], photoId: String) -> PhotoScene? {
        guard !frames.isEmpty else { return nil }
        var scores: [SceneCategory: Double] = [:]
        for frame in frames {
            for (category, score) in frame.scores { scores[category] = max(scores[category] ?? 0, score) }
        }
        return PhotoScene(photoId: photoId, scores: scores)
    }
}
