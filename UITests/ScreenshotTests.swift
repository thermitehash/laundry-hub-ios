import XCTest

/// Every tab in light and dark mode and at the largest accessibility text
/// size, on the demo household. Screenshots are kept as test attachments;
/// `make screenshots` exports them to docs/screenshots/.
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(dark: Bool = false, largeText: Bool = false, member: Bool = false,
                        extra: [String] = [], expectTabs: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-resetData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        if member { app.launchArguments.append("-member") }
        if dark { app.launchArguments += ["-UIUserInterfaceStyle", "dark"] }
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        if expectTabs { XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15)) }
        return app
    }

    /// The topmost (tappable) Scan button has exactly this frame (±1 pt). Copies
    /// behind a sheet are covered, and iOS shrinks the presenting screen, so
    /// only hittable ones count.
    private func assertScanFrame(_ app: XCUIApplication, equals reference: CGRect?, _ place: String,
                                 file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        let buttons = app.buttons.matching(identifier: "scan")
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 5), "Scan button on \(place)", file: file, line: line)
        // Let presentation animations finish: wait until the frame stops moving.
        var last = CGRect.null
        for _ in 0..<15 {
            let now = buttons.allElementsBoundByIndex.filter { $0.isHittable }.last?.frame ?? .null
            if now == last { break }
            last = now
            Thread.sleep(forTimeInterval: 0.3)
        }
        var frame = CGRect.zero
        let visible = buttons.allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertFalse(visible.isEmpty, "a tappable Scan button on \(place)", file: file, line: line)
        for button in visible {
            frame = button.frame
            if let reference {
                XCTAssertEqual(frame.midX, reference.midX, accuracy: 1, "x on \(place)", file: file, line: line)
                XCTAssertEqual(frame.midY, reference.midY, accuracy: 1, "y on \(place)", file: file, line: line)
                XCTAssertEqual(frame.width, reference.width, accuracy: 1, "size on \(place)", file: file, line: line)
            }
        }
        return reference ?? frame
    }

    /// Home's Closet 1 tile, below the cards (1.3 adds "Wash a bin" above it).
    private func closetTile(_ app: XCUIApplication) -> XCUIElement {
        let tile = app.buttons["tile-Closet 1"]
        // The grid is lazy: the tile exists only once scrolled to.
        _ = app.staticTexts["home-summary"].waitForExistence(timeout: 10)
        for _ in 0..<8 where !(tile.exists && tile.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(tile.isHittable, "Closet 1 tile on screen")
        return tile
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
        app.buttons["add-cancel"].tap()  // nothing entered: closes straight away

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
        closetTile(app).tap()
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
        app.tabBars.buttons["Add"].tap()
        // v0.2.8: members add wardrobe-only garments for themselves; no tag choice, no owner.
        XCTAssertTrue(app.buttons["no-tag-next"].waitForExistence(timeout: 5), "members add untagged garments")
        XCTAssertFalse(app.segmentedControls["add-tag-choice"].exists)
        app.buttons["add-cancel"].tap()
        app.tabBars.buttons["Closet"].tap()
        XCTAssertFalse(app.buttons["select"].exists, "no bulk actions for members")
        app.tabBars.buttons["Settings"].tap()
        // LabeledContent merges "Role" and its value into one element.
        let role = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Member · Riley")).firstMatch
        XCTAssertTrue(role.waitForExistence(timeout: 5), "member role shown in Settings")
        snap(app, "11-member-settings-light")
    }
}

