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
        XCTAssertEqual(personFromNames(["Sam", "Nia"]), "Sam and Nia")
        XCTAssertEqual(personFromNames(["Sam", "Nia", "Devin"]), "Sam, Nia and 1 more")
        XCTAssertEqual(personFromNames(["Sam", "Nia", "Devin", "Mo"]), "Sam, Nia and 2 more")
    }

    func testPersonFromNamesSkipsBlanks() {
        XCTAssertEqual(personFromNames(["", "Sam", "  "]), "Sam")
    }

    func testTypedNameWinsOverTags() {
        XCTAssertEqual(resolvedPerson(typed: "Mom", taggedNames: ["Sam"]), "Mom")
        XCTAssertEqual(resolvedPerson(typed: "  ", taggedNames: ["Sam", "Nia"]), "Sam and Nia")
        XCTAssertEqual(resolvedPerson(typed: "", taggedNames: []), "")
    }
}
