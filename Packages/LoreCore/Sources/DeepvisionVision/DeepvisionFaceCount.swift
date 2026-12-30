import CoreGraphics
import Foundation
import ImageIO
import Vision

/// How many faces are in one photo, on the device, and nothing else about them: Apple's face rectangles
/// are counted and dropped. No print, no cut-out, nobody is told apart (`DeepvisionFaceReader` does that,
/// for the harness). The number goes back to the caller; nothing here keeps, logs or sends it.
public enum DeepvisionFaceCount {
    /// Zero with no faces. Someone small in the background isn't who you were with
    /// (`DeepvisionFaceReader.minFaceHeight`). Throws when Vision can't look for faces here at all.
    public static func faces(in image: CGImage, orientation: CGImagePropertyOrientation = .up) throws -> Int {
        let find = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([find])
        return count(heights: (find.results ?? []).map { Double($0.boundingBox.height) })
    }

    /// The faces big enough to count, from each one's share of the photo's height.
    public static func count(heights: [Double]) -> Int {
        heights.filter { $0 >= DeepvisionFaceReader.minFaceHeight }.count
    }
}
