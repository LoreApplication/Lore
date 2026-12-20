import CoreGraphics
import Foundation
import ImageIO
import LoreCore
import Vision

// MARK: - Deepvision's eyes: faces
//
// Finds the faces in one photo and makes a print of each (numbers that are close for faces that
// look alike), on the device, so `FaceGroupSuggest` can tell "the same two people are in these
// photos". It never says who anyone is. The prints go back to the caller in memory; `FacePrint`
// can't be saved.
//
// Apple's Vision has no public "is this the same person" call. So each face is cut out of the
// photo and given Vision's general picture print. That's good at "these two cut-outs look alike"
// and weaker than a real face match: lighting and angle can split one person in two. It's why the
// result is only ever a count ("2 people in two or more photos") that nudges a suggestion.

public enum DeepvisionFaceReader {
    /// The long side photos are shrunk to before faces are looked for.
    public static let longSide = 1280
    /// The most faces printed per photo. A crowd shot isn't who you were with.
    public static let maxFacesPerPhoto = 6
    /// A face smaller than this share of the photo's height is someone in the background.
    public static let minFaceHeight = 0.06
    /// How much of the photo around the face is kept in its cut-out, as a share of the face's
    /// size on each side: hair and the edge of the head help tell people apart.
    public static let margin = 0.15

    public enum FaceError: Error {
        case unavailable(String)
    }

    /// A print of each face in `image`, the biggest first. Empty when there are none. Throws when
    /// Vision can't look for faces here at all.
    public static func prints(in image: CGImage, photoId: String,
                              orientation: CGImagePropertyOrientation = .up) throws -> [FacePrint] {
        let find = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([find])
        } catch {
            throw FaceError.unavailable(error.localizedDescription)
        }
        let faces = (find.results ?? [])
            .filter { Double($0.boundingBox.height) >= minFaceHeight }
            .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
            .prefix(maxFacesPerPhoto)

        var out: [FacePrint] = []
        for (i, face) in faces.enumerated() {
            guard let cut = cutOut(face.boundingBox, of: image, orientation: orientation) else { continue }
            let request = VNGenerateImageFeaturePrintRequest()
            do {
                try VNImageRequestHandler(cgImage: cut, orientation: orientation).perform([request])
            } catch {
                throw FaceError.unavailable(error.localizedDescription)
            }
            guard let vector = (request.results?.first).flatMap(floats), !vector.isEmpty else { continue }
            out.append(FacePrint(id: "\(photoId)#\(i)", photoId: photoId, vector: vector))
        }
        return out
    }

    /// The part of `image` a face is in. Vision's box is a share of the upright picture, measured
    /// from the bottom left; a picture that's stored upright cuts straight across.
    private static func cutOut(_ box: CGRect, of image: CGImage, orientation: CGImagePropertyOrientation) -> CGImage? {
        // Only upright pictures are cut: every caller hands one over (`DeepvisionImage.load`
        // turns them, and the app asks the photo library for one).
        guard orientation == .up else { return nil }
        let width = Double(image.width), height = Double(image.height)
        let grown = box.insetBy(dx: -box.width * margin, dy: -box.height * margin)
        let rect = CGRect(x: grown.minX * width, y: (1 - grown.maxY) * height, width: grown.width * width,
                          height: grown.height * height)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
        guard rect.width >= 16, rect.height >= 16 else { return nil }
        return image.cropping(to: rect)
    }

    private static func floats(_ print: VNFeaturePrintObservation) -> [Float]? {
        let count = print.elementCount
        return print.data.withUnsafeBytes { raw -> [Float]? in
            switch print.elementType {
            case .float:
                guard raw.count >= count * MemoryLayout<Float>.size else { return nil }
                return Array(raw.bindMemory(to: Float.self).prefix(count))
            case .double:
                guard raw.count >= count * MemoryLayout<Double>.size else { return nil }
                return raw.bindMemory(to: Double.self).prefix(count).map(Float.init)
            default:
                return nil
            }
        }
    }
}
