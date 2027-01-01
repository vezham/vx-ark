import XCTest
import UIKit

@MainActor
final class PageCaptureUITests: XCTestCase {
    func testCopiesFullPageImage() throws {
        let app = launchPage()
        let originalChangeCount = UIPasteboard.general.changeCount
        try selectPageCommand("Copy Full Page Image", in: app)
        assertImageCopied(since: originalChangeCount)
    }

    func testCopiesSelectedPageArea() throws {
        let app = launchPage()
        try selectPageCommand("Copy Page Area…", in: app)
        let surface = app.descendants(matching: .any)["page-capture-surface"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 10))
        let copy = app.buttons["Copy Area"]
        XCTAssertTrue(copy.exists)
        XCTAssertFalse(copy.isEnabled)
        let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.33))
        let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.55))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(copy.isEnabled)
        let originalChangeCount = UIPasteboard.general.changeCount
        copy.tap()
        assertImageCopied(since: originalChangeCount)
        XCTAssertTrue(surface.waitForNonExistence(timeout: 5))
    }

    func testCopiesPageElement() throws {
        let app = launchPage(captureFixture: true)
        let target = app.webViews.firstMatch.staticTexts["Capture target"]
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        let frame = target.frame

        try selectPageCommand("Copy Page Element…", in: app)
        let surface = app.descendants(matching: .any)["page-capture-surface"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 10))
        let viewport = surface.frame
        XCTAssertTrue(viewport.contains(CGPoint(x: frame.midX, y: frame.midY)))
        let originalChangeCount = UIPasteboard.general.changeCount
        surface.coordinate(withNormalizedOffset: CGVector(dx: (frame.midX - viewport.minX) / viewport.width,
                                                        dy: (frame.midY - viewport.minY) / viewport.height)).tap()
        assertImageCopied(since: originalChangeCount)
    }

    private func assertImageCopied(since originalChangeCount: Int, file: StaticString = #filePath, line: UInt = #line) {
        let copied = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "changeCount > %d AND hasImages == YES", originalChangeCount),
            object: UIPasteboard.general
        )
        XCTAssertEqual(XCTWaiter.wait(for: [copied], timeout: 30), .completed, file: file, line: line)
    }

    private func launchPage(captureFixture: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1"]
        if captureFixture { app.launchArguments.append("--capture-fixture") }
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tab 1"].waitForExistence(timeout: 30))
        return app
    }
}

@MainActor
extension XCTestCase {
    func selectPageCommand(_ title: String, in app: XCUIApplication) throws {
        let more = app.buttons["More"].firstMatch
        if !more.exists {
            // The address capsule exposes its favicon, text, and reload control separately.
            let address = try XCTUnwrap(app.buttons.matching(identifier: "Tab 1").allElementsBoundByIndex
                .first { $0.frame.width > 44 })
            // Let XCTest target the address text once the pill is ready for a tap.
            XCTAssertTrue(address.wait(for: \.isHittable, toEqual: true, timeout: 5))
            address.tap()
        }
        guard more.wait(for: \.isHittable, toEqual: true, timeout: 10) else {
            add(XCTAttachment(screenshot: app.screenshot()))
            return XCTFail("The page actions did not become available")
        }
        more.tap()
        let capture = app.descendants(matching: .any)[title].firstMatch
        let menu = app.collectionViews.firstMatch
        if menu.waitForExistence(timeout: 2) {
            for _ in 0..<4 where !capture.isHittable { menu.swipeUp() }
        }
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        capture.tap()
    }
}
