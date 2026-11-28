import XCTest

/// Every tab in light and dark mode and at the largest accessibility text
/// size, on the demo household. Screenshots are kept as test attachments;
/// `make screenshots` exports them to docs/screenshots/.
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(dark: Bool = false, largeText: Bool = false, member: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-resetData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if member { app.launchArguments.append("-member") }
        if dark { app.launchArguments += ["-UIUserInterfaceStyle", "dark"] }
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForData(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["home-summary"].waitForExistence(timeout: 15))
    }

    private func tour(_ suffix: String, dark: Bool = false, largeText: Bool = false) {
        let app = launch(dark: dark, largeText: largeText)
        waitForData(app)
        snap(app, "1-home-\(suffix)")

        app.tabBars.buttons["Closet"].tap()
        XCTAssertTrue(app.staticTexts["closet-count"].waitForExistence(timeout: 5))
        snap(app, "2-closet-\(suffix)")

        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.textFields["uid-field"].waitForExistence(timeout: 5))
        snap(app, "3-add-\(suffix)")

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5) || app.navigationBars["Settings"].exists)
        snap(app, "4-settings-\(suffix)")
    }

    func testTourLight() { tour("light") }
    func testTourDark() { tour("dark", dark: true) }
    func testTourLargestText() { tour("ax-xxxl", largeText: true) }

    func testDetailAndPurchases() {
        let app = launch()
        waitForData(app)
        app.buttons["tile-Closet 1"].tap()
        let cardigan = app.buttons["Navy cardigan, Closet 1, Alex"]
        XCTAssertTrue(cardigan.waitForExistence(timeout: 5))
        cardigan.tap()
        XCTAssertTrue(app.staticTexts["Navy cardigan"].firstMatch.waitForExistence(timeout: 5))
        snap(app, "5-detail-light")
        app.swipeUp()
        snap(app, "6-detail-description-light")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Clear filters"].firstMatch.tapIfExists()
        let purchases = app.buttons["chip-purchases"]
        if purchases.waitForExistence(timeout: 5) {
            purchases.tap()
            XCTAssertTrue(app.navigationBars["Purchases"].waitForExistence(timeout: 5))
            snap(app, "7-purchases-light")
        }
    }

    func testFilterSheetAndSelectMode() {
        let app = launch()
        waitForData(app)
        app.tabBars.buttons["Closet"].tap()
        app.buttons["chip-filters"].tap()
        XCTAssertTrue(app.buttons["filters-show"].waitForExistence(timeout: 5))
        snap(app, "8-filters-light")
        app.buttons["filters-show"].tap()
        app.buttons["select"].tap()
        app.buttons["Grey hoodie, Drying, Sam"].firstMatch.tapIfExists()
        snap(app, "9-select-light")
    }

    func testAddFlowWithTypedTag() {
        let app = launch()
        waitForData(app)
        app.tabBars.buttons["Add"].tap()
        let field = app.textFields["uid-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("04:aa:bb:cc:dd:ee:01\n")
        let name = app.textFields["add-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Linen shorts")
        snap(app, "10-add-basics-light")
        app.buttons["add-save"].tap()
        XCTAssertTrue(app.buttons["wardrobe-done"].waitForExistence(timeout: 5))
        app.buttons["wardrobe-done"].tap()
        XCTAssertTrue(app.buttons["add-another"].waitForExistence(timeout: 5))
    }

    func testMemberHidesAdminActions() {
        let app = launch(member: true)
        waitForData(app)
        XCTAssertFalse(app.tabBars.buttons["Add"].exists, "members can't create garments")
        app.tabBars.buttons["Closet"].tap()
        XCTAssertFalse(app.buttons["select"].exists, "no bulk actions for members")
        app.tabBars.buttons["Settings"].tap()
        // LabeledContent merges "Role" and its value into one element.
        let role = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Member · Riley")).firstMatch
        XCTAssertTrue(role.waitForExistence(timeout: 5), "member role shown in Settings")
        snap(app, "11-member-settings-light")
    }
}

extension XCUIElement {
    func tapIfExists() { if exists { tap() } }
}
