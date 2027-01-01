import XCTest

@MainActor final class PisteUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func checkMenu(_ value: String) {
        let predicate = NSPredicate(format: "identifier == 'pisteMenu' AND value == %@", value)
        XCTAssertTrue(app.buttons.matching(predicate).firstMatch.waitForExistence(timeout: 8))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func stopAfterFullMotionReplay() {
        // The start button is ready before the asynchronous replay has delivered
        // all 61 fixes; a truncated reference must not look like a match failure.
        tap(app.buttons["liveRoute"])
        let complete = NSPredicate(format: "identifier == 'route' AND value CONTAINS '61 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 20))
        tap(app.buttons["liveStop"])
    }

    func testAutomaticAfterStopReopenCorrectAndOptOut() {
        continueAfterFailure = false
        app.launchArguments = ["-skiTestStore", UUID().uuidString, "-skiTestMotionReplay"]
        app.launch()
        tap(app.buttons["start"])
        stopAfterFullMotionReplay()
        app.keepWithoutPiste()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Talhang")
        tap(app.buttons["savePiste"])
        checkMenu("Talhang")

        // Keep only the independent reference. The deterministic replays
        // share timestamps, so this also removes any ordering ambiguity.
        tap(app.tabBars.buttons["Einstellungen"])
        tap(app.buttons["deleteAll"])
        tap(app.alerts.buttons["Alle löschen"])
        tap(app.tabBars.buttons["Aufnahme"])
        checkMenu("Automatisch erkennen")
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
        let result = app.buttons["recognizedPiste"]
        XCTAssertFalse(result.exists)
        XCTAssertFalse(app.buttons["pisteMenu"].exists)
        stopAfterFullMotionReplay()
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["noPisteChoice"].exists)
        XCTAssertEqual(result.value as? String, "Talhang")
        XCTAssertTrue(result.label.contains("geschätzt"))
        capture("Automatische Zuordnung nach Stopp")
        app.terminate()
        app.launch()
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        capture("Zuordnung in den Details")
        tap(app.tabBars.buttons["Aufnahme"])
        tap(result)
        tap(app.buttons["Ohne Piste"])
        XCTAssertTrue(result.waitForNonExistence(timeout: 8))
        app.terminate()
        app.launch()
        checkMenu("Automatisch erkennen")
        XCTAssertFalse(result.exists)
        tap(app.buttons["pisteMenu"])
        tap(app.buttons["Ohne Piste"])
        checkMenu("Ohne Piste")
        tap(app.buttons["start"])
        stopAfterFullMotionReplay()
        XCTAssertFalse(app.buttons["noPisteChoice"].exists)
        checkMenu("Automatisch erkennen")
        XCTAssertFalse(result.exists)
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Talhang"])
        XCTAssertTrue(app.staticTexts["noPisteRides"].waitForExistence(timeout: 8))
    }

    func testCreateChooseRecoverReassignManageAndDelete() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["stop"])
        app.keepWithoutPiste()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Nordhang")
        tap(app.buttons["savePiste"])
        checkMenu("Nordhang")
        capture("Gespeicherte Piste")
        app.terminate()

        app.launchArguments = store
        app.launch()
        checkMenu("Automatisch erkennen")
        tap(app.buttons["pisteMenu"])
        tap(app.buttons["Nordhang"])
        checkMenu("Nordhang")
        capture("Vor dem Start")
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["pisteMenu"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["activePiste"].label, "Nordhang")
        tap(app.buttons["resume"])
        tap(app.buttons["stop"])
        checkMenu("Automatisch erkennen")
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        checkMenu("Nordhang")
        tap(app.buttons["pisteMenu"])
        tap(app.buttons["Ohne Piste"])
        checkMenu("Ohne Piste")
        tap(app.buttons["pisteMenu"])
        tap(app.buttons["Nordhang"])
        checkMenu("Nordhang")

        tap(app.tabBars.buttons["Einstellungen"])
        tap(app.buttons["managePistes"])
        tap(app.buttons["Nordhang"])
        tap(field)
        field.typeText(" West")
        tap(app.buttons["savePiste"])
        tap(app.buttons["Nordhang West"])
        tap(app.buttons["deletePiste"])
        tap(app.alerts.buttons["Löschen"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["pisteMenu"].exists)
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.buttons["session"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "session").count, 2)
    }
}
