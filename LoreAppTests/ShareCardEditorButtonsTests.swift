import XCTest
import SwiftUI
@testable import LoreApp

/// The share card editor offers Share and an X to close it. "Save to this night" is gone; Save
/// Image to Photos stays in the system share sheet.
@MainActor
final class ShareCardEditorButtonsTests: XCTestCase {
    func testTheEditorHasShareAndCloseAndNoSave() throws {
        let data = ShareCardData(title: "Friday at Dante", person: "Sam", score: 8.4,
                                 dateLabel: "Dec 12, 2026",
                                 venues: [("Dante", .drinks, 21 * 60 + 15)], photoURLs: [])
        try ScreenElements.read(ShareCardEditor(data: data, isPresented: .constant(true))) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNotNil(ScreenElements.button("Share", in: elements), "labels: \(labels)")
            XCTAssertNotNil(ScreenElements.button("Close", in: elements), "labels: \(labels)")
            XCTAssertFalse(labels.contains("Save to this night"), "labels: \(labels)")
            XCTAssertFalse(labels.contains("Done"), "labels: \(labels)")
        }
    }
}
