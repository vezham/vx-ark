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

    private func goBack(in app: XCUIApplication, to destination: XCUIElement) {
        // Duo can place Back in the vertical toolbar outside the navigation bar.
        let toolbarBack = app.buttons["BackButton"].firstMatch
        let back = toolbarBack.exists ? toolbarBack : app.navigationBars.firstMatch.buttons.firstMatch
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
    }

    private func openAbout() throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1"]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tab 1"].waitForExistence(timeout: 35))
        try selectPageCommand("Settings", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))

        let form = app.collectionViews["ark.settings.form"].firstMatch
        let about = app.descendants(matching: .any)["ark.settings.about"].firstMatch
        for _ in 0..<12 {
            if about.exists && about.isHittable { break }
            form.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(about.isHittable)
        capture("Settings", in: app)
        about.tap()
        XCTAssertTrue(app.navigationBars["About Ark"].waitForExistence(timeout: 8))
        return app
    }

    private func captureAppearances(_ name: String, in app: XCUIApplication) {
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        for style in [XCUIDevice.Appearance.light, .dark] {
            device.appearance = style
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            // The system appearance crossfade continues after the app reports foreground.
            Thread.sleep(forTimeInterval: 1.0)
            capture(name + (style == .dark ? "Dark" : "Light"), in: app)
        }
    }

    func testMyAppAndReleaseHistory() throws {
        let app = try openAbout()
        let link = app.descendants(matching: .any)["ark.settings.myapp"].firstMatch
        goBack(in: app, to: link)
        if !link.isHittable { app.collectionViews["ark.settings.form"].firstMatch.swipeDown() }
        link.tap()
        let history = app.buttons["workspace.history"].firstMatch
        for _ in 0..<3 {
            if history.waitForExistence(timeout: 2), history.isHittable { break }
            app.swipeUp()
        }
        captureAppearances("MyApp", in: app)
        XCTAssertTrue(history.isHittable)
        history.tap()
        XCTAssertTrue(app.staticTexts["What’s New"].firstMatch.waitForExistence(timeout: 8))
        captureAppearances("History", in: app)
    }

    func testAboutAndOfflinePages() throws {
        let app = try openAbout()
        let items = app.descendants(matching: .any)
        XCTAssertTrue(items.matching(NSPredicate(format: "label BEGINSWITH 'Vezham Ark'")).firstMatch.exists)
        XCTAssertTrue(items["GitHub"].firstMatch.exists)
        XCTAssertTrue(items.matching(NSPredicate(format: "label CONTAINS 'WebKit'")).firstMatch.exists)
        XCTAssertTrue(items.matching(NSPredicate(format: "label CONTAINS 'Vezham ©'")).firstMatch.exists)
        capture("About", in: app)
        // The foreground app checks the pasteboard change and type before acknowledging the copy.
        let copy = app.buttons["Copy Version Info"].firstMatch
        copy.tap()
        let confirmed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Version info copied"), object: copy)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmed], timeout: 6), .completed, copy.debugDescription)

        app.buttons["What’s New"].tap()
        XCTAssertTrue(app.staticTexts["What’s New"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Release notes are unavailable in this build."].exists)
        let credits = app.buttons["Credits"]
        goBack(in: app, to: credits)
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
        goBack(in: app, to: credits)
    }

    #if targetEnvironment(simulator)
    func testDuoAboutAcrossDisplays() async throws {
        let device = XCUIDevice.shared
        // Use the public XCUIHinge properties at runtime so the suite also builds with older Xcodes.
        guard device.responds(to: NSSelectorFromString("hinge")),
              let hinge = device.value(forKey: "hinge") as? NSObject,
              let initialAngle = hinge.value(forKey: "angle") as? NSNumber else {
            throw XCTSkip("Requires a Duo simulator with hinge control")
        }
        let orientation = device.orientation
        let originalAngle = initialAngle.doubleValue
        // A failed assertion can stop this test before Swift runs defer.
        // Keep a half-folded display from intercepting the next test's taps.
        addTeardownBlock { @MainActor in
            let device = XCUIDevice.shared
            device.orientation = orientation
            let hinge = try XCTUnwrap(device.value(forKey: "hinge") as? NSObject)
            hinge.setValue(originalAngle, forKey: "angle")
        }
        device.orientation = .portrait
        hinge.setValue(0, forKey: "angle")
        let app = try openAbout()
        let window = app.windows.firstMatch
        let outerSize = max(window.frame.width, window.frame.height)
        let credits = app.buttons["Credits"].firstMatch
        let licence = app.descendants(matching: .any)["Browsa"].firstMatch
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Joshua Orr'")).firstMatch
        let notes = app.staticTexts["What’s New"].firstMatch

        func move(to degrees: Int, showing element: XCUIElement) async throws {
            let radians = Double(degrees) * .pi / 180
            hinge.setValue(radians, forKey: "angle")
            // The angle can settle before the window moves to the new display.
            for _ in 0..<40 {
                let angle = try XCTUnwrap(hinge.value(forKey: "angle") as? NSNumber)
                let size = window.frame.size
                let longEdge = max(size.width, size.height)
                let onDisplay = degrees == 0 ? longEdge == outerSize : longEdge > outerSize
                if abs(angle.doubleValue - radians) < 0.01, onDisplay, element.exists, element.isHittable {
                    return
                }
                try await Task.sleep(for: .milliseconds(200))
            }
            XCTFail("Duo did not show \(element) at \(degrees)°")
        }

        for angle in [90, 180, 90, 0] { try await move(to: angle, showing: credits) }
        credits.tap()
        licence.tap()
        for angle in [90, 180, 0] { try await move(to: angle, showing: text) }
        licence.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        goBack(in: app, to: credits)
        for angle in [0, 90, 180] {
            try await move(to: angle, showing: credits)
            credits.tap()
            XCTAssertTrue(licence.waitForExistence(timeout: 5))
            goBack(in: app, to: credits)
            app.buttons["What’s New"].tap()
            XCTAssertTrue(notes.waitForExistence(timeout: 5))
            goBack(in: app, to: credits)
        }
        device.orientation = .landscapeLeft
        try await move(to: 180, showing: credits)
        device.orientation = .portrait
        app.buttons["What’s New"].tap()
        for angle in [90, 0] { try await move(to: angle, showing: notes) }
        goBack(in: app, to: credits)
        goBack(in: app, to: app.descendants(matching: .any)["ark.settings.about"].firstMatch)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tab 1"].waitForExistence(timeout: 8))
    }
    #endif
}
