import XCTest

@MainActor
final class MembershipCardUITests: XCTestCase {
    func testLocalCardSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1"]
        try openCard(in: app)

        let design = app.buttons["Change card design"]
        let original = try XCTUnwrap(design.value as? String)
        design.tap()
        let changed = try XCTUnwrap(design.value as? String)
        XCTAssertNotEqual(original, changed)

        let flip = app.buttons["Flip card"]
        flip.tap()
        XCTAssertEqual(flip.value as? String, "Stamp collection")
        flip.tap()
        XCTAssertEqual(flip.value as? String, "Front")

        let edit = app.buttons["Edit name"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        edit.tap()
        let field = app.textFields["Display name"].firstMatch
        guard field.waitForExistence(timeout: 10) else {
            add(XCTAttachment(screenshot: app.screenshot()))
            return XCTFail("The card name editor did not open")
        }
        field.tap()
        // The test may run repeatedly on the same simulator.
        if let text = field.value as? String, text != field.placeholderValue, !text.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
        }
        let name = "Member " + UUID().uuidString.prefix(6)
        field.typeText(name)
        app.buttons["Save"].firstMatch.tap()
        let card = app.buttons["\(name)’s Ark membership card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let issued = try XCTUnwrap(card.value as? String)
        app.terminate()
        try openCard(in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.value as? String, issued)
        XCTAssertEqual(design.value as? String, changed)
        app.buttons["Save card as PNG"].tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 20))
    }

    private func openCard(in app: XCUIApplication) throws {
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tab 1"].waitForExistence(timeout: 35))
        try selectPageCommand("Settings", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].firstMatch.waitForExistence(timeout: 10))
        let form = app.collectionViews["ark.settings.form"].firstMatch
        let link = app.descendants(matching: .any)["My Ark"].firstMatch
        for _ in 0..<12 {
            if link.exists && link.isHittable { break }
            form.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(link.isHittable)
        link.tap()
        XCTAssertTrue(app.staticTexts["Only on this device"].firstMatch.waitForExistence(timeout: 10))
    }
}
