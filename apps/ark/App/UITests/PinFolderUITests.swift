import XCTest
import UIKit

@MainActor
final class PinFolderUITests: XCTestCase {
    func testSidebarDragsPinnedSplitFromRootAndBetweenFolders() {
        let device = XCUIDevice.shared
        let previous = device.orientation
        if UIDevice.current.userInterfaceIdiom == .pad { device.orientation = .landscapeLeft }
        defer { if UIDevice.current.userInterfaceIdiom == .pad { device.orientation = previous } }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1", "--posture", "unfolded", "--pinned-split-fixture"]
        app.launch()
        let research = app.buttons["Research"].firstMatch
        if !research.waitForExistence(timeout: 3) {
            let sidebar = app.buttons["Toggle Sidebar"].firstMatch
            XCTAssertTrue(sidebar.waitForExistence(timeout: 10))
            sidebar.tap()
        }
        XCTAssertTrue(research.waitForExistence(timeout: 5))
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pane 1'")).firstMatch
        let other = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pane 2'")).firstMatch
        for folder in [research, app.buttons["Reference"].firstMatch] {
            XCTAssertTrue(row.isHittable)
            XCTAssertFalse(other.exists)
            let center = CGVector(dx: 0.5, dy: 0.5)
            row.coordinate(withNormalizedOffset: center)
                .press(forDuration: 0.6, thenDragTo: folder.coordinate(withNormalizedOffset: center),
                       withVelocity: .slow, thenHoldForDuration: 0.4)
            folder.tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 5))
            XCTAssertFalse(other.exists)
            folder.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
        row.tap()
        for number in 1...2 {
            XCTAssertTrue(app.webViews.staticTexts["Split page \(number)"].waitForExistence(timeout: 10))
        }
    }

    func testCreatesAndCollapsesFolderInTheTabGallery() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "1", "--posture", "folded"]
        app.launch()
        let tabs = app.buttons["Tabs"].firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 30))
        tabs.tap()
        let newFolder = app.buttons["New Pin Folder"]
        XCTAssertTrue(newFolder.waitForExistence(timeout: 10))
        newFolder.tap()
        let name = app.alerts.textFields["Folder Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Research")
        app.alerts.buttons["Save"].tap()
        let folder = app.buttons["Research"]
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        XCTAssertEqual(folder.value as? String, "Expanded")
        folder.tap()
        let collapsed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Collapsed"), object: folder)
        XCTAssertEqual(XCTWaiter.wait(for: [collapsed], timeout: 10), .completed)
    }
}
