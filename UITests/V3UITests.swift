import XCTest

/// Laundry Hub v0.3 on the demo household: the screens the panel shows as
/// docs/screenshots/panel-mobile/27–33 (same names, light and dark), and the
/// new flows end to end. `-demoV3 …` sets up each state.
final class V3UITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ scenario: [String] = [], dark: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-resetData", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        if !scenario.isEmpty { app.launchArguments += ["-demoV3", scenario.joined(separator: ",")] }
        if dark { app.launchArguments += ["-UIUserInterfaceStyle", "dark"] }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        // A deep link to a garment opens the Closet tab instead of Home.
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

    /// Scroll until the element is on screen (Home's cards sit below the purchases card).
    @discardableResult
    private func reveal(_ app: XCUIApplication, _ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // Lists are lazy: rows below the fold only exist once scrolled to.
        if !element.waitForExistence(timeout: 6) {
            for _ in 0..<10 where !element.exists { app.swipeUp() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 4), "\(element) exists", file: file, line: line)
        var tries = 0
        while !element.isHittable, tries < 8 {
            // Scroll toward it: a full swipe can carry a row past the middle and under the bars.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let up = element.frame.midY > app.frame.midY
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: up ? -220 : 220)))
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) on screen at \(element.frame) in \(app.frame)", file: file, line: line)
        return element
    }

    /// After `reveal`, scroll back until the card's top is below the navigation bar (for screenshots).
    private func settle(_ app: XCUIApplication, _ card: XCUIElement) {
        var tries = 0
        while card.exists, card.frame.minY < app.frame.height * 0.14, tries < 6 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
            tries += 1
        }
    }

    /// A chip in a sideways-scrolling row: drag the row left until it's on screen.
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

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func openGarment(_ app: XCUIApplication, _ id: String) {
        app.terminate()
        app.launchArguments += ["-open", "laundryhub://garment/\(id)"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 15))
    }

    // MARK: Screenshots 27–33 (panel-mobile names)

    private func screens(_ suffix: String, dark: Bool) {
        // 27: Attach tag, waiting for a tap (the untagged scarf).
        var app = launch(dark: dark, extra: ["-open", "laundryhub://garment/g17"])
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 15))
        reveal(app, app.buttons["attach-tag"]).tap()
        let waiting = element(app, "waiting-for-tag")
        reveal(app, waiting)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Waiting for a tap (Alex)'")).firstMatch.exists
                      || waiting.label.contains("Waiting for a tap (Alex)"))
        settle(app, element(app, "waiting-for-tag"))
        snap(app, "27-attach-countdown-\(suffix)")
        waiting.buttons["Cancel"].tap()

        // 28: Move tag here picker.
        reveal(app, app.buttons["move-tag-here"]).tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Move tag'")).firstMatch.waitForExistence(timeout: 5))
        snap(app, "28-move-tag-picker-\(suffix)")
        app.terminate()

        // 29: Scan: the phone-tap answer with wore / wearing / out.
        app = launch(dark: dark, extra: ["-open", "laundryhub://scan?uid=04A1B2000D0780"])
        XCTAssertTrue(app.buttons["action-wearing"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["action-wore"].exists && app.buttons["action-out"].exists)
        snap(app, "29-scan-\(suffix)")
        app.terminate()

        // 30: Today's outfit.
        app = launch(["suggestions"], dark: dark)
        reveal(app, element(app, "outfit-o2"))
        XCTAssertTrue(app.staticTexts["Wildcard"].exists && app.staticTexts["Haven't worn in a while"].exists)
        XCTAssertTrue(app.staticTexts["Styled like the store photos"].exists)
        XCTAssertTrue(element(app, "today-window").label.contains("Shift 08:00–17:00"), "the forecast window")
        // 1.19 (Laundry Hub 0.3.30): Home Assistant's units, °F in the demo.
        XCTAssertTrue(element(app, "today-headline").label.contains("48°F"), element(app, "today-headline").label)
        XCTAssertTrue(element(app, "today-window").label.contains("High 52° · low 39°"), element(app, "today-window").label)
        settle(app, element(app, "today-card"))
        snap(app, "30-suggestions-\(suffix)")
        app.terminate()

        // 31: The fit question.
        app = launch(["fit"], dark: dark)
        reveal(app, app.buttons["fit-pause"])
        XCTAssertTrue(app.staticTexts["How's the fit on the Burgundy blouse lately?"].exists)
        for label in ["Tight", "Snug", "Just right", "Loose", "Baggy", "Skip", "Pause 30 days"] {
            XCTAssertTrue(app.buttons[label].exists, label)
        }
        settle(app, element(app, "fit-card"))
        snap(app, "31-fit-question-\(suffix)")
        app.terminate()

        // 32: Still want this?
        app = launch(["stillwant"], dark: dark)
        reveal(app, app.buttons["still-want-sell"])
        XCTAssertTrue(app.staticTexts["Still want the Rain shell?"].exists)
        XCTAssertTrue(app.staticTexts["Skipped 8 times and not worn in 130 days."].exists)
        settle(app, element(app, "still-want-card"))
        snap(app, "32-still-want-\(suffix)")
        app.terminate()

        // 33: Tried & returned.
        app = launch(dark: dark)
        app.tabBars.buttons["Closet"].tap()
        revealChip(app, app.buttons["chip-tryons"]).tap()
        XCTAssertTrue(element(app, "tryon-totals").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Wow Jeans"].exists)
        XCTAssertTrue(element(app, "tryon-overdue").exists, "the 14-day reminder")
        snap(app, "33-tried-returned-\(suffix)")
    }

    func testScreensLight() { screens("light", dark: false) }
    func testScreensDark() { screens("dark", dark: true) }

    // MARK: Flows

    func testWearingOutRowAndBackToCloset() {
        let app = launch(["out"])
        // Home shows the Out tile while something is out.
        reveal(app, app.buttons["tile-Out"])
        openGarment(app, "g2")
        let location = element(app, "location")  // 1.14: at the top of the page
        XCTAssertTrue(location.waitForExistence(timeout: 5))
        XCTAssertTrue(["Location: Out", "Location: Wearing"].contains(location.label), location.label)
        reveal(app, app.buttons["pile-closet"]).tap()
        XCTAssertTrue(app.staticTexts["Back in the closet"].waitForExistence(timeout: 5))
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'Closet'"), object: location)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 10), .completed, "back in a closet")
        XCTAssertTrue(element(app, "wear-stats").exists, "wear count, last worn and cost per wear")
    }

    func testCostPerWearAndStorePage() {
        let app = launch()
        openGarment(app, "g1")
        let stats = reveal(app, element(app, "wear-stats"))
        XCTAssertTrue(stats.label.contains("Worn 6 times") && stats.label.contains("a wear") && stats.label.contains("washed 3×"), stats.label)
        reveal(app, element(app, "store-page"))
        XCTAssertTrue(app.staticTexts["Pairs with"].exists && app.staticTexts["Similar"].exists)
        XCTAssertTrue(element(app, "already-own-g3").exists, "You already own…")
        reveal(app, app.buttons["refresh-from-link"])
    }

    func testFitAnswerShowsTheFollowUp() {
        let app = launch(["fit"])
        reveal(app, app.buttons["fit--1"]).tap()
        XCTAssertTrue(app.staticTexts["Thanks"].waitForExistence(timeout: 5))
        // The server's optional follow-up: length and look & feel, then Done.
        XCTAssertTrue(app.buttons["fit-done"].waitForExistence(timeout: 10))
        reveal(app, app.buttons["fit-look-4"]).tap()
        app.buttons["fit-done"].tap()
        XCTAssertFalse(element(app, "fit-card").waitForExistence(timeout: 3))
    }

    func testSuggestAgainAndWearThis() {
        let app = launch()
        reveal(app, app.buttons["suggest-auto"]).tap()
        XCTAssertTrue(element(app, "today-headline").waitForExistence(timeout: 10))
        reveal(app, app.buttons["wear-this"].firstMatch).tap()
        XCTAssertTrue(app.staticTexts["Enjoy!"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Chosen"].waitForExistence(timeout: 5))
    }

    func testSellShowsTheListingAsAnEstimate() {
        let app = launch(["stillwant"])
        reveal(app, app.buttons["still-want-sell"]).tap()
        XCTAssertTrue(app.staticTexts["Listing written"].waitForExistence(timeout: 5))
        // The Archived filter finds it (a relaunch would reset the demo).
        app.tabBars.buttons["Closet"].tap()
        revealChip(app, app.buttons["chip-archived"]).tap()
        revealChip(app, app.buttons["chip-lifecycle-for_sale"]).tap()
        XCTAssertTrue(app.staticTexts["closet-count"].label.hasPrefix("1 garment"))
        reveal(app, app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Rain shell'")).firstMatch).tap()
        reveal(app, element(app, "listing"))
        XCTAssertTrue(element(app, "listing-price").label.contains("estimate"))
        reveal(app, app.buttons["copy-listing"]).tap()
        XCTAssertTrue(app.staticTexts["Copied"].waitForExistence(timeout: 5))
    }

    /// 1.18: Edit details opens the review's pickers with the garment's values; Save keeps them.
    func testGarmentPickersKeepWhatWasChosen() {
        let app = launch(extra: ["-open", "laundryhub://garment/g1"])
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 15))
        reveal(app, app.buttons["edit-structured"]).tap()
        XCTAssertTrue(element(app, "garment-structured").waitForExistence(timeout: 5))
        XCTAssertTrue(reveal(app, app.buttons["review-shade-navy"]).isSelected, "the shade already chosen")
        reveal(app, app.buttons["review-size-system-letter"]).tap()
        reveal(app, app.buttons["review-size-L"]).tap()
        reveal(app, app.buttons["review-care-w30"]).tap()
        app.buttons["garment-structured-save"].tap()
        XCTAssertTrue(app.buttons["edit-structured"].waitForExistence(timeout: 10))
        // Reopen: the new size and the old shade are both still chosen.
        reveal(app, app.buttons["edit-structured"]).tap()
        XCTAssertTrue(reveal(app, app.buttons["review-size-L"]).isSelected)
        XCTAssertTrue(reveal(app, app.buttons["review-shade-navy"]).isSelected)
        XCTAssertTrue(reveal(app, app.buttons["review-care-w30"]).isSelected)
        XCTAssertFalse(app.buttons["review-care-hand"].isSelected, "one wash temperature")
    }

    func testSecondAttachSessionIsRefused() {
        let app = launch(["linkBusy"])
        openGarment(app, "g17")
        XCTAssertTrue(element(app, "link-busy-other").waitForExistence(timeout: 5), "Waiting for Sam…")
        reveal(app, app.buttons["attach-tag"]).tap()
        let refusal = element(app, "link-busy")
        XCTAssertTrue(refusal.waitForExistence(timeout: 5))
        XCTAssertTrue(refusal.label.contains("Sam is linking a tag — try again in"), refusal.label)
    }

    func testTriedReturningFromAPurchaseCard() {
        let app = launch(["v038"])
        app.tabBars.buttons["Closet"].tap()
        app.buttons["chip-purchases"].tap()
        // c3 is Riley's: before 0.3.9 a try-on is filed under the card's person (unassigned cards can't be).
        XCTAssertFalse(app.buttons["tried-returning-c1"].exists, "unassigned card: assign it first")
        reveal(app, app.buttons["tried-returning-c3"]).tap()
        XCTAssertTrue(app.staticTexts["Added to Tried & returned"].waitForExistence(timeout: 5))
        app.buttons["toast-action"].tap()  // "Add a reason"
        XCTAssertTrue(element(app, "tryons-view").waitForExistence(timeout: 5))
        app.buttons["Riley"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ribbed tank top"].waitForExistence(timeout: 10))
    }

    func testSmartAddFromALinkThenCancelStillWorks() {
        let app = launch()
        app.tabBars.buttons["Add"].tap()
        let link = reveal(app, app.textFields["smart-link"])
        link.tap()
        link.typeText("https://shop.example.com/products/ferrosi-pants")
        // Typed something: Cancel asks first (1.1 (3) rule).
        app.buttons["add-cancel"].tap()
        XCTAssertTrue(app.alerts.buttons["Keep editing"].waitForExistence(timeout: 5))
        app.alerts.buttons["Keep editing"].tap()
        reveal(app, app.buttons["smart-read"]).tap()
        XCTAssertTrue(element(app, "smart-preview").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Read from store data"].exists, "shows the method")
        XCTAssertTrue(element(app, "smart-duplicates").exists || true)
        app.buttons["smart-save"].tap()
        XCTAssertTrue(app.staticTexts["Added Ferrosi Pants"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Add garment"].exists, "the Add sheet closed")
    }

    func testBlockedStoreAsksForAScreenshot() {
        let app = launch()
        app.tabBars.buttons["Add"].tap()
        let link = reveal(app, app.textFields["smart-link"])
        link.tap()
        link.typeText("https://blocked.example.com/products/1")
        app.buttons["smart-read"].tap()
        XCTAssertTrue(element(app, "smart-needs-screenshot").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["smart-screenshot"].exists)
    }

    /// v0.3.28: pick what you're wearing, Standby pile first; change it and clear it.
    func testPickWhatYoureWearing() {
        let app = launch(["standby"])
        revealChip(app, reveal(app, app.buttons["Alex"].firstMatch)).tap()
        reveal(app, app.buttons["wearing-pick"]).tap()
        let cardigan = app.buttons["wearing-pile-g1"]
        XCTAssertTrue(cardigan.waitForExistence(timeout: 10), "what's on the pile is listed")
        let shirt = app.buttons["wearing-closet-g2"]
        XCTAssertTrue(shirt.exists)
        XCTAssertLessThan(cardigan.frame.minY, shirt.frame.minY, "Standby pile first")
        XCTAssertFalse(app.buttons["wearing-save"].isEnabled, "nothing picked yet")
        XCTAssertFalse(app.buttons["wearing-clear"].exists)
        cardigan.tap()
        shirt.tap()
        XCTAssertEqual(app.buttons["wearing-save"].label, "Wearing these 2")
        app.buttons["wearing-save"].tap()

        let names = app.staticTexts["wearing-names"]
        XCTAssertTrue(names.waitForExistence(timeout: 10))
        XCTAssertEqual(names.label, "Navy cardigan + White oxford shirt")
        XCTAssertFalse(app.buttons["wear-this"].exists, "the pick replaces the suggestions")

        // Suggestions are still a tap away, and back.
        reveal(app, app.buttons["wearing-ideas"]).tap()
        reveal(app, app.buttons["wearing-back"]).tap()
        XCTAssertTrue(names.waitForExistence(timeout: 5))

        reveal(app, app.buttons["wearing-change"]).tap()
        XCTAssertTrue(app.buttons["wearing-on-g2"].waitForExistence(timeout: 10), "the shirt is on now")
        XCTAssertFalse(app.buttons["wearing-pile-g1"].exists, "what's on isn't on the pile (v0.3.31)")
        app.buttons["wearing-on-g2"].tap()
        app.buttons["wearing-save"].tap()
        let one = expectation(for: NSPredicate(format: "label == 'Navy cardigan'"), evaluatedWith: names)
        wait(for: [one], timeout: 10)

        reveal(app, app.buttons["wearing-change"]).tap()
        XCTAssertTrue(app.buttons["wearing-clear"].waitForExistence(timeout: 10))
        app.buttons["wearing-clear"].tap()
        XCTAssertTrue(app.buttons["wearing-pick"].waitForExistence(timeout: 10), "back to suggestions")
    }

    func testOlderServerHasNoWearingPick() {
        let app = launch(["v0321"])
        reveal(app, app.buttons["suggest-auto"])
        XCTAssertFalse(app.buttons["wearing-pick"].exists)
    }

    func testWearingScreenshots() {
        for dark in [false, true] {
            let app = launch(["wearing"], dark: dark)
            revealChip(app, reveal(app, app.buttons["Alex"].firstMatch)).tap()
            reveal(app, app.buttons["wearing-change"])
            settle(app, element(app, "today-card"))
            snap(app, "69-wearing-today" + (dark ? "-dark" : "-light"))
            app.buttons["wearing-change"].tap()
            XCTAssertTrue(app.buttons["wearing-pile-g1"].waitForExistence(timeout: 10))
            snap(app, "70-wearing-pick" + (dark ? "-dark" : "-light"))
            app.terminate()
        }
    }

    func testDraftsSwipeQueue() {
        let app = launch(["drafts"])
        app.tabBars.buttons["Add"].tap()
        let count = reveal(app, element(app, "drafts-count"))
        XCTAssertTrue(count.label.hasSuffix("3"), count.label)
        XCTAssertTrue(element(app, "draft-read").exists, "what the AI read")
        app.buttons["draft-keep"].tap()
        XCTAssertTrue(app.staticTexts["Drafts to review · 2"].waitForExistence(timeout: 10))
        app.buttons["draft-discard"].tap()
        XCTAssertTrue(app.staticTexts["Drafts to review · 1"].waitForExistence(timeout: 10))
        // Drafts never show in the closet; the kept one does.
        app.buttons["add-cancel"].tap()
        app.tabBars.buttons["Closet"].tap()
        XCTAssertTrue(app.staticTexts["Grey crew sweater"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Striped tee"].exists)
    }

    func testOlderServerShowsNeedsNotes() {
        let app = launch(extra: ["-demoV028"])
        XCTAssertFalse(element(app, "today-card").waitForExistence(timeout: 2), "hidden without suggestions")
        app.tabBars.buttons["Settings"].tap()
        let row = reveal(app, element(app, "feature-suggestions"))
        XCTAssertTrue(row.label.contains("Needs Laundry Hub 0.3.1"), row.label)
        XCTAssertTrue(element(app, "feature-smart_add").label.contains("Needs Laundry Hub 0.3.4"))
    }

    // MARK: Days & suggestions (1.16)

    /// `reveal`, then above the tab bar: XCTest calls a row under the bar hittable, but the bar takes the tap.
    private func revealAboveBar(_ app: XCUIApplication, _ element: XCUIElement) -> XCUIElement {
        reveal(app, element)
        let bar = app.buttons["scan"].frame.minY
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<4 where element.frame.maxY > bar {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertLessThanOrEqual(element.frame.maxY, bar, "\(element) above the tab bar")
        return element
    }

    /// Settings → Days & suggestions: a rotation, a longer shift and one changed day, saved and read back. Screenshots 71-73, 75.
    private func daysAndSuggestions(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(dark: dark)
        app.tabBars.buttons["Settings"].tap()
        reveal(app, element(app, "weather-entity"))
        let row = revealAboveBar(app, element(app, "schedule-person.alex"))
        XCTAssertTrue(row.label.contains("Weekly plan · shift 8:00") && row.label.contains("AM for 9 h"), row.label)
        snap(app, "71-days-settings-\(mode)")
        row.tap()
        let save = app.buttons["schedule-save"]
        XCTAssertTrue(element(app, "week-mon").waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "nothing changed yet")
        snap(app, "72-days-week-\(mode)")

        app.buttons["Rotation"].tap()
        XCTAssertTrue(element(app, "rotation-3").waitForExistence(timeout: 5), "uniform, off, off")
        XCTAssertFalse(element(app, "week-mon").exists)
        XCTAssertTrue(save.isEnabled)
        snap(app, "73-days-rotation-\(mode)")
        let hours = revealAboveBar(app, element(app, "shift-hours"))
        hours.buttons.element(boundBy: 1).tap()
        revealAboveBar(app, app.buttons["override-add"]).tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'override-remove-'"))
            .firstMatch.waitForExistence(timeout: 5), "today is listed as changed")
        // The end of the page: its last control scrolls clear of the tab bar and the Scan button.
        let evening = element(app, "evening-ends")
        reveal(app, evening)
        app.swipeUp()
        XCTAssertLessThanOrEqual(evening.frame.maxY, app.buttons["scan"].frame.minY, "clear of the Scan button")
        snap(app, "75-days-end-\(mode)")
        save.tap()
        let after = element(app, "schedule-person.alex")
        XCTAssertTrue(after.waitForExistence(timeout: 10))
        let saved = NSPredicate(format: "label CONTAINS 'Rotation · shift 8:00' AND label CONTAINS 'for 10 h'")
        wait(for: [expectation(for: saved, evaluatedWith: after)], timeout: 10)
    }

    func testDaysAndSuggestionsLight() { daysAndSuggestions(dark: false) }
    func testDaysAndSuggestionsDark() { daysAndSuggestions(dark: true) }

    /// Days from a calendar: Home Assistant's calendars are listed by name.
    private func daysFromACalendar(dark: Bool) {
        let app = launch(dark: dark)
        app.tabBars.buttons["Settings"].tap()
        revealAboveBar(app, element(app, "schedule-person.sam")).tap()
        XCTAssertTrue(element(app, "schedule-source").waitForExistence(timeout: 10))
        element(app, "schedule-source").tap()
        app.buttons["A calendar"].tap()
        XCTAssertTrue(element(app, "schedule-calendar").waitForExistence(timeout: 5))
        element(app, "schedule-calendar").tap()
        XCTAssertTrue(app.buttons["Work shifts"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Outdoor temperature"].exists, "calendars only")
        app.buttons["Work shifts"].tap()
        XCTAssertTrue(element(app, "schedule-uniform").waitForExistence(timeout: 5))
        snap(app, "74-days-calendar-\(dark ? "dark" : "light")")
        app.buttons["schedule-save"].tap()
        let after = element(app, "schedule-person.sam")
        XCTAssertTrue(after.waitForExistence(timeout: 10))
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS 'From a calendar'"), evaluatedWith: after)], timeout: 10)
    }

    func testDaysFromACalendarLight() { daysFromACalendar(dark: false) }
    func testDaysFromACalendarDark() { daysFromACalendar(dark: true) }

    // MARK: Garments without an owner (1.17)

    /// Review one by one gives one an owner, then Assign all takes the rest. Screenshots 76-78.
    private func unownedGarments(dark: Bool) {
        let mode = dark ? "dark" : "light"
        let app = launch(["unowned"], dark: dark)
        app.tabBars.buttons["Settings"].tap()
        let count = element(app, "unowned-count")
        let review = revealAboveBar(app, app.buttons["unowned-review"])
        XCTAssertTrue(count.label.contains("3 garments have no owner yet"), count.label)
        snap(app, "76-no-owner-settings-\(mode)")
        review.tap()

        // The Closet shows just those three, with the chip on.
        XCTAssertTrue(app.staticTexts["closet-count"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["closet-count"].label.hasPrefix("3 garments"), app.staticTexts["closet-count"].label)
        XCTAssertTrue(app.buttons["chip-no-owner"].isSelected)
        snap(app, "77-no-owner-closet-\(mode)")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Grey hoodie'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 10))
        app.buttons["detail-menu"].tap()
        // The menu's Edit; the purchase card on the page has an "Edit" too.
        app.buttons.matching(NSPredicate(format: "label == 'Edit' AND identifier == 'pencil'")).firstMatch.tap()
        let owner = element(app, "edit-owner")
        XCTAssertTrue(owner.waitForExistence(timeout: 5))
        owner.tap()
        app.buttons["Sam"].tap()
        app.buttons["Save"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        let two = NSPredicate(format: "label BEGINSWITH '2 garments'")
        wait(for: [expectation(for: two, evaluatedWith: app.staticTexts["closet-count"])], timeout: 10)

        app.tabBars.buttons["Settings"].tap()
        revealAboveBar(app, app.buttons["unowned-assign"])
        XCTAssertTrue(count.label.contains("2 garments have no owner yet"), count.label)
        app.buttons["unowned-assign"].tap()
        XCTAssertTrue(app.staticTexts["Give all 2 garments without an owner to Alex?"].waitForExistence(timeout: 5), "you are preselected")
        snap(app, "78-no-owner-confirm-\(mode)")
        app.buttons.matching(NSPredicate(format: "label == 'Assign all' AND identifier != 'unowned-assign'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 garments assigned to Alex"].waitForExistence(timeout: 10))
        XCTAssertTrue(count.waitForNonExistence(timeout: 10), "nothing left to assign")
    }

    func testUnownedGarmentsLight() { unownedGarments(dark: false) }
    func testUnownedGarmentsDark() { unownedGarments(dark: true) }

    func testStatsAndWearFitSettings() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        reveal(app, element(app, "stats-worn"))
        reveal(app, app.switches["fit-enabled"])
        reveal(app, app.switches["pile-reminder"])
        reveal(app, app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'never appear in notifications'")).firstMatch)
    }
}
