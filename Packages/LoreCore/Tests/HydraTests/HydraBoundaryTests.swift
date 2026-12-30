import Foundation
import XCTest

/// The wall around Hydra V2, the face count. Deepvision V6 guesses places and isn't told about faces: neither
/// one depends on or imports the other, and the count goes nowhere but the words of "Who was there?". This reads
/// the package's manifest, the Xcode project and the source, so it also covers the app, which this
/// package can't import.
final class HydraBoundaryTests: XCTestCase {
    /// Where the app names the count: the one file that hands photos to Hydra.
    private static let caller = "LoreApp/Views/WhoWasThereAsk.swift"

    // MARK: Who depends on whom

    func testDeepvisionAndHydraDoNotDependOnEachOtherEvenThroughSomethingElse() throws {
        let targets = Self.targets(inManifest: try Self.source("Packages/LoreCore/Package.swift"))
        // Every target there is, so one written in a way this can't read fails here instead of passing.
        let folders = try FileManager.default.contentsOfDirectory(atPath: Self.root.appendingPathComponent("Packages/LoreCore/Sources").path)
            .filter { !$0.hasPrefix(".") }
        XCTAssertEqual(Set(targets.keys).filter { !$0.hasSuffix("Tests") }, Set(folders))
        XCTAssertTrue(folders.contains("Hydra") && folders.contains("DeepvisionVision") && folders.contains("DeepvisionHarness"))

        XCTAssertEqual(targets["Hydra"], [], "Hydra stands on its own: Deepvision's scorer is in LoreCore")
        for name in targets.keys.sorted() where name != "Hydra" && name != "HydraTests" {
            XCTAssertFalse(Self.reach(from: name, in: targets).contains("Hydra"), "\(name) reaches Hydra")
        }
        XCTAssertEqual(targets["HydraTests"], ["Hydra"])
    }

    func testNoProductHandsHydraOverWithDeepvision() throws {
        let products = Self.products(inManifest: try Self.source("Packages/LoreCore/Package.swift"))
        XCTAssertEqual(products["Hydra"], ["Hydra"])
        XCTAssertEqual(products["LoreCore"], ["LoreCore", "DeepvisionVision"])
        XCTAssertEqual(products.filter { $0.value.contains("Hydra") }.map(\.key), ["Hydra"])
    }

