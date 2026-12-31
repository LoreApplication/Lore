import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

@MainActor
final class ProfileDropDiagTests: XCTestCase {
    final class Nav: ObservableObject { @Published var tab: AppTab = .feed; @Published var visit = 0; @Published var direct = false }
    struct Page: View {
        @ObservedObject var nav: Nav
        @StateObject var model = AppModel()
        @StateObject var auth = AuthModel()
        var body: some View {
            NavigationStack {
                TabScrollPages(tab: nav.tab, feed: { Color.gray }, profile: {
                    ProfileView(model: model, auth: auth, profileTab: .constant(.nights),
                                scrollRequest: .constant(nil), headerSheet: .constant(nil), visit: nav.visit)
                }, profileScrollsItself: true)
            }
            .environment(\.faceliftReduceMotion, false)
        }
    }
    static func dump(_ l: CALayer, _ d: Int = 0, _ out: inout String) {
        let f = l.frame
        out += String(repeating: " ", count: d) + "\(type(of: l)) f=\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height)) \(l.contents != nil ? "C" : "") anim=\(l.animationKeys() ?? []) \(l.masksToBounds ? "clip" : "") r=\(l.cornerRadius)\n"
        for s in l.sublayers ?? [] { dump(s, d + 1, &out) }
    }
    /// rows (points) where the magenta photo is seen, and the card's lowest row.
    static func scan(_ img: UIImage) -> (photoTop: Double, photoBottom: Double)? {
        let cg = img.cgImage!, w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var top = -1, bottom = -1
        for y in 0..<h { for x in 0..<min(w, 120) { let i = (y * w + x) * 4
            if buf[i] < 60, buf[i+1] > 200, buf[i+2] < 60 { if top < 0 { top = y }; bottom = y } } }
        return top < 0 ? nil : (Double(top), Double(bottom))
    }
    func testDiag() async throws {
        let session = TestSession.begin()
        let store = FakeServer.install(scenario: "regular")
        store.applySession(to: .standard)
        MotionEnv.playsForTest = true
        defer { MotionEnv.playsForTest = false; FakeServer.uninstall(); session.end(); OwnPhoto.shared.drop() }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 60)).image { c in
            UIColor(red: 0, green: 1, blue: 0, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 90, height: 60)) }
        for mode in ["phone", "url"] {
            if mode == "phone" { await OwnPhoto.shared.keep(photo, for: SupabaseAPI.shared.userId) }
            else { OwnPhoto.shared.drop() }
            XCTAssertEqual(OwnPhoto.shared.image != nil, mode == "phone")
            let nav = Nav()
            let host = UIHostingController(rootView: Page(nav: nav))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 800)
            window.rootViewController = host
            window.isHidden = false
            try await Task.sleep(nanoseconds: 1_000_000_000)
            for round in 0..<3 {
                nav.visit += 1; nav.tab = .profile
                let t0 = Date(); var n = 0
                while Date().timeIntervalSince(t0) < 1.3 {
                    try await Task.sleep(nanoseconds: 5_000_000)
                    let r = UIGraphicsImageRenderer(size: window.bounds.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
                    let t = Date().timeIntervalSince(t0)
                    let img = r.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
                    let s = Self.scan(img)
                    print("DIAG \(mode) r\(round) t=\(String(format: "%.3f", t)) photo=\(String(describing: s))")
                    if n < 14 || n % 5 == 0 { try? img.pngData()!.write(to: URL(fileURLWithPath: "/tmp/polish11/\(mode)-\(round)-\(String(format: "%02d", n)).png")) }
                    if n == 6 { var o = ""; Self.dump(window.layer, 0, &o); try? o.write(toFile: "/tmp/polish11/\(mode)-\(round)-layers.txt", atomically: true, encoding: .utf8) }
                    n += 1
                }
                nav.tab = .feed
                try await Task.sleep(nanoseconds: 300_000_000)
            }
            window.isHidden = true; window.rootViewController = nil
        }
    }
}
