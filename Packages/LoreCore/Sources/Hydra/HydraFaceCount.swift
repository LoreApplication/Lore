import CoreGraphics
import Foundation
import ImageIO
import Vision

// MARK: - Hydra V2
//
// Hydra counts the faces in a photo, on the phone, and that's all: "at least two" is what makes "Who was
// there?" say "Looks like you were out with people" (LoreCore's `FacesAsk`). V1 was the same count inside
// Deepvision, the engine that guesses places. V2 (Dec 30, 2026) is a module of its own: it knows
// nothing of places, and Deepvision V6 isn't told about faces. Neither imports the other, straight or through
// something else, so Hydra doesn't import LoreCore either: Deepvision's scorer lives there
// (`HydraBoundaryTests`).
//
// "Hydra" and "V2" are names for people working on Lore. They aren't stored or sent, and what a user reads
// only ever says that Lore counts faces on your phone.

/// How many faces are in one photo, on the device, and nothing else about them: Apple's face rectangles
/// are counted and dropped. No print, no cut-out, nobody is told apart. The number goes back to the
/// caller; nothing here keeps, logs or sends it.
public enum HydraFaceCount {
    /// A face smaller than this share of the photo's height is someone in the background, not who you
    /// were with.
    public static let minFaceHeight = 0.06

    /// Zero with no faces. Throws when Vision can't look for faces here at all.
    public static func faces(in image: CGImage, orientation: CGImagePropertyOrientation = .up) throws -> Int {
        let find = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([find])
        return count(heights: (find.results ?? []).map { Double($0.boundingBox.height) })
    }

    /// The faces big enough to count, from each one's share of the photo's height.
    public static func count(heights: [Double]) -> Int {
        heights.filter { $0 >= minFaceHeight }.count
    }
}
