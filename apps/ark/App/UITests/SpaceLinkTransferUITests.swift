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
        for _ in 0..<5 where !exportMenu.isHittable { app.swipeUp() }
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
