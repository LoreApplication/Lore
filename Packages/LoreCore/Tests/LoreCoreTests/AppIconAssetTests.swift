import XCTest

/// The app icon (D · Pastel, picked Dec 19): Assets.xcassets/AppIcon has a default, a dark and a
/// tinted 1024 x 1024 PNG, the default opaque (the App Store refuses an icon with alpha). Reads
/// the files in the repo, so it runs with the logic tests, offline.
final class AppIconAssetTests: XCTestCase {
    private static let iconSet: URL = {
        var url = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("LoreApp/Assets.xcassets/AppIcon.appiconset")
    }()

    private struct Entry: Decodable {
        struct Appearance: Decodable { let appearance: String; let value: String }
        let filename: String?
        let idiom: String
        let platform: String?
        let size: String
        let appearances: [Appearance]?
    }

    private struct Contents: Decodable { let images: [Entry] }

    /// Width, height and PNG color type from the IHDR chunk.
    private func pngHeader(_ url: URL) throws -> (width: Int, height: Int, colorType: UInt8) {
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 33, url.lastPathComponent)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "not a PNG")
        func be32(_ at: Int) -> Int { data[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) } }
        return (be32(16), be32(20), data[25])
    }

    private func contents() throws -> [Entry] {
        let data = try Data(contentsOf: Self.iconSet.appendingPathComponent("Contents.json"))
        return try JSONDecoder().decode(Contents.self, from: data).images
    }

    func testDefaultDarkAndTintedAreListed() throws {
        let images = try contents()
        XCTAssertEqual(images.count, 3)
        let byLook = Dictionary(uniqueKeysWithValues: images.map { ($0.appearances?.first?.value ?? "any", $0) })
        XCTAssertEqual(byLook["any"]?.filename, "AppIcon.png")
        XCTAssertEqual(byLook["dark"]?.filename, "AppIcon-dark.png")
        XCTAssertEqual(byLook["tinted"]?.filename, "AppIcon-tinted.png")
        for image in images {
            XCTAssertEqual(image.idiom, "universal")
            XCTAssertEqual(image.platform, "ios")
            XCTAssertEqual(image.size, "1024x1024")
            if let look = image.appearances?.first { XCTAssertEqual(look.appearance, "luminosity") }
        }
    }

    func testEveryIconIsA1024PNG() throws {
        for image in try contents() {
            let name = try XCTUnwrap(image.filename)
            let header = try pngHeader(Self.iconSet.appendingPathComponent(name))
            XCTAssertEqual(header.width, 1024, name)
            XCTAssertEqual(header.height, 1024, name)
        }
    }

    /// PNG color types: 2 is RGB (no alpha), 6 is RGBA, 0 is grayscale.
    func testDefaultIsOpaqueDarkIsTransparentTintedIsGray() throws {
        XCTAssertEqual(try pngHeader(Self.iconSet.appendingPathComponent("AppIcon.png")).colorType, 2)
        XCTAssertEqual(try pngHeader(Self.iconSet.appendingPathComponent("AppIcon-dark.png")).colorType, 6)
        XCTAssertEqual(try pngHeader(Self.iconSet.appendingPathComponent("AppIcon-tinted.png")).colorType, 0)
    }
}
