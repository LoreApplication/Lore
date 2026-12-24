import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Follow requests answered inline at the top of Activity.
final class ActivityRequestsTests: XCTestCase {

    private func request(_ id: String) -> FollowRequest {
        FollowRequest(profile: SBProfile(id: id, username: "user_\(id)", phone: nil, displayName: nil, bio: nil,
                                         avatarUrl: nil, tasteTags: nil, inviteCode: nil),
                      createdAt: "")
    }

    func testTheNewestThreeShowInline() {
        let all = ["a", "b", "c", "d", "e"].map(request)
        XCTAssertEqual(ActivityRequestsSection.visible(all).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(ActivityRequestsSection.visible(Array(all.prefix(2))).map(\.id), ["a", "b"])
    }

    func testSeeAllOnlyWhenSomeAreHidden() {
        XCTAssertNil(ActivityRequestsSection.seeAllTitle(0))
        XCTAssertNil(ActivityRequestsSection.seeAllTitle(3))
        XCTAssertEqual(ActivityRequestsSection.seeAllTitle(5), "See all 5")
    }

    /// Requests are answered at the top, so the inbox under them doesn't list them again.
    func testTheInboxLeavesOutFollowRequests() {
        let now = Date()
        func event(_ id: String, _ kind: ActivityEvent.Kind, _ actor: String) -> ActivityEvent {
            ActivityEvent(id: id, kind: kind, createdAt: now, actorId: actor, actorUsername: "user_\(actor)",
                          nightId: kind == .like ? "n1" : nil, nightTitle: kind == .like ? "WV Holiday Bar Crawl" : nil,
                          detail: kind == .like ? "1" : nil)
        }
        let rows = ActivityInbox.rows([
            event("e1", .followRequest, "a"),
            event("e2", .like, "b"),
            event("e3", .follower, "c"),
            event("e4", .followRequest, "d"),
        ])
        XCTAssertTrue(rows.contains { $0.kind == .followRequest }, "the fixture has request rows to drop")
        let inbox = ActivityView.inboxRows(rows)
        XCTAssertFalse(inbox.contains { $0.kind == .followRequest })
        XCTAssertEqual(Set(inbox.map(\.kind)), [.like, .follower])
    }
}

/// Answers every request with an empty 200 from memory, so nothing here reaches Supabase.
final class ActivityOfflineStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// A profile opened from a request at the top of Activity belongs to the screen, not the row:
/// accepting from that profile removes the row, and the profile must stay open.
@MainActor
final class ActivityRequestsProfileTests: XCTestCase {

    final class Requests: ObservableObject {
        @Published var list: [FollowRequest]
        init(_ list: [FollowRequest]) { self.list = list }
    }

    struct Screen: View {
        @ObservedObject var requests: Requests
        let model: AppModel
        let activity: ActivityModel
        var body: some View {
            ActivityView(model: model, activity: activity, loads: false, previewRequests: requests.list)
        }
    }

    override func setUp() async throws {
        NoNetwork.on
        URLProtocol.registerClass(ActivityOfflineStub.self)
    }
    override func tearDown() async throws { URLProtocol.unregisterClass(ActivityOfflineStub.self) }

    private func wait(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    func testAProfileOpenedFromAnInlineRequestStaysOpenWhenItsRowGoes() throws {
        // Reading elements needs the accessibility runtime on; `read` turns it on.
        try ScreenElements.read(EmptyView()) { _ in }
        let jordan = FollowRequest(profile: SBProfile(id: "0de00000-0000-4000-8000-0000000000d2", username: "jordanlee",
                                                      phone: nil, displayName: "Jordan Lee", bio: nil, avatarUrl: nil,
                                                      tasteTags: nil, inviteCode: nil),
                                   createdAt: "")
        let requests = Requests([jordan])
        let host = UIHostingController(rootView: Screen(requests: requests, model: AppModel(), activity: ActivityModel()))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 900)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func person() -> NSObject? {
            ScreenElements.elements(in: host.view).first {
                ($0.accessibilityLabel ?? "").contains("Jordan Lee") && $0.accessibilityHint == "Opens their profile"
            }
        }
        wait { person() != nil }
        _ = try XCTUnwrap(person(), "Jordan's name opens his profile").accessibilityActivate()
        wait { host.presentedViewController != nil }
        XCTAssertNotNil(host.presentedViewController, "the profile opened")

        // Accepted from the profile: the request leaves the list.
        requests.list = []
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        XCTAssertNotNil(host.presentedViewController, "the profile stays open after its row goes")
    }
}