extension ScreenshotTests {
    /// Item 3: one Scan button, identical on every screen and sheet.
    func testScanButtonSameFrameEverywhere() {
        let app = launch()
        waitForData(app)
        let reference = assertScanFrame(app, equals: nil, "Home")
        XCTAssertFalse(app.navigationBars.buttons["Scan with iPhone"].exists, "no other scan buttons")

        app.tabBars.buttons["Closet"].tap()
        XCTAssertTrue(app.staticTexts["closet-count"].waitForExistence(timeout: 5))
        _ = assertScanFrame(app, equals: reference, "Closet")

        app.buttons["chip-filters"].tap()  // a sheet
        XCTAssertTrue(app.buttons["filters-show"].waitForExistence(timeout: 5))
        _ = assertScanFrame(app, equals: reference, "Filters sheet")
        app.buttons["filters-show"].tap()

        app.buttons["chip-purchases"].tap()  // a pushed screen keeps the tab bar
        XCTAssertTrue(app.navigationBars["Purchases"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Home"].exists, "tab bar stays on pushed screens")
        _ = assertScanFrame(app, equals: reference, "Purchases")

        app.buttons["purchases-review"].tap()  // a full-screen flow
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 5))
        _ = assertScanFrame(app, equals: reference, "Review")
        app.buttons["Done"].tap()

        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.textFields["uid-field"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["add-scan"].exists, "Add points to the centre button instead")
        _ = assertScanFrame(app, equals: reference, "Add")
        app.buttons["add-cancel"].tap()

        app.tabBars.buttons["Settings"].tap()
        _ = assertScanFrame(app, equals: reference, "Settings")

        app.tabBars.buttons["Home"].tap()
        closetTile(app).tap()
        let cardigan = app.buttons["Navy cardigan, Closet 1, Alex"]
        XCTAssertTrue(cardigan.waitForExistence(timeout: 5))
        cardigan.tap()
        XCTAssertTrue(app.staticTexts["Navy cardigan"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Home"].exists, "tab bar stays on garment detail")
        _ = assertScanFrame(app, equals: reference, "Garment detail")
    }

    /// Item 4: the purchase inbox from Home, swipe actions and review mode.
    private func purchasesTour(_ suffix: String, dark: Bool) {
        let app = launch(dark: dark)
        waitForData(app)
        XCTAssertTrue(app.buttons["purchases-card"].waitForExistence(timeout: 5))
        snap(app, "12-home-purchases-\(suffix)")
        app.buttons["purchases-card"].tap()
        XCTAssertTrue(app.navigationBars["Purchases"].waitForExistence(timeout: 5))
        snap(app, "13-purchases-inbox-\(suffix)")
        let card = app.cells.containing(.any, identifier: "purchase-c2").firstMatch
        for _ in 0..<4 where !card.exists { app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        // Keep the swipe clear of the tab bar.
        for _ in 0..<3 where card.frame.midY > app.frame.height * 0.55 {
            app.swipeUp(velocity: .slow)
        }
        card.swipeRight()
        // A short swipe reveals Match; a full swipe opens the match picker directly.
        let revealed = app.buttons["Match"].waitForExistence(timeout: 3)
        let picker = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Match'")).firstMatch
        XCTAssertTrue(revealed || picker.exists, "swipe right matches")
        snap(app, "14-purchases-swipe-\(suffix)")
        if picker.exists { app.buttons["Cancel"].tap() } else { card.tap() }
        app.buttons["purchases-review"].tap()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 5))
        snap(app, "15-purchases-review-\(suffix)")
    }

    func testPurchasesInboxLight() { purchasesTour("light", dark: false) }
    func testPurchasesInboxDark() { purchasesTour("dark", dark: true) }

    func testSettingsSync() {
        let app = launch()
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        let revs = app.descendants(matching: .any)["sync-revs"]
        for _ in 0..<5 where !revs.exists { app.swipeUp() }
        XCTAssertTrue(revs.waitForExistence(timeout: 5))
        let reset = app.buttons["reset-local-data"]
        for _ in 0..<3 where !reset.isHittable { app.swipeUp() }
        XCTAssertTrue(reset.exists)
        snap(app, "16-settings-sync-light")
    }

    /// Item 5: the two update screens.
    func testAppUpdateNeeded() {
        let app = launch(extra: ["-demoAPIVersion", "2"], expectTabs: false)
        XCTAssertTrue(app.buttons["update-app"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["update-retry"].exists)
        XCTAssertFalse(app.tabBars.buttons["Home"].exists, "no reads or writes while it shows")
        snap(app, "17-update-app-light")
    }

    /// 1.5: dark versions of the panel's screens 5, 19 and 21, for the side-by-side
    /// comparison (the light ones come from testDetailAndPurchases / testUntaggedGarment).
    func testPanelScreensDark() {
        var app = launch(dark: true)
        waitForData(app)
        app.tabBars.buttons["Closet"].tap()
        let noTag = app.buttons["chip-no-tag"]
        for _ in 0..<3 where !noTag.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        XCTAssertTrue(noTag.waitForExistence(timeout: 5))
        noTag.tap()
        let scarf = app.buttons["Silk scarf, Clean, Alex, no tag"]
        XCTAssertTrue(scarf.waitForExistence(timeout: 5))
        snap(app, "19-closet-no-tag-dark")
        scarf.tap()
        XCTAssertTrue(app.descendants(matching: .any)["no-tag-badge"].firstMatch.waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.buttons["attach-tag"].waitForExistence(timeout: 5) && app.buttons["move-tag-here"].exists)
        snap(app, "21-untagged-tags-dark")
        app.terminate()

        // A fresh launch, as testDetailAndPurchases takes 5-detail-light.
        app = launch(dark: true)
        waitForData(app)
        closetTile(app).tap()
        let cardigan = app.buttons["Navy cardigan, Closet 1, Alex"]
        XCTAssertTrue(cardigan.waitForExistence(timeout: 5))
        cardigan.tap()
        XCTAssertTrue(app.staticTexts["Navy cardigan"].firstMatch.waitForExistence(timeout: 5))
        snap(app, "5-detail-dark")
    }

    /// Item 6: a garment without a tag, Wore it with Undo, and adding one with no tag.
    func testUntaggedGarment() {
        let app = launch()
        waitForData(app)
        app.tabBars.buttons["Closet"].tap()
        let noTag = app.buttons["chip-no-tag"]
        for _ in 0..<3 where !noTag.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        XCTAssertTrue(noTag.waitForExistence(timeout: 5))
        noTag.tap()
        let scarf = app.buttons["Silk scarf, Clean, Alex, no tag"]
        XCTAssertTrue(scarf.waitForExistence(timeout: 5))
        snap(app, "19-closet-no-tag-light")
        scarf.tap()
        XCTAssertTrue(app.descendants(matching: .any)["no-tag-badge"].firstMatch.waitForExistence(timeout: 5))
        // 1.14: Alex has no closet, so every closet is offered, in one menu.
        XCTAssertTrue(app.buttons["put-away"].exists && app.buttons["to-laundry"].exists)
        app.buttons["wore-it"].tap()
        XCTAssertTrue(app.buttons["undo"].waitForExistence(timeout: 5), "Wore it offers Undo")
        snap(app, "20-untagged-detail-wore-it-light")
        app.buttons["undo"].tap()
        XCTAssertFalse(app.buttons["undo"].waitForExistence(timeout: 1))
        app.swipeUp()
        XCTAssertTrue(app.buttons["attach-tag"].exists && app.buttons["move-tag-here"].exists)
        snap(app, "21-untagged-tags-light")

        app.tabBars.buttons["Add"].tap()
        let choice = app.segmentedControls["add-tag-choice"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.buttons["No tag (wardrobe only)"].tap()
        app.buttons["no-tag-next"].tap()
        let name = app.textFields["add-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Linen scarf")
        snap(app, "22-add-no-tag-light")
        app.buttons["add-save"].tap()
        XCTAssertTrue(app.buttons["wardrobe-done"].waitForExistence(timeout: 5))
        app.buttons["wardrobe-done"].tap()
        XCTAssertTrue(app.buttons["add-another"].waitForExistence(timeout: 5))
    }

    func testServerUpdateNeeded() {
        let app = launch(extra: ["-demoServerTooOld"], expectTabs: false)
        XCTAssertTrue(app.buttons["open-ha"].waitForExistence(timeout: 15))
        snap(app, "18-update-server-light")
    }
}

/// 1.1 (3), item 1: a way out of "Add a garment".
extension ScreenshotTests {
    private func closetCount(_ app: XCUIApplication) -> String {
        app.tabBars.buttons["Closet"].tap()
        let count = app.staticTexts["closet-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        return count.label
    }

    /// Drag the sheet down from its title.
    private func swipeSheetDown(_ app: XCUIApplication) {
        let start = app.navigationBars["Add garment"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
    }

    private func addSheetClosed(_ app: XCUIApplication) -> Bool {
        let gone = NSPredicate(format: "exists == false")
        let wait = XCTNSPredicateExpectation(predicate: gone, object: app.buttons["add-cancel"])
        return XCTWaiter().wait(for: [wait], timeout: 5) == .completed
    }

    func testAddCancelWithNothingEnteredCloses() {
        let app = launch()
        waitForData(app)
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.textFields["uid-field"].waitForExistence(timeout: 5))
        snap(app, "23-add-cancel-light")
        app.buttons["add-cancel"].tap()
        XCTAssertFalse(app.alerts["Discard this garment?"].waitForExistence(timeout: 1), "nothing entered: no question")
        XCTAssertTrue(addSheetClosed(app))

        // Same for a swipe down, and on the details form of a purchase card's garment.
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.textFields["uid-field"].waitForExistence(timeout: 5))
        swipeSheetDown(app)
        XCTAssertTrue(addSheetClosed(app), "swipe down closes an empty form")
    }

    func testAddCancelWithPhotoAsksAndDiscardLeavesNothing() {
        let app = launch(extra: ["-uiTestPhotos"])
        waitForData(app)
        let before = closetCount(app)

        app.tabBars.buttons["Add"].tap()
        let choice = app.segmentedControls["add-tag-choice"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.buttons["No tag (wardrobe only)"].tap()
        app.buttons["no-tag-next"].tap()
        XCTAssertTrue(app.textFields["add-name"].waitForExistence(timeout: 5))
        app.buttons["add-cancel"].tap()  // the form as it opened: still nothing entered
        XCTAssertTrue(addSheetClosed(app))

        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.buttons["No tag (wardrobe only)"].tap()
        app.buttons["no-tag-next"].tap()
        let sample = app.buttons["add-sample-photo"]
        for _ in 0..<3 where !sample.isHittable { app.swipeUp() }
        sample.tap()
        XCTAssertTrue(app.scrollViews["add-photos"].waitForExistence(timeout: 5))
        app.buttons["add-cancel"].tap()
        XCTAssertTrue(app.alerts["Discard this garment?"].waitForExistence(timeout: 5), "a photo: asks first")
        snap(app, "24-add-discard-light")
        app.alerts.buttons["Keep editing"].tap()
        XCTAssertTrue(app.scrollViews["add-photos"].exists, "Keep editing keeps the photo")

        // A swipe down follows the same rule.
        swipeSheetDown(app)
        XCTAssertTrue(app.alerts["Discard this garment?"].waitForExistence(timeout: 5), "swipe down asks too")
        app.alerts.buttons["Discard"].tap()
        XCTAssertTrue(addSheetClosed(app))
        XCTAssertEqual(closetCount(app), before, "Discard leaves no garment behind")
    }

    /// Cancel while waiting for a tap ends an open Attach tag session.
    func testAddCancelEndsAttachSession() {
        let app = launch()
        waitForData(app)
        app.tabBars.buttons["Closet"].tap()
        let noTag = app.buttons["chip-no-tag"]
        for _ in 0..<3 where !noTag.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        XCTAssertTrue(noTag.waitForExistence(timeout: 5))
        noTag.tap()
        let scarf = app.buttons["Silk scarf, Clean, Alex, no tag"]
        XCTAssertTrue(scarf.waitForExistence(timeout: 5))
        scarf.tap()
        let attach = app.buttons["attach-tag"]
        for _ in 0..<3 where !attach.isHittable { app.swipeUp() }
        attach.tap()
        XCTAssertTrue(app.descendants(matching: .any)["waiting-for-tag"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["add-waiting-for-tap"].waitForExistence(timeout: 5))
        app.buttons["add-cancel"].tap()
        XCTAssertTrue(addSheetClosed(app))
        XCTAssertTrue(attach.waitForExistence(timeout: 5), "no attach session left open")
        XCTAssertFalse(app.descendants(matching: .any)["waiting-for-tag"].exists)
    }
}

/// 1.1 (3), item 2: both Settings sections name the same server.
extension ScreenshotTests {
    private func serverRows(_ app: XCUIApplication) -> (using: String, sync: String) {
        app.tabBars.buttons["Settings"].tap()
        let using = app.descendants(matching: .any)["server-using"].firstMatch
        XCTAssertTrue(using.waitForExistence(timeout: 10))
        let home = app.descendants(matching: .any)["server-home"].firstMatch
        XCTAssertTrue(home.label.contains("homeassistant.local:8123"), home.label)
        // 1.9: the Remote address is masked everywhere.
        let remote = app.descendants(matching: .any)["server-remote"].firstMatch.label
        XCTAssertTrue(remote.contains("nz78…ui.nabu.casa"), remote)
        XCTAssertFalse(remote.contains("nz78demo4kq"), remote)
        // Read before scrolling: the list unloads rows that scroll away (1.9 added rows above Sync).
        let usingLabel = using.label
        let sync = app.descendants(matching: .any)["sync-server"].firstMatch
        for _ in 0..<5 where !sync.isHittable { app.swipeUp() }
        XCTAssertTrue(sync.waitForExistence(timeout: 5))
        return (usingLabel, sync.label)
    }

    func testServerRowsOnHomeWiFi() {
        let app = launch(extra: ["-demoNetwork", "home"])
        waitForData(app)
        let rows = serverRows(app)
        XCTAssertTrue(rows.using.contains("Home"), rows.using)
        XCTAssertTrue(rows.sync.contains("homeassistant.local:8123 (Home)"), rows.sync)
        snap(app, "25-settings-server-home-light")
    }

    func testServerRowsOnCellular() {
        let app = launch(extra: ["-demoNetwork", "remote"])
        waitForData(app)
        let rows = serverRows(app)
        XCTAssertTrue(rows.using.contains("Remote"), rows.using)
        XCTAssertTrue(rows.sync.contains("nz78…ui.nabu.casa (Remote)"), rows.sync)
        XCTAssertFalse(rows.sync.contains("nz78demo4kq"), "never the full Remote address")
        XCTAssertFalse(rows.sync.contains("homeassistant.local"), "Sync never shows the home address on cellular")
        app.swipeDown()
        snap(app, "26-settings-server-remote-light")
    }

    /// 1.8: a Home address the app found by itself says so, and Remove takes it
    /// away (the app then uses Remote and doesn't add it straight back).
    private func foundHome(dark: Bool) {
        let app = launch(dark: dark, extra: ["-demoNetwork", "home", "-demoFoundHome"])
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        let home = app.descendants(matching: .any)["server-home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        XCTAssertTrue(home.label.contains("homeassistant.local:8123"), home.label)
        XCTAssertTrue(home.label.contains("found automatically"), home.label)
        let remote = app.descendants(matching: .any)["server-remote"].firstMatch
        XCTAssertFalse(remote.label.contains("found automatically"), remote.label)
        XCTAssertFalse(app.buttons["remove-found-remote"].exists)
        let using = app.descendants(matching: .any)["server-using"].firstMatch
        XCTAssertTrue(waitForLabel(using, containing: "Home"), using.label)
        snap(app, "48-settings-found-home-\(dark ? "dark" : "light")")
        guard !dark else { return }

        app.buttons["remove-found-home"].tap()
        let confirm = app.buttons["Remove"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(waitForLabel(home, containing: "not set"), home.label)
        XCTAssertFalse(app.buttons["remove-found-home"].exists)
        XCTAssertTrue(waitForLabel(using, containing: "Remote"), using.label)
    }

    private func waitForLabel(_ element: XCUIElement, containing text: String, timeout: TimeInterval = 15) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

    func testFoundHomeAddressLight() { foundHome(dark: false) }
    func testFoundHomeAddressDark() { foundHome(dark: true) }
}

/// 1.9 (12): add a Home address after signing in with Remote only, edit Remote
/// without ever showing it in full, replace the token, the "Use as Home?"
/// suggestion and the two-servers warning. Screenshots at 390×844 (iPhone 17e).
extension ScreenshotTests {
    private func settingsRow(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let row = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), id)
        return row
    }

    private func addHomeAfterRemoteOnly(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark, extra: ["-demoNetwork", "remote", "-demoRemoteOnly", "-demoToken"])
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        let home = settingsRow(app, "server-home")
        let remote = settingsRow(app, "server-remote")
        XCTAssertTrue(home.label.contains("not set"), home.label)
        XCTAssertTrue(remote.label.contains("nz78…ui.nabu.casa"), remote.label)
        XCTAssertFalse(remote.label.contains("nz78demo4kq"), remote.label)
        let token = settingsRow(app, "access-token")
        XCTAssertTrue(token.label.contains("abcd"), token.label)
        XCTAssertFalse(token.label.contains("long-lived"), token.label)
        snap(app, "50-settings-remote-only-\(mode)")

        // Add Home: checked against the connected server, then saved as typed.
        home.tap()
        let field = app.textFields["address-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        snap(app, "51-address-add-home-\(mode)")
        field.typeText("192.168.1.38:8123")
        app.buttons["address-save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 15), "the sheet closes after the check")
        XCTAssertTrue(waitForLabel(home, containing: "192.168.1.38:8123"), home.label)
        XCTAssertFalse(home.label.contains("found automatically"), home.label)
        XCTAssertTrue(remote.label.contains("nz78…ui.nabu.casa"), "Remote unchanged: \(remote.label)")
        XCTAssertTrue(settingsRow(app, "access-token").label.contains("abcd"), "token unchanged")
        snap(app, "52-settings-home-added-\(mode)")

        // Edit Remote: starts empty with the masked value as the hint; Cancel changes nothing.
        remote.tap()
        let remoteField = app.textFields["address-field"]
        XCTAssertTrue(remoteField.waitForExistence(timeout: 5))
        XCTAssertEqual(remoteField.placeholderValue, "nz78…ui.nabu.casa")
        XCTAssertFalse((remoteField.value as? String ?? "").contains("nz78demo4kq"))
        snap(app, "53-address-edit-remote-\(mode)")
        app.buttons["address-cancel"].tap()
        XCTAssertTrue(remoteField.waitForNonExistence(timeout: 5))
        XCTAssertTrue(remote.label.contains("nz78…ui.nabu.casa"), remote.label)

        // Replace the token: a token Home Assistant rejects is refused; the old one stays.
        settingsRow(app, "access-token").tap()
        let tokenField = app.secureTextFields["token-field"]
        XCTAssertTrue(tokenField.waitForExistence(timeout: 5))
        snap(app, "54-token-replace-\(mode)")
        tokenField.typeText("not-a-valid-token-9999")
        app.buttons["token-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["token-error"].waitForExistence(timeout: 15))
        snap(app, "55-token-rejected-\(mode)")
        app.buttons["token-cancel"].tap()
        XCTAssertTrue(waitForLabel(settingsRow(app, "access-token"), containing: "abcd"))
    }

    func testAddHomeAfterRemoteOnlyLight() { addHomeAfterRemoteOnly(dark: false) }
    func testAddHomeAfterRemoteOnlyDark() { addHomeAfterRemoteOnly(dark: true) }

    private func homeSuggestion(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark, extra: ["-demoNetwork", "remote", "-demoRemoteOnly", "-demoSuggestHome"])
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        let suggestion = settingsRow(app, "home-suggestion")
        XCTAssertTrue(app.staticTexts["Found 192.168.1.38:8123 on your network. Use as Home?"].exists)
        snap(app, "56-settings-suggest-home-\(mode)")
        guard !dark else { return }
        app.buttons["suggestion-not-now"].tap()
        XCTAssertTrue(suggestion.waitForNonExistence(timeout: 5))
        XCTAssertTrue(settingsRow(app, "server-home").label.contains("not set"))
    }

    func testHomeSuggestionLight() { homeSuggestion(dark: false) }
    func testHomeSuggestionDark() { homeSuggestion(dark: true) }

    private func suggestionUse() {
        let app = launch(extra: ["-demoNetwork", "remote", "-demoRemoteOnly", "-demoSuggestHome"])
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        let suggestion = settingsRow(app, "home-suggestion")
        app.buttons["suggestion-use"].tap()
        XCTAssertTrue(suggestion.waitForNonExistence(timeout: 15))
        XCTAssertTrue(waitForLabel(settingsRow(app, "server-home"), containing: "192.168.1.38:8123"))
    }

    func testHomeSuggestionUse() { suggestionUse() }

    private func mismatch(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark, extra: ["-demoNetwork", "remote", "-demoMismatch"])
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(settingsRow(app, "mismatch-home").exists)
        XCTAssertTrue(app.staticTexts["Home points to a different Home Assistant than Remote. Laundry Hub isn't syncing through it."].exists)
        snap(app, "57-settings-mismatch-\(mode)")
        guard !dark else { return }
        app.buttons["mismatch-edit-home"].tap()
        XCTAssertTrue(app.textFields["address-field"].waitForExistence(timeout: 5))
        app.buttons["address-cancel"].tap()
    }

    func testMismatchLight() { mismatch(dark: false) }
    func testMismatchDark() { mismatch(dark: true) }
}

/// 1.12 (Laundry Hub 0.3.19): closets and wash bins managed in Settings, delete with
/// move-first, and moving an untagged garment to a closet. Screenshots 58-61.
extension ScreenshotTests {
    private func row(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        for _ in 0..<10 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.waitForExistence(timeout: 10), id)
        return element
    }

    private func manage(dark: Bool) {
        let mode = dark ? "dark" : "light"
        var app = launch(dark: dark)
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        let add = row(app, "add-closet")
        // A short held drag, not a swipe: a fling scrolls the row out of the lazy list.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        snap(app, "58-settings-closets-\(mode)")

        // Add a closet, then delete Closet 1 with its garments moved there.
        add.tap()
        let name = app.textFields["closet-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Hall closet")
        app.buttons["closet-save"].tap()
        XCTAssertTrue(app.buttons["closet-save"].waitForNonExistence(timeout: 10))
        // Closet 1 can be under the title bar, which takes its taps, or scrolled off above it: pull the list back down.
        let first = app.descendants(matching: .any)["closet-\(LaundryHubDemo.closet1)"].firstMatch
        for _ in 0..<6 where !(first.exists && first.frame.minY >= app.navigationBars.firstMatch.frame.maxY) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Hall closet"].waitForExistence(timeout: 10))
        first.tap()
        app.buttons["closet-delete"].tap()
        XCTAssertTrue(app.buttons["closet-delete-confirm"].waitForExistence(timeout: 5))
        app.buttons["move-to-none"].tap()
        Thread.sleep(forTimeInterval: 0.6)  // the radio's fill animation, for the screenshot
        snap(app, "59-closet-delete-\(mode)")
        app.buttons["closet-delete-confirm"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["Move and delete"].tap()
        XCTAssertTrue(app.buttons["closet-delete-confirm"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["closet-\(LaundryHubDemo.closet1)"].waitForNonExistence(timeout: 10))

        // A wash bin: Delete Reds moves its garments to the bin picked.
        row(app, "zone-bin_reds").tap()
        XCTAssertTrue(app.textFields["bin-rename"].waitForExistence(timeout: 5))
        row(app, "bin-delete").tap()
        XCTAssertTrue(app.buttons["bin-delete-confirm"].waitForExistence(timeout: 5))
        app.buttons["move-to-bin_colors"].tap()
        snap(app, "60-bin-delete-\(mode)")
        app.terminate()

        // An untagged garment: Move puts it in a closet by hand.
        app = launch(dark: dark)
        waitForData(app)
        app.tabBars.buttons["Closet"].tap()
        let noTag = app.buttons["chip-no-tag"]
        for _ in 0..<3 where !noTag.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        noTag.tap()
        let scarf = app.buttons["Silk scarf, Clean, Alex, no tag"]
        XCTAssertTrue(scarf.waitForExistence(timeout: 5))
        scarf.tap()
        app.buttons["put-away"].tap()
        let move = app.buttons["Closet 2"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.tap()
        XCTAssertTrue(waitForLabel(app.descendants(matching: .any)["location"].firstMatch, containing: "Closet 2"))
        snap(app, "61-untagged-move-\(mode)")
    }

    func testManageClosetsAndBinsLight() { manage(dark: false) }
    func testManageClosetsAndBinsDark() { manage(dark: true) }

    /// 1.13 (Laundry Hub 0.3.20): whose closet (their default closet), and the
    /// standby pile by hand for an untagged garment. Screenshots 63-64.
    private func peopleAndStandby(dark: Bool) {
        let mode = dark ? "dark" : "light"
        var app = launch(dark: dark)
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        row(app, "closet-\(LaundryHubDemo.closet2)").tap()
        let alex = row(app, "closet-person-person.alex")
        alex.tap()
        XCTAssertTrue(alex.isSelected, "Alex picked")
        snap(app, "63-closet-people-\(mode)")
        app.buttons["closet-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["closet-people-\(LaundryHubDemo.closet2)"].waitForExistence(timeout: 10),
                      "the row names Alex")
        app.terminate()

        app = launch(dark: dark)
        waitForData(app)
        app.tabBars.buttons["Closet"].tap()
        let noTag = app.buttons["chip-no-tag"]
        for _ in 0..<3 where !noTag.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        noTag.tap()
        let scarf = app.buttons["Silk scarf, Clean, Alex, no tag"]
        XCTAssertTrue(scarf.waitForExistence(timeout: 5))
        scarf.tap()
        let standby = app.buttons["standby"]
        XCTAssertTrue(standby.waitForExistence(timeout: 5))
        standby.tap()
        XCTAssertTrue(app.buttons["pile-closet"].waitForExistence(timeout: 10), "out: Back to closet offered")
        XCTAssertTrue(standby.waitForNonExistence(timeout: 5), "already on the pile")
        snap(app, "64-untagged-standby-\(mode)")
    }

    /// 1.14: where it is at the top of the page, only its owner's closet offered,
    /// and nothing for the closet it's already in. Screenshots 67-68.
    private func ownersClosetOnly(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark)
        waitForData(app)
        app.tabBars.buttons["Settings"].tap()
        row(app, "closet-\(LaundryHubDemo.closet2)").tap()
        row(app, "closet-person-person.alex").tap()
        app.buttons["closet-save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["closet-people-\(LaundryHubDemo.closet2)"].waitForExistence(timeout: 10))

        app.tabBars.buttons["Closet"].tap()
        let noTag = app.buttons["chip-no-tag"]
        for _ in 0..<3 where !noTag.isHittable { app.scrollViews.firstMatch.swipeLeft() }
        noTag.tap()
        let scarf = app.buttons["Silk scarf, Clean, Alex, no tag"]
        XCTAssertTrue(scarf.waitForExistence(timeout: 5))
        scarf.tap()
        let mine = app.buttons["move-\(LaundryHubDemo.closet2)"]
        XCTAssertTrue(mine.waitForExistence(timeout: 5), "Alex's closet")
        XCTAssertFalse(app.buttons["move-\(LaundryHubDemo.closet1)"].exists, "not someone else's closet")
        XCTAssertFalse(app.buttons["put-away"].exists)
        for id in ["wore-it", "to-laundry"] { XCTAssertGreaterThanOrEqual(app.buttons[id].frame.height, 44) }
        XCTAssertEqual(app.buttons["wore-it"].frame.minY, app.buttons["to-laundry"].frame.minY, accuracy: 1, "one row")
        snap(app, "67-owner-closet-\(mode)")
        mine.tap()
        let location = app.descendants(matching: .any)["location"].firstMatch
        XCTAssertTrue(waitForLabel(location, containing: "Closet 2"))
        XCTAssertTrue(mine.waitForNonExistence(timeout: 5), "already there: not offered")
        XCTAssertLessThan(location.frame.minY, app.buttons["wore-it"].frame.minY)
        snap(app, "68-in-owner-closet-\(mode)")
    }

    func testOwnersClosetOnlyLight() { ownersClosetOnly(dark: false) }
    func testOwnersClosetOnlyDark() { ownersClosetOnly(dark: true) }

    func testClosetPeopleAndStandbyLight() { peopleAndStandby(dark: false) }
    func testClosetPeopleAndStandbyDark() { peopleAndStandby(dark: true) }
}

/// Demo ids the UI tests use (FakeHA's seeded closets).
enum LaundryHubDemo {
    static let closet1 = "closet_1"
    static let closet2 = "closet_2"
}

extension XCUIElement {
    func tapIfExists() { if exists { tap() } }
}

/// 1.18 (Laundry Hub 0.3.29): the garment page's care icons and status, status in the
/// ⋯ menu, and Edit details opening the review's pickers already filled. Screenshots 79-82.
extension ScreenshotTests {
    private func garmentPickers(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark, extra: ["-open", "laundryhub://garment/g1"])
        let menu = app.buttons["detail-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["care-icons"].firstMatch.waitForExistence(timeout: 5), "care icons near the top")
        XCTAssertFalse(app.descendants(matching: .any)["lifecycle-badge"].exists, "Active: no badge")

        menu.tap()
        let status = app.buttons["status-menu"]
        XCTAssertTrue(status.waitForExistence(timeout: 5), "Status lives in the ⋯ menu")
        status.tap()
        // iOS keeps a nested menu's item labels but drops their identifiers.
        let stored = app.buttons.matching(NSPredicate(format: "identifier == 'status-stored' OR label == 'Stored'")).firstMatch
        XCTAssertTrue(stored.waitForExistence(timeout: 5), "Stored is in the Status submenu")
        snap(app, "80-garment-status-menu-\(mode)")
        stored.tap()
        let badge = app.descendants(matching: .any)["lifecycle-badge"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 10), "Stored shows beside where it is")
        snap(app, "79-garment-care-status-\(mode)")

        row(app, "edit-structured").tap()
        XCTAssertTrue(app.descendants(matching: .any)["garment-structured"].firstMatch.waitForExistence(timeout: 5))
        // What the garment already has is chosen.
        for id in ["review-kind-top", "review-color-blue", "review-shade-navy", "review-material-wool"] {
            let chip = row(app, id)
            XCTAssertTrue(chip.isSelected, "\(id) is chosen")
        }
        app.swipeDown(velocity: .slow)
        app.swipeDown(velocity: .slow)
        snap(app, "81-garment-pickers-\(mode)")
        let sleeve = row(app, "review-shape-sleeve_length-long")
        XCTAssertTrue(sleeve.isSelected, "Fit & shape is filled")
        XCTAssertTrue(row(app, "review-care-hand").isSelected, "care symbols are filled")
        snap(app, "82-garment-shape-care-\(mode)")
    }

    func testGarmentPickersLight() { garmentPickers(dark: false) }
    func testGarmentPickersDark() { garmentPickers(dark: true) }
}
