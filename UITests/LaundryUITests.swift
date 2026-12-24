import XCTest

/// Laundry Hub v0.3.7 care suggestions, v0.3.8 washer settings, loads and the
/// washer link, and v0.3.9's pause, offline fallback, clean count and "Whose was
/// this?" on the demo household (`-demoV3 care,load,loadRunning,washer,washerRunning,washerGone,v038`).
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
        // Bring it into the middle band, scrolling either way with slow drags. swipeUp() flings:
        // on the taller 1.6 screens it left Re-detect under the navigation bar and a Settings
        // row under the status bar, where a tap scrolls to the top instead.
        let height = app.frame.height
        var tries = 0
        while tries < 12 {
            let frame = element.frame
            let inBand = frame.minY >= height * 0.16 && frame.maxY <= height * 0.84
            if element.isHittable, inBand || frame.height > height * 0.6 { break }
            let up = frame.minY >= height * 0.16  // below the band (or not hittable): bring it up
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.35))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.4 : 0.65))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) on screen", file: file, line: line)
        return element
    }

    /// The review keeps its scroll offset between steps, so the next step's top rows can be above the screen
    /// (and, in a lazy grid, not built yet): drag down until the element exists.
    @discardableResult
    private func revealAbove(_ app: XCUIApplication, _ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        var tries = 0
        while !element.waitForExistence(timeout: 2), tries < 8 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
            tries += 1
        }
        return reveal(app, element, file: file, line: line)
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
        XCTAssertTrue(element(app, "washer-roles-summary").exists)
        snap(app, "38-washer-settings-\(suffix)")

        // 39: Find washer: the best match first, the rest under "Other devices (2)".
        app.buttons["washer-find"].tap()
        XCTAssertTrue(element(app, "washer-best").waitForExistence(timeout: 10))
        snap(app, "39-find-washer-\(suffix)")
        app.terminate()

        // 40: The roles, expanded (the panel's 35-washer-roles).
        app = launch(["washer"], dark: dark)
        app.tabBars.buttons["Settings"].tap()
        reveal(app, element(app, "washer-settings")).tap()
        XCTAssertTrue(element(app, "washer-view").waitForExistence(timeout: 5))
        reveal(app, app.buttons["washer-roles"]).tap()
        let role = reveal(app, element(app, "washer-role-machine_state"))
        settle(app, role)
        snap(app, "40-washer-roles-\(suffix)")
        app.terminate()

        // 41: The load on Home with drying set by hand and "Done, I set it" (the panel's 36-dry-by-hand).
        app = launch(["washerRunning"], dark: dark)
        let hand = reveal(app, element(app, "dry-by-hand-text"))
        XCTAssertTrue(app.buttons["dry-set-done"].exists)
        settle(app, hand)
        snap(app, "41-dry-by-hand-\(suffix)")
        app.terminate()

        // 42: The progress flow on Home (the panel's 37-flow).
        app = launch(["flow"], dark: dark)
        let flow = element(app, "flow")
        XCTAssertTrue(flow.waitForExistence(timeout: 10))
        settle(app, flow)
        snap(app, "42-flow-\(suffix)")
        // 43: Drying, grouped (the panel's 38-flow-drying).
        element(app, "flow-drying").tap()
        XCTAssertTrue(element(app, "flow-group-put-away").waitForExistence(timeout: 5))
        snap(app, "43-flow-drying-\(suffix)")
        app.terminate()
    }

    // MARK: 1.6: progress flow (0.3.15)

    func testFlowStripCountsAndVoiceOver() {
        let app = launch(["flow"])
        let flow = element(app, "flow")
        XCTAssertTrue(flow.waitForExistence(timeout: 10), "0.3.15 with a person: the flow shows")
        // One row: the four steps share a top edge.
        let steps = ["standby", "bin", "drying", "closet"].map { element(app, "flow-\($0)") }
        XCTAssertTrue(steps.allSatisfy { $0.exists })
        let tops = steps.map { $0.frame.minY }
        XCTAssertLessThan((tops.max() ?? 0) - (tops.min() ?? 0), 1, "one row")
        // VoiceOver reads "<step>, N items, button".
        let bin = steps[1]
        XCTAssertEqual(bin.label, "Laundry bin")
        XCTAssertEqual(bin.value as? String, "2 items")
        XCTAssertTrue(bin.elementType == .button || bin.isHittable)
        XCTAssertEqual(steps[2].value as? String, "2 items, 1 to put away")
        XCTAssertTrue(text(app, containing: "+1 to put away").exists)
        XCTAssertEqual(steps[0].value as? String, "1 item")
    }

    func testFlowStepOpensTheFilteredClosetAndBack() {
        let app = launch(["flow"])
        element(app, "flow-drying").tap()
        XCTAssertTrue(app.navigationBars["Drying"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chip-flow"].exists && app.buttons["chip-flow"].label.contains("Yours · Drying"))
        XCTAssertTrue(element(app, "flow-group-drying").exists && element(app, "flow-group-put-away").exists)
        XCTAssertTrue(element(app, "flow-group-drying").label.localizedCaseInsensitiveContains("Drying · 1"), element(app, "flow-group-drying").label)
        // Removing the chip shows every garment again.
        app.buttons["chip-flow"].tap()
        XCTAssertTrue(app.navigationBars["Closet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chip-flow"].exists)
        // Another step, then Home.
        app.tabBars.buttons["Home"].tap()
        element(app, "flow-bin").tap()
        XCTAssertTrue(app.navigationBars["Laundry bin"].waitForExistence(timeout: 5))
        app.buttons["flow-home"].tap()
        XCTAssertTrue(element(app, "flow").waitForExistence(timeout: 5), "back on Home")
        // A step at 0 still opens.
        launchAgainAtZero(app)
    }

    private func launchAgainAtZero(_ app: XCUIApplication) {
        app.terminate()
        let fresh = launch()  // the plain demo: Alex has nothing on the standby pile
        let standby = element(fresh, "flow-standby")
        XCTAssertTrue(standby.waitForExistence(timeout: 10))
        XCTAssertEqual(standby.value as? String, "0 items")
        standby.tap()
        XCTAssertTrue(fresh.navigationBars["Standby pile"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(fresh, "flow-empty").exists, "Nothing here right now")
    }

    func testOlderServerHasNoFlow() {
        let app = launch(["v0314"])
        XCTAssertFalse(element(app, "flow").waitForExistence(timeout: 3), "0.3.14: no flow")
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

    func testReviewNewGarmentDecideLaterAndAssignFirstOnOlderServers() {
        let app = launch(["care", "v038"])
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
        // 0.3.11: remote start only when an admin confirms; "Start load only" doesn't start the machine.
        XCTAssertTrue(app.staticTexts["Start the washer remotely too?"].waitForExistence(timeout: 5), "never starts without asking")
        dialogButton(app, "Start the washer too").tap()
        reveal(app, element(app, "load-card"))
        XCTAssertTrue(element(app, "load-applied").label.contains("started remotely"), element(app, "load-applied").label)
        // 0.3.13: drying set by hand on a washer-dryer without dryer entities.
        let hand = reveal(app, element(app, "dry-by-hand-text"))
        XCTAssertTrue(hand.label.contains("Set drying on the washer: Low"), hand.label)
        // 0.3.14: "Done, I set it" (load/dry_set) hides the banner for this load.
        let done = reveal(app, app.buttons["dry-set-done"])
        done.tap()
        XCTAssertTrue(app.staticTexts["Drying set"].waitForExistence(timeout: 5) || !element(app, "dry-by-hand-text").exists)
        let banner = element(app, "dry-by-hand-text")
        let deadline = Date().addingTimeInterval(10)
        while banner.exists, Date() < deadline { usleep(200_000) }
        XCTAssertFalse(banner.exists, "the banner goes once hand_done")
        XCTAssertFalse(app.buttons["dry-set-done"].exists)
    }

    func testOlderServerHasNoDoneISetIt() {
        let app = launch(["washer", "load", "v0313"])
        openWashBin(app)
        reveal(app, app.buttons["load-start"]).tap()
        dialogButton(app, "Start the washer too").tap()
        reveal(app, element(app, "dry-by-hand-text"))
        XCTAssertFalse(app.buttons["dry-set-done"].exists, "0.3.13 has no load/dry_set")
    }

    /// 1.5: App Review and anyone without a server start from the first screen.
    func testTryTheDemoFromTheFirstScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-resetKeychain", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let demo = app.buttons["demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 15), "signed out: the sign-in screen offers the demo")
        XCTAssertTrue(demo.label.contains("Try the demo"))
        demo.tap()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["home-summary"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Settings"].tap()
        let version = reveal(app, element(app, "about-app-version"))
        XCTAssertTrue(version.label.contains("1."), version.label)
        XCTAssertTrue(element(app, "about-server-version").label.contains("Laundry Hub 0.3.30"), element(app, "about-server-version").label)
        XCTAssertTrue(reveal(app, element(app, "about-privacy")).exists && element(app, "about-support").exists)
        // Leaving the demo goes back to sign-in, and nothing is kept.
        for _ in 0..<12 where !app.buttons["signout"].isHittable { app.swipeDown() }
        // It can stop under the navigation bar, where a tap scrolls to the top instead.
        reveal(app, app.buttons["signout"]).tap()
        XCTAssertTrue(app.buttons["signin"].waitForExistence(timeout: 10))
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["demo"].waitForExistence(timeout: 15), "the demo account was never saved")
    }

    func testStartLoadOnlyDoesNotStartTheMachine() {
        let app = launch(["washer", "load"])
        openWashBin(app)
        reveal(app, app.buttons["load-start"]).tap()
        XCTAssertTrue(app.staticTexts["Start the washer remotely too?"].waitForExistence(timeout: 5))
        dialogButton(app, "Start load only").tap()
        reveal(app, element(app, "load-card"))
        XCTAssertFalse(element(app, "load-applied").label.contains("started remotely"), element(app, "load-applied").label)
    }

    func testMembersAreNotAskedAboutRemoteStart() {
        let app = launch(["washer", "load"], extra: ["-member"])
        openWashBin(app)
        reveal(app, app.buttons["load-start"]).tap()
        XCTAssertFalse(app.staticTexts["Start the washer remotely too?"].waitForExistence(timeout: 2),
                       "remote_start_allowed is false for members: nothing to confirm")
        reveal(app, element(app, "load-card"))
    }

    func testWasherGoneShowsTheBannerAndReDetect() {
        let app = launch(["washerGone", "load"])
        reveal(app, element(app, "washer-gone"))
        XCTAssertTrue(element(app, "washer-gone-text").label.contains("Washer not connected — settings shown as instructions"))
        openWashBin(app)
        // 0.3.9: the plan's written steps.
        let steps = reveal(app, element(app, "plan-instructions"))
        XCTAssertTrue(steps.label.contains("Cycle: Normal"), steps.label)
        reveal(app, app.buttons["load-start"]).tap()
        XCTAssertFalse(app.staticTexts["Start the washer now?"].waitForExistence(timeout: 2), "manual: no remote start to confirm")
        reveal(app, element(app, "load-card"))
        // Re-detect: the Find washer list (never the washer that went away) and the power sensors.
        reveal(app, app.buttons["washer-redetect"]).tap()
        XCTAssertTrue(element(app, "washer-find-sheet").waitForExistence(timeout: 5))
        let sensor = app.buttons["redetect-power-sensor.span_panel_laundry_power"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["washer-device-dev_samsung"].exists, "never the washer that went away")
        sensor.tap()
        XCTAssertTrue(text(app, containing: "Using Laundry circuit").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "washer-gone").waitForExistence(timeout: 2), "the fallback clears")
    }

    func testPauseAndResumeWhenTheServerOffersThem() {
        var app = launch(["washer", "loadRunning", "v038"])
        reveal(app, element(app, "load-card"))
        XCTAssertFalse(app.buttons["load-pause"].exists, "0.3.8 has no pause")
        app.terminate()
        app = launch(["washerRunning"])
        reveal(app, element(app, "load-card"))
        let pause = app.buttons["load-pause"]
        XCTAssertTrue(pause.exists)
        XCTAssertEqual(pause.label, "Pause washer")
        XCTAssertFalse(app.buttons["load-resume"].exists, "Resume only on can_resume")
        pause.tap()
        XCTAssertTrue(text(app, containing: "Washer paused").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["load-resume"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["load-pause"].exists, "paused: no Pause")
        XCTAssertTrue(element(app, "load-phase").label.contains("Paused"))
        app.buttons["load-resume"].tap()
        XCTAssertTrue(text(app, containing: "Washer resumed").waitForExistence(timeout: 5))
    }

    func testWhoseWasThisOnAnUnassignedCard() {
        let app = launch()
        app.tabBars.buttons["Closet"].tap()
        app.buttons["chip-purchases"].tap()
        reveal(app, app.buttons["tried-returning-c1"]).tap()
        XCTAssertTrue(element(app, "whose-was-this").waitForExistence(timeout: 5))
        // 1.6: the demo admin is linked to Alex, so data.me preselects Alex (as on a real install).
        XCTAssertTrue(app.buttons["whose-confirm"].isEnabled, "data.me is preselected")
        XCTAssertTrue(app.buttons["whose-person.alex"].isSelected || app.buttons["whose-person.alex"].label.contains("Alex"))
        app.buttons["whose-person.sam"].tap()
        XCTAssertTrue(app.buttons["whose-confirm"].isEnabled)
        app.buttons["whose-confirm"].tap()
        XCTAssertTrue(app.staticTexts["Added to Tried & returned"].waitForExistence(timeout: 5))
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

    // MARK: Washer settings (0.3.12 / 0.3.13, the panel's layout)

    private func openWasher(_ app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        reveal(app, element(app, "washer-settings")).tap()
        XCTAssertTrue(element(app, "washer-view").waitForExistence(timeout: 5))
    }

    func testWasherSettingsNeedALinkedWasherFirst() {
        let app = launch()
        openWasher(app)
        XCTAssertTrue(text(app, containing: "No washer linked").exists)
        XCTAssertFalse(app.buttons["washer-mode-device"].isEnabled, "Linked washer needs a washer")
        XCTAssertTrue(element(app, "washer-mode-help").label.contains("Start load and Load done by hand"))
        let apply = reveal(app, app.switches["washer-apply"])
        XCTAssertFalse(apply.isEnabled)
        XCTAssertTrue(apply.label.contains("Link a washer first"), apply.label)
        XCTAssertFalse(app.switches["washer-remote-start"].isEnabled)
        // Power sensor: the picker (SPAN first, live watts, "None"); levels only with a sensor.
        app.buttons["washer-mode-power"].tap()
        XCTAssertTrue(text(app, containing: "Saved").waitForExistence(timeout: 5))
        let picker = reveal(app, element(app, "washer-power-sensor"))
        XCTAssertFalse(element(app, "washer-threshold").exists, "Running above only with a sensor")
        picker.tap()
        let span = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Laundry circuit · 3.2 W'")).firstMatch
        XCTAssertTrue(span.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["None"].exists || app.staticTexts["None"].exists)
        span.tap()
        XCTAssertTrue(reveal(app, element(app, "washer-threshold")).exists)
    }

    func testFindWasherBestMatchThenOtherDevicesAndRoles() {
        let app = launch()
        openWasher(app)
        app.buttons["washer-find"].tap()
        XCTAssertTrue(element(app, "washer-best").waitForExistence(timeout: 10), "Best match first")
        let others = element(app, "washer-other-devices")
        XCTAssertTrue(others.label.contains("Other devices (2)"), others.label)
        XCTAssertFalse(app.buttons["washer-device-dev_tv"].exists, "collapsed")
        app.buttons["washer-device-dev_samsung"].tap()
        XCTAssertTrue(text(app, containing: "Linked Washer (Samsung SmartThings)").waitForExistence(timeout: 5))
        let summary = element(app, "washer-roles-summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "13 of 19 roles filled · 1 calculated · 5 not available")
        app.buttons["washer-roles"].tap()
        let derived = reveal(app, element(app, "washer-role-time_remaining"))
        XCTAssertTrue(derived.label.contains("Calculated from Completion time"), derived.label)
        XCTAssertTrue(reveal(app, element(app, "washer-roles-missing")).label.contains("Not exposed by this washer"))
    }

    func testFindWasherWithNothingOffersManual() {
        let app = launch(["noWasher"])
        openWasher(app)
        app.buttons["washer-find"].tap()
        let none = element(app, "washer-none")
        XCTAssertTrue(none.waitForExistence(timeout: 10))
        XCTAssertTrue(none.label.contains("No washer found"), none.label)
        app.buttons["washer-use-manual"].tap()
        XCTAssertTrue(text(app, containing: "Using Manual mode").waitForExistence(timeout: 5))
    }

    func testSettingsRowsAreTwoLinesAndOpenOnTap() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        let row = reveal(app, element(app, "zone-dry_dryer"))
        XCTAssertTrue(row.label.contains(" · "), "dry summaries join with ' · ': \(row.label)")
        XCTAssertFalse(row.label.contains("Light:"), "no light assigned")
        row.tap()
        XCTAssertTrue(app.buttons["zone-save"].waitForExistence(timeout: 5))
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

    // MARK: 1.7: per-card purchase review (0.3.16 purchase_prefill)

    private func openPurchases(_ app: XCUIApplication) {
        reveal(app, app.buttons["purchases-card"]).tap()
        XCTAssertTrue(app.navigationBars["Purchases"].waitForExistence(timeout: 5))
    }

    /// The card's own Review button opens its review; owner first, preselected to Alex.
    /// A 0.3.17 server: the plain text boxes (0.3.18 has the pickers, below).
    func testPerCardReviewFlowAndVoiceOver() {
        let app = launch(["order", "v0317"])
        openPurchases(app)
        XCTAssertTrue(app.buttons["purchases-review"].exists, "the top Review stays")
        reveal(app, app.buttons["review-card-c1"]).tap()
        XCTAssertTrue(element(app, "card-review").waitForExistence(timeout: 5))
        // Owner: the signed-in person preselected.
        XCTAssertTrue(app.buttons["review-owner-person.alex"].isSelected)
        XCTAssertEqual(element(app, "review-steps").label, "Step 1 of 4")
        app.buttons["review-owner-person.sam"].tap()
        XCTAssertTrue(app.buttons["review-owner-person.sam"].isSelected)
        app.buttons["review-next"].tap()
        // Details: prefilled and tagged, read by VoiceOver as "<field>, <value>, from email".
        let size = element(app, "review-field-size")
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertEqual(size.label, "Size")
        XCTAssertEqual(size.value as? String, "M, from email")
        XCTAssertEqual(element(app, "review-field-material").value as? String, "100% merino wool, from email")
        // Editing drops the tag.
        size.tap()
        size.typeText(" Tall")
        XCTAssertEqual(size.value as? String, "M Tall")
        app.buttons["review-keyboard-done"].firstMatch.tap()
        reveal(app, app.buttons["review-next"]).tap()
        // Care: the server's suggestion, tagged "suggested".
        let darks = app.buttons["review-wash_bin-bin_darks"]
        XCTAssertTrue(darks.waitForExistence(timeout: 5))
        XCTAssertTrue(darks.isSelected)
        XCTAssertEqual(darks.label, "Wash bin, Darks")
        XCTAssertEqual(darks.value as? String, "suggested")
        reveal(app, app.buttons["review-next"]).tap()
        // Finish: nothing happens until a choice; Wardrobe only, then the order's next item.
        XCTAssertTrue(element(app, "review-summary").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "review-summary").label.contains("Sam · size M Tall · Darks · Lay flat"),
                      element(app, "review-summary").label)
        app.buttons["review-wardrobe-only"].tap()
        let next = app.buttons["review-next-in-order"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "the socks are in the same order")
        XCTAssertEqual(next.label, "Next item in this order")
        next.tap()
        XCTAssertTrue(app.buttons["review-owner-person.sam"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["review-owner-person.sam"].isSelected, "the owner picked last stays picked")
        XCTAssertTrue(element(app, "card-review-summary").label.contains("Wool hiking socks"))
        // Done goes back to Purchases.
        app.buttons["card-review-done"].tap()
        XCTAssertTrue(app.navigationBars["Purchases"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["review-card-c1"].exists, "the sweater is matched")
    }

    /// Tapping the title also opens the review; ×2 goes one unit at a time with Next / Done kept during Tag it now.
    func testMultiUnitCardKeepsNextDuringTagItNow() {
        let app = launch()
        openPurchases(app)
        reveal(app, app.buttons["purchase-title-c2"]).tap()
        XCTAssertTrue(element(app, "card-review-header").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "card-review-header").label, "Review · 2 left on this card")
        app.buttons["review-next"].tap()
        reveal(app, app.buttons["review-next"]).tap()
        // No care or fabric text from the email: "Suggest for me".
        XCTAssertTrue(app.buttons["review-wash_bin-suggest"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["review-wash_bin-suggest"].isSelected)
        reveal(app, app.buttons["review-next"]).tap()
        app.buttons["review-tag-now"].tap()
        XCTAssertTrue(element(app, "review-tag-waiting").waitForExistence(timeout: 10))
        let next = app.buttons["review-next-in-order"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "one unit left: Next stays on the card")
        XCTAssertTrue(app.buttons["review-finished"].exists, "Done is offered too")
        next.tap()
        XCTAssertTrue(element(app, "card-review-header").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "card-review-header").label, "Review")
        app.buttons["card-review-done"].tap()
        XCTAssertTrue(app.buttons["review-card-c2"].waitForExistence(timeout: 5), "still in To review with a unit left")
    }

    /// 1.11 (15): Cancel keeps the choices so far without adding the item; reopening picks up there.
    func testCancelKeepsTheReviewChoices() {
        let app = launch()
        openPurchases(app)
        reveal(app, app.buttons["purchase-title-c2"]).tap()
        XCTAssertTrue(element(app, "card-review-header").waitForExistence(timeout: 5))
        app.buttons["review-next"].tap()
        reveal(app, app.buttons["review-next"]).tap()
        reveal(app, app.buttons["review-next"]).tap()
        XCTAssertTrue(app.buttons["review-wardrobe-only"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["card-review-done"].label, "Cancel")
        app.buttons["card-review-done"].tap()
        XCTAssertTrue(app.buttons["review-card-c2"].waitForExistence(timeout: 5), "not added")
        reveal(app, app.buttons["purchase-title-c2"]).tap()
        XCTAssertTrue(app.buttons["review-wardrobe-only"].waitForExistence(timeout: 5), "back on the step it was left")
        // Finish it: the draft outlives -resetData, and the next test on this card would open mid-review.
        app.buttons["review-wardrobe-only"].tap()
        XCTAssertTrue(app.buttons["review-next-in-order"].waitForExistence(timeout: 10), "added, one unit left")
    }

    /// A member skips "Whose is it?".
    func testMemberReviewStartsAtDetails() {
        let app = launch(extra: ["-member"])
        openPurchases(app)
        reveal(app, app.buttons["review-card-c3"]).tap()
        XCTAssertTrue(element(app, "review-field-name").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["review-owner-person.riley"].exists)
        XCTAssertEqual(element(app, "review-steps").label, "Step 1 of 3")
    }

    /// 0.3.15: no per-card review, the top Review as before, and a note for admins.
    func testNoPerCardReviewBefore0316() {
        let app = launch(["v0315"])
        openPurchases(app)
        XCTAssertTrue(app.buttons["purchases-review"].exists)
        XCTAssertFalse(app.buttons["review-card-c1"].exists)
        XCTAssertTrue(reveal(app, element(app, "review-needs-version")).label.contains("Laundry Hub 0.3.16"))
        // The title isn't a button there.
        XCTAssertFalse(app.buttons["purchase-title-c1"].exists)
    }

    /// 44–47: the review's four steps, for the side-by-side with the panel's 39–42.
    private func reviewScreens(_ suffix: String, dark: Bool) {
        let app = launch(dark: dark)
        openPurchases(app)
        reveal(app, app.buttons["review-card-c1"]).tap()
        XCTAssertTrue(app.buttons["review-owner-person.alex"].waitForExistence(timeout: 5))
        snap(app, "44-review-owner-\(suffix)")
        app.buttons["review-next"].tap()
        XCTAssertTrue(element(app, "review-field-name").waitForExistence(timeout: 5))
        snap(app, "45-review-details-\(suffix)")
        reveal(app, app.buttons["review-next"]).tap()
        XCTAssertTrue(app.buttons["review-wash_bin-bin_darks"].waitForExistence(timeout: 5))
        snap(app, "46-review-care-\(suffix)")
        reveal(app, app.buttons["review-next"]).tap()
        XCTAssertTrue(app.buttons["review-tag-now"].waitForExistence(timeout: 5))
        snap(app, "47-review-finish-\(suffix)")
    }

    func testReviewScreensLight() { reviewScreens("light", dark: false) }
    func testReviewScreensDark() { reviewScreens("dark", dark: true) }

    // MARK: 1.11: pickers, suggestions and care symbols (0.3.18 structured_review)

    /// The sweater arrives prefilled: kind, size, color, material and care symbols,
    /// each picked with its tag; the rules turn contradicting symbols off.
    func testStructuredReviewPickers() {
        let app = launch()
        openPurchases(app)
        reveal(app, app.buttons["review-card-c1"]).tap()
        XCTAssertTrue(app.buttons["review-owner-person.alex"].waitForExistence(timeout: 5))
        app.buttons["review-next"].tap()
        // Details: no free-text size, color, material or care boxes.
        XCTAssertTrue(element(app, "review-field-name").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "review-field-size").exists)
        XCTAssertFalse(element(app, "review-field-color").exists)
        XCTAssertTrue(app.buttons["review-kind-top"].isSelected, "from the name")
        XCTAssertTrue(app.buttons["review-size-M"].isSelected, "from the email")
        // The color grid is lazy: on 390×844 the swatches aren't built until scrolled to.
        XCTAssertTrue(reveal(app, app.buttons["review-color-grey"]).isSelected)
        XCTAssertEqual(app.buttons["review-color-grey"].label, "Gray, main color", "US English labels")
        XCTAssertTrue(reveal(app, app.buttons["review-shade-charcoal"]).isSelected)
        XCTAssertTrue(reveal(app, app.buttons["review-material-merino"]).isSelected)
        // Length is its own row; the saved size reads like the tag.
        reveal(app, app.buttons["review-length-tall"]).tap()
        XCTAssertEqual(element(app, "review-size-saved").label, "Saved as M Tall")
        // A shirt's Fit & shape has a sleeve length.
        // Tap the disclosure's own title: the middle of the group isn't its toggle.
        reveal(app, app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fit & shape'")).firstMatch).tap()
        reveal(app, app.buttons["review-shape-sleeve_length-long"]).tap()
        XCTAssertTrue(app.buttons["review-shape-sleeve_length-long"].isSelected)
        reveal(app, app.buttons["review-next"]).tap()
        // Care: hand wash cold, dry flat from the email; hand wash turns the machine cycles off.
        let hand = revealAbove(app, app.buttons["review-care-hand"])
        XCTAssertTrue(hand.isSelected)
        XCTAssertFalse(app.buttons["review-care-gentle"].isEnabled, "no cycle with hand wash")
        // Care opens at its top, so the lazy Dry row is below the screen; Bleach is back above it.
        XCTAssertTrue(reveal(app, app.buttons["review-care-flat"]).isSelected)
        revealAbove(app, app.buttons["review-care-nobleach"]).tap()
        XCTAssertTrue(app.buttons["review-care-nobleach"].isSelected)
        XCTAssertFalse(app.buttons["review-care-bleach"].isEnabled, "Do not turns its row off")
        // Wash temperatures carry the word tags print.
        XCTAssertTrue(revealAbove(app, app.buttons["review-care-w30"]).label.contains("Cold"), app.buttons["review-care-w30"].label)
        reveal(app, app.buttons["review-next"]).tap()
        XCTAssertTrue(element(app, "review-summary").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "review-summary").label.contains("size M Tall"), element(app, "review-summary").label)
        app.buttons["review-wardrobe-only"].tap()
        XCTAssertTrue(app.navigationBars["Purchases"].waitForExistence(timeout: 10))
    }

    /// Size choices follow the kind of item: shoes get gender, sizes to women's 15 and width.
    func testSizeFollowsKindOfItem() {
        let app = launch()
        openPurchases(app)
        reveal(app, app.buttons["review-card-c1"]).tap()
        app.buttons["review-next"].tap()
        XCTAssertTrue(app.buttons["review-kind-shoes"].waitForExistence(timeout: 5))
        app.buttons["review-kind-shoes"].tap()
        XCTAssertTrue(app.buttons["review-size-system-shoe"].exists)
        XCTAssertFalse(app.buttons["review-size-system-letter"].exists, "no letter sizes for shoes")
        app.buttons["review-size-system-shoe"].tap()
        XCTAssertTrue(reveal(app, app.buttons["review-size-15"]).exists, "women's shoes go to 15")
        app.buttons["review-size-15"].tap()
        reveal(app, app.buttons["review-width-wide"]).tap()
        XCTAssertEqual(element(app, "review-size-saved").label, "Saved as Women's 15 W")
        reveal(app, app.buttons["review-kind-bottom"]).tap()
        XCTAssertTrue(reveal(app, app.buttons["review-size-system-waist-inseam"]).exists)
    }

    /// 48–49: the pickers and the care symbols, for the side-by-side with the panel's 43–45.
    private func pickerScreens(_ suffix: String, dark: Bool) {
        let app = launch(dark: dark)
        openPurchases(app)
        reveal(app, app.buttons["review-card-c1"]).tap()
        app.buttons["review-next"].tap()
        XCTAssertTrue(element(app, "review-field-name").waitForExistence(timeout: 5))
        reveal(app, app.buttons["review-color-grey"])  // lazy grid: scroll to it before looking for it
        snap(app, "48-review-pickers-\(suffix)")
        reveal(app, app.buttons["review-next"]).tap()
        revealAbove(app, app.buttons["review-care-hand"])
        snap(app, "49-review-care-symbols-\(suffix)")
    }

    /// 1.13 (17): the garment page's Color opens with Match with camera (on a device) and From a photo.
    /// 1.18 (22): with Laundry Hub 0.3.29 Color opens the review's pickers, which have both.
    private func garmentColorScreen(_ suffix: String, dark: Bool) {
        let app = launch(dark: dark, extra: ["-open", "laundryhub://garment/g16"])
        let colors = app.buttons["detail-field-colors"]
        XCTAssertTrue(colors.waitForExistence(timeout: 15))
        reveal(app, colors).tap()
        XCTAssertTrue(element(app, "garment-structured").waitForExistence(timeout: 5), "the review's pickers")
        XCTAssertTrue(reveal(app, element(app, "review-color-photo")).exists, "From a photo is offered")
        snap(app, "62-garment-color-match-\(suffix)")
    }

    func testGarmentColorMatchLight() { garmentColorScreen("light", dark: false) }
    func testGarmentColorMatchDark() { garmentColorScreen("dark", dark: true) }

    func testPickerScreensLight() { pickerScreens("light", dark: false) }
    func testPickerScreensDark() { pickerScreens("dark", dark: true) }
}
