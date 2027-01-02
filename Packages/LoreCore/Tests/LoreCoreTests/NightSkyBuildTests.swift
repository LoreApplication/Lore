import XCTest
@testable import LoreCore

/// The sky that fills in as a night is added (`LaunchFlags.nightSkyBuilds`).
final class NightSkyBuildTests: XCTestCase {
    private let widths = [320.0, 375, 393, 440]

    func testItGivesWayToTheQuestion() {
        XCTAssertEqual(NightSkyBuild.height(room: 0), 200, "not measured yet")
        XCTAssertEqual(NightSkyBuild.height(room: 790), 200)
        // An iPhone with the keyboard up still shows the name being typed; a small one only the bar.
        let typing = NightSkyBuild.height(room: 454)
        XCTAssertTrue((NightSkyBuild.least..<NightSkyBuild.roomy).contains(typing), "\(typing)")
        XCTAssertEqual(NightSkyBuild.height(room: 360), NightSkyBuild.band)
        for room in stride(from: 100.0, through: 1000, by: 10) {
            let h = NightSkyBuild.height(room: room)
            XCTAssertTrue(h == NightSkyBuild.band || h <= room * 0.3 + 0.5, "\(room): \(h)")
        }
    }

    func testEverythingStaysInside() {
        for width in widths {
            for height in [NightSkyBuild.full, 185, NightSkyBuild.roomy, 136, NightSkyBuild.least] {
                for count in 0...14 {
                    let sky = NightSkyBuild(count: count, width: width, height: height)
                    let at = sky.points(night: "2026-12-19")
                    XCTAssertEqual(at.count, count)
                    for p in at {
                        XCTAssertTrue((8...(width - 8)).contains(p.x), "\(width) \(count): \(p)")
                        XCTAssertGreaterThanOrEqual(p.y, NightSkyBuild.band, "clear of the bar: \(width)x\(height) \(count)")
                        XCTAssertLessThanOrEqual(p.y + (sky.namesPlaces ? NightSkyBuild.nameDrop + 8 : 0), sky.titleY - 10,
                                                 "clear of the name: \(width)x\(height) \(count)")
                    }
                    guard sky.showsFaces else { continue }
                    for people in 1...9 {
                        for f in sky.faces(people, by: at.last) {
                            XCTAssertTrue((16...(width - 16)).contains(f.x), "\(width) \(people): \(f)")
                            XCTAssertLessThanOrEqual(f.y + NightSkyBuild.faceSize / 2, sky.titleY - 13)
                        }
                    }
                }
            }
        }
    }

    /// The faces are under the last star's name, not over it.
    func testTheFacesAreClearOfTheLastPlacesName() throws {
        for width in widths {
            for count in 1...NightSkyBuild.mostNamed {
                for date in ["2026-12-19", "2026-12-30", "2026-12-31"] {
                    let sky = NightSkyBuild(count: count, width: width, height: NightSkyBuild.full)
                    let last = try XCTUnwrap(sky.points(night: date).last)
                    let face = try XCTUnwrap(sky.faces(2, by: last).first)
                    XCTAssertGreaterThanOrEqual(face.y - NightSkyBuild.faceSize / 2, last.y + NightSkyBuild.nameDrop + 6, "\(count) \(date)")
                }
            }
        }
    }

    func testTheyGoLeftToRightAndANewOneLeavesTheOthersBe() {
        let four = NightSkyBuild(count: 4, width: 393, height: 200).points(night: "2026-12-19")
        XCTAssertEqual(four.map(\.x), four.map(\.x).sorted())
        XCTAssertEqual(Array(NightSkyBuild(count: 5, width: 393, height: 200).points(night: "2026-12-19").prefix(4)), four)
    }

    func testNamesGoBeforeStarsDo() {
        XCTAssertTrue(NightSkyBuild(count: 5, width: 393, height: 200).namesPlaces)
        let many = NightSkyBuild(count: 7, width: 393, height: 200)
        XCTAssertFalse(many.namesPlaces)
        XCTAssertEqual(many.points(night: "n").count, 7)
        let short = NightSkyBuild(count: 3, width: 393, height: 136)
        XCTAssertFalse(short.namesPlaces)
        XCTAssertFalse(short.showsFaces)
        XCTAssertTrue(short.showsNight)
        XCTAssertFalse(NightSkyBuild(count: 3, width: 393, height: NightSkyBuild.band).showsNight)
    }

    func testFourFacesThenHowManyMore() {
        XCTAssertTrue(NightSkyBuild.faces(of: 4) == (4, 0))
        XCTAssertTrue(NightSkyBuild.faces(of: 6) == (4, 2))
        let sky = NightSkyBuild(count: 1, width: 393, height: 200)
        XCTAssertEqual(sky.faces(6, by: nil).count, 5)
        XCTAssertEqual(sky.faces(0, by: nil), [])
    }

    func testWhatVoiceOverReads() {
        XCTAssertEqual(NightSkyBuild.spoken(places: ["Dante", "Smalls"], people: ["Ava", "Jo"], title: "WV Holiday Bar Crawl"),
                       "Dante, Smalls. Ava, Jo. WV Holiday Bar Crawl")
        XCTAssertEqual(NightSkyBuild.spoken(places: ["Dante"], people: [], title: " "), "Dante")
        XCTAssertEqual(NightSkyBuild.spoken(places: [], people: [], title: ""), "")
    }

    func testItMovesQuickly() {
        XCTAssertLessThanOrEqual(NightSkyBuildMotion.line + NightSkyBuildMotion.star, 0.8)
        XCTAssertLessThanOrEqual(NightSkyBuildMotion.grow + NightSkyBuildMotion.letGo, 0.6)
        XCTAssertEqual(NightSkyBuildMotion.start(40), NightSkyBuildMotion.start(5), "a long night doesn't wait for all of them")
        XCTAssertLessThan(NightSkyBuildMotion.lands(0, hasLine: false), NightSkyBuildMotion.lands(0, hasLine: true))
    }
}
