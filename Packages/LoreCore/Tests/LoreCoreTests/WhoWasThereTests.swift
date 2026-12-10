import XCTest
@testable import LoreCore

final class WhoWasThereTests: XCTestCase {

    func testWithLineHidesBlankPerson() {
        XCTAssertEqual(withLine("Sam"), "with Sam")
        XCTAssertEqual(withLine("  Sam "), "with Sam")
        XCTAssertNil(withLine(""))
        XCTAssertNil(withLine("   "))
    }

    func testPersonFromNames() {
        XCTAssertEqual(personFromNames([]), "")
        XCTAssertEqual(personFromNames(["Sam"]), "Sam")
        XCTAssertEqual(personFromNames(["Sam", "Priya"]), "Sam and Priya")
        XCTAssertEqual(personFromNames(["Sam", "Priya", "Devin"]), "Sam, Priya and 1 more")
        XCTAssertEqual(personFromNames(["Sam", "Priya", "Devin", "Mo"]), "Sam, Priya and 2 more")
    }

    func testPersonFromNamesSkipsBlanks() {
        XCTAssertEqual(personFromNames(["", "Sam", "  "]), "Sam")
    }

    func testTypedNameWinsOverTags() {
        XCTAssertEqual(resolvedPerson(typed: "Mom", taggedNames: ["Sam"]), "Mom")
        XCTAssertEqual(resolvedPerson(typed: "  ", taggedNames: ["Sam", "Priya"]), "Sam and Priya")
        XCTAssertEqual(resolvedPerson(typed: "", taggedNames: []), "")
    }
}
