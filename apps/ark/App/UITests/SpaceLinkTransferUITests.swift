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

        let bookmarksButton = app.buttons["Export All Spaces as Bookmarks…"]
        func reveal(_ button: XCUIElement) {
            let form = app.collectionViews.firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 10))
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
            for _ in 0..<24 where !button.isHittable {
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            XCTAssertTrue(button.isHittable)
        }
        for button in [app.buttons["Export Spaces Backup…"], bookmarksButton] {
            reveal(button)
            button.tap()
            let save = app.buttons["Save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 60))
            let cancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(cancel.isHittable)
            cancel.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        }
        let exportMenu = app.buttons["Export Space Links…"]
        reveal(exportMenu)
        exportMenu.tap()
        let personal = app.descendants(matching: .any)["Export Personal"].firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        personal.tap()
        // The Files picker runs out of process and may cold-start after the sheet appears.
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 60))
    }
}
