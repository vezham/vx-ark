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
        // The page menu is also a collection view while its popover dismisses.
        XCTAssertTrue(app.navigationBars["Settings"].firstMatch.waitForExistence(timeout: 15))

        let bookmarksButton = app.buttons["Export All Spaces as Bookmarks…"]
        func reveal(_ button: XCUIElement) {
            let form = app.collectionViews["ark.settings.form"].firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 10))
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
            // A few pixels at the bottom of the sheet can count as hittable
            // even when the tap would land below the visible form.
            let bottom = form.frame.intersection(app.frame).maxY
            for _ in 0..<24 {
                if button.exists, button.isHittable, button.frame.maxY <= bottom { return }
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            XCTAssertTrue(button.isHittable)
            XCTAssertLessThanOrEqual(button.frame.maxY, bottom)
        }
        for button in [app.buttons["Export Spaces Backup…"], bookmarksButton] {
            reveal(button)
            button.tap()
            let save = app.buttons["Save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 60))
            let cancel = app.buttons["Cancel"].firstMatch
            if cancel.waitForExistence(timeout: 5), cancel.isHittable {
                cancel.tap()
            } else {
                // Inside a folder, compact Files pickers show Back instead of
                // Cancel. Pull the sheet down from the middle of its title bar.
                let frame = app.frame
                let title = app.coordinate(withNormalizedOffset: .zero).withOffset(
                    CGVector(dx: frame.width / 2, dy: save.frame.midY - frame.minY)
                )
                title.press(forDuration: 0.1, thenDragTo: title.withOffset(CGVector(dx: 0, dy: frame.height * 0.6)))
            }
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