    /// The widget, the clip, the share sheet and the tests link LoreCore and never Hydra.
    func testOnlyTheAppLinksHydra() throws {
        let project = try Self.source("LoreApp.xcodeproj/project.pbxproj")
        let blocks = project.components(separatedBy: "isa = PBXNativeTarget;").dropFirst()
        var linking: [String] = [], all: [String] = []
        for block in blocks {
            let target = block.components(separatedBy: "productType").first ?? ""
            let name = try XCTUnwrap(Self.matches(#"\bname = (\w+);"#, in: target).first)
            all.append(name)
            if target.contains("/* Hydra */") { linking.append(name) }
        }
        XCTAssertTrue(Set(all).isSuperset(of: ["LoreApp", "LoreAppTests", "LoreClip", "LoreShare", "LoreWidget"]), "\(all)")
        XCTAssertEqual(linking, ["LoreApp"])
    }

    func testNothingImportsAcrossTheWall() throws {
        let importsHydra = try Self.sources.filter { Self.imports(in: $0.value).contains("Hydra") }.keys.sorted()
        XCTAssertEqual(importsHydra, [Self.caller], "the app's one caller, and nobody else")
        XCTAssertFalse(Self.imports(in: try XCTUnwrap(Self.sources[Self.caller])).contains("DeepvisionVision"))

        // Nothing that could take the count anywhere either: no network, no storage, no UI, no LoreCore.
        let hydra = Self.sources.filter { $0.key.hasPrefix("Packages/LoreCore/Sources/Hydra/") }
        XCTAssertGreaterThanOrEqual(hydra.count, 3)
        for (path, code) in hydra {
            XCTAssertTrue(Self.imports(in: code).isSubset(of: ["CoreGraphics", "Foundation", "ImageIO", "Vision"]),
                          "\(path): \(Self.imports(in: code).sorted())")
            XCTAssertEqual(Self.sends(code), [], path)
            XCTAssertEqual(Self.matches(#"\b(Codable|Encodable|FileManager|FileHandle)\b"#, in: code), [], path)
        }
    }

    // MARK: Who looks for faces

    func testOnlyHydraLooksForFaces() {
        let looking = Self.sources.filter { !Self.matches(#"\b(VNDetectFace\w*|VNFaceObservation|DetectFace\w*Request|CIDetector\w*|VNGenerateImageFeaturePrint\w*)\b"#, in: $0.value).isEmpty }
        XCTAssertEqual(looking.keys.sorted(), ["Packages/LoreCore/Sources/Hydra/HydraFaceCount.swift",
                                               "Packages/LoreCore/Sources/Hydra/HydraFaceReader.swift"])
    }

    /// The app counts. It never tells faces apart.
    func testTheAppOnlyCounts() {
        let named = Self.sources.filter { !$0.key.hasPrefix("Packages/LoreCore/Sources/Hydra/") }
            .mapValues { Set(Self.matches(#"\b(HydraFace\w*)"#, in: $0)) }.filter { !$0.value.isEmpty }
        XCTAssertEqual(named, [Self.caller: ["HydraFaceCount"]])
    }

    // MARK: Where the count can't go

    /// Deepvision's own code, in the package and in the app, has nothing called a face.
    func testDeepvisionHasNothingAboutFaces() {
        let deepvision = Self.sources.filter { path, _ in
            path.hasPrefix("Packages/LoreCore/Sources/Deepvision") || path.hasPrefix("Packages/LoreCore/Sources/LoreCore/Deepvision")
                || Self.placeFlows.contains(path)
        }
        XCTAssertGreaterThan(deepvision.count, 20)
        for path in Self.placeFlows { XCTAssertNotNil(deepvision[path], "\(path) has moved: point this at it") }
        for (path, code) in deepvision.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(Self.faceNames(code), [], path)
        }
    }

    /// Everything that talks to a server, reports an error or hands Deepvision its hints never names the
    /// face count, nor the question it words.
    func testNothingThatSendsKnowsAboutTheCount() {
        // Talks to a server itself, or hands things to what does (`SupabaseAPI`) from outside a screen: the error
        // reports, the queues. The screens that do both are read line by line in the next test.
        let sending = Self.sources.filter { path, code in
            !Self.sends(code).isEmpty || code.contains("Deepvision")
                || (code.contains("SupabaseAPI") && !path.hasPrefix("LoreApp/Views/"))
        }
        for path in ["LoreApp/SupabaseAPI.swift", "LoreApp/ErrorReporter.swift", "LoreApp/DeepvisionDevice.swift",
                     "LoreApp/NightImportModel.swift", "LoreApp/Views/MorningDebriefView.swift"] {
            XCTAssertNotNil(sending[path], "\(path) should be one of the files checked here")
        }
        for (path, code) in sending.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(Self.countNames(code), [], path)
        }
    }

    /// The app files that do know the photos have faces in them: nothing they save or send has a place for it,
    /// and no line passes it to something that would.
    func testWhatKnowsAboutTheCountNeverSavesOrSendsIt() throws {
        let knowing = Self.sources.filter { !Self.countNames($0.value).isEmpty && !$0.key.hasPrefix("Packages/LoreCore/Sources/Hydra/") }
        XCTAssertTrue(Set(knowing.keys).isSuperset(of: [Self.caller, "LoreApp/Views/AddFlow.swift", "LoreApp/Views/EditNightPeople.swift",
                                                       "LoreApp/Views/RevealStep.swift", "LoreApp/Views/WhoSuggestions.swift"]),
                      "\(knowing.keys.sorted())")
        for (path, code) in knowing {
            for line in code.components(separatedBy: "\n") where !Self.countNames(line).isEmpty {
                XCTAssertEqual(Self.matches(#"\b(SupabaseAPI|UserDefaults|AppStorage|SceneStorage|ErrorReporter|JSONEncoder|JSONSerialization|Logger|os_log|NSLog|print|debugPrint)\b"#, in: line),
                               [], "\(path): \(line)")
            }
        }
        var saved = 0
        for (path, code) in Self.sources {
            for body in Self.codableBodies(in: code) {
                saved += 1
                XCTAssertEqual(Self.countNames(body), [], "\(path): \(body.prefix(80))")
            }
        }
        XCTAssertGreaterThan(saved, 20, "the types that are saved or sent were found")
    }

    /// What Hydra gives back becomes a yes or no in the one file that calls it.
    func testTheNumberStaysWithItsCaller() throws {
        let caller = try XCTUnwrap(Self.sources[Self.caller])
        XCTAssertEqual(Self.matches(#"(HydraFaceCount\.\w+)"#, in: caller), ["HydraFaceCount.faces"])
        let asking = Self.sources.filter { !Self.matches(#"\b(finder\.faces\(in:)"#, in: $0.value).isEmpty }
        XCTAssertEqual(asking.keys.sorted(), [Self.caller])
        XCTAssertEqual(Self.matches(#"@Published\s+(?:private\(set\)\s+)?var\s+(\w+)"#, in: try XCTUnwrap(Self.body(of: "class NightFacesAsk", in: caller))), ["shows"])
    }

    // MARK: What people read

    /// "Hydra" is a name for people working on Lore. The app and its public pages only say it counts faces on
    /// your phone.
    func testNobodyReadsTheName() throws {
        for page in ["docs/privacy-policy.md", "docs/support-faq.md", "docs/app-store.md"] {
            XCTAssertFalse(try Self.source(page).localizedCaseInsensitiveContains("hydra"), page)
        }
        for (path, code) in Self.sources where !path.hasPrefix("Packages/LoreCore/Sources/Hydra/") {
            // Besides the import and the call, the word is nowhere in the code, so in no text either.
            let rest = code.replacingOccurrences(of: "import Hydra\n", with: "").replacingOccurrences(of: "HydraFaceCount.", with: "")
            XCTAssertFalse(rest.localizedCaseInsensitiveContains("hydra"), path)
        }
    }

    // MARK: The scan itself

    /// Planted mistakes: each one is noticed, so a pass above means something.
    func testTheScanNoticesWhatItLooksFor() {
        let manifest = """
        products: [.library(name: "LoreCore", targets: ["LoreCore", "Hydra"])],
        targets: [
            // .target(name: "Ghost", dependencies: ["Hydra"]),
            .target(name: "LoreCore", dependencies: ["Middle"], resources: [.process("Resources")]),
            .target(name: "Middle", dependencies: [.target(name: "Hydra")]),
            .target(name: "Hydra"),
            .testTarget(name: "MiddleTests", dependencies: ["Middle"]),
        ]
        """
        let targets = Self.targets(inManifest: Self.withoutComments(manifest))
        XCTAssertEqual(targets, ["LoreCore": ["Middle"], "Middle": ["Hydra"], "Hydra": [], "MiddleTests": ["Middle"]])
        XCTAssertEqual(Self.reach(from: "LoreCore", in: targets), ["Middle", "Hydra"], "through something else")
        XCTAssertEqual(Self.products(inManifest: manifest)["LoreCore"], ["LoreCore", "Hydra"])

        XCTAssertEqual(Self.imports(in: "import LoreCore\n@testable import Hydra\n@_exported import struct Vision.X\n"), ["LoreCore", "Hydra", "Vision"])
        XCTAssertEqual(Self.faceNames("public var faces: Int; let faceCount = 1; var nightFaces = 2; companions"), ["faces", "faceCount", "nightFaces", "companions"])
        XCTAssertEqual(Self.faceNames("let surface = Facelift.card; interface(facetime)"), [])
        XCTAssertEqual(Self.sends("let r = URLRequest(url: u)"), ["URLRequest"])
        XCTAssertEqual(Self.codableBodies(in: "struct Draft: Codable {\n  var a = { 1 }()\n  var asksAboutFaces: Bool\n}\nstruct B { var c = 1 }").map(Self.countNames), [["asksAboutFaces"]])
        XCTAssertEqual(Self.withoutComments("let a = \"https://x\" // Hydra\n/* Hydra */let b = 1"), "let a = \"https://x\" \nlet b = 1")
    }

    // MARK: Reading the repo

    /// The app's files that turn photos into Deepvision's hints.
    private static let placeFlows = ["LoreApp/DeepvisionDevice.swift", "LoreApp/PhotoTextReader.swift", "LoreApp/NightImportModel.swift",
                                     "LoreApp/VenueSearch.swift"]

    /// This file is Packages/LoreCore/Tests/HydraTests/HydraBoundaryTests.swift.
    private static let root: URL = {
        var url = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    /// A file without its comments.
    private static func source(_ path: String) throws -> String {
        let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        return path.hasSuffix(".swift") ? withoutComments(text) : text
    }

    /// Every Swift file that ships, by its path in the repo, without its comments.
    private static let sources: [String: String] = {
        var out: [String: String] = [:]
        for folder in ["LoreApp", "LoreClip", "LoreShare", "LoreWidget", "Packages/LoreCore/Sources"] {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                let path = String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
                out[path] = try? source(path)
            }
        }
        return out
    }()

    /// `text` without // and /* */ comments. What's in a one-line string stays.
    private static func withoutComments(_ text: String) -> String {
        let comment = try! NSRegularExpression(pattern: #""(?:\\.|[^"\\\n])*"|//[^\n]*|/\*[\s\S]*?\*/"#)
        let whole = text as NSString
        var out = "", from = 0
        for match in comment.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            out += whole.substring(with: NSRange(location: from, length: match.range.location - from))
            let found = whole.substring(with: match.range)
            if found.hasPrefix("\"") { out += found }
            from = match.range.location + match.range.length
        }
        return out + whole.substring(from: from)
    }

    /// The first group of every match.
    private static func matches(_ pattern: String, in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        let whole = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { whole.substring(with: $0.range(at: 1)) }
    }

    private static func imports(in code: String) -> Set<String> {
        Set(matches(#"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:struct|class|enum|func|protocol|typealias|var|let)\s+)?(\w+)"#, in: code))
    }

    /// Names about faces: "faces", "faceCount", "nightFaces" and the old "companions". Not "surface" or "Facelift".
    private static func faceNames(_ code: String) -> [String] {
        matches(#"\b((?:faces?|\w*Faces?)(?![a-z])\w*|[cC]ompanions?)\b"#, in: code)
    }

    /// The count and the question it words, as the app names them.
    private static func countNames(_ code: String) -> [String] {
        matches(#"\b(HydraFace\w*|NightFaceFinder|NightFacesAsk|looksForFaces|FacesAsk|facesAsk|asksAboutFaces|faceFinder|faceCount)\b"#, in: code)
    }

    /// Words of code that talks to a server.
    private static func sends(_ code: String) -> [String] {
        matches(#"(\bURLSession\b|\bURLRequest\b|\bNWConnection\b|/rest/v1|/functions/v1|/storage/v1)"#, in: code)
    }

    /// Each target of a manifest with the targets it names as dependencies.
    private static func targets(inManifest text: String) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        guard let list = text.range(of: "targets: [\n").map({ String(text[$0.upperBound...]) }) else { return out }
        let start = try! NSRegularExpression(pattern: #"^\s*\.(?:target|executableTarget|testTarget|plugin|macro)\(name: "(\w+)""#, options: [.anchorsMatchLines])
        let whole = list as NSString
        let found = start.matches(in: list, range: NSRange(location: 0, length: whole.length))
        for (i, match) in found.enumerated() {
            let end = i + 1 < found.count ? found[i + 1].range.location : whole.length
            let entry = whole.substring(with: NSRange(location: match.range.location, length: end - match.range.location))
            var names = Set<String>()
            if let from = entry.range(of: "dependencies: ["), let depends = bracketed(entry[from.upperBound...]) {
                names = Set(matches(#""(\w+)""#, in: depends))
            }
            out[whole.substring(with: match.range(at: 1))] = names
        }
        return out
    }

    /// The text up to the bracket that closes one already open.
    private static func bracketed(_ text: Substring) -> String? {
        var depth = 1
        for i in text.indices {
            if text[i] == "[" { depth += 1 }
            if text[i] == "]" { depth -= 1 }
            if depth == 0 { return String(text[..<i]) }
        }
        return nil
    }

    private static func products(inManifest text: String) -> [String: [String]] {
        var out: [String: [String]] = [:]
        let regex = try! NSRegularExpression(pattern: #"\.(?:library|executable)\(name: "(\w+)",[^\[\n]*targets: \[([^\]]*)\]"#)
        let whole = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            out[whole.substring(with: match.range(at: 1))] = matches(#""(\w+)""#, in: whole.substring(with: match.range(at: 2)))
        }
        return out
    }

    /// Every target `name` depends on, however far down.
    private static func reach(from name: String, in targets: [String: Set<String>]) -> Set<String> {
        var seen = Set<String>(), next = Array(targets[name] ?? [])
        while let one = next.popLast() {
            if seen.insert(one).inserted { next += targets[one] ?? [] }
        }
        return seen
    }

    /// The bodies of the types declared Codable or Encodable: what can be saved or sent as it is.
    private static func codableBodies(in code: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\b(?:struct|class|enum|extension|actor)\s+[\w.<>]+\s*:[^{\n]*\b(?:Codable|Encodable)\b[^{\n]*\{"#)
        let whole = code as NSString
        return regex.matches(in: code, range: NSRange(location: 0, length: whole.length)).map {
            braced(whole.substring(from: $0.range.location + $0.range.length))
        }
    }

    private static func body(of declaration: String, in code: String) -> String? {
        guard let at = code.range(of: declaration), let open = code[at.upperBound...].firstIndex(of: "{") else { return nil }
        return braced(String(code[code.index(after: open)...]))
    }

    /// The text up to the brace that closes one already open.
    private static func braced(_ text: String) -> String {
        var depth = 1
        for i in text.indices {
            if text[i] == "{" { depth += 1 }
            if text[i] == "}" { depth -= 1 }
            if depth == 0 { return String(text[..<i]) }
        }
        return text
    }
}
