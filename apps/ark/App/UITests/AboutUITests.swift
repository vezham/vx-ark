import XCTest
import UIKit

@MainActor
final class AboutUITests: XCTestCase {
    private func capture(_ name: String, in app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func returnToAbout(in app: XCUIApplication) {
        // Duo can place Back in the vertical toolbar outside the navigation bar.
        let navigationBack = app.navigationBars.firstMatch.buttons.firstMatch
        let back = navigationBack.exists ? navigationBack : app.buttons["BackButton"].firstMatch
        back.tap()
        XCTAssertTrue(app.navigationBars["About Ark"].waitForExistence(timeout: 5))
    }

    func testAboutAndOfflinePages() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1"]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tab 1"].waitForExistence(timeout: 35))
        try selectPageCommand("Settings", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))

        let form = app.collectionViews.firstMatch
        let about = app.descendants(matching: .any)["ark.settings.about"].firstMatch
        for _ in 0..<12 {
            if about.exists && about.isHittable { break }
            form.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(about.isHittable)
        about.tap()
        XCTAssertTrue(app.navigationBars["About Ark"].waitForExistence(timeout: 8))
        let items = app.descendants(matching: .any)
        XCTAssertTrue(items["GitHub"].firstMatch.exists)
        XCTAssertTrue(items.matching(NSPredicate(format: "label CONTAINS 'WebKit'")).firstMatch.exists)
        XCTAssertTrue(items.matching(NSPredicate(format: "label CONTAINS 'Vezham ©'")).firstMatch.exists)
        capture("About", in: app)
        // The two-second confirmation can expire while XCTest waits for the app to idle.
        let beforeCopy = UIPasteboard.general.changeCount
        app.buttons["Copy Version Info"].tap()
        let copied = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "changeCount > %d AND hasStrings == YES", beforeCopy),
            object: UIPasteboard.general
        )
        XCTAssertEqual(XCTWaiter.wait(for: [copied], timeout: 5), .completed)

        app.buttons["What’s New"].tap()
        XCTAssertTrue(app.staticTexts["What’s New in Ark"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Release notes are unavailable in this build."].exists)
        returnToAbout(in: app)
        XCTAssertTrue(app.buttons["Credits"].waitForExistence(timeout: 5))
        let credits = app.buttons["Credits"]
        if !credits.isHittable { app.scrollViews.firstMatch.swipeUp() }
        credits.tap()
        XCTAssertTrue(app.staticTexts["Third-party licences"].waitForExistence(timeout: 8))
        capture("Credits", in: app)
        for title in ["Autoconsent", "Browsa", "Readability", "Search", "Unicode Emoji"] {
            XCTAssertTrue(items[title].firstMatch.exists, title)
        }
        XCTAssertFalse(items["Sparkle"].firstMatch.exists)
        XCTAssertFalse(items["View contributors on GitHub"].firstMatch.exists)
        let licence = items["Browsa"].firstMatch
        licence.tap()
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Joshua Orr'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        licence.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        returnToAbout(in: app)
    }
}
