import XCTest

@MainActor
final class CollectionLinkUITests: XCTestCase {
    func testSharedLinkPreviewAndCancel() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1"]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tab 1"].waitForExistence(timeout: 35))
        try selectPageCommand("Settings", in: app)
        let form = app.collectionViews["ark.settings.form"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        let action = app.buttons["Import Shared Link…"].firstMatch
        for _ in 0..<12 where !action.isHittable { form.swipeUp() }
        XCTAssertTrue(action.isHittable)
        action.tap()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Preview"].firstMatch.isEnabled)
        field.tap()
        field.typeText("invalid")
        app.buttons["Preview"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Import as New Space"].exists)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }
}
