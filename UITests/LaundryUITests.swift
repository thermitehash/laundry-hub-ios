import XCTest

/// Laundry Hub v0.3.7 care suggestions and v0.3.8 washer settings, loads and the
/// washer link on the demo household (`-demoV3 care,load,loadRunning,washer,washerGone`).
/// Screenshots 34–38 are app screens the panel shows inside 1-home / 4-settings / 5-detail.
final class LaundryUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ scenario: [String] = [], dark: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-resetData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        if !scenario.isEmpty { app.launchArguments += ["-demoV3", scenario.joined(separator: ",")] }
        if dark { app.launchArguments += ["-UIUserInterfaceStyle", "dark"] }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        if !extra.contains(where: { $0.hasPrefix("laundryhub://garment") }) {
            XCTAssertTrue(app.staticTexts["home-summary"].waitForExistence(timeout: 15))
        }
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @discardableResult
    private func reveal(_ app: XCUIApplication, _ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: 6) {
            for _ in 0..<10 where !element.exists { app.swipeUp() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 4), "\(element) exists", file: file, line: line)
        var tries = 0
        while !element.isHittable, tries < 8 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) on screen", file: file, line: line)
        return element
    }

    private func settle(_ app: XCUIApplication, _ card: XCUIElement) {
        var tries = 0
        while card.exists, card.frame.minY < app.frame.height * 0.14, tries < 6 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
            tries += 1
        }
    }

    @discardableResult
    private func revealChip(_ app: XCUIApplication, _ chip: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "\(chip) exists", file: file, line: line)
        var tries = 0
        while !chip.isHittable, tries < 8 {
            let y = chip.frame.midY / app.frame.height
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: y))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: y)))
            tries += 1
        }
        XCTAssertTrue(chip.isHittable, "\(chip) on screen", file: file, line: line)
        return chip
    }

    private func text(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }

    /// A confirmation dialog's button (not the screen's own button with the same title).
    private func dialogButton(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        for container in [app.sheets.firstMatch, app.alerts.firstMatch, app.otherElements["PopoverDismissRegion"]] where container.exists {
            let button = container.buttons[title]
            if button.exists { return button }
        }
        let all = app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
        return all.first { $0.identifier != "load-start" } ?? all.last ?? app.buttons[title]
    }

    private func openWashBin(_ app: XCUIApplication, _ bin: String = "bin_darks") {
        revealChip(app, reveal(app, element(app, "wash-bin-\(bin)"))).tap()
        XCTAssertTrue(element(app, "plan-machine").waitForExistence(timeout: 10))
    }

    // MARK: Screenshots 34–38

    private func screens(_ suffix: String, dark: Bool) {
        // 34: Care to confirm (bulk screen from the Closet chip).
        var app = launch(["care"], dark: dark)
        app.tabBars.buttons["Closet"].tap()
        revealChip(app, element(app, "chip-care")).tap()
        XCTAssertTrue(app.buttons["care-accept-all"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["care-accept-all"].label.contains("Accept all suggestions (2)"))
        snap(app, "34-care-confirm-\(suffix)")
        app.terminate()

        // 35: The garment page asks "Colors · Hang rod — right?".
        app = launch(["care"], dark: dark, extra: ["-open", "laundryhub://garment/g16"])
        let question = element(app, "care-question")
        XCTAssertTrue(question.waitForExistence(timeout: 15))
        XCTAssertTrue(question.label.contains("Colors · Hang rod — right?"), question.label)
        snap(app, "35-care-question-\(suffix)")
        app.terminate()

        // 36: Wash a bin: the split by dry type, with the gentlest heat and why.
        app = launch(["load"], dark: dark)
        openWashBin(app)
        XCTAssertTrue(element(app, "plan-machine").label.contains("Dry in machine: 2"))
        XCTAssertTrue(text(app, containing: "Low because of the Wool socks").exists)
        XCTAssertTrue(element(app, "plan-take-out").label.contains("hang 1, lay flat 1"), element(app, "plan-take-out").label)
        snap(app, "36-wash-bin-\(suffix)")
        app.terminate()

        // 37: The load on Home.
        app = launch(["loadRunning"], dark: dark)
        let card = reveal(app, element(app, "load-card"))
        XCTAssertTrue(element(app, "load-phase").label.contains("Darks · Washing"))
        settle(app, card)
        snap(app, "37-load-\(suffix)")
        app.terminate()

        // 38: Settings → Washer, linked to the Samsung washer-dryer.
        app = launch(["washer"], dark: dark)
        app.tabBars.buttons["Settings"].tap()
        reveal(app, element(app, "washer-settings")).tap()
        XCTAssertTrue(element(app, "washer-view").waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "Samsung SmartThings").waitForExistence(timeout: 5))
        snap(app, "38-washer-settings-\(suffix)")
        app.terminate()
    }

    func testLaundryScreensLight() { screens("light", dark: false) }
    func testLaundryScreensDark() { screens("dark", dark: true) }

    // MARK: Care (0.3.7)

    func testAcceptAllSuggestionsLeavesTheUnsureOne() {
        let app = launch(["care"])
        app.tabBars.buttons["Closet"].tap()
        XCTAssertTrue(element(app, "care-badge").waitForExistence(timeout: 5), "Confirm care badge on cards")
        revealChip(app, element(app, "chip-care")).tap()
        app.buttons["care-accept-all"].tap()
        XCTAssertTrue(text(app, containing: "2 confirmed").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["care-row-g12"].waitForExistence(timeout: 5), "the 60% one stays")
        XCTAssertFalse(app.buttons["care-row-g16"].exists)
        // A row with a changed chip saves that choice.
        revealChip(app, element(app, "care-chip-g12-dry_hang")).tap()
        XCTAssertEqual(app.buttons["care-row-g12"].label, "Save")
        app.buttons["care-row-g12"].tap()
        XCTAssertTrue(element(app, "care-all-confirmed").waitForExistence(timeout: 5))
    }

    func testCareQuestionYesAndRightOneFieldAtATime() {
        let app = launch(["care"], extra: ["-open", "laundryhub://garment/g16"])
        XCTAssertTrue(element(app, "care-card").waitForExistence(timeout: 15))
        XCTAssertTrue(text(app, containing: "Wash bin: Colors (suggested)").exists)
        // 0.3.8: confirm the wash bin alone.
        app.buttons["care-right-wash_bin"].tap()
        XCTAssertTrue(text(app, containing: "Wash bin: Colors ✓").waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "Dry type: Hang rod (suggested)").exists)
        app.buttons["care-yes"].tap()
        XCTAssertTrue(text(app, containing: "Care confirmed").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "care-card").waitForExistence(timeout: 2))
    }

    func testCareChangeWithChipsTeachesARule() {
        let app = launch(["care"], extra: ["-open", "laundryhub://garment/g16"])
        XCTAssertTrue(element(app, "care-card").waitForExistence(timeout: 15))
        app.buttons["care-change"].tap()
        revealChip(app, element(app, "care-chip-g16-bin_darks")).tap()
        app.buttons["care-save"].tap()
        XCTAssertTrue(text(app, containing: "remembers this for similar garments").waitForExistence(timeout: 5))
        app.terminate()
        let again = launch(["care"])
        again.tabBars.buttons["Settings"].tap()
        reveal(again, element(again, "care-rule-rule1"))
    }

    func testReviewNewGarmentDecideLaterAndAssignFirst() {
        let app = launch(["care"])
        app.tabBars.buttons["Closet"].tap()
        app.buttons["chip-purchases"].tap()
        app.buttons["purchases-review"].tap()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 5))
        // Skip to an unassigned card (c1 or c2): no Tried — returning, just the hint.
        for _ in 0..<3 where !element(app, "tryon-assign-first").waitForExistence(timeout: 2) { app.buttons["Skip"].tap() }
        XCTAssertTrue(element(app, "tryon-assign-first").exists)
        app.buttons["review-new-garment-later"].tap()
        XCTAssertTrue(text(app, containing: " added · ").waitForExistence(timeout: 10))
        XCTAssertTrue(text(app, containing: "(suggested)").exists)
        XCTAssertEqual(app.buttons["toast-action"].label, "Change")
    }

    // MARK: Loads (0.3.8)

    func testManualLoadWashDoneThenLoadDoneLeavesCleanToPutAway() {
        let app = launch(["load"])
        openWashBin(app)
        reveal(app, app.buttons["load-start"]).tap()
        let card = reveal(app, element(app, "load-card"))
        XCTAssertTrue(card.exists && element(app, "load-phase").label.contains("Washing"))
        app.buttons["load-wash-done"].tap()
        XCTAssertTrue(element(app, "load-phase").waitForExistence(timeout: 5))
        let deadline = Date().addingTimeInterval(10)
        while !element(app, "load-phase").label.contains("Drying"), Date() < deadline { usleep(200_000) }
        XCTAssertTrue(element(app, "load-phase").label.contains("Drying"), element(app, "load-phase").label)
        app.buttons["load-done"].tap()
        XCTAssertTrue(element(app, "load-dismiss").waitForExistence(timeout: 10), "Darks is done.")
        let clean = reveal(app, app.buttons["tile-Clean (to put away)"])
        XCTAssertTrue(clean.label.contains("2 garments"), clean.label)
    }

    func testLinkedWasherStartAsksFirstAndShowsWhatWasApplied() {
        let app = launch(["washer", "load"])
        openWashBin(app)
        reveal(app, app.buttons["load-start"]).tap()
        XCTAssertTrue(app.staticTexts["Start the washer now?"].waitForExistence(timeout: 5), "never starts without asking")
        dialogButton(app, "Start load").tap()
        reveal(app, element(app, "load-card"))
        XCTAssertTrue(element(app, "load-applied").label.contains("started remotely"), element(app, "load-applied").label)
        XCTAssertTrue(text(app, containing: "Set the dryer by hand").exists, "no dryer entities on this washer")
    }

    func testWasherGoneShowsTheBannerAndReDetect() {
        let app = launch(["washerGone", "load"])
        reveal(app, element(app, "washer-gone"))
        XCTAssertTrue(app.buttons["washer-redetect"].exists)
        openWashBin(app)
        XCTAssertTrue(text(app, containing: "Set these on the washer by hand").exists)
        reveal(app, app.buttons["load-start"]).tap()
        XCTAssertFalse(app.staticTexts["Start the washer now?"].waitForExistence(timeout: 2), "manual: no remote start to confirm")
        reveal(app, element(app, "load-card"))
    }

    func testPauseOnlyWithV039AndRemoteControl() {
        var app = launch(["washer", "loadRunning"])
        reveal(app, element(app, "load-card"))
        XCTAssertFalse(app.buttons["load-pause"].exists, "0.3.8 has no pause")
        app.terminate()
        app = launch(["washer", "v039", "loadRunning"])
        reveal(app, element(app, "load-card"))
        XCTAssertTrue(app.buttons["load-pause"].exists)
        app.buttons["load-pause"].tap()
        XCTAssertTrue(text(app, containing: "Washer paused").waitForExistence(timeout: 5))
    }

    // MARK: Settings (0.3.8)

    func testBinSettingsSaveOnlyWhenChanged() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        reveal(app, element(app, "zone-bin_darks")).tap()
        let save = app.buttons["zone-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled, "nothing changed")
        reveal(app, app.switches["wash-extra-rinse"]).switches.firstMatch.tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(text(app, containing: "Extra rinse").waitForExistence(timeout: 5))
    }

    func testMembersSeeTheWasherLineButNoSettings() {
        let app = launch(extra: ["-member"])
        app.tabBars.buttons["Settings"].tap()
        reveal(app, text(app, containing: "Washer: manual"))
        XCTAssertFalse(element(app, "washer-settings").exists)
        XCTAssertFalse(element(app, "zone-bin_darks").exists)
    }

    func testOlderServerHidesCareAndLoads() {
        let app = launch(extra: ["-demoV028"])
        XCTAssertFalse(element(app, "wash-card").waitForExistence(timeout: 2))
        app.tabBars.buttons["Settings"].tap()
        let row = reveal(app, element(app, "feature-care_suggest"))
        XCTAssertTrue(row.label.contains("Needs Laundry Hub 0.3.7"), row.label)
        XCTAssertTrue(element(app, "feature-loads").label.contains("Needs Laundry Hub 0.3.8"))
    }
}
