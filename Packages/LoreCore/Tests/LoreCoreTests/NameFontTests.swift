import XCTest
import LoreCore

/// The name-font picker (Make it yours): six choices, kept per account on the phone, Glam by default.
final class NameFontTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "NameFontTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testSixChoicesInTheMockupsOrder() {
        XCTAssertEqual(NameFontChoice.allCases.map(\.label),
                       ["Classic", "Glam", "Clean", "Headline", "Scribble", "Loud"])
        XCTAssertEqual(Set(NameFontChoice.allCases.map(\.id)).count, 6)
    }

    func testGlamIsTheDefaultSoNothingChangesForPeopleWhoNeverPick() {
        XCTAssertEqual(NameFontChoice.standard, .glam)
        XCTAssertEqual(NameFontChoice.glam.face, .bundled("PlayfairDisplay-BoldItalic"))
        XCTAssertEqual(NameFontChoice.glam.sizeScale, 1)
    }

    func testEachChoiceUsesABundledFaceOrTheSystemsOwn() {
        XCTAssertEqual(NameFontChoice.classic.face, .bundled("Gelasio-Italic"))
        XCTAssertEqual(NameFontChoice.clean.face, .systemSans)
        XCTAssertEqual(NameFontChoice.headline.face, .bundled("Gelasio-SemiBold"))
        // No handwritten font is bundled: Scribble is the system rounded face.
        XCTAssertEqual(NameFontChoice.scribble.face, .systemRounded)
        XCTAssertEqual(NameFontChoice.loud.face, .bundled("Syne-ExtraBold"))
    }

    /// Every bundled face named here is one of the app's fonts (LoreApp/Facelift/Fonts).
    func testBundledFacesAreInTheAppBundle() throws {
        let fonts = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LoreApp/Facelift/Fonts")
        let files = try FileManager.default.contentsOfDirectory(atPath: fonts.path)
        for choice in NameFontChoice.allCases {
            guard case .bundled(let name) = choice.face else { continue }
            XCTAssertTrue(files.contains("\(name).ttf"), "\(choice.label): \(name)")
        }
    }

    func testOnlyTheItalicFacesLean() {
        XCTAssertEqual(NameFontChoice.allCases.filter(\.isItalic), [.classic, .glam])
    }

    func testWideFacesAreSetSmallerButNeverLarger() {
        XCTAssertLessThan(NameFontChoice.loud.sizeScale, NameFontChoice.clean.sizeScale)
        for choice in NameFontChoice.allCases {
            XCTAssertGreaterThan(choice.sizeScale, 0.5)
            XCTAssertLessThanOrEqual(choice.sizeScale, 1)
        }
    }

    func testDecodeFallsBackToGlam() {
        XCTAssertEqual(NameFontChoice.decode("loud"), .loud)
        XCTAssertEqual(NameFontChoice.decode(nil), .glam)
        XCTAssertEqual(NameFontChoice.decode(""), .glam)
        XCTAssertEqual(NameFontChoice.decode("comic"), .glam)
    }

    func testTheKeyIsPerAccountAndIgnoresCase() {
        XCTAssertEqual(NameFontStore.key(userId: "ABC-123"), "lore.nameFont.abc-123")
        XCTAssertEqual(NameFontStore.key(userId: "abc-123"), NameFontStore.key(userId: "ABC-123"))
        XCTAssertNil(NameFontStore.key(userId: nil))
        XCTAssertNil(NameFontStore.key(userId: "  "))
    }

    func testAChoiceIsKeptForItsAccountOnly() {
        let store = NameFontStore(defaults: defaults)
        XCTAssertEqual(store.choice(userId: "a"), .glam)
        store.save(.loud, userId: "A")
        XCTAssertEqual(store.choice(userId: "a"), .loud)
        XCTAssertEqual(store.choice(userId: "b"), .glam)
        store.save(.classic, userId: "a")
        XCTAssertEqual(store.choice(userId: "A"), .classic)
    }

    func testNothingIsKeptSignedOut() {
        let store = NameFontStore(defaults: defaults)
        store.save(.loud, userId: nil)
        XCTAssertEqual(store.choice(userId: nil), .glam)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("lore.nameFont") }.isEmpty)
    }

    func testThePreviewIsYourOwnName() {
        XCTAssertEqual(NameFontCopy.previewName(displayName: "Noah", username: "noah"), "Noah")
        XCTAssertEqual(NameFontCopy.previewName(displayName: "  ", username: "noah"), "noah")
        XCTAssertEqual(NameFontCopy.previewName(displayName: "", username: ""), "Your name")
    }
}
