import CoreGraphics
import CoreText
import DeepvisionVision
import ImageIO
import LoreCore
import MapKit
import UniformTypeIdentifiers
import XCTest

/// Deepvision's on-device reading of a picture, on drawn pictures: no photo library, no network,
/// nobody's real photos. Vision and ImageIO run on the Mac the tests run on.
final class DeepvisionVisionTests: XCTestCase {
    // MARK: The kinds of place asked of Apple Maps

    func testHotelsLandmarksAndPlacesOfWorshipAreAskedForAndKeepTheirKind() {
        for kinds in [DeepvisionMapKinds.photoStop, DeepvisionMapKinds.morningDraft] {
            XCTAssertTrue(kinds.contains(.hotel))
            XCTAssertTrue(kinds.contains(DeepvisionMapKinds.religiousSite))
            XCTAssertTrue(kinds.contains(.restaurant) && kinds.contains(.nightlife))
            XCTAssertFalse(kinds.contains(.bank) || kinds.contains(.store) || kinds.contains(.pharmacy))
        }
        XCTAssertEqual(DeepvisionMapKinds.bars, [.nightlife, .brewery, .winery])
        let hotel = DeepvisionMapKinds.visitableKind(.hotel)
        XCTAssertEqual(hotel?.category, .other, "a hotel isn't Dinner")
        XCTAssertEqual(hotel?.subtype, PlaceKind.hotelSubtype)
        XCTAssertEqual(DeepvisionMapKinds.visitableKind(DeepvisionMapKinds.religiousSite)?.subtype, PlaceKind.worshipSubtype)
        if #available(macOS 15.0, iOS 18.0, *) {
            XCTAssertTrue(DeepvisionMapKinds.photoStop.contains(.landmark))
            XCTAssertEqual(DeepvisionMapKinds.visitableKind(.landmark)?.category, .activity)
            XCTAssertEqual(DeepvisionMapKinds.visitableKind(.landmark)?.subtype, PlaceKind.landmarkSubtype)
        }
        // Every other kind keeps the caller's own mapping.
        XCTAssertNil(DeepvisionMapKinds.visitableKind(.restaurant))
        XCTAssertNil(DeepvisionMapKinds.visitableKind(nil))
        // And what the scorer reads from it.
        XCTAssertEqual(PlaceKind.read(name: "The Marlow", category: .other, subtype: hotel?.subtype), .hotel)
    }

    func testGymsAndEventVenuesAreAskedForAndKeepTheirKind() {
        for kinds in [DeepvisionMapKinds.photoStop, DeepvisionMapKinds.morningDraft] {
            XCTAssertTrue(kinds.contains(.fitnessCenter))
            XCTAssertTrue(kinds.contains(.theater) && kinds.contains(.stadium) && kinds.contains(.movieTheater))
            XCTAssertFalse(kinds.contains(.hospital) || kinds.contains(.bank) || kinds.contains(.school)
                           || kinds.contains(.pharmacy) || kinds.contains(.postOffice) || kinds.contains(.store))
            XCTAssertEqual(Set(kinds.map(\.rawValue)).count, kinds.count, "each asked for once")
        }
        let gym = DeepvisionMapKinds.visitableKind(.fitnessCenter)
        XCTAssertEqual(gym?.category, .activity)
        XCTAssertEqual(PlaceKind.read(name: "Northside Cycle", category: .activity, subtype: gym?.subtype), .fitness)
        let arena = DeepvisionMapKinds.visitableKind(.stadium)
        XCTAssertEqual(PlaceKind.read(name: "Harbor Arena", category: .activity, subtype: arena?.subtype), .eventSpace)
        XCTAssertNil(DeepvisionMapKinds.visitableKind(.theater), "a theater is the caller's own Activity")
        if #available(macOS 15.0, iOS 18.0, *) {
            for kind in [MKPointOfInterestCategory.musicVenue, .conventionCenter, .bowling, .miniGolf, .rockClimbing] {
                XCTAssertTrue(DeepvisionMapKinds.photoStop.contains(kind), kind.rawValue)
                XCTAssertEqual(DeepvisionMapKinds.visitableKind(kind)?.category, .activity, kind.rawValue)
            }
            let hall = DeepvisionMapKinds.visitableKind(.musicVenue)
            XCTAssertEqual(PlaceKind.read(name: "Hall Six", category: .activity, subtype: hall?.subtype), .musicVenue)
            XCTAssertFalse(DeepvisionMapKinds.photoStop.contains(.spa))
        }
    }

    func testAClipThatCannotBeReadHasNoMetadata() async {
        // No real clip in the tests: a file that isn't there reads as nothing, without a crash.
        let url = URL(fileURLWithPath: "/nonexistent-deepvision-folder/clip.mov")
        let read = await DeepvisionVideo.metadata(url, timeZone: nil)
        XCTAssertTrue(read == nil || read?.latitude == nil, "nothing to place")
        let frame = await DeepvisionVideo.frame(url, longSide: 320)
        XCTAssertNil(frame)
    }

    // MARK: Drawn pictures

    private func context(_ width: Int, _ height: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    }

    /// A dark board with `words` on it in light letters, one line each.
    private func sign(_ words: [String], width: Int = 1024, height: Int = 768) throws -> CGImage {
        let c = try context(width, height)
        c.setFillColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var baseline = Double(height) - 220
        for line in words {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 96, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 0.9, alpha: 1),
            ]
            c.textPosition = CGPoint(x: 90, y: baseline)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes)), c)
            baseline -= 160
        }
        return try XCTUnwrap(c.makeImage())
    }

    private func scaled(_ image: CGImage, _ width: Int, _ height: Int) throws -> CGImage {
        let c = try context(width, height)
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(c.makeImage())
    }

    private func temporaryFile(_ name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeepvisionVisionTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent(name)
    }

    private func write(_ image: CGImage, to url: URL, properties: [CFString: Any] = [:]) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    // MARK: Sharpness

    func testASharpSignScoresHigherThanTheSameSignOutOfFocus() throws {
        let sharp = try sign(["DANTE", "BAR"])
        let blurry = try scaled(try scaled(sharp, 96, 72), 1024, 768)
        let sharpScore = try XCTUnwrap(DeepvisionImage.sharpness(sharp))
        let blurryScore = try XCTUnwrap(DeepvisionImage.sharpness(blurry))
        XCTAssertGreaterThan(sharpScore, blurryScore * 2)
        // So the sharp one is the one read.
        XCTAssertEqual(PhotoSharpness.sharpest([(id: "blurry", sharpness: blurryScore), (id: "sharp", sharpness: sharpScore),
                                                (id: "blurrier", sharpness: blurryScore / 2)], count: 1), ["sharp"])
    }

    func testGrayIsShrunkToTheLongSideAndKeepsItsShape() throws {
        let gray = try XCTUnwrap(DeepvisionImage.gray(try sign(["A"]), longSide: 256))
        XCTAssertEqual(gray.width, 256)
        XCTAssertEqual(gray.height, 192)
        XCTAssertEqual(gray.bytes.count, 256 * 192)
        // A small picture isn't blown up.
        let small = try XCTUnwrap(DeepvisionImage.gray(try scaled(try sign(["A"]), 64, 48), longSide: 256))
        XCTAssertEqual(small.width, 64)
        XCTAssertEqual(small.height, 48)
    }

    func testAFlatPictureHasNoSharpness() throws {
        let c = try context(200, 200)
        c.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertEqual(try XCTUnwrap(DeepvisionImage.sharpness(try XCTUnwrap(c.makeImage()))), 0, accuracy: 0.001)
    }

    // MARK: Words

    /// Vision reads on the Mac's own models, offline. A Mac that can't run them at all (it throws)
    /// can't say anything about this, so the test steps aside there rather than pass or fail.
    func testASignIsReadFromTheTopDown() throws {
        let image = try sign(["DANTE", "COCKTAILS"])
        let lines: [String]
        do {
            lines = try DeepvisionTextReader.lines(in: image)
        } catch {
            throw XCTSkip("Vision can't read text on this machine: \(error)")
        }
        XCTAssertEqual(lines.map { $0.uppercased() }, ["DANTE", "COCKTAILS"])
    }

    func testAPictureWithoutWordsReadsAsNothing() throws {
        let c = try context(640, 480)
        c.setFillColor(red: 0.2, green: 0.1, blue: 0.3, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        let image = try XCTUnwrap(c.makeImage())
        let lines: [String]
        do {
            lines = try DeepvisionTextReader.lines(in: image)
        } catch {
            throw XCTSkip("Vision can't read text on this machine: \(error)")
        }
        XCTAssertEqual(lines, [])
    }

    func testTheRequestIsSetUpForNamesNotDictionaryWords() {
        let request = DeepvisionTextReader.request()
        XCTAssertEqual(request.recognitionLevel, .accurate)
        XCTAssertFalse(request.usesLanguageCorrection)
        XCTAssertEqual(request.minimumTextHeight, DeepvisionTextReader.minTextHeight)
    }

    func testTheCloserReadLooksForSmallerLettersInABiggerPicture() {
        let closer = DeepvisionTextReader.request(.closer)
        XCTAssertEqual(closer.recognitionLevel, .accurate)
        XCTAssertFalse(closer.usesLanguageCorrection)
        XCTAssertEqual(closer.minimumTextHeight, DeepvisionTextReader.closerMinTextHeight)
        XCTAssertLessThan(DeepvisionTextReader.closerMinTextHeight, DeepvisionTextReader.minTextHeight)
        XCTAssertEqual(DeepvisionTextReader.request(.standard).minimumTextHeight, DeepvisionTextReader.minTextHeight)
        XCTAssertEqual(DeepvisionTextReader.longSide(.standard), DeepvisionTextReader.longSide)
        XCTAssertEqual(DeepvisionTextReader.longSide(.closer), DeepvisionTextReader.closerLongSide)
        XCTAssertEqual(DeepvisionTextReader.closerLongSide, 2 * DeepvisionTextReader.longSide)
        // Bounded: a couple of photos per stop, and only for a stop that's still unsure.
        XCTAssertLessThanOrEqual(DeepvisionCloserRead.maxPhotos, 2)
    }

    func testEveryOrientationHasAMirrorImage() {
        let all: [CGImagePropertyOrientation] = [.up, .upMirrored, .down, .downMirrored, .left, .leftMirrored,
                                                 .right, .rightMirrored]
        for orientation in all {
            let flipped = DeepvisionTextReader.mirrored(orientation)
            XCTAssertNotEqual(flipped, orientation)
            XCTAssertEqual(DeepvisionTextReader.mirrored(flipped), orientation, "twice is where it started")
        }
        XCTAssertEqual(Set(all.map { DeepvisionTextReader.mirrored($0).rawValue }).count, 8)
        XCTAssertEqual(DeepvisionTextReader.mirrored(.up), .upMirrored)
        // A phone held upright (EXIF 6) flipped left to right is EXIF 5.
        XCTAssertEqual(DeepvisionTextReader.mirrored(.right), .leftMirrored)
        XCTAssertEqual(DeepvisionTextReader.mirrored(.left), .rightMirrored)
    }

    /// `image` as a mirror shows it: flipped left to right.
    private func inAMirror(_ image: CGImage) throws -> CGImage {
        let c = try context(image.width, image.height)
        c.translateBy(x: CGFloat(image.width), y: 0)
        c.scaleBy(x: -1, y: 1)
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try XCTUnwrap(c.makeImage())
    }

    func testASignInAMirrorIsReadTheOtherWayRound() throws {
        let mirror = try inAMirror(try sign(["DANTE", "COCKTAILS"]))
        let plain: [String], closer: [String], told: [String]
        do {
            plain = try DeepvisionTextReader.lines(in: mirror)
            // Read as a mirror outright: the same words as the sign itself.
            told = try DeepvisionTextReader.lines(in: mirror, orientation: .upMirrored, depth: .closer)
            // The closer read, once the first read's letters look mirrored.
            closer = try DeepvisionTextReader.closerLines(in: mirror, alreadyRead: ["ЭТИАД", "ƧJIATʞƆOƆ"])
        } catch {
            throw XCTSkip("Vision can't read text on this machine: \(error)")
        }
        XCTAssertFalse(plain.map { $0.uppercased() }.contains("DANTE"), "backwards, it isn't the name")
        XCTAssertEqual(told.map { $0.uppercased() }, ["DANTE", "COCKTAILS"])
        XCTAssertTrue(closer.map { $0.uppercased() }.contains("DANTE"), "\(closer)")
        XCTAssertEqual(Set(closer).count, closer.count, "each line once")
        // And that names the place.
        XCTAssertEqual(PlaceText.matches(names: ["Corner Tap", "Dante"], in: [closer]).first?.name, "Dante")
    }

    func testACloserReadOfAnOrdinarySignIsNotFlipped() throws {
        let image = try sign(["DANTE", "COCKTAILS"])
        let lines: [String]
        do {
            lines = try DeepvisionTextReader.closerLines(in: image, alreadyRead: ["DANTE", "COCKTAILS"])
        } catch {
            throw XCTSkip("Vision can't read text on this machine: \(error)")
        }
        XCTAssertEqual(lines.map { $0.uppercased() }, ["DANTE", "COCKTAILS"], "nothing looked mirrored: one read")
        XCTAssertEqual(DeepvisionCloserRead.adding([lines], to: [lines]), [lines], "and nothing new to add")
    }

    func testTheCloserReadFindsSmallLettersTheFirstReadSkips() throws {
        // A big picture with the name in letters about 1.2% of its height: under what the standard
        // read looks for (2%), over what the closer one does (0.8%).
        let width = 2560, height = 1920
        let c = try context(width, height)
        c.setFillColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 32, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 0.9, alpha: 1),
        ]
        c.textPosition = CGPoint(x: 400, y: 900)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "PISELLINO", attributes: attributes)), c)
        let image = try XCTUnwrap(c.makeImage())
        let closer: [String]
        do {
            closer = try DeepvisionTextReader.closerLines(in: image)
        } catch {
            throw XCTSkip("Vision can't read text on this machine: \(error)")
        }
        XCTAssertEqual(closer.map { $0.uppercased() }, ["PISELLINO"])
        XCTAssertEqual(PlaceText.matches(names: ["Bar Pisellino"], in: [closer]).first?.strength, 1)
    }

    func testACloserReadOfAPictureWithoutWordsIsEmpty() throws {
        let c = try context(640, 480)
        c.setFillColor(red: 0.2, green: 0.1, blue: 0.3, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        let image = try XCTUnwrap(c.makeImage())
        let lines: [String]
        do {
            lines = try DeepvisionTextReader.closerLines(in: image, alreadyRead: ["ЗЯН"])
        } catch {
            throw XCTSkip("Vision can't read text on this machine: \(error)")
        }
        XCTAssertEqual(lines, [], "nothing either way round")
        XCTAssertEqual(DeepvisionCloserRead.adding([lines], to: []), [])
        XCTAssertEqual(PlaceText.matches(names: ["Dante"], in: [lines]), [])
    }

    // MARK: Faces

    func testAPictureWithNoFacesCountsNone() throws {
        let image = try sign(["NO FACES"])
        let faces: Int
        do {
            faces = try DeepvisionFaceCount.faces(in: image)
        } catch {
            throw XCTSkip("Vision can't look for faces on this machine: \(error)")
        }
        XCTAssertEqual(faces, 0)
    }

    func testSomeoneFarInTheBackgroundIsNotCounted() {
        XCTAssertEqual(DeepvisionFaceCount.count(heights: []), 0)
        XCTAssertEqual(DeepvisionFaceCount.count(heights: [0.02, 0.05]), 0)
        XCTAssertEqual(DeepvisionFaceCount.count(heights: [0.3, 0.05, 0.06]), 2)
    }

    func testAPictureWithNoFacesHasNoPrints() throws {
        let image = try sign(["NO FACES"])
        let prints: [FacePrint]
        do {
            prints = try DeepvisionFaceReader.prints(in: image, photoId: "p")
        } catch {
            throw XCTSkip("Vision can't look for faces on this machine: \(error)")
        }
        XCTAssertEqual(prints, [])
    }

    // MARK: A photo file

    func testAPhotoFilesTimeAndPlaceAreRead() throws {
        let url = temporaryFile("IMG_0001.jpg")
        try write(try sign(["HELLO"], width: 320, height: 240), to: url, properties: [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:05 21:30:00",
                kCGImagePropertyExifOffsetTimeOriginal: "-05:00",
            ] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 40.7288, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 74.0016, kCGImagePropertyGPSLongitudeRef: "W",
                kCGImagePropertyGPSAltitude: 12.5, kCGImagePropertyGPSAltitudeRef: 0,
                kCGImagePropertyGPSHPositioningError: 6.0,
            ] as [CFString: Any],
        ])
        let metadata = try XCTUnwrap(DeepvisionImage.metadata(url))
        XCTAssertEqual(try XCTUnwrap(metadata.latitude), 40.7288, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(metadata.longitude), -74.0016, accuracy: 0.00001)
        XCTAssertEqual(metadata.accuracy, 6)
        XCTAssertEqual(metadata.altitude, PhotoAltitude(meters: 12.5, accuracy: 6))
        // 9:30 PM in New York is 2:30 AM UTC the next day.
        XCTAssertEqual(metadata.takenAt, ISO8601DateFormatter().date(from: "2026-12-06T02:30:00Z"))
        let photo = try XCTUnwrap(metadata.importPhoto(id: "IMG_0001.jpg"))
        XCTAssertEqual(photo.id, "IMG_0001.jpg")

        // And the picture itself loads, shrunk.
        let image = try XCTUnwrap(DeepvisionImage.load(url, longSide: 160))
        XCTAssertEqual(max(image.width, image.height), 160)
    }

    func testAPhotoFileWithoutALocationCannotPlaceAStop() throws {
        let url = temporaryFile("plain.jpg")
        try write(try sign(["HELLO"], width: 320, height: 240), to: url)
        let metadata = try XCTUnwrap(DeepvisionImage.metadata(url))
        XCTAssertNil(metadata.latitude)
        XCTAssertNil(metadata.importPhoto(id: "plain.jpg"))
    }

    func testAFileThatIsNotAPictureIsNotRead() throws {
        let url = temporaryFile("notes.jpg")
        try Data("not a picture".utf8).write(to: url)
        XCTAssertNil(DeepvisionImage.metadata(url))
        XCTAssertNil(DeepvisionImage.load(url, longSide: 100))
    }
}
