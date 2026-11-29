import XCTest

@MainActor
final class SpaceLinkTransferUITests: XCTestCase {
    func testSpacesSettingsCanPresentFileExport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1"]
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Tab 1"].waitForExistence(timeout: 30))
        try selectPageCommand("Settings", in: app)

        let importButton = app.buttons["Import Space Links…"]
        let exportMenu = app.buttons["Export Space Links…"]
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        // Scroll the sheet in small increments so both adjacent rows stay on screen.
        let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
        for _ in 0..<24 where !importButton.isHittable || !exportMenu.isHittable {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(importButton.isHittable)
        XCTAssertTrue(exportMenu.isHittable)
        exportMenu.staticTexts["Export Space Links…"].tap()
        let personal = app.descendants(matching: .any)["Export Personal"].firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        personal.tap()
        // The Files picker runs out of process and may cold-start after the sheet appears.
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 60))
    }
}
