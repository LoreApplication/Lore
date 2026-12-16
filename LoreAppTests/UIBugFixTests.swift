import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// #278 review, bugs 6 and 9: Save on Edit profile never writes over a photo that is still
/// uploading from the viewer, and the stop caption under a share editor photo tile scales with the
/// person's text size. (Bug 5 and bug 8's logic are in LoreCore's `BugFixHelpersTests`.)
@MainActor
final class UIBugFixTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set("11111111-1111-4111-8111-111111111111", forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    // MARK: Bug 6

    func testSaveWaitsForAPhotoStillUploadingFromTheViewer() async {
        StubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/storage/v1/object/avatars") {
                Thread.sleep(forTimeInterval: 0.5)       // a slow upload
            }
            return (200, "{}")
        }
        let model = ProfileModel()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let change = Task { await model.changeAvatar(image) }
        for _ in 0..<200 where !model.photoIsChanging { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(model.photoIsChanging, "the photo shows as changing while it uploads")

        let message = await model.save()
        XCTAssertEqual(message, ProfileModel.photoStillUploadingMessage)
        XCTAssertTrue(StubNetwork.requests.filter { $0.path == "/rest/v1/profiles" }.isEmpty,
                      "Save sent nothing, so it can't put the old photo back")

        await change.value
        XCTAssertFalse(model.photoIsChanging, "once the upload settles Save is allowed again")
    }

    // MARK: Bug 9

    private func captionHeight(at size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: PhotoTileCaption(text: "Le Bain").dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: 76, height: .greatestFiniteMagnitude)).height
    }

    func testTileCaptionGrowsWithTextSize() {
        let standard = captionHeight(at: .large)
        let huge = captionHeight(at: .accessibility5)
        XCTAssertGreaterThan(huge, standard * 1.5, "a fixed 10.5 pt caption would be the same height")
        XCTAssertGreaterThan(standard, 0)
    }
}
