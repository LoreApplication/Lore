import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A made-up night to try the harness on: drawn pictures (no real photos, no real people, no real
// places) with a real camera's EXIF, plus every fixture. `--make-sample <folder>` writes it.
// The copy checked in at Packages/LoreCore/Samples/deepvision-night was made this way.
//
// The night is three stops on dense blocks, each with a closer wrong place next door:
//   1. dinner the calendar names, with its sign in one sharp photo and one blurry one;
//   2. a bar no photo names, where two friends were and logged it;
//   3. a club whose sign is in a photo, with the phone's own visit;
// and one photo from the cab between the first two, which must not become a stop.

enum HarnessSample {
    private struct Shot {
        let file: String
        /// On the camera's clock, as EXIF writes it.
        let clock: String
        let latitude: Double
        let longitude: Double
        let accuracy: Double
        let altitude: Double
        /// The words on the sign in it. Empty: a picture of nothing much.
        var sign: [String] = []
        var blurry = false
        let tint: (Double, Double, Double)
    }

    private static let shots: [Shot] = [
        Shot(file: "IMG_0101.jpg", clock: "2026:12:05 19:42:10", latitude: 40.72909, longitude: -74.00101, accuracy: 18,
             altitude: 9, sign: ["OSTERIA", "LUNA"], blurry: true, tint: (0.35, 0.12, 0.10)),
        Shot(file: "IMG_0102.jpg", clock: "2026:12:05 19:44:30", latitude: 40.72910, longitude: -74.00102, accuracy: 20,
             altitude: 9, sign: ["OSTERIA LUNA", "pasta & wine"], tint: (0.35, 0.12, 0.10)),
        Shot(file: "IMG_0103.jpg", clock: "2026:12:05 20:31:00", latitude: 40.72908, longitude: -74.00100, accuracy: 25,
             altitude: 9, tint: (0.30, 0.20, 0.10)),
        Shot(file: "IMG_0104.jpg", clock: "2026:12:05 20:58:45", latitude: 40.72909, longitude: -74.00099, accuracy: 22,
             altitude: 9, tint: (0.28, 0.18, 0.12)),
        // In the cab.
        Shot(file: "IMG_0105.jpg", clock: "2026:12:05 21:12:20", latitude: 40.73080, longitude: -74.00200, accuracy: 30,
             altitude: 9, tint: (0.05, 0.05, 0.10)),
        Shot(file: "IMG_0106.jpg", clock: "2026:12:05 21:36:05", latitude: 40.73259, longitude: -74.00301, accuracy: 20,
             altitude: 10, tint: (0.10, 0.10, 0.30)),
        Shot(file: "IMG_0107.jpg", clock: "2026:12:05 22:11:40", latitude: 40.73260, longitude: -74.00300, accuracy: 24,
             altitude: 10, tint: (0.12, 0.08, 0.28)),
        Shot(file: "IMG_0108.jpg", clock: "2026:12:05 22:40:15", latitude: 40.73258, longitude: -74.00302, accuracy: 20,
             altitude: 10, tint: (0.15, 0.08, 0.25)),
        Shot(file: "IMG_0109.jpg", clock: "2026:12:05 23:41:00", latitude: 40.73609, longitude: -74.00600, accuracy: 15,
             altitude: 11, sign: ["NIGHT OWL", "CLUB"], tint: (0.02, 0.15, 0.18)),
        Shot(file: "IMG_0110.jpg", clock: "2026:12:06 00:22:30", latitude: 40.73608, longitude: -74.00601, accuracy: 28,
             altitude: 11, tint: (0.04, 0.12, 0.20)),
        Shot(file: "IMG_0111.jpg", clock: "2026:12:06 00:51:10", latitude: 40.73610, longitude: -74.00599, accuracy: 26,
             altitude: 11, tint: (0.06, 0.10, 0.22)),
    ]

    private static let fixtures: [(file: String, text: String)] = [
        ("venues.json", """
        [
          {"name": "Osteria Luna", "category": "Dinner", "latitude": 40.72898, "longitude": -74.00100, "address": "12 Sample St, New York"},
          {"name": "Corner Tap", "category": "Drinks", "latitude": 40.72912, "longitude": -74.00100, "address": "14 Sample St, New York"},
          {"name": "The Velvet Fox", "category": "Drinks", "latitude": 40.73248, "longitude": -74.00300, "address": "200 Example Ave, New York"},
          {"name": "Blue Door Bar", "category": "Drinks", "latitude": 40.73262, "longitude": -74.00300, "address": "202 Example Ave, New York"},
          {"name": "Night Owl Club", "category": "Club", "latitude": 40.73598, "longitude": -74.00600, "address": "31 Made Up Ln, New York"},
          {"name": "Moonlight Diner", "category": "Dinner", "latitude": 40.73611, "longitude": -74.00600, "address": "33 Made Up Ln, New York"}
        ]
        """),
        ("calendar.json", """
        [
          {"title": "Resy: Osteria Luna", "start": "2026-12-05T19:30:00-05:00", "end": "2026-12-05T21:00:00-05:00",
           "location": "Osteria Luna, 12 Sample St, New York, NY"}
        ]
        """),
        ("crowd.json", """
        [
          {"latitude": 40.73259, "longitude": -74.00301,
           "crowd": [
             {"name": "The Velvet Fox", "category": "Drinks", "latitude": 40.732, "longitude": -74.003, "strength": 3, "friends": 2},
             {"name": "Blue Door Bar", "category": "Drinks", "latitude": 40.733, "longitude": -74.003, "strength": 1, "friends": 0}
           ],
           "friends": [
             {"user_id": "00000000-0000-0000-0000-0000000000a1", "username": "sam", "display_name": "Sam", "at_venue": true},
             {"user_id": "00000000-0000-0000-0000-0000000000a2", "username": "jo", "display_name": "Jo", "at_venue": true}
           ],
           "venue": {"name": "The Velvet Fox", "people": 2, "confident": true, "weight": 4}}
        ]
        """),
        ("visits.json", """
        [
          {"arrival": "2026-12-05T23:28:00-05:00", "departure": "2026-12-06T01:06:00-05:00",
           "latitude": 40.73607, "longitude": -74.00600, "accuracy": 25}
        ]
        """),
        ("motion.json", """
        [
          {"at": "2026-12-05T19:30:00-05:00", "kind": "stationary"},
          {"at": "2026-12-05T21:05:00-05:00", "kind": "automotive"},
          {"at": "2026-12-05T21:20:00-05:00", "kind": "walking"},
          {"at": "2026-12-05T21:28:00-05:00", "kind": "stationary"},
          {"at": "2026-12-05T23:10:00-05:00", "kind": "walking"},
          {"at": "2026-12-05T23:28:00-05:00", "kind": "stationary"},
          {"at": "2026-12-06T01:06:00-05:00", "kind": "walking"}
        ]
        """),
        ("ground-truth.json", """
        ["Osteria Luna", "The Velvet Fox", "Night Owl Club"]
        """),
        ("README.md", """
        # A made-up night for the Deepvision harness

        Drawn pictures with a camera's EXIF (time, GPS, accuracy, altitude), and every fixture the
        harness reads. Nothing here is a real photo, person or place.

            swift run --package-path Packages/LoreCore DeepvisionHarness Packages/LoreCore/Samples/deepvision-night

        Made with `DeepvisionHarness --make-sample <folder>`. See docs/deepvision-harness.md.
        """),
    ]

    /// Writes the sample night into `folder` (made if it isn't there). Returns the files written.
    static func write(to folder: String) throws -> [String] {
        let base = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        for shot in shots {
            try write(shot, to: base.appendingPathComponent(shot.file))
        }
        for fixture in fixtures {
            try Data((fixture.text + "\n").utf8).write(to: base.appendingPathComponent(fixture.file), options: .atomic)
        }
        return shots.map(\.file) + fixtures.map(\.file)
    }

    private static func write(_ shot: Shot, to url: URL) throws {
        guard var image = draw(shot, width: 1024, height: 768) else { throw HarnessError("couldn't draw \(shot.file)") }
        // Out of focus: drawn small and blown back up.
        if shot.blurry, let small = scaled(image, width: 96, height: 72), let big = scaled(small, width: 1024, height: 768) {
            image = big
        }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw HarnessError("couldn't write \(url.path)")
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.8,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: shot.clock,
                kCGImagePropertyExifOffsetTimeOriginal: "-05:00",
            ] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: abs(shot.latitude),
                kCGImagePropertyGPSLatitudeRef: shot.latitude < 0 ? "S" : "N",
                kCGImagePropertyGPSLongitude: abs(shot.longitude),
                kCGImagePropertyGPSLongitudeRef: shot.longitude < 0 ? "W" : "E",
                kCGImagePropertyGPSAltitude: abs(shot.altitude),
                kCGImagePropertyGPSAltitudeRef: shot.altitude < 0 ? 1 : 0,
                kCGImagePropertyGPSHPositioningError: shot.accuracy,
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw HarnessError("couldn't write \(url.path)") }
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    private static func scaled(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = context(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// A dim room in the shot's colour, a few lights, and its sign when it has one.
    private static func draw(_ shot: Shot, width: Int, height: Int) -> CGImage? {
        guard let context = context(width: width, height: height) else { return nil }
        let (red, green, blue) = shot.tint
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Soft lights, placed by the file's name so each picture differs and none changes.
        var seed = shot.file.unicodeScalars.reduce(UInt64(7)) { ($0 &* 31) &+ UInt64($1.value) }
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) % 10_000) / 10_000
        }
        for _ in 0..<7 {
            let size = 60 + next() * 160
            context.setFillColor(red: min(1, red + 0.25 + next() * 0.3), green: min(1, green + 0.2 + next() * 0.3),
                                 blue: min(1, blue + 0.15 + next() * 0.3), alpha: 0.35)
            context.fillEllipse(in: CGRect(x: next() * Double(width) - size / 2, y: next() * Double(height) * 0.45 - size / 2,
                                           width: size, height: size))
        }
        guard !shot.sign.isEmpty else { return context.makeImage() }

        // The sign: a dark board with light letters, in the top half.
        let board = CGRect(x: 112, y: Double(height) * 0.5, width: Double(width) - 224, height: Double(height) * 0.38)
        context.setFillColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
        context.fill(board)
        var baseline = board.maxY - 110
        for (i, words) in shot.sign.enumerated() {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, i == 0 ? 92 : 64, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.98, green: 0.95, blue: 0.85, alpha: 1),
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: attributes))
            let wide = CTLineGetTypographicBounds(line, nil, nil, nil)
            context.textPosition = CGPoint(x: board.midX - wide / 2, y: baseline)
            CTLineDraw(line, context)
            baseline -= 100
        }
        return context.makeImage()
    }
}
