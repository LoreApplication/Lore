import XCTest
@testable import LoreCore

/// Your own phone number in Edit profile.
final class MyPhoneTests: XCTestCase {
    func testTheFieldShowsTheStoredNumber() {
        XCTAssertEqual(MyPhone.shown("+12125550101"), "(212) 555-0101")
        XCTAssertEqual(MyPhone.shown("212.555.0101"), "(212) 555-0101", "as typed at sign-up")
        XCTAssertEqual(MyPhone.shown("+447700900123"), "+447700900123")
        XCTAssertEqual(MyPhone.shown("555"), "555", "sign-up took anything")
        XCTAssertEqual(MyPhone.shown(nil), "")
    }

    func testWhatSaveDoes() {
        XCTAssertEqual(MyPhone.change(stored: nil, typed: "(212) 555-0101"), .set("+12125550101"))
        XCTAssertEqual(MyPhone.change(stored: "+12125550101", typed: "+44 7700 900123"), .set("+447700900123"))
        XCTAssertEqual(MyPhone.change(stored: "+12125550101", typed: " "), .remove)
        for untouched in [nil, "+12125550101", "555", " 212 555 0101 ", "+447700900123"] {
            XCTAssertEqual(MyPhone.change(stored: untouched, typed: MyPhone.shown(untouched)), .none, untouched ?? "nil")
        }
        XCTAssertEqual(MyPhone.change(stored: "+12125550101", typed: "+1 212 555 0101"), .none, "the same number")
    }

    func testWhatIsNotANumberSaysSo() {
        for typed in ["call me", "555", "(112) 555-0101", "+44 1"] {
            guard case .problem(let line) = MyPhone.change(stored: nil, typed: typed) else {
                XCTFail(typed)
                continue
            }
            XCTAssertFalse(line.contains("their"), "it's your number: \(line)")
        }
    }

    func testEveryAnswerButSavedSaysSomething() {
        XCTAssertNil(MyPhone.Answer.saved.problem)
        for answer in [MyPhone.Answer.taken, .invalid, .limit] { XCTAssertNotNil(answer.problem) }
    }
}
