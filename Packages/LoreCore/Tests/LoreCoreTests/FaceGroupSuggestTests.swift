import XCTest
@testable import LoreCore

/// Grouping the faces in a stop's photos by how alike they are (FaceGroupSuggest.swift). The prints
/// are made-up numbers: no pictures, no people.
final class FaceGroupSuggestTests: XCTestCase {
    /// A print pointing mostly along one of eight directions, nudged a little.
    private func face(_ id: String, _ photo: String, person: Int, nudge: Float = 0) -> FacePrint {
        var v = [Float](repeating: 0, count: 8)
        v[person] = 1
        v[(person + 1) % 8] = nudge
        return FacePrint(id: id, photoId: photo, vector: v)
    }

    func testAlikeFacesGroupAndDifferentOnesDoNot() {
        let groups = FaceGroupSuggest.groups([
            face("a1", "p1", person: 0), face("b1", "p1", person: 3),
            face("a2", "p2", person: 0, nudge: 0.2), face("b2", "p3", person: 3, nudge: -0.2),
            face("a3", "p3", person: 0, nudge: 0.3), face("c1", "p3", person: 6),
        ])
        XCTAssertEqual(groups.map(\.faceIds), [["a1", "a2", "a3"], ["b1", "b2"], ["c1"]], "in the most photos first")
        XCTAssertEqual(groups.first?.photoIds, ["p1", "p2", "p3"])
    }

    func testTwoFacesInOnePhotoAreTwoPeople() {
        let twins = [face("a", "p1", person: 0), face("b", "p1", person: 0, nudge: 0.05)]
        XCTAssertEqual(FaceGroupSuggest.groups(twins).count, 2, "however alike they are")
    }

    func testOnlySomeoneInTwoPhotosIsACompanion() {
        let prints = [face("a1", "p1", person: 0), face("a2", "p2", person: 0), face("walker", "p2", person: 4)]
        XCTAssertEqual(FaceGroupSuggest.companions(prints).map(\.faceIds), [["a1", "a2"]])
        XCTAssertEqual(FaceGroupSuggest.companions([]), [])
    }

    func testPrintsThatCannotBeComparedStayApart() {
        let prints = [FacePrint(id: "a", photoId: "p1", vector: [1, 0]), FacePrint(id: "b", photoId: "p2", vector: [1, 0, 0]),
                      FacePrint(id: "blank", photoId: "p3", vector: [0, 0]), FacePrint(id: "bad", photoId: "p4", vector: [.nan, 1])]
        XCTAssertEqual(FaceGroupSuggest.groups(prints).map(\.faceIds), [["a"], ["b"]])
        // Size doesn't matter, only direction.
        XCTAssertEqual(FaceGroupSuggest.groups([FacePrint(id: "a", photoId: "p1", vector: [1, 1]),
                                                FacePrint(id: "b", photoId: "p2", vector: [5, 5])]).count, 1)
    }

    func testACrowdIsCappedAndQuick() {
        let crowd = (0..<400).map { face("f\($0)", "p\($0)", person: $0 % 8) }
        let groups = FaceGroupSuggest.groups(crowd)
        XCTAssertEqual(groups.count, 8)
        XCTAssertEqual(groups.flatMap(\.faceIds).count, FaceGroupSuggest.maxFaces)
    }
}
