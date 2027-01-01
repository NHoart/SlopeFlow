import XCTest

@MainActor final class DisplayTests: XCTestCase {
    let app = XCUIApplication()

    private func launch(_ fixture: String, dark: Bool = false, largeText: Bool? = nil) {
        continueAfterFailure = false
        app.launchArguments = [
            "-skiFixture", fixture, "-appearance", dark ? "dark" : "light",
            "-UIPreferredContentSizeCategoryName",
            (largeText ?? dark) ? "UICTContentSizeCategoryAccessibilityL" : "UICTContentSizeCategoryL",
        ]
        app.launch()
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 6))
        element.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLightEmptyAndRecording() {
        launch("empty")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["start"].label, "Start")
        capture("Start")
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["status"].label, "Aufnahme läuft")
        capture("Aufnahme")
        tap(app.buttons["stop"])
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["delete"])
        tap(app.alerts.buttons["Abbrechen"])
        XCTAssertTrue(app.buttons["delete"].exists)
    }

    func testDarkLargeTextEmpty() {
        launch("empty", dark: true)
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 6))
        capture("Dunkel")
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 6))
        capture("Leer")
    }

    func testBlueThemeDarkDetailsAndSettings() {
        launch("day", dark: true, largeText: false)
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        XCTAssertTrue(app.descendants(matching: .any)["route"].firstMatch.waitForExistence(timeout: 6))
        capture("Dunkle Route")
        app.swipeUp()
        capture("Dunkle Kurven")
        tap(app.tabBars.buttons["Einstellungen"])
        XCTAssertTrue(app.descendants(matching: .any)["appearance"].firstMatch.waitForExistence(timeout: 6))
        capture("Dunkle Einstellungen")
    }

    func testSavedSpeedWithLargeText() {
        launch("day", dark: true, largeText: true)
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        let legend = app.descendants(matching: .any)["speedLegend"].firstMatch
        for _ in 0..<10 {
            if legend.exists && legend.isHittable &&
                legend.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            // With the extra movement-time row, the first visible part of the
            // legend may be hittable even though the tab bar still clips it.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(legend.isHittable)
        XCTAssertLessThan(legend.frame.maxY, app.tabBars.firstMatch.frame.minY)
        XCTAssertEqual(legend.value as? String, "Rot 0, Orange 20, Gelb 40, Grün ab 60, Grau ohne Messwert")
        capture("Tempo dunkel große Schrift")
    }

    func testDayRouteChartsAndCorrection() {
        launch("day")
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["day"].firstMatch)
        XCTAssertTrue(app.navigationBars["Tagesübersicht"].waitForExistence(timeout: 6))
        capture("Tag")
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["session"].firstMatch)
        let route = app.descendants(matching: .any)["route"].firstMatch
        XCTAssertTrue(route.waitForExistence(timeout: 6))
        XCTAssertEqual(route.label, "GPS-Route, Norden oben")
        let reading = app.descendants(matching: .any)["speedReading"].firstMatch
        XCTAssertEqual(reading.label, "Punkt 1 von 121 · 28,8 km/h")
        capture("Route")
        let slider = app.sliders["speedPoint"]
        // Scroll in small steps until the slider is clear of the floating
        // tab bar. One full swipe can pass the control on a 13 Pro.
        for _ in 0..<5 {
            if slider.exists && slider.isHittable && slider.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.74))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.51))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(slider.isHittable)
        XCTAssertLessThan(slider.frame.maxY, app.tabBars.firstMatch.frame.minY)
        // XCTest may finish a drag short of the stationary end of the run.
        for _ in 0..<3 {
            slider.adjust(toNormalizedSliderPosition: 1)
            if reading.label.hasSuffix("0,0 km/h") { break }
        }
        capture("Stillstand")
        XCTAssertTrue(reading.label.hasSuffix("0,0 km/h"), reading.label)
        app.swipeUp()
        capture("Kurven")
        let segment = app.buttons["segment"].firstMatch
        for _ in 0..<5 {
            if segment.exists && segment.isHittable { break }
            app.swipeUp()
        }
        tap(segment)
        tap(app.buttons["Pause"].firstMatch)
        XCTAssertTrue(app.descendants(matching: .any)["manualOverride"].firstMatch.waitForExistence(timeout: 6))
    }
}
