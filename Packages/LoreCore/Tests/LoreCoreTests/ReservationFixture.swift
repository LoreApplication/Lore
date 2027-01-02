import Foundation
import XCTest
@testable import LoreCore

/// One fixture under `Resources/Reservations/<site>/NN-name.txt` (docs/universe/reservations.md,
/// section 8): an expectations header, a `---` line, then the mail or the link exactly as it would be
/// pasted.
///
///     # provider: resy
///     # kind: confirmed
///     # venue: Carbone
///     # day: 2027-01-14
///     # time: 20:00
///     # party: 4
///     # experience: Dining Room
///     # confidence: exact
///     # missing:
///     # received: 2027-01-02T15:04:00-05:00
///     ---
///     Subject: Your reservation at Carbone is confirmed
///     ...
///
/// The header is the whole expectation: a key that isn't there means the parser must not read that
/// field at all. So every fixture says exactly what comes out, and a parser that starts guessing fails.
/// The fixtures are synthetic. Real, redacted confirmations join them before the flag turns on.
struct ReservationFixture {
    /// The four sites' folders, in the order `ReservationConnectors.all` has them.
    static let sites = ["resy", "opentable", "sevenrooms", "tock"]
    /// New York, where every fixture's table is.
    static let calendar = ReservationSeed.calendar

    /// "resy/01-plain.txt", for failure messages.
    let path: String
    /// Nil in the `none` folder: nothing there is a reservation.
    let provider: ReservationProvider?
    var kind: ParsedReservation.Kind?
    var venue: String?
    /// "2027-01-14"
    var day: String?
    /// "20:00"
    var time: String?
    var partySize: Int?
    var experience: String?
    var address: String?
    var confirmation: String?
    var nameOnBooking: String?
    var notes: String?
    var slug: String?
    var manage: String?
    var isPrepaid = false
    var confidence: ParsedReservation.Confidence?
    var missing: Set<ParsedReservation.Field> = []
    /// Other sites the mail names. They may say "maybe", never "yes".
    var mentions: Set<ReservationProvider> = []
    /// In the `none` folder: the sites that think it may be theirs, and still read nothing.
    var recognized: Set<ReservationProvider> = []
    var received = Date.distantPast
    /// The mail or the link, exactly as pasted.
    var text = ""

    /// What was pasted, as the app would build it.
    var source: ReservationSource { ReservationSource(text: text, receivedAt: received) }

    /// The situation's number: "01" of "resy/01-plain.txt".
    var number: String { String((path as NSString).lastPathComponent.prefix(2)) }

    struct Problem: Error, CustomStringConvertible {
        let description: String
    }

    // MARK: Loading

