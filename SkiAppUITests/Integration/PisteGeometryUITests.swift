import XCTest

@MainActor final class PisteGeometryUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func finishFullReplay() {
        let live = app.buttons["liveRoute"]
        XCTAssertTrue(live.waitForExistence(timeout: 15))
        live.tap()
        let complete = NSPredicate(format: "identifier == 'route' AND value == '1 Teilstücke, 121 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 30))
        tap(app.buttons["liveStop"])
    }

    private func openMap() {
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Nord"])
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch)
        tap(app.buttons["openPisteGeometry"])
        let map = app.descendants(matching: .any)["geometryMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        XCTAssertTrue(map.label.contains("Norden oben"))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCurvedSurfaceAndOptionalOverlayThroughProfile() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "relief", "-appearance", "light"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Süd"])
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch)
        tap(app.buttons["openPisteGeometry"])
        let map = app.descendants(matching: .any)["geometryMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        XCTAssertTrue(map.label.contains("Geschätzte Pistenfläche"))
        let toggle = app.switches["geometryTracks"].firstMatch
        XCTAssertEqual(toggle.value as? String, "0")
        capture("Süd Fläche")
        toggle.coordinate(withNormalizedOffset: .init(dx: 0.91, dy: 0.5)).tap()
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        wait(for: [visible], timeout: 5)
        XCTAssertTrue(map.label.contains("eingeblendet"))
        capture("Süd mit Einzelspuren")
    }

    func testSingleAndIdenticalReplaysThroughHistory() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString, "-skiTestReplay"]
        app.launchArguments = store + ["-appearance", "light"]
        app.launch()
        tap(app.buttons["start"])
        finishFullReplay()
        app.keepWithoutPiste()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Nord")
        tap(app.buttons["savePiste"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        app.terminate()
        app.launch()
        openMap()
        XCTAssertEqual(app.staticTexts["geometryCount"].label, "1 Abfahrt")
        XCTAssertTrue(app.staticTexts["geometryStatus"].label.contains("Vorläufig"))
        XCTAssertEqual(app.switches["geometryTracks"].firstMatch.value as? String, "0")
        capture("Einzelspur hell")
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["pisteMenu"])
        tap(app.buttons["Nord"])
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 15))
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertFalse(app.descendants(matching: .any)["geometryMap"].firstMatch.exists)
        tap(app.tabBars.buttons["Aufnahme"])
        finishFullReplay()
        // Stop persists asynchronously. A relaunch before the summary is
        // visible can restore an interrupted session instead of two rides.
        XCTAssertTrue(app.staticTexts["summaryMaximum"].waitForExistence(timeout: 12))
        app.terminate()
        app.launchArguments = store + [
            "-appearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ]
        app.launch()
        openMap()
        XCTAssertEqual(app.staticTexts["geometryCount"].label, "2 Abfahrten")
        XCTAssertTrue(app.staticTexts["geometryWarning"].label.contains("Geschätzte Pistenfläche"))
        XCTAssertEqual(app.switches["geometryTracks"].firstMatch.value as? String, "0")
        capture("Deckungsgleiche Spuren dunkel groß")
    }
}