    /// Every fixture in one folder ("resy", "none"), in file order.
    static func load(_ folder: String) throws -> [ReservationFixture] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "txt", subdirectory: "Resources/Reservations/\(folder)") ?? []
        return try urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
            try ReservationFixture(path: folder + "/" + url.lastPathComponent,
                                   contents: String(contentsOf: url, encoding: .utf8))
        }
    }

    /// Every fixture of the four sites.
    static func loadSites() throws -> [ReservationFixture] { try sites.flatMap { try load($0) } }

    init(path: String, contents: String) throws {
        self.path = path
        guard let split = contents.range(of: "\n---\n") ?? (contents.hasSuffix("\n---") ? contents.range(of: "\n---", options: .backwards) : nil) else {
            throw Problem(description: "\(path): no --- line between the header and the mail")
        }
        text = String(contents[split.upperBound...])
        if text.hasSuffix("\n") { text.removeLast() }

        var values: [String: String] = [:]
        for line in contents[..<split.lowerBound].components(separatedBy: "\n") {
            guard line.hasPrefix("# "), let colon = line.firstIndex(of: ":") else {
                throw Problem(description: "\(path): a header line reads \"# key: value\", not \"\(line)\"")
            }
            let key = String(line[line.index(line.startIndex, offsetBy: 2)..<colon])
            guard values[key] == nil else { throw Problem(description: "\(path): \(key) is there twice") }
            values[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        func take(_ key: String) -> String? {
            guard let value = values.removeValue(forKey: key) else { return nil }
            return value.isEmpty ? nil : value
        }
        func sites(_ key: String) throws -> Set<ReservationProvider> {
            try Set((take(key) ?? "").split(separator: ",").map { name in
                guard let site = ReservationProvider(rawValue: name.trimmingCharacters(in: .whitespaces)) else {
                    throw Problem(description: "\(path): \(key) names \"\(name)\", which isn't a site")
                }
                return site
            })
        }

        guard let name = take("provider") else { throw Problem(description: "\(path): no provider") }
        if name == "none" {
            provider = nil
        } else if let site = ReservationProvider(rawValue: name) {
            provider = site
        } else {
            throw Problem(description: "\(path): \"\(name)\" isn't a site")
        }
        guard let stamp = take("received"), let date = ISO8601DateFormatter().date(from: stamp) else {
            throw Problem(description: "\(path): received needs a time like 2027-01-02T15:04:00-05:00")
        }
        received = date
        recognized = try sites("recognized")
        mentions = try sites("mentions")

        if provider != nil {
            guard let kindName = take("kind"), let kind = ParsedReservation.Kind(rawValue: kindName) else {
                throw Problem(description: "\(path): kind is confirmed, changed, cancelled or reminder")
            }
            self.kind = kind
            let levels: [String: ParsedReservation.Confidence] = ["guess": .guess, "likely": .likely, "exact": .exact]
            guard let level = take("confidence").flatMap({ levels[$0] }) else {
                throw Problem(description: "\(path): confidence is guess, likely or exact")
            }
            confidence = level
            guard values["missing"] != nil else { throw Problem(description: "\(path): say what is missing, even when nothing is") }
            missing = try Set((take("missing") ?? "").split(separator: ",").map { field in
                guard let known = ParsedReservation.Field(rawValue: field.trimmingCharacters(in: .whitespaces)) else {
                    throw Problem(description: "\(path): missing names \"\(field)\": it is venue, day, time or partySize")
                }
                return known
            })
            venue = take("venue")
            day = take("day")
            time = take("time")
            if let party = take("party") {
                guard let size = Int(party) else { throw Problem(description: "\(path): party is a number") }
                partySize = size
            }
            experience = take("experience")
            address = take("address")
            confirmation = take("confirmation")
            nameOnBooking = take("name")
            notes = take("notes")
            slug = take("slug")
            manage = take("manage")
            isPrepaid = take("prepaid") == "true"
        }
        guard values.isEmpty else {
            throw Problem(description: "\(path): the header has keys nothing reads: \(values.keys.sorted().joined(separator: ", "))")
        }
    }

    // MARK: Checking

    static func text(day: DateComponents?) -> String? {
        guard let y = day?.year, let m = day?.month, let d = day?.day else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func text(time: DateComponents?) -> String? {
        guard let h = time?.hour else { return nil }
        return String(format: "%02d:%02d", h, time?.minute ?? 0)
    }

    /// `parsed` against the header, field by field. Every failure names the file.
    func check(_ parsed: ParsedReservation?, file: StaticString = #filePath, line: UInt = #line) {
        guard let provider else {
            XCTAssertNil(parsed, "\(path): this isn't a reservation, and nothing should be read from it", file: file, line: line)
            return
        }
        guard let parsed else {
            XCTFail("\(path): nothing was read", file: file, line: line)
            return
        }
        XCTAssertEqual(parsed.provider, provider, "\(path): provider", file: file, line: line)
        XCTAssertEqual(parsed.kind, kind, "\(path): kind", file: file, line: line)
        XCTAssertEqual(parsed.venue?.name, venue, "\(path): venue", file: file, line: line)
        XCTAssertEqual(Self.text(day: parsed.day), day, "\(path): day", file: file, line: line)
        XCTAssertEqual(Self.text(time: parsed.time), time, "\(path): time", file: file, line: line)
        XCTAssertEqual(parsed.partySize, partySize, "\(path): party", file: file, line: line)
        XCTAssertEqual(parsed.confirmation.experience, experience, "\(path): experience", file: file, line: line)
        XCTAssertEqual(parsed.venue?.address, address, "\(path): address", file: file, line: line)
        XCTAssertEqual(parsed.confirmation.number, confirmation, "\(path): confirmation", file: file, line: line)
        XCTAssertEqual(parsed.confirmation.nameOnBooking, nameOnBooking, "\(path): name", file: file, line: line)
        XCTAssertEqual(parsed.notes, notes, "\(path): notes", file: file, line: line)
        XCTAssertEqual(parsed.venue?.providerSlug, slug, "\(path): slug", file: file, line: line)
        XCTAssertEqual(parsed.confirmation.manageURL?.absoluteString, manage, "\(path): manage", file: file, line: line)
        XCTAssertEqual(parsed.confirmation.isPrepaid, isPrepaid, "\(path): prepaid", file: file, line: line)
        XCTAssertEqual(parsed.confidence, confidence, "\(path): confidence", file: file, line: line)
        XCTAssertEqual(parsed.missing, missing, "\(path): missing", file: file, line: line)
        // A manage link is only ever the site's own, over https.
        if let link = parsed.confirmation.manageURL {
            XCTAssertEqual(ReservationRules.manageURL(link, for: provider), link, "\(path): the manage link", file: file, line: line)
        }
        // Whole, it is a real moment in New York.
        if parsed.missing.isDisjoint(with: [.day, .time]) {
            XCTAssertNotNil(parsed.startsAt(calendar: Self.calendar), "\(path): startsAt", file: file, line: line)
        }
    }

    /// One site's folder against its connector: at least twelve fixtures, the twelve situations all
    /// there, each recognised and each read to its header. Returns how many were checked.
    @discardableResult
    static func checkEvery(in folder: String, with connector: any ReservationConnector,
                           file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        let fixtures = try load(folder)
        XCTAssertGreaterThanOrEqual(fixtures.count, 12, "\(folder): at least twelve fixtures", file: file, line: line)
        let numbers = Set(fixtures.map(\.number))
        for situation in 1...12 {
            XCTAssertTrue(numbers.contains(String(format: "%02d", situation)), "\(folder): situation \(situation) has no fixture",
                          file: file, line: line)
        }
        for fixture in fixtures {
            XCTAssertEqual(fixture.provider, connector.provider, "\(fixture.path) is in the wrong folder", file: file, line: line)
            XCTAssertGreaterThan(connector.recognizes(fixture.source), .no, "\(fixture.path): not recognised", file: file, line: line)
            // As the app reads it: the text, and when that can't be read, each link.
            fixture.check(ReservationConnectors.parse(fixture.source, connectors: [connector], calendar: calendar), file: file, line: line)
        }
        return fixtures.count
    }
}
